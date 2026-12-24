"""Hermetic test for the v10 (ABI 10) language resolution in bridge.py.

The native library is faked in-process, so no real libtinyasr, models or
audio are required. It pins the behaviour that makes a language-code
mapping unnecessary:

- a single language code reaches tinyasr_session_new unchanged;
- an auto request hands tinylid NULL candidates; a comma-separated subset
  is handed over verbatim;
- the session is created with tinylid's answer.

tinylid / one_lang normalise base subtags, case and '-'/'_' themselves
("uz" matches "uz-Cyrl", "ku" matches "ku-Sorani"/"ku-Kurmanji"), so codes
are forwarded as-is - there is no mapping table to maintain.

Run: python3 tests/test_v10_language.py
"""

from __future__ import annotations

import ctypes
import sys
from pathlib import Path

_REPO_ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(_REPO_ROOT))

import bridge  # noqa: E402


class _FakeFunc:
    """Stand-in for a bound ctypes function (records calls, no conversion)."""

    def __init__(self, impl):
        self._impl = impl
        self.restype = None
        self.argtypes = None

    def __call__(self, *args):
        return self._impl(*args)


class _FakeLib:
    """In-process stand-in for the v10 cdylib used by bridge.py."""

    def __init__(self):
        self.session_langs = []       # raw lang bytes -> tinyasr_session_new
        self.detect_candidates = []   # raw candidates bytes|None -> tinylid_detect
        self.tinyasr_version = _FakeFunc(lambda: bridge.ABI_V10)
        self.tinyasr_session_new = _FakeFunc(self._session_new)
        self.tinyasr_session_push = _FakeFunc(lambda *a: None)
        self.tinyasr_session_finish = _FakeFunc(lambda *a: None)
        self.tinyasr_session_free = _FakeFunc(lambda *a: None)
        self.tinylid_load = _FakeFunc(lambda data, n: 0xA11D)
        self.tinylid_set_vad = _FakeFunc(lambda *a: 0)
        self.tinylid_detect = _FakeFunc(self._detect)

    def _session_new(self, models, lang, clock, beam, low_cpu, err, err_len):
        self.session_langs.append(lang)
        return 0x5E55  # fake Session*

    def _detect(self, lid, audio, n, candidates, lang_buf, lang_len, p_out):
        self.detect_candidates.append(candidates)
        lang_buf.value = b"ru"  # pretend tinylid heard Russian
        return 1


def _run_with_fake_lib(fn):
    """Swap the bridge module's cached lib/abi/tinylid for a fake, run fn."""
    saved = (bridge._lib, bridge._abi, bridge._tinylid_model)
    fake = _FakeLib()
    bridge._lib = fake
    bridge._abi = bridge.ABI_V10
    bridge._tinylid_model = ctypes.c_void_p(0xA11D)
    try:
        return fn(fake)
    finally:
        bridge._lib, bridge._abi, bridge._tinylid_model = saved


def _make_session(fake, languages):
    models = ctypes.c_void_p(0x1)
    return bridge.TinyASRSession(models, languages=languages, beam=4)


def test_single_code_is_passed_through_unchanged():
    def run(fake):
        sess = _make_session(fake, "ru")
        assert fake.session_langs == [b"ru"], fake.session_langs
        assert sess.detected_lang == "ru", sess.detected_lang
        assert fake.detect_candidates == [], "single code must not run tinylid"
    _run_with_fake_lib(run)
    print("PASS single code: 'ru' -> session_new(b'ru'), tinylid untouched")


def test_auto_defers_then_uses_null_candidates():
    def run(fake):
        sess = _make_session(fake, "")
        assert fake.session_langs == [], "auto must defer session creation"
        sess.push(b"\x00" * 48000)  # 1.5 s of 16 kHz mono s16 -> triggers detect
        assert fake.detect_candidates == [None], fake.detect_candidates
        assert fake.session_langs == [b"ru"], fake.session_langs
    _run_with_fake_lib(run)
    print("PASS auto: tinylid_detect(candidates=NULL) -> session_new(b'ru')")


def test_subset_is_handed_to_tinylid_verbatim():
    def run(fake):
        sess = _make_session(fake, "en,ru")
        assert fake.session_langs == []
        sess.push(b"\x00" * 48000)
        assert fake.detect_candidates == [b"en,ru"], fake.detect_candidates
        assert fake.session_langs == [b"ru"], fake.session_langs
    _run_with_fake_lib(run)
    print("PASS subset: candidates=b'en,ru' -> session_new(b'ru')")


if __name__ == "__main__":
    test_single_code_is_passed_through_unchanged()
    test_auto_defers_then_uses_null_candidates()
    test_subset_is_handed_to_tinylid_verbatim()
    print("ALL TESTS PASSED")