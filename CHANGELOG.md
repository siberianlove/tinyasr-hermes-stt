# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [v1.0.6] - 2026-12-23

### Changed
- Upstream tinyasr re-pinned 169abbc3 → b73ffea2: faster first text chunk
  in streaming, ~2.5x faster language detection on arm64, tinylid language
  identification and context biasing merged upstream (not yet required by
  the plugin), Kurdish model remapped to ku-Sorani/ku-Kurmanji codes.
- `ku.tzf.gz` re-pinned (the only model file changed upstream; the other
  37 bundles are byte-identical).

**Full Changelog**: https://github.com/siberianlove/tinyasr-hermes-stt/compare/v1.0.5...v1.0.6

## [v1.0.5] - 2026-12-21

### Added
- The transcription CLI now runs with an explicit minimal environment
  (system paths, temp location, locale only) — it no longer inherits the
  Hermes process environment. Model and ffmpeg locations travel as
  explicit CLI flags (`--asr-model`, `--vad-model`, `--ffmpeg`).
- `tests/test_env_isolation.py`: proves dummy/token-like env vars planted
  in the parent process never reach the CLI child process.
- README: users who installed the plugin from the Hermes catalog should
  run the installer with `--no-plugin` / `-NoPlugin` so it leaves the
  catalog-managed plugin copy in place.

### Changed
- `ffmpeg` is resolved in the parent process (`shutil.which`) and passed
  as an explicit path (the child no longer relies on an inherited PATH).

**Full Changelog**: https://github.com/siberianlove/tinyasr-hermes-stt/compare/v1.0.4...v1.0.5

## [v1.0.4] - 2026-12-16

### Added
- Trust-model disclosures (README): release binaries (native lib + CLI)
  are verified against the SHA256SUMS published with the same release (not
  independently pinned in the repository); model archives are pinned in
  `installer/pins.txt`; SLSA provenance attestations are available for all
  release assets.
- Plugin install pinned to the tagged revision: the installer resolves the
  release tag to its commit SHA (GitHub API) and installs with
  `hermes plugins install --ref <sha>`. If the revision cannot be
  resolved, the plugin install is skipped — it never installs from an
  unpinned revision.

### Changed
- README installer links updated to the current release.

**Full Changelog**: https://github.com/siberianlove/tinyasr-hermes-stt/compare/v1.0.3...v1.0.4

## [v1.0.3] - 2026-12-15

### Added
- Comma-separated language subsets (`--language en,de`): recognition is
  restricted to the subset with per-turn detection inside it; codes are
  validated against the model and normalized ("ru, uk" → "ru,uk") by the
  CLI and installers.
- Model catalog 33 → 38 bundles (+am, +be, +bn, +fa, +tk; tg updated).

### Changed
- Upstream tinyasr re-pinned 525b2b77 → 169abbc3 (lib source identical
  between the two revisions; C header byte-identical).

**Full Changelog**: https://github.com/siberianlove/tinyasr-hermes-stt/compare/v1.0.2...v1.0.3

## [v1.0.2] - 2026-12-14

### Added
- Language selection at install time: multi-language bundles prompt for
  the language (default `auto` = per-turn detection); `--language` /
  `-Language` / `TINYASR_LANGUAGE` skip the prompt; explicit codes are
  validated against the model's coverage.

### Changed
- The chosen language is written to `stt.language` and
  `stt.providers.tinyasr.language`.

**Full Changelog**: https://github.com/siberianlove/tinyasr-hermes-stt/compare/v1.0.1...v1.0.2

## [v1.0.1] - 2026-12-14

### Added
- Interactive language-model selection: without `--model` / `TINYASR_MODEL`
  the installer offers a numbered menu of all pinned models generated from
  `pins.txt`; Enter confirms the default or the already-installed model;
  invalid input re-prompts. The prompt reads `/dev/tty` (bash — works when
  piped via `curl | bash`) or `Read-Host` (PowerShell).

### Changed
- Re-install keeps the installed model instead of silently resetting to
  `en-ru-uk`.

### Fixed
- Live dictation no longer duplicates the last sentence after a commit
  (stale partial text is cleared on commit).

**Full Changelog**: https://github.com/siberianlove/tinyasr-hermes-stt/compare/v1.0.0...v1.0.1

## [v1.0.0] - 2026-12-14

Initial public release.

### Added
- Local, offline speech-to-text for Hermes: live streaming dictation
  (ctypes bridge into the native library) and batch file transcription
  (CLI), with automatic language detection.
- Prebuilt native library + CLI for 6 targets: macOS arm64/x86_64, Linux
  arm64/x86_64, Windows x86_64/aarch64 — built by the repository's public
  GitHub Actions from upstream tinyasr source, with SHA256SUMS and SLSA
  provenance attestations.
- Installers (bash / PowerShell): download the release binaries (SHA-256
  verified against the release checksums) and the speech models (upstream
  tinyasr, SHA-256 pinned in `pins.txt`), then merge only `stt.*` keys
  into the Hermes config after a timestamped backup.
- 33 upstream language bundles pinned; default model `en-ru-uk`.

**Full Changelog**: https://github.com/siberianlove/tinyasr-hermes-stt/releases/tag/v1.0.0