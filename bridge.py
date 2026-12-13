"""ctypes bridge to the TinyASR native library (cdylib).

The library is loaded lazily on first use, so importing this module (and
registering the plugin) succeeds even before the installer has downloaded
the native library; first use raises a clear error pointing at the README.

All C symbols from tinyasr.h are bound with argtypes/restype.
Models are loaded once (global singleton). Sessions are created per
utterance via TinyASRSession.
"""

from __future__ import annotations

import ctypes
import json
from pathlib import Path
from typing import Optional

try:
    from . import paths
except ImportError:  # imported as a top-level module instead of a package
    import paths

_lib: Optional[ctypes.CDLL] = None


def _get_lib() -> ctypes.CDLL:
    """Load and bind the native library on first use."""
    global _lib
    if _lib is None:
        lib_path = paths.native_lib()
        lib = ctypes.CDLL(str(lib_path))
        _bind(lib)
        _lib = lib
    return _lib


def _bind(lib: ctypes.CDLL) -> None:
    """Declare argtypes/restype for every bound C symbol."""
    lib.tinyasr_version.restype = ctypes.c_uint32
    lib.tinyasr_version.argtypes = []

    lib.tinyasr_load.restype = ctypes.c_void_p
    lib.tinyasr_load.argtypes = [
        ctypes.c_char_p, ctypes.c_size_t,
        ctypes.c_char_p, ctypes.c_size_t,
        ctypes.c_char_p, ctypes.POINTER(ctypes.c_uint32),
    ]

    lib.tinyasr_free.restype = None
    lib.tinyasr_free.argtypes = [ctypes.c_void_p]

    lib.tinyasr_set_threads.restype = None
    lib.tinyasr_set_threads.argtypes = [ctypes.c_void_p, ctypes.c_uint32]

    lib.tinyasr_chunk_ms.restype = ctypes.c_uint32
    lib.tinyasr_chunk_ms.argtypes = [ctypes.c_void_p]

    lib.tinyasr_lang_count.restype = ctypes.c_uint32
    lib.tinyasr_lang_count.argtypes = [ctypes.c_void_p]

    lib.tinyasr_lang.restype = ctypes.c_char_p
    lib.tinyasr_lang.argtypes = [ctypes.c_void_p, ctypes.c_uint32]

    lib.tinyasr_session_new.restype = ctypes.c_void_p
    lib.tinyasr_session_new.argtypes = [
        ctypes.c_void_p,           # Models*
        ctypes.c_char_p,           # langs: comma-separated or "" for all
        ctypes.c_char_p,           # start_lang (nullable)
        ctypes.c_uint32,           # clock_ms
        ctypes.c_uint32,           # beam
        ctypes.c_bool,             # low_cpu
    ]

    lib.tinyasr_session_push.restype = ctypes.c_char_p
    lib.tinyasr_session_push.argtypes = [
        ctypes.c_void_p,           # Session*
        ctypes.c_char_p,           # const f32*
        ctypes.c_size_t,           # n samples
    ]

    lib.tinyasr_session_finish.restype = ctypes.c_char_p
    lib.tinyasr_session_finish.argtypes = [ctypes.c_void_p]

    lib.tinyasr_session_lang.restype = ctypes.c_char_p
    lib.tinyasr_session_lang.argtypes = [ctypes.c_void_p]

    lib.tinyasr_session_free.restype = None
    lib.tinyasr_session_free.argtypes = [ctypes.c_void_p]


def _bytes_from_ptr(ptr: ctypes.c_void_p) -> bytes:
    """Return a copy of the null-terminated UTF-8 string at *ptr*."""
    if not ptr:
        return b""
    return ctypes.string_at(ptr)


# ---------------------------------------------------------------------------
# Version / model lifecycle
# ---------------------------------------------------------------------------

def version() -> int:
    """Return TinyASR ABI version."""
    return _get_lib().tinyasr_version()


def free_models(models: ctypes.c_void_p) -> None:
    _get_lib().tinyasr_free(models)


def set_threads(models: ctypes.c_void_p, n: int) -> None:
    _get_lib().tinyasr_set_threads(models, ctypes.c_uint32(n))


def chunk_ms(models: ctypes.c_void_p) -> int:
    return _get_lib().tinyasr_chunk_ms(models)


def lang_count(models: ctypes.c_void_p) -> int:
    return _get_lib().tinyasr_lang_count(models)


def get_lang(models: ctypes.c_void_p, i: int) -> str:
    ptr = _get_lib().tinyasr_lang(models, ctypes.c_uint32(i))
    return ctypes.string_at(ptr).decode("utf-8") if ptr else ""


def _load_models(asr_bytes: bytes, vad_bytes: bytes) -> ctypes.c_void_p:
    """Load ASR + VAD models from raw bytes. Returns opaque Models* or raises."""
    err_buf = ctypes.create_string_buffer(512)
    err_len = ctypes.c_uint32(0)
    result = _get_lib().tinyasr_load(
        ctypes.c_char_p(asr_bytes),
        ctypes.c_size_t(len(asr_bytes)),
        ctypes.c_char_p(vad_bytes),
        ctypes.c_size_t(len(vad_bytes)),
        ctypes.cast(ctypes.byref(err_buf), ctypes.POINTER(ctypes.c_char)),
        ctypes.byref(err_len),
    )
    if not result:
        err_str = _bytes_from_ptr(
            ctypes.cast(ctypes.byref(err_buf), ctypes.c_void_p)
        ).decode("utf-8", errors="replace")
        raise RuntimeError(f"tinyasr_load failed: {err_str}")
    return result


# ---------------------------------------------------------------------------
# Audio conversion helper
# ---------------------------------------------------------------------------

def s16le_to_f32(samples: bytes) -> bytes:
    """Convert s16le PCM bytes to f32le (1/32768.0 scaling). Returns bytes."""
    n = len(samples) // 2
    src = (ctypes.c_int16 * n).from_buffer_copy(samples)
    dst = (ctypes.c_float * n)()
    for i in range(n):
        dst[i] = src[i] / 32768.0
    return bytes((ctypes.c_uint8 * (n * 4)).from_address(ctypes.addressof(dst)))


# ---------------------------------------------------------------------------
# JSON event parser
# ---------------------------------------------------------------------------

def parse_events(json_str: str) -> list[dict]:
    """Parse the JSON event string from push/finish into a list of dicts."""
    if not json_str or json_str == "null":
        return []
    try:
        data = json.loads(json_str)
        if isinstance(data, list):
            return data
        if isinstance(data, dict):
            return [data]
    except json.JSONDecodeError:
        pass
    return []


# ---------------------------------------------------------------------------
# Session — one-shot push/finish wrapper
# ---------------------------------------------------------------------------

class TinyASRSession:
    """Thin wrapper around a TinyASR Session* for push+finish transcription.

    languages: comma-separated language codes, or "" for all model
    languages (automatic detection, with per-turn switching).
    start_lang: initial language hint, or None for automatic.
    """

    def __init__(
        self,
        models: ctypes.c_void_p,
        languages: str = "",
        start_lang: Optional[str] = None,
        beam: int = 4,
    ):
        self.models = models
        self.lang_list = languages.encode("utf-8")
        self.start_lang = (start_lang or "").encode("utf-8")
        self.beam = beam
        self._session = _get_lib().tinyasr_session_new(
            self.models,
            self.lang_list,
            self.start_lang,
            0,       # clock_ms = 0
            ctypes.c_uint32(beam),
            False,   # low_cpu
        )
        if not self._session:
            raise RuntimeError("tinyasr_session_new returned NULL")
        lang_ptr = _get_lib().tinyasr_session_lang(self._session)
        self._detected_lang = (
            ctypes.string_at(lang_ptr).decode("utf-8") if lang_ptr else ""
        )

    def push(self, pcm_s16le: bytes) -> list[dict]:
        """Push s16le PCM samples, convert to f32, return parsed JSON events."""
        n = len(pcm_s16le) // 2
        src = (ctypes.c_int16 * n).from_buffer_copy(pcm_s16le)
        dst = (ctypes.c_float * n)()
        for i in range(n):
            dst[i] = src[i] / 32768.0
        raw = _get_lib().tinyasr_session_push(
            self._session,
            ctypes.cast(ctypes.addressof(dst), ctypes.c_char_p),
            ctypes.c_size_t(n),
        )
        return parse_events(raw.decode("utf-8") if raw else "")

    def finish(self) -> list[dict]:
        """Finalize, return parsed JSON events."""
        raw = _get_lib().tinyasr_session_finish(self._session)
        return parse_events(raw.decode("utf-8") if raw else "")

    @property
    def detected_lang(self) -> str:
        return self._detected_lang

    def close(self) -> None:
        if self._session:
            _get_lib().tinyasr_session_free(self._session)
            self._session = None

    def __enter__(self):
        return self

    def __exit__(self, *args):
        self.close()


# ---------------------------------------------------------------------------
# Global model loader (singleton)
# ---------------------------------------------------------------------------

_models: Optional[ctypes.c_void_p] = None


def load_models(asr_path: str, vad_path: str) -> ctypes.c_void_p:
    """Load models from file paths (singleton — second call reuses pointer)."""
    global _models
    if _models is not None:
        return _models
    asr_bytes = Path(asr_path).read_bytes()
    vad_bytes = Path(vad_path).read_bytes()
    _models = _load_models(asr_bytes, vad_bytes)
    return _models


def free_global_models() -> None:
    global _models
    if _models is not None:
        free_models(_models)
        _models = None