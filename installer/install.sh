#!/usr/bin/env bash
# TinyASR STT installer — macOS / Linux
#
# Downloads the prebuilt native library + CLI and speech models for this
# machine, lays them out under the plugin data root, installs the plugin,
# and configures Hermes (with a config.yaml backup).
#
# Usage:
#   bash install.sh [--model <name>] [--yes] [--no-config]
#
# Status: P1 skeleton. Download URLs, model SHA-256 pins and the config
# merge are filled in during P3/P4 (marked TODO).
set -euo pipefail

# ---------------------------------------------------------------------------
# Config (filled in at P5 when the repo + releases exist)
# ---------------------------------------------------------------------------
REPO_OWNER="siberianlove"          # TODO(P5): real GitHub owner
REPO_NAME="tinyasr-hermes-stt"
RELEASE_TAG="v1.0.0"              # TODO(P5): first release tag
UPSTREAM_TINYASR_REV="529f4b15dcef77c7f05787aa0f056b9a29fc5dc5"
DEFAULT_MODEL="en-ru-uk"

MODEL="***"
DO_CONFIG=1
ASSUME_YES=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --model)    MODEL="$2"; shift 2 ;;
    --yes|-y)   ASSUME_YES=1; shift ;;
    --no-config) DO_CONFIG=0; shift ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
done

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------
if [[ -n "${TINYASR_HOME:-}" ]]; then
  DATA_ROOT="$TINYASR_HOME"
elif [[ "$(uname -s)" == "Darwin" ]]; then
  DATA_ROOT="$HOME/Library/Application Support/tinyasr-hermes-stt"
else
  DATA_ROOT="${XDG_DATA_HOME:-$HOME/.local/share}/tinyasr-hermes-stt"
fi
mkdir -p "$DATA_ROOT"/{bin,lib,models}

HERMES_HOME="${HERMES_HOME:-$HOME/.hermes}"

echo "==> Data root: $DATA_ROOT"
echo "==> Model:     $MODEL"

# ---------------------------------------------------------------------------
# 1. Native library + CLI from this project's GitHub Releases
# ---------------------------------------------------------------------------
ASSET_BASE="https://github.com/$REPO_OWNER/$REPO_NAME/releases/download/$RELEASE_TAG"

# TODO(P2/P4): asset names per target, e.g.
#   libtinyasr-aarch64-apple-darwin.dylib
#   tinyasr-hermes-stt-aarch64-apple-darwin
# TODO(P3): download + verify against release checksums.
echo "TODO(P3): download native lib + CLI for $(uname -s)/$(uname -m)" >&2
exit 1

# ---------------------------------------------------------------------------
# 2. Models from upstream tinyasr (SHA-256 verified; see MODELS.md / pins.txt)
# ---------------------------------------------------------------------------
# curl -fsSL "https://raw.githubusercontent.com/dkaraush/tinyasr/$UPSTREAM_TINYASR_REV/models/${MODEL}.tzf.gz" | gunzip > "$DATA_ROOT/models/${MODEL}.tzf"
# curl -fsSL "https://raw.githubusercontent.com/dkaraush/tinyasr/$UPSTREAM_TINYASR_REV/models/silero_vad.onnx.gz" | gunzip > "$DATA_ROOT/models/silero_vad.onnx"
# sha256sum -c against pins.txt  (fail loudly on mismatch)

# ---------------------------------------------------------------------------
# 3. Install the plugin (idempotent)
# ---------------------------------------------------------------------------
# hermes plugins install "$REPO_OWNER/$REPO_NAME" || hermes plugins update "$REPO_NAME"

# ---------------------------------------------------------------------------
# 4. Configure Hermes: backup config.yaml, merge ONLY stt.* keys
# ---------------------------------------------------------------------------
# TODO(P3): implement with python3 + PyYAML (present in the Hermes venv):
#   - cp config.yaml config.yaml.bak-<ts>
#   - stt: {enabled: true, provider: tinyasr-stream, streaming: true, language: auto}
#   - providers.tinyasr.command: "<DATA_ROOT>/bin/tinyasr-hermes-stt transcribe --input {input_path} --output {output_path} --language {language}"
#   - never touch unrelated keys

# ---------------------------------------------------------------------------
# 5. Verify
# ---------------------------------------------------------------------------
# "$DATA_ROOT/bin/tinyasr-hermes-stt" check && echo "OK — restart the Hermes gateway"