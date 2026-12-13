"""TinyASR transcription provider for Hermes.

Two paths:
- Streaming (live dictation): ctypes bridge to the native library,
  incremental partial transcripts, automatic language detection.
- Batch (file transcription): delegates to the bundled CLI binary,
  which shells out to ffmpeg for decoding.

All binaries/models are resolved through paths.py (env override ->
installer layout -> legacy workspace). Nothing is hardcoded to a
specific machine.
"""

from __future__ import annotations

import logging
import os
import subprocess
import threading
import time
from typing import Any, Optional

from hermes_plugin_transcription_provider import TranscriptionProvider

from . import bridge, paths

logger = logging.getLogger("hermes.tinyasr-stream")

# "auto" (or empty) = use all model languages with per-turn detection.
_AUTO_LANGUAGES = ("auto", "")


class TinyASRBatchProvider(TranscriptionProvider):
    """Calls the bundled CLI binary (tinyasr-hermes-stt) for batch transcription."""

    name = "tinyasr-batch"

    def transcribe(
        self,
        file_path: str,
        *,
        model: Optional[str] = None,
        language: Optional[str] = None,
        **kwargs: Any,
    ) -> dict[str, Any]:
        start = time.monotonic()

        if not os.path.exists(file_path):
            return {
                "success": False,
                "transcript": "",
                "provider": self.name,
                "error": f"file not found: {file_path}",
                "elapsed_seconds": round(time.monotonic() - start, 3),
            }

        cmd = [str(paths.cli_binary()), "transcribe", "--input", file_path]

        if language:
            cmd.extend(["--language", language])

        if model:
            cmd.extend(["--asr-model", model])

        ffmpeg = paths.ffmpeg_binary()
        if ffmpeg:
            cmd.extend(["--ffmpeg", ffmpeg])

        cmd.extend(["--output", "/dev/stdout"])

        try:
            proc = subprocess.run(
                cmd,
                capture_output=True,
                text=True,
                timeout=300,
            )
        except subprocess.TimeoutExpired:
            return {
                "success": False,
                "transcript": "",
                "provider": self.name,
                "error": "transcription timed out (300s)",
                "elapsed_seconds": round(time.monotonic() - start, 3),
            }
        except FileNotFoundError:
            return {
                "success": False,
                "transcript": "",
                "provider": self.name,
                "error": "ffmpeg not found — install it (e.g. brew install ffmpeg)",
                "elapsed_seconds": round(time.monotonic() - start, 3),
            }
        except Exception as e:
            return {
                "success": False,
                "transcript": "",
                "provider": self.name,
                "error": str(e),
                "elapsed_seconds": round(time.monotonic() - start, 3),
            }

        if proc.returncode != 0:
            return {
                "success": False,
                "transcript": "",
                "provider": self.name,
                "error": proc.stderr.strip() or f"exit code {proc.returncode}",
                "elapsed_seconds": round(time.monotonic() - start, 3),
            }

        transcript = proc.stdout.strip()
        elapsed = round(time.monotonic() - start, 3)

        return {
            "success": True,
            "transcript": transcript,
            "provider": self.name,
            "error": "",
            "elapsed_seconds": elapsed,
        }


class TinyASRStreamSession:
    """Live transcription session using the ctypes bridge.

    Streams audio chunks via push(), returns incremental partial transcripts.
    Supports automatic language detection (per-turn switching) when the
    language is "auto" or not specified.
    """

    def __init__(
        self,
        *,
        language: Optional[str] = None,
        prompt: Optional[str] = None,
        models: Optional[Any] = None,
    ):
        self.language = (language or "auto").strip().lower()
        self.prompt = prompt
        self._closed = False
        self._lock = threading.Lock()
        self._final_text = ""
        self._partial_text = ""

        # Models: lazy-load via bridge singleton on first use
        self._models = models or bridge.load_models(
            str(paths.asr_model()),
            str(paths.vad_model()),
        )

        # Language selection: explicit code fixes the language;
        # "auto"/empty uses ALL model languages with per-turn detection.
        if self.language and self.language not in _AUTO_LANGUAGES:
            languages = self.language
            start_lang: Optional[str] = self.language
        else:
            languages = ""
            start_lang = None

        self._session = bridge.TinyASRSession(
            models=self._models,
            languages=languages,
            start_lang=start_lang,
            beam=4,
        )

    def start(self) -> None:
        """Start the session (no-op — bridge sessions are on-demand)."""
        pass

    def push(self, audio_chunk: bytes) -> None:
        """Push an audio chunk (raw bytes — ffmpeg-decoded PCM expected)."""
        if self._closed:
            raise RuntimeError("session is closed")
        events = self._session.push(audio_chunk)
        with self._lock:
            self._process_events(events)

    def push_file(self, file_path: str) -> None:
        """Push an entire file's worth of audio in one call (batch-like)."""
        if self._closed:
            raise RuntimeError("session is closed")
        data = open(file_path, "rb").read()
        events = self._session.push(data)
        with self._lock:
            self._process_events(events)

    def _process_events(self, events: list[dict]) -> None:
        """Parse JSON events and update accumulator."""
        for ev in events:
            ev_type = ev.get("type", "")
            if ev_type == "commit":
                words = ev.get("words", [])
                for w in words:
                    text = w.get("text", "")
                    if text:
                        if self._final_text and not self._final_text.endswith(" "):
                            self._final_text += " "
                        self._final_text += text
                        self._final_text += " "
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
            result = ""
            if self._partial_text:
                result = (
                    self._final_text.rstrip() + " " + self._partial_text
                    if self._final_text
                    else self._partial_text
                )
            else:
                result = self._final_text.rstrip()
            return result

    def finalize(self) -> dict[str, Any]:
        """End session, flush, return envelope. Blocks until final."""
        with self._lock:
            self._closed = True
            try:
                events = self._session.finish()
                self._process_events(events)
                self._session.close()
                transcript = self._final_text.rstrip()
                return {
                    "success": True,
                    "transcript": transcript,
                    "provider": "tinyasr-stream",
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
                    "provider": "tinyasr-stream",
                    "error": str(e),
                }

    def __del__(self):
        try:
            with self._lock:
                self._closed = True
            self._session.close()
        except Exception:
            pass


# ---------------------------------------------------------------------------
# Main provider (combines batch + streaming)
# ---------------------------------------------------------------------------

class TinyASRProvider(TranscriptionProvider):
    """Hermes transcription provider: batch via CLI + streaming via ctypes."""

    name = "tinyasr-stream"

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
        """Delegates to CLI binary (same as batch provider)."""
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