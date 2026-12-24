# tinyasr-hermes-stt

Local, offline speech-to-text for [Hermes Agent](https://hermes-agent.nousresearch.com),
powered by [TinyASR](https://github.com/dkaraush/tinyasr) (Zipformer models).

- **Live streaming dictation** — partial transcripts appear as you speak
- **File transcription** — voice messages, recordings, any ffmpeg format
- **Automatic language detection** — per-turn switching between the model's
  languages (e.g. English / Russian / Ukrainian), or pin one language
- **Fully local** — no cloud, no API keys, audio never leaves your machine

## Install — one command

**Prerequisites:** [Hermes Agent](https://hermes-agent.nousresearch.com) `>= 0.23.0`, and [ffmpeg](https://ffmpeg.org) on PATH (`brew install ffmpeg` / `winget install ffmpeg` / `apt install ffmpeg`).

**macOS / Linux:**

```bash
curl -fsSL https://raw.githubusercontent.com/siberianlove/tinyasr-hermes-stt/v1.0.6/installer/install.sh | bash
```

**Windows (PowerShell):**

```powershell
irm https://raw.githubusercontent.com/siberianlove/tinyasr-hermes-stt/v1.0.6/installer/install.ps1 | iex
```

The installer downloads the prebuilt native library + CLI for your OS/arch
(SHA-256 verified against the release), downloads the speech models from
upstream (SHA-256 pinned — it refuses unpinned or changed models), installs
the plugin, and merges only `stt.*` keys into your Hermes config **after a
timestamped backup**. Restart the gateway (or the Desktop app) afterwards.

Options — env vars for the piped form, flags for the clone form:

| | env | flag | default |
|---|---|---|---|
| Language model | `TINYASR_MODEL` | `--model` | `en-ru-uk` (see [MODELS.md](MODELS.md)) |
| Language | `TINYASR_LANGUAGE` | `--language` (code or `code,code` subset) | `auto` (detect per turn) |
| Install root | `TINYASR_HOME` | — | platform data dir |
| Skip config changes | — | `--no-config` | config merged |
| Skip plugin install | — | `--no-plugin` | plugin installed |
| Preview only | — | `--dry-run` | — |

If you installed the plugin from the Hermes catalog
(`hermes plugins install tinyasr-stream`), run the installer with
`--no-plugin` (Windows: `-NoPlugin`): it then (re)provisions binaries,
models and config, and leaves the catalog-managed plugin copy in place.

### Choosing a language model

Without an explicit model the installer asks interactively when a terminal is
available — enter a number or a model name, Enter confirms the default:

```text
Available language models (38):

     1) am                 14) he                 27) pl-cs-sk
   ...
Currently installed: none
Enter a number or a model name. Enter = en-ru-uk (default).
Select language model [en-ru-uk]:
```

In CI, or with `--yes` / `-Yes`, it keeps the already-installed model and
falls back to `en-ru-uk` on a fresh install. The list is generated from
`installer/pins.txt`, so it can never drift from the pinned models.

To pick a model up front (skips the prompt):

```bash
# piped form — flags go after `bash -s --`
curl -fsSL https://raw.githubusercontent.com/siberianlove/tinyasr-hermes-stt/v1.0.6/installer/install.sh | bash -s -- --model ja

# clone form
bash installer/install.sh --model ja
```

```powershell
# piped form — no flags through `irm | iex`; set the env var instead
$env:TINYASR_MODEL = "ja"
irm https://raw.githubusercontent.com/siberianlove/tinyasr-hermes-stt/v1.0.6/installer/install.ps1 | iex

# clone form
powershell -ExecutionPolicy Bypass -File installer\install.ps1 -Model ja
```

**From a clone** (e.g. to inspect before running):

```bash
git clone https://github.com/siberianlove/tinyasr-hermes-stt && cd tinyasr-hermes-stt
bash installer/install.sh            # macOS / Linux
```

```powershell
git clone https://github.com/siberianlove/tinyasr-hermes-stt; cd tinyasr-hermes-stt
powershell -ExecutionPolicy Bypass -File installer\install.ps1   # Windows
```

### Choosing a language

After the model, the installer asks for the language — but only when the
chosen model covers more than one language (single-language models have
nothing to choose and stay on `auto`):

```text
Model 'en-ru-uk' covers 4 language options:
   1) auto  (detect per utterance — default)
   2) en
   3) ru
   4) uk

Enter a number or a language code. Enter = auto.
Select language [auto]:
```

`auto` detects the language per turn and is the default everywhere. Pass a
fixed code up front to skip the prompt (`--language ru` / `-Language ru` /
`$env:TINYASR_LANGUAGE`); codes are validated against the model's coverage
and the install fails loudly on a mismatch. The `zh` bundle speaks
`zh-Hans` / `zh-Hant` (bare `zh` is rejected); note that `auto` with `zh`
emits traditional characters — pin `zh-Hans` for simplified.

`--language` also accepts a comma-separated subset — e.g. `--language en,de`
restricts recognition to those languages, with per-turn detection inside the
subset. **Caution:** restricting the language set can degrade recognition of
speech outside the subset; `auto` is the safer default unless you are certain
which subset of the model's languages you will use.

## Configuration

The installer writes (only these keys):

```yaml
stt:
  enabled: true
  provider: tinyasr-stream
  streaming: true
  language: auto        # or a fixed code / comma-separated subset: ru, en, uk, en,de, ...
  providers:
    tinyasr:
      type: command
      command: '"<data-root>/bin/tinyasr-hermes-stt" transcribe --input {input_path} --output {output_path} --language {language}'
      format: txt
      timeout: 300
```

`language: auto` uses all languages the model knows, detecting the language
per turn. Measured on multi-language models: ~0.1–0.5 s extra per file
transcription, and the first live caption ~2 s later; single-language
models are essentially unaffected. With the `zh` bundle, auto emits
traditional characters — pin `zh-Hans` for simplified output.

## Models

Speech models are **not** hosted here — the installer downloads them from
upstream `dkaraush/tinyasr` (GPL-3.0-or-later) with SHA-256 verification.
Default: `en-ru-uk` (English/Russian/Ukrainian, ~31 MB). Other models:
see [MODELS.md](MODELS.md). The VAD model (Silero, MIT, ~1.9 MB) is
universal and shared by all language models.

## Requirements

| | |
|---|---|
| Hermes Agent | `>= 0.23.0` |
| OS/arch | macOS (arm64/x86_64), Linux (x86_64/arm64), Windows (x86_64/arm64) |
| ffmpeg | any recent build, on PATH |
| Python | stdlib only (ctypes); no pip dependencies |

## How it works

- **Streaming**: `bridge.py` (ctypes) drives the native `libtinyasr`
  cdylib session API; partials stream live to the Hermes UI.
- **Batch**: `transcribe()` shells out to the bundled `tinyasr-hermes-stt`
  CLI (Rust), which decodes via ffmpeg and runs full-context recognition.
- Binaries are built per-platform in CI (`.github/workflows/build.yml`,
  6 targets) and attached to GitHub Releases with **build-provenance
  attestations**; nothing native is committed to this repository. Verify a
  download with:

  ```bash
  gh attestation verify <file> -R siberianlove/tinyasr-hermes-stt
  ```

### Disclosure

- **Network**: the installer downloads release assets (this repo) and model
  files (upstream tinyasr), both SHA-256 verified. Runtime is fully offline.
- **Shell**: the CLI spawns `ffmpeg` as a subprocess; the installer runs
  `hermes plugins install` and `hermes config set`.
- **Subprocess environment**: the transcription CLI is launched with an
  explicit minimal environment (system paths, temp location, locale) — it
  does not inherit the Hermes process environment. Model and ffmpeg
  locations are passed as explicit CLI flags (see
  `tests/test_env_isolation.py`).
- **Background processes**: none.
- **Binary digests**: the native lib + CLI are verified against the
  SHA256SUMS published with the same GitHub release — those digests are not
  independently pinned in this repository. Model archives ARE pinned in
  [installer/pins.txt](installer/pins.txt) (reviewed source). Release assets
  carry SLSA provenance attestations (Rekor-tlogged); verify any asset with
  `gh attestation verify <file> --repo siberianlove/tinyasr-hermes-stt`.
- **Plugin install pinning**: the installer resolves the release tag to its
  commit SHA and installs the plugin with `hermes plugins install --ref`, so
  the plugin comes from the tagged revision, not the default branch. If the
  revision cannot be resolved, the plugin install is skipped — it never
  installs from an unpinned revision.

## License

- Plugin + CLI: **MIT** (see [LICENSE](LICENSE)).
- Native library and models: **GPL-3.0-or-later** (upstream
  [dkaraush/tinyasr](https://github.com/dkaraush/tinyasr)); prebuilt
  binaries in Releases link back to those sources.

## Status

**v1.0.6 — live.** Upstream tinyasr updated to rev `b73ffea2`: faster
first text chunk in streaming, ~2.5x faster language detection on arm64,
tinylid and context biasing merged upstream (not yet required by the
plugin), Kurdish model remapped (ku-Sorani/ku-Kurmanji). Plugin code is
unchanged from v1.0.5 (explicit minimal CLI environment + isolation
test); `ku.tzf.gz` re-pinned (the only model file changed upstream).
Trust-model disclosures from v1.0.4: binary digests release-verified
(SLSA attestations available), model digests pinned in `pins.txt`,
plugin install pinned to the tagged revision (`hermes plugins install
--ref`). Prebuilt binaries for 6 targets on
[Releases](https://github.com/siberianlove/tinyasr-hermes-stt/releases/tag/v1.0.6).