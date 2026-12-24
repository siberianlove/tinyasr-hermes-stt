"""Distribution-safe path resolution for the tinyasr-stream plugin.

Resolution order (first hit wins):
  1. Environment overrides: TINYASR_HOME, TINYASR_CLI, TINYASR_LIB,
     TINYASR_ASR_MODEL, TINYASR_VAD_MODEL, TINYASR_LID_MODEL, TINYASR_FFMPEG
  2. Platform data directory (<root>/bin, <root>/lib, <root>/models),
     laid out by the installer (installer/install.sh | install.ps1)
  3. Legacy development workspace (old layout, kept for migration)

Nothing here touches the network or the shell; it only resolves paths.
"""

from __future__ import annotations

import os
import sys
from pathlib import Path

APP_NAME = "tinyasr-hermes-stt"
CLI_NAME = "tinyasr-hermes-stt.exe" if sys.platform == "win32" else "tinyasr-hermes-stt"
DEFAULT_ASR_MODEL = "en-ru-uk.tzf"
VAD_MODEL = "silero_vad.onnx"
LID_MODEL = "tinylid.bin"
LEGACY_DEV_WORKSPACE = Path.home() / ".local" / "share" / "tinyasr-hermes-dictation"


def _platform_data_root() -> Path:
    if sys.platform == "win32":
        base = os.environ.get("LOCALAPPDATA") or str(Path.home() / "AppData" / "Local")
        return Path(base) / APP_NAME
    if sys.platform == "darwin":
        return Path.home() / "Library" / "Application Support" / APP_NAME
    xdg = os.environ.get("XDG_DATA_HOME")
    if xdg:
        return Path(xdg) / APP_NAME
    return Path.home() / ".local" / "share" / APP_NAME


def _legacy_roots() -> list[Path]:
    roots: list[Path] = []
    env = os.environ.get("TINYASR_WORKSPACE")
    if env:
        roots.append(Path(env))
    roots.append(LEGACY_DEV_WORKSPACE)
    return roots


def data_root() -> Path:
    """Canonical install root containing bin/, lib/ and models/."""
    env = os.environ.get("TINYASR_HOME")
    if env:
        return Path(env)
    return _platform_data_root()


def _native_lib_names() -> list[str]:
    if sys.platform == "win32":
        return ["tinyasr.dll"]
    if sys.platform == "darwin":
        return ["libtinyasr.dylib"]
    return ["libtinyasr.so"]


def native_lib() -> Path:
    env = os.environ.get("TINYASR_LIB")
    if env:
        return Path(env)
    root = data_root()
    for name in _native_lib_names():
        cand = root / "lib" / name
        if cand.is_file():
            return cand
    here = Path(__file__).resolve().parent
    for name in _native_lib_names():
        cand = here / name
        if cand.is_file():
            return cand
    for legacy in _legacy_roots():
        base = legacy / "source" / "tinyasr"
        if not base.is_dir():
            continue
        for name in _native_lib_names():
            for f in base.rglob(name):
                return f
    names = " / ".join(_native_lib_names())
    raise FileNotFoundError(
        f"{names} not found under {root / 'lib'}. "
        "Run the installer for this plugin (see README.md) to download it."
    )


def _resolve_model(env_var: str, filename: str, is_asr: bool) -> Path:
    env = os.environ.get(env_var)
    if env:
        return Path(env)
    root = data_root()
    models_dir = root / "models"
    if models_dir.is_dir():
        exact = models_dir / filename
        if exact.is_file():
            return exact
        if is_asr:
            candidates = sorted(models_dir.glob("*.tzf"))
            if candidates:
                return candidates[0]
    for legacy in _legacy_roots():
        cand = legacy / "models" / filename
        if cand.is_file():
            return cand
    raise FileNotFoundError(
        f"{filename} not found under {models_dir}. "
        "Run the installer for this plugin (see README.md) to download models."
    )


def asr_model() -> Path:
    return _resolve_model("TINYASR_ASR_MODEL", DEFAULT_ASR_MODEL, is_asr=True)


def vad_model() -> Path:
    return _resolve_model("TINYASR_VAD_MODEL", VAD_MODEL, is_asr=False)


def lid_model() -> Path:
    """Language-ID model (tinylid.bin); required by the v10 (ABI 10) backend."""
    return _resolve_model("TINYASR_LID_MODEL", LID_MODEL, is_asr=False)


def cli_binary() -> Path:
    env = os.environ.get("TINYASR_CLI")
    if env:
        return Path(env)
    root = data_root()
    for cand_root in [root / "bin"] + [legacy / "bin" for legacy in _legacy_roots()]:
        cand = cand_root / CLI_NAME
        if cand.is_file():
            return cand
    raise FileNotFoundError(
        f"{CLI_NAME} not found under {root / 'bin'}. "
        "Run the installer for this plugin (see README.md) to download it."
    )


def ffmpeg_binary() -> str | None:
    """Explicit ffmpeg override, or None to use ffmpeg on PATH."""
    env = os.environ.get("TINYASR_FFMPEG")
    if env:
        return env
    return None