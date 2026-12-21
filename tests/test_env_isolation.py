"""Isolation test for the transcription CLI subprocess environment.

Review ask (catalog PR #169398): the downloaded CLI must not inherit the
Hermes process environment; it receives an explicit minimal env (system
paths, temp location, locale) and learns model/ffmpeg locations through
explicit CLI flags. This test proves it:

Capture test - dummy and token-like env vars set in the parent process
must be ABSENT from the env handed to the child, while PATH/TMPDIR are
present and the model paths travel as explicit --asr-model/--vad-model
flags. (subprocess.run is faked; nothing is executed, no CLI/models
required.)

Run: python3 tests/test_env_isolation.py
"""

from __future__ import annotations

import os
import subprocess
import sys
from pathlib import Path

_REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(_REPO_ROOT))

try:
    import agent.transcription_provider  # noqa: F401  (real Hermes ABC)
except ImportError:
    # Standalone run outside Hermes: stub the ABC contract module so the
    # provider can be imported and exercised without a Hermes install.
    import types

    _agent = types.ModuleType("agent")
    _tp = types.ModuleType("agent.transcription_provider")

    class TranscriptionProvider:  # minimal stand-in
        name = ""

        @property
        def streaming_capable(self) -> bool:
            return False

    class TranscriptionStreamSession:  # minimal stand-in
        pass

    _tp.TranscriptionProvider = TranscriptionProvider
    _tp.TranscriptionStreamSession = TranscriptionStreamSession
    _agent.transcription_provider = _tp
    sys.modules.setdefault("agent", _agent)
    sys.modules.setdefault("agent.transcription_provider", _tp)

import paths  # noqa: E402
import provider  # noqa: E402

#: Vars planted in the parent env that must NEVER reach the child.
LEAK_VARS = {
    "TINYASR_ENV_ISOLATION_DUMMY": "leak-me",
    "GITHUB_TOKEN": "***",
    "AWS_SECRET_ACCESS_KEY": "***",
    "OPENAI_API_KEY": "***",
}


class _FakeResult:
    returncode = 0
    stdout = ""
    stderr = ""


def test_capture_env() -> None:
    """Child env = minimal set only; no inherited vars; explicit model flags."""
    captured: dict = {}

    def fake_run(cmd, **kwargs):
        captured["cmd"] = list(cmd)
        captured["env"] = kwargs.get("env")
        out_idx = cmd.index("--output")
        with open(cmd[out_idx + 1], "w", encoding="utf-8") as f:
            f.write("dummy transcript")
        return _FakeResult()

    orig_run = subprocess.run
    orig_paths = {
        name: getattr(paths, name)
        for name in ("cli_binary", "asr_model", "vad_model", "ffmpeg_binary")
    }
    os.environ.update(LEAK_VARS)
    try:
        subprocess.run = fake_run
        paths.cli_binary = lambda: Path("/nonexistent/tinyasr-hermes-stt")
        paths.asr_model = lambda: Path("/models/en-ru-uk.tzf")
        paths.vad_model = lambda: Path("/models/silero_vad.onnx")
        paths.ffmpeg_binary = lambda: None
        result = provider.TinyASRBatchProvider().transcribe("/nonexistent-input.wav")
    finally:
        subprocess.run = orig_run
        for name, fn in orig_paths.items():
            setattr(paths, name, fn)
        for var in LEAK_VARS:
            os.environ.pop(var, None)

    assert result["success"], f"transcribe failed unexpectedly: {result.get('error')}"
    env = captured["env"]
    assert env is not None, "subprocess.run got no env - child would inherit everything"
    for var in LEAK_VARS:
        assert var not in env, f"env leak: {var!r} present in child env"
    assert "PATH" in env, "minimal env missing PATH"
    if os.name != "nt":
        assert "TMPDIR" in env, "minimal env missing TMPDIR"
    cmd = captured["cmd"]
    assert "--asr-model" in cmd, "model path not passed as explicit flag"
    assert "--vad-model" in cmd, "vad model path not passed as explicit flag"
    print("PASS capture: child env has no leaked vars; PATH/TMPDIR present; "
          "explicit --asr-model/--vad-model flags")


if __name__ == "__main__":
    test_capture_env()
    print("ALL TESTS PASSED")