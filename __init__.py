"""TinyASR Hermes streaming transcription plugin.

Registers the TinyASR provider with Hermes:
- live streaming dictation via a ctypes bridge to the native library
- file transcription via the bundled CLI binary

The native library and models are resolved at call time (see paths.py),
so importing this plugin succeeds even before the installer has run;
first use raises a clear error pointing at the installer.
"""

from __future__ import annotations

import logging
from typing import Any

logger = logging.getLogger("tinyasr-stream")

_provider: Any = None


def _get_provider() -> Any:
    global _provider
    if _provider is None:
        from .provider import TinyASRProvider

        _provider = TinyASRProvider()
    return _provider


def register(ctx: Any) -> None:
    """Register the TinyASR provider with Hermes."""
    provider = _get_provider()
    ctx.register_transcription_provider(provider)
    logger.info(
        "tinyasr-stream: registered (name=%s, streaming=%s)",
        provider.name,
        provider.streaming_capable,
    )