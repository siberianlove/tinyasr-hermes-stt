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
_abi: Optional[int] = None

# Native ABI versions returned by tinyasr_version().
ABI_V8 = 9    # language list + start_lang; built-in per-piece detection
ABI_V10 = 10  # exactly one language; tinylid selects it from candidates

# How much 16 kHz mono f32 audio to buffer before running tinylid on a v10
# auto / multi-language session (~1.5 s). Tunable.
_MIN_DETECT_BYTES = int(1.5 * 16000 * 4)

_tinylid_model = None  # ctypes.c_void_p, loaded lazily for the v10 backend


class UnsupportedAbiError(RuntimeError):
    """The loaded native library uses an ABI this plugin build does not support."""

    def __init__(self, abi: int) -> None:
        super().__init__(
            f"unsupported tinyasr native library ABI {abi}; this plugin supports "
            f"ABI {ABI_V8} (v8) and ABI {ABI_V10} (v10). Re-run the installer to "
            "update the native library to a matching release."
        )


def _get_lib() -> ctypes.CDLL:
    """Load and bind the native library on first use (ABI-aware)."""
    global _lib, _abi
    if _lib is None:
        lib_path = paths.native_lib()
        lib = ctypes.CDLL(str(lib_path))
        lib.tinyasr_version.restype = ctypes.c_uint32
        lib.tinyasr_version.argtypes = []
        detected = int(lib.tinyasr_version())
        if detected == ABI_V8:
            _bind_v8(lib)
        elif detected == ABI_V10:
            _bind_v10(lib)
        else:
            raise UnsupportedAbiError(detected)
        _abi = detected
        _lib = lib
    return _lib


def abi() -> int:
    """Native library ABI version, detected at load time."""
    _get_lib()
    assert _abi is not None
    return _abi


def _bind_v8(lib: ctypes.CDLL) -> None:
    """Declare argtypes/restype for every bound C symbol (ABI 9)."""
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


def _bind_v10(lib: ctypes.CDLL) -> None:
    """Declare argtypes/restype for the tinyasr cdylib (ABI 10) + tinylid."""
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

    # v10: exactly one language + err/err_len out-params. ``clock`` is a
    # function pointer; NULL (None) => the library uses its own clock.
    lib.tinyasr_session_new.restype = ctypes.c_void_p
    lib.tinyasr_session_new.argtypes = [
        ctypes.c_void_p,           # Models*
        ctypes.c_char_p,           # lang: exactly one
        ctypes.c_void_p,           # clock (NULL)
        ctypes.c_uint32,           # beam
        ctypes.c_bool,             # low_cpu
        ctypes.c_char_p,           # err buffer
        ctypes.c_size_t,           # err_len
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

    # tinylid - language detection used to pick v10's single language.
    lib.tinylid_load.restype = ctypes.c_void_p
    lib.tinylid_load.argtypes = [ctypes.c_char_p, ctypes.c_size_t]

    lib.tinylid_free.restype = None
    lib.tinylid_free.argtypes = [ctypes.c_void_p]

    lib.tinylid_num_languages.restype = ctypes.c_uint32
    lib.tinylid_num_languages.argtypes = [ctypes.c_void_p]

    lib.tinylid_language.restype = ctypes.c_char_p
    lib.tinylid_language.argtypes = [ctypes.c_void_p, ctypes.c_uint32]

    lib.tinylid_set_vad.restype = ctypes.c_int32
    lib.tinylid_set_vad.argtypes = [ctypes.c_void_p, ctypes.c_char_p, ctypes.c_size_t]

    lib.tinylid_detect.restype = ctypes.c_int32
    lib.tinylid_detect.argtypes = [
        ctypes.c_void_p,                 # TinylidModel*
        ctypes.c_char_p,                 # audio: mono 16 kHz f32
        ctypes.c_size_t,                 # n samples
        ctypes.c_char_p,                 # candidates: "en,ru,..." or NULL (all)
        ctypes.c_char_p,                 # lang_out
        ctypes.c_size_t,                 # lang_out capacity
        ctypes.POINTER(ctypes.c_float),  # p_out (probability)
    ]


def _get_tinylid():
    """Load (once) the tinylid language-ID model. Used by the v10 backend only."""
    global _tinylid_model
    if _tinylid_model is None:
        lib = _get_lib()
        lid_path = paths.lid_model()
        data = lid_path.read_bytes()
        m = lib.tinylid_load(ctypes.c_char_p(data), ctypes.c_size_t(len(data)))
        if not m:
            raise RuntimeError(f"tinylid_load failed for {lid_path}")
        # Attach VAD if available (recommended by tinylid.h for accuracy).
        try:
            vad = paths.vad_model().read_bytes()
            lib.tinylid_set_vad(
                ctypes.c_void_p(m), ctypes.c_char_p(vad), ctypes.c_size_t(len(vad)),
            )
        except Exception:
            pass  # VAD is optional for detection
        _tinylid_model = ctypes.c_void_p(m)
    return _tinylid_model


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


def default_language(models: ctypes.c_void_p) -> str:
    """First language of the model, or ``'en'`` if the model exposes none.

    Fallback language for v10 sessions when tinylid cannot pick one.
    """
    try:
        n = lang_count(models)
        if n > 0:
            code = get_lang(models, 0)
            if code:
                return code
    except Exception:
        pass
    return "en"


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

    ABI-aware (v8/v10 shim). ``languages`` is a comma-separated list of
    language codes, or "" for automatic. On ABI 9 the list is handed to the
    native session directly (built-in per-piece detection). On ABI 10 a
    single explicit language is used immediately, while an auto/multi
    language request buffers the first audio and picks one language with
    tinylid before the session is created.

    start_lang: initial language hint (ABI 9 only; ignored on ABI 10).
    """

    def __init__(
        self,
        models: ctypes.c_void_p,
        languages: str = "",
        start_lang: Optional[str] = None,
        beam: int = 4,
    ):
        self.models = models
        self._lib = _get_lib()
        self._abi = abi()
        self.beam = beam
        self._languages = (languages or "").strip()
        self._start_lang = (start_lang or "").strip()
        self._detected_lang = ""
        self._session = None
        # ABI 10 deferred language-resolution state.
        self._pending = bytearray()   # buffered f32 bytes
        self._resolved = False

        if self._abi == ABI_V8:
            self._create_v8()
        else:
            self._init_v10()

    # ---- ABI 9 (v8): session created immediately from the language list ----
    def _create_v8(self):
        self.lang_list = self._languages.encode("utf-8")
        self.start_lang = self._start_lang.encode("utf-8")
        self._session = self._lib.tinyasr_session_new(
            self.models,
            self.lang_list,
            self.start_lang,
            0,       # clock_ms = 0
            ctypes.c_uint32(self.beam),
            False,   # low_cpu
        )
        if not self._session:
            raise RuntimeError("tinyasr_session_new returned NULL")
        lang_ptr = self._lib.tinyasr_session_lang(self._session)
        self._detected_lang = (
            ctypes.string_at(lang_ptr).decode("utf-8") if lang_ptr else ""
        )
        self._resolved = True

    # ---- ABI 10 (v10) ----
    # Language codes are forwarded verbatim - there is no mapping table.
    # tinylid and one_lang normalise base subtags, case and '-'/'_' themselves
    # ("uz" matches "uz-Cyrl", "ku" matches "ku-Sorani"/"ku-Kurmanji"), so the
    # codes the installer and settings produce are already accepted. See
    # tinylid.h: candidates are "codes as tinyasr's models name them".
    def _init_v10(self):
        # A single explicit language needs no detection -> create now.
        if self._languages and "," not in self._languages:
            self._create_v10(self._languages)
        # else (""/auto or a list): defer until audio arrives -> tinylid.

    def _create_v10(self, lang: str):
        err = ctypes.create_string_buffer(512)
        self._session = self._lib.tinyasr_session_new(
            self.models,
            lang.encode("utf-8"),
            None,    # clock = NULL
            ctypes.c_uint32(self.beam),
            False,   # low_cpu
            err,
            ctypes.c_size_t(len(err)),
        )
        if not self._session:
            msg = err.value.decode("utf-8", "replace") if err else "unknown error"
            raise RuntimeError(f"tinyasr_session_new(v10) failed for '{lang}': {msg}")
        self._detected_lang = lang
        self._resolved = True

    def _try_resolve_v10(self, on_no_speech_default: bool) -> bool:
        """Pick one language from buffered audio via tinylid, then create session.

        ``on_no_speech_default``: when True (end of audio) a "no speech"
        result still creates the session with the model's default language
        so buffered audio is never dropped; during streaming it stays False
        so we simply keep waiting for speech.
        """
        n = len(self._pending) // 4
        if n <= 0:
            return False
        lang = None
        try:
            lid = _get_tinylid()
            audio = (ctypes.c_float * n).from_buffer_copy(bytes(self._pending))
            lang_buf = ctypes.create_string_buffer(32)
            p = ctypes.c_float(0.0)
            candidates = self._languages.encode("utf-8") if self._languages else None
            rc = self._lib.tinylid_detect(
                lid,
                ctypes.cast(ctypes.addressof(audio), ctypes.c_char_p),
                ctypes.c_size_t(n),
                candidates,
                lang_buf,
                ctypes.c_size_t(len(lang_buf)),
                ctypes.byref(p),
            )
            if rc == 1:
                lang = lang_buf.value.decode("utf-8", "replace")
            elif rc == -1 or on_no_speech_default:
                lang = default_language(self.models)
            # rc == 0 (no speech yet): lang stays None -> keep buffering.
        except Exception:
            lang = default_language(self.models)  # degrade gracefully
        if lang:
            self._create_v10(lang)
            return True
        return False

    def _push_f32(self, f32_bytes: bytes) -> list[dict]:
        n = len(f32_bytes) // 4
        if n <= 0 or not self._session:
            return []
        arr = (ctypes.c_float * n).from_buffer_copy(f32_bytes)
        raw = self._lib.tinyasr_session_push(
            self._session,
            ctypes.cast(ctypes.addressof(arr), ctypes.c_char_p),
            ctypes.c_size_t(n),
        )
        return parse_events(raw.decode("utf-8") if raw else "")

    def push(self, pcm_s16le: bytes) -> list[dict]:
        """Push s16le PCM samples, convert to f32, return parsed JSON events."""
        n = len(pcm_s16le) // 2
        src = (ctypes.c_int16 * n).from_buffer_copy(pcm_s16le)
        dst = (ctypes.c_float * n)()
        for i in range(n):
            dst[i] = src[i] / 32768.0
        f32 = bytes((ctypes.c_uint8 * (n * 4)).from_address(ctypes.addressof(dst)))

        if self._abi == ABI_V10 and not self._resolved:
            self._pending.extend(f32)
            if len(self._pending) >= _MIN_DETECT_BYTES:
                self._try_resolve_v10(on_no_speech_default=False)
            if not self._resolved:
                return []
            pending = bytes(self._pending)
            self._pending = bytearray()
            return self._push_f32(pending)
        return self._push_f32(f32)

    def finish(self) -> list[dict]:
        """Finalize, return parsed JSON events."""
        if self._abi == ABI_V10 and not self._resolved:
            # Last chance: resolve from buffered audio; never drop it.
            self._try_resolve_v10(on_no_speech_default=True)
            if not self._session:
                return []
        raw = self._lib.tinyasr_session_finish(self._session)
        return parse_events(raw.decode("utf-8") if raw else "")

    @property
    def detected_lang(self) -> str:
        return self._detected_lang

    def close(self) -> None:
        if self._session:
            self._lib.tinyasr_session_free(self._session)
            self._session = None
        self._pending = bytearray()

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