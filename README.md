# tinyasr-hermes-stt

Local, offline speech-to-text for [Hermes Agent](https://hermes-agent.nousresearch.com)
powered by [TinyASR](https://github.com/dkaraush/tinyasr) (Zipformer models).

- **Live streaming dictation** — partial transcripts appear as you speak
- **File transcription** — voice messages, recordings, any ffmpeg format
- **Automatic language detection** — per-turn switching between the model's
  languages (e.g. English / Russian / Ukrainian), or pin one language
- **Fully local** — no cloud, no API keys, audio never leaves your machine

## Install

**Prerequisite:** [ffmpeg](https://ffmpeg.org) must be installed and on PATH
(`brew install ffmpeg` / `winget install ffmpeg` / `apt install ffmpeg`).

```bash
# One command (once releases are published — see below):
bash <(curl -fsSL https://raw.githubusercontent.com/siberianlove/tinyasr-hermes-stt/main/installer/install.sh)

# Or from a clone:
hermes plugins install siberianlove/tinyasr-hermes-stt
bash installer/install.sh          # downloads native lib + models, configures Hermes
hermes gateway restart
```

The installer lays out files under the platform data directory
(`~/.local/share/tinyasr-hermes-stt` on Linux, `~/Library/Application Support/...`
on macOS, `%LOCALAPPDATA%\tinyasr-hermes-stt` on Windows) and merges only
`stt.*` keys into `~/.hermes/config.yaml` (after a timestamped backup).

### Configuration

```yaml
stt:
  enabled: true
  provider: tinyasr-stream
  streaming: true
  language: auto        # or a fixed code: ru, en, uk, ...
```

`language: auto` uses all languages the model knows, detecting the language
per turn. Note: auto mode with a multi-language model runs more decoder
passes than a fixed language (slower, same accuracy).

## Models

Speech models are **not** hosted here — the installer downloads them from
upstream `dkaraush/tinyasr` (GPL-3.0-or-later) with SHA-256 verification.
Default: `en-ru-uk` (English/Russian/Ukrainian, ~31 MB). Other models:
see [MODELS.md](MODELS.md). The VAD model (Silero, MIT, ~1.9 MB) is
universal and shared by all language models.

## Requirements

| | |
|---|---|
| Hermes Agent | >= 0.23.0 |
| OS/arch | macOS (arm64/x86_64), Linux (x86_64/arm64), Windows (x86_64) |
| ffmpeg | any recent build, on PATH |
| Python | stdlib only (ctypes); no pip dependencies |

## How it works

- **Streaming**: `bridge.py` (ctypes) drives the native `libtinyasr`
  cdylib session API; partials stream live to the Hermes UI.
- **Batch**: `transcribe()` shells out to the bundled `tinyasr-hermes-stt`
  CLI (Rust), which decodes via ffmpeg and runs full-context recognition.
- Binaries are built per-platform in CI (`.github/workflows/build.yml`)
  and attached to GitHub Releases; the installer verifies them. Nothing
  native is committed to this repository.

### Disclosure

- **Network**: the installer downloads release assets (this repo) and model
  files (upstream tinyasr), both SHA-256 verified. Runtime is fully offline.
- **Shell**: the CLI spawns `ffmpeg` as a subprocess; the installer runs
  `hermes plugins install`.
- **Background processes**: none.

## License

- Plugin + CLI: **MIT** (see [LICENSE](LICENSE)).
- Native library and models: **GPL-3.0-or-later** (upstream
  [dkaraush/tinyasr](https://github.com/dkaraush/tinyasr)); prebuilt
  binaries in Releases link back to those sources.

## Status

Pre-release. The repository structure, plugin code and CI skeleton are in
place (Phase 9 / P1); release assets and the finished installer land in
P2–P5.