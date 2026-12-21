"""TinyASR Hermes transcription provider.

Two modes, both backed by the same native library:

* Batch file transcription — delegates to the ``tinyasr-hermes-stt`` CLI
  (ffmpeg-decoded audio in, text out). This services ``transcribe()``
  (Voice Conversation mode, file-based STT).
* Live streaming — ctypes bridge sessions (``streaming_capable``),
  feeding 16 kHz mono s16le PCM chunks into the C decoder and emitting
  partial/commit events for the dictation pipeline.

The ABC contract comes from ``agent.transcription_provider`` (the module
``PluginContext.register_transcription_provider`` maps to); sessions
implement ``push_audio``/``finalize``/``partial_transcript``.
"""

from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
import threading
from pathlib import Path
from typing import Any, Optional

from agent.transcription_provider import (
    TranscriptionProvider,
    TranscriptionStreamSession,
)

try:
    from . import bridge, paths
except ImportError:  # imported as a top-level module instead of a package
    import sys

    _plugin_dir = str(Path(__file__).resolve().parent)
    if _plugin_dir not in sys.path:
        sys.path.insert(0, _plugin_dir)
    import bridge
    import paths

PROVIDER_NAME = "tinyasr-stream"
BATCH_PROVIDER_NAME = "tinyasr-batch"

#: Language values that mean "let the model detect the language".
_AUTO_LANGUAGES = {"", "auto"}

#: Streaming beam search width (0 = library default).
_STREAM_BEAM = 4


def _resolve_language(language: Optional[str]) -> tuple[str, Optional[str]]:
    """Map a language hint to (langs, start_lang) for the C session API.

    Explicit single code -> pinned to that language. Comma-separated
    codes (e.g. ``en,ru``) -> pinned to that subset with per-turn
    detection inside it (no initial hint). ``auto``/empty/None -> all
    model languages enabled with per-turn detection (the C API treats
    an empty ``langs`` list as "every language the model knows").
    """
    if language and language.lower() not in _AUTO_LANGUAGES:
        parts = [p.strip() for p in language.split(",") if p.strip()]
        if len(parts) > 1:
            return ",".join(parts), None
        if parts:
            return parts[0], parts[0]
    return "", None


def _minimal_env() -> dict[str, str]:
    """Explicit minimal environment for the transcription CLI subprocess.

    The CLI must not inherit the Hermes process environment (it may hold
    credentials or tokens unrelated to transcription), so only what the
    CLI actually needs is passed: system paths, a temp location and the
    locale. Model and ffmpeg locations travel as explicit CLI flags, so
    no HOME/XDG/library-path variables are required.
    """
    env: dict[str, str] = {}
    if os.name == "nt":
        system_root = os.environ.get("SystemRoot", r"C:\Windows")
        env["PATH"] = system_root + r"\system32"
        for var in ("TEMP", "TMP"):
            value = os.environ.get(var)
            if value:
                env[var] = value
    else:
        env["PATH"] = "/usr/bin:/bin"
        env["TMPDIR"] = tempfile.gettempdir()
        for var in ("LANG", "LC_ALL", "LC_CTYPE"):
            value = os.environ.get(var)
            if value:
                env[var] = value
    return env


class TinyASRBatchProvider(TranscriptionProvider):
    """File-based transcription via the CLI binary."""

    name = BATCH_PROVIDER_NAME

    def transcribe(
        self,
        file_path: str,
        *,
        model: Optional[str] = None,
        language: Optional[str] = None,
        **extra: Any,
    ) -> dict[str, Any]:
        """Transcribe a file using the CLI binary.

        The CLI writes the transcript to a file (it does not support
        stdout output), so we use a temporary output file and read it
        back. Never raises: all failures come back as the error envelope.
        """
        out_fd, out_path = tempfile.mkstemp(prefix="tinyasr-transcript-", suffix=".txt")
        os.close(out_fd)
        try:
            cmd = [
                str(paths.cli_binary()),
                "transcribe",
                "--input", file_path,
                "--output", out_path,
            ]
            # Model locations travel as explicit flags so the CLI never
            # falls back to environment-based discovery (the child runs
            # with a minimal env that carries no HOME/XDG variables).
            cmd += ["--asr-model", model or str(paths.asr_model())]
            cmd += ["--vad-model", str(paths.vad_model())]
            ffmpeg = paths.ffmpeg_binary()
            if ffmpeg is None:
                # Resolve in the parent (full PATH): the child runs with a
                # minimal env, so a bare "ffmpeg" lookup there could fail.
                ffmpeg = shutil.which("ffmpeg")
            if ffmpeg:
                cmd += ["--ffmpeg", ffmpeg]
            if language and language.lower() not in _AUTO_LANGUAGES:
                # "auto"/empty -> omit the flag; the CLI default is
                # automatic detection across all model languages.
                cmd += ["--language", language]

            result = subprocess.run(
                cmd,
                capture_output=True,
                text=True,
                timeout=300,
                env=_minimal_env(),
            )
            if result.returncode != 0:
                error = result.stderr.strip() or "CLI exited non-zero"
                return self._envelope(False, "", error=error)
            try:
                with open(out_path, "r", encoding="utf-8") as f:
                    transcript = f.read().strip()
            except OSError as e:
                return self._envelope(False, "", error=f"cannot read transcript file: {e}")
            return self._envelope(True, transcript)
        except subprocess.TimeoutExpired:
            return self._envelope(False, "", error="transcription timed out")
        except Exception as e:
            return self._envelope(False, "", error=str(e))
        finally:
            try:
                os.unlink(out_path)
            except OSError:
                pass

    @staticmethod
    def _envelope(success: bool, transcript: str, error: str = "") -> dict[str, Any]:
        return {
            "success": success,
            "transcript": transcript,
            "provider": BATCH_PROVIDER_NAME,
            "error": error,
        }


class TinyASRStreamSession(TranscriptionStreamSession):
    """Live 16 kHz mono s16le PCM -> transcript via the ctypes bridge.

    Audio chunks arrive from a feeder thread via :meth:`push_audio`.
    :meth:`partial_transcript` returns accumulated text (finalized word
    tokens + provisional partial) for live captions. :meth:`finalize`
    flushes the session and returns the standard envelope.
    """

    def __init__(
        self,
        *,
        language: Optional[str] = None,
        prompt: Optional[str] = None,
        models: Optional[Any] = None,
    ) -> None:
        self._models = models or bridge.load_models(
            str(paths.asr_model()), str(paths.vad_model()),
        )
        languages, start_lang = _resolve_language(language)
        self._session = bridge.TinyASRSession(
            models=self._models,
            languages=languages,
            start_lang=start_lang,
            beam=_STREAM_BEAM,
        )
        self._prompt = prompt
        self._final_text: str = ""
        self._partial_text: str = ""
        self._lock = threading.Lock()
        self._closed = False

    def push_audio(self, chunk: bytes) -> None:
        """Feed one chunk of 16 kHz mono s16le PCM. Processes immediately."""
        with self._lock:
            if self._closed:
                return
            events = self._session.push(chunk)
            self._process_events(events)

    def _process_events(self, events: list[dict]) -> None:
        """Parse JSON events and update the accumulator.

        The C bridge emits nested events: ``{"type": "partial", "open":
        [...], "tail": [...]}`` for in-flight text and ``{"type":
        "commit", "words": [...]}`` for finalized tokens.
        """
        for ev in events:
            ev_type = ev.get("type", "")
            if ev_type == "commit":
                for w in ev.get("words", []):
                    text = w.get("text", "")
                    if text:
                        if self._final_text and not self._final_text.endswith(" "):
                            self._final_text += " "
                        self._final_text += text + " "
                # Committed words have left the in-flight buffer: the engine
                # emits open='' right after a commit, but during silence no
                # further partial follows. Without clearing _partial_text here,
                # partial_transcript() would append the stale in-flight text
                # again — duplicating the last sentence in the live caption
                # until dictation stops (finalize() returns clean text).
                self._partial_text = ""
            elif ev_type == "partial":
                open_items = ev.get("open", [])
                texts = [item.get("text", "") for item in open_items if item.get("text")]
                tail_items = ev.get("tail", [])
                tail_texts = [item.get("text", "") for item in tail_items if item.get("text")]
                if texts:
                    self._partial_text = " ".join(texts)
                elif tail_texts:
                    self._partial_text = " ".join(tail_texts)

    def partial_transcript(self) -> str:
        """Return latest text (final + provisional partial)."""
        with self._lock:
            if self._partial_text:
                if self._final_text:
                    return self._final_text.rstrip() + " " + self._partial_text
                return self._partial_text
            return self._final_text.rstrip()

    def finalize(self) -> dict[str, Any]:
        """End session, flush, return envelope. Blocks until final."""
        with self._lock:
            self._closed = True
            try:
                events = self._session.finish()
                self._process_events(events)
                self._session.close()
                return {
                    "success": True,
                    "transcript": self._final_text.rstrip(),
                    "provider": PROVIDER_NAME,
                    "error": "",
                }
            except Exception as e:
                try:
                    self._session.close()
                except Exception:
                    pass
                return {
                    "success": False,
                    "transcript": "",
                    "provider": PROVIDER_NAME,
                    "error": str(e),
                }

    def __del__(self) -> None:
        try:
            with self._lock:
                self._closed = True
            self._session.close()
        except Exception:
            pass


class TinyASRProvider(TranscriptionProvider):
    """Hermes transcription provider: batch via CLI + streaming via ctypes."""

    name = PROVIDER_NAME

    @property
    def streaming_capable(self) -> bool:
        return True

    def transcribe(
        self,
        file_path: str,
        *,
        model: Optional[str] = None,
        language: Optional[str] = None,
        **extra: Any,
    ) -> dict[str, Any]:
        """Delegates to the batch CLI path."""
        return TinyASRBatchProvider().transcribe(
            file_path, model=model, language=language, **extra,
        )

    def open_stream_session(
        self,
        *,
        language: Optional[str] = None,
        prompt: Optional[str] = None,
    ) -> TinyASRStreamSession:
        """Create a new live transcription session."""
        models = bridge.load_models(str(paths.asr_model()), str(paths.vad_model()))
        return TinyASRStreamSession(
            language=language,
            prompt=prompt,
            models=models,
        )