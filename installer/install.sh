#!/usr/bin/env bash
# TinyASR STT installer — macOS / Linux
#
# Downloads the prebuilt native library + CLI (from this project's GitHub
# Releases) and the speech models (from upstream tinyasr, SHA-256 verified),
# lays them out under the plugin data root, installs the plugin, and
# configures Hermes (backing up config.yaml first; only stt.* keys touched).
#
# Usage:
#   bash install.sh [--model <name>] [--yes] [--no-config] [--no-plugin]
#                   [--release-tag <tag>] [--dry-run]
#
# Environment overrides:
#   TINYASR_HOME         install root (default: platform data dir)
#   TINYASR_ASSET_BASE   native-asset base URL (default: GitHub Releases)
#   TINYASR_MODEL        default model name (same as --model)
#   HERMES_HOME          Hermes home (default: ~/.hermes)
set -euo pipefail

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------
REPO_OWNER="siberianlove"
REPO_NAME="tinyasr-hermes-stt"
RELEASE_TAG="${TINYASR_RELEASE_TAG:-v1.0.0}"
UPSTREAM_TINYASR_REV="525b2b7746dc7d08d89227741956cae111c31232"
UPSTREAM_MODEL_BASE="https://raw.githubusercontent.com/dkaraush/tinyasr/${UPSTREAM_TINYASR_REV}/models"
DEFAULT_MODEL="en-ru-uk"

MODEL="$DEFAULT_MODEL"
DO_CONFIG=1
DO_PLUGIN=1
ASSUME_YES=0
DRY_RUN=0

usage() { sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --model)       MODEL="$2"; shift 2 ;;
    --yes|-y)      ASSUME_YES=1; shift ;;
    --no-config)   DO_CONFIG=0; shift ;;
    --no-plugin)   DO_PLUGIN=0; shift ;;
    --release-tag) RELEASE_TAG="$2"; shift 2 ;;
    --dry-run|-n)  DRY_RUN=1; shift ;;
    --help|-h)     usage; exit 0 ;;
    *) echo "unknown option: $1 (see --help)" >&2; exit 2 ;;
  esac
done
MODEL="${TINYASR_MODEL:-$MODEL}"

ASSET_BASE="${TINYASR_ASSET_BASE:-https://github.com/$REPO_OWNER/$REPO_NAME/releases/download/$RELEASE_TAG}"

log()  { printf '==> %s\n' "$*"; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
run()  { if [[ $DRY_RUN -eq 1 ]]; then log "DRY-RUN: $*"; else "$@"; fi; }

# ---------------------------------------------------------------------------
# 0. Platform detection -> Rust target triple + native file names
# ---------------------------------------------------------------------------
OS="$(uname -s)"; ARCH="$(uname -m)"
case "$OS" in
  Darwin) OS_ID="apple-darwin"; LIB_EXT="dylib" ;;
  Linux)  OS_ID="unknown-linux-gnu"; LIB_EXT="so" ;;
  *) die "unsupported OS: $OS (Windows: use installer/install.ps1)" ;;
esac
case "$ARCH" in
  arm64|aarch64) ARCH_ID="aarch64" ;;
  x86_64|amd64)  ARCH_ID="x86_64" ;;
  *) die "unsupported architecture: $ARCH" ;;
esac
TARGET="${ARCH_ID}-${OS_ID}"

LIB_ASSET="libtinyasr-${TARGET}.${LIB_EXT}"
CLI_ASSET="tinyasr-hermes-stt-${TARGET}"
LIB_NAME="libtinyasr.${LIB_EXT}"
CLI_NAME="tinyasr-hermes-stt"

# ---------------------------------------------------------------------------
# 1. Paths
# ---------------------------------------------------------------------------
if [[ -n "${TINYASR_HOME:-}" ]]; then
  DATA_ROOT="$TINYASR_HOME"
elif [[ "$OS" == "Darwin" ]]; then
  DATA_ROOT="$HOME/Library/Application Support/$REPO_NAME"
else
  DATA_ROOT="${XDG_DATA_HOME:-$HOME/.local/share}/$REPO_NAME"
fi
HERMES_HOME="${HERMES_HOME:-$HOME/.hermes}"

log "Platform : $OS/$ARCH -> $TARGET"
log "Data root: $DATA_ROOT"
log "Model    : $MODEL"
log "Assets   : $ASSET_BASE"

if [[ $DRY_RUN -eq 0 ]]; then
  mkdir -p "$DATA_ROOT/bin" "$DATA_ROOT/lib" "$DATA_ROOT/models"
fi

# ---------------------------------------------------------------------------
# 2. Native library + CLI from GitHub Releases (SHA256SUMS-verified)
# ---------------------------------------------------------------------------
fetch() { # fetch <url> <dest>
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --retry 3 --connect-timeout 20 "$1" -o "$2"
  else
    wget -q "$1" -O "$2"
  fi
}

sha256_of() { # sha256_of <file>
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

verify_against_sums() { # verify_against_sums <file> <sums-file>
  local f="$1" sums="$2" name expected
  name="$(basename "$f")"
  expected="$(awk -v n="$name" '$2==n || $2=="*"n {print $1}' "$sums" | head -1)"
  [[ -n "$expected" ]] || die "no checksum for '$name' in SHA256SUMS — release is malformed"
  local actual; actual="$(sha256_of "$f")"
  [[ "$actual" == "$expected" ]] || die "SHA-256 mismatch for '$name': expected $expected, got $actual"
  log "SHA-256 OK: $name"
}

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

log "Downloading release checksums + assets ($TARGET)…"
run fetch "$ASSET_BASE/SHA256SUMS" "$TMP_DIR/SHA256SUMS" \
  || die "could not fetch $ASSET_BASE/SHA256SUMS — does release $RELEASE_TAG exist with assets?"

for asset in "$LIB_ASSET" "$CLI_ASSET"; do
  run fetch "$ASSET_BASE/$asset" "$TMP_DIR/$asset" \
    || die "could not fetch asset '$asset' from the release"
done

if [[ $DRY_RUN -eq 0 ]]; then
  verify_against_sums "$TMP_DIR/$LIB_ASSET" "$TMP_DIR/SHA256SUMS"
  verify_against_sums "$TMP_DIR/$CLI_ASSET" "$TMP_DIR/SHA256SUMS"
  install -m 0755 "$TMP_DIR/$LIB_ASSET" "$DATA_ROOT/lib/$LIB_NAME"
  install -m 0755 "$TMP_DIR/$CLI_ASSET" "$DATA_ROOT/bin/$CLI_NAME"
  # macOS: downloaded binaries are not notarized; clear quarantine so they run.
  [[ "$OS" == "Darwin" ]] && xattr -d com.apple.quarantine "$DATA_ROOT/lib/$LIB_NAME" 2>/dev/null || true
  log "Installed $DATA_ROOT/lib/$LIB_NAME and $DATA_ROOT/bin/$CLI_NAME"
fi

# ---------------------------------------------------------------------------
# 3. Models from upstream tinyasr (SHA-256 pinned in installer/pins.txt)
# ---------------------------------------------------------------------------
# pins.txt: use the local copy (clone/git flow) when available; when the
# script is piped (curl | bash / bash <(curl ...)) there is no script root,
# so fetch the pins from the release tag (small read-only metadata fetch,
# also performed in dry-run so pin checks stay meaningful).
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
if [[ -n "${SCRIPT_DIR:-}" && -f "$SCRIPT_DIR/pins.txt" ]]; then
  PINS_FILE="$SCRIPT_DIR/pins.txt"
else
  PINS_FILE="$TMP_DIR/pins.txt"
  fetch "https://raw.githubusercontent.com/$REPO_OWNER/$REPO_NAME/$RELEASE_TAG/installer/pins.txt" "$PINS_FILE" \
    || die "could not fetch pins.txt from the $RELEASE_TAG release"
fi

pin_for() { awk -v n="$1" '$2==n {print $1; exit}' "$PINS_FILE"; }

install_model() { # install_model <archive-name> <output-name>
  local archive="$1" out="$2" gz="$TMP_DIR/$2.gz"
  local expected; expected="$(pin_for "$archive")"
  [[ -n "$expected" ]] || die "model '$archive' has no SHA-256 pin in pins.txt — refusing to install an unpinned model"
  log "Downloading model $archive from upstream…"
  run fetch "$UPSTREAM_MODEL_BASE/$archive" "$gz"
  if [[ $DRY_RUN -eq 0 ]]; then
    local actual; actual="$(sha256_of "$gz")"
    [[ "$actual" == "$expected" ]] || die "SHA-256 mismatch for $archive: upstream file changed — expected $expected, got $actual. Do NOT bypass; update pins.txt deliberately and bump the plugin version."
    gunzip -c "$gz" > "$DATA_ROOT/models/$out"
    log "Model OK: $DATA_ROOT/models/$out"
  fi
}

install_model "${MODEL}.tzf.gz" "${MODEL}.tzf"
install_model "silero_vad.onnx.gz" "silero_vad.onnx"

# ---------------------------------------------------------------------------
# 4. ffmpeg check (external dependency, not vendored)
# ---------------------------------------------------------------------------
if ! command -v ffmpeg >/dev/null 2>&1; then
  log "WARNING: ffmpeg not found on PATH. The CLI needs it for audio decoding."
  if [[ "$OS" == "Darwin" ]]; then
    log "         Install with: brew install ffmpeg"
  else
    log "         Install with your package manager, e.g.: sudo apt install ffmpeg"
  fi
fi

# ---------------------------------------------------------------------------
# 5. Plugin install (idempotent)
# ---------------------------------------------------------------------------
if [[ $DO_PLUGIN -eq 1 ]]; then
  if command -v hermes >/dev/null 2>&1; then
    log "Installing plugin $REPO_OWNER/$REPO_NAME…"
    run hermes plugins install "$REPO_OWNER/$REPO_NAME" \
      || log "WARNING: plugin install failed (already installed?) — continuing"
  else
    log "WARNING: 'hermes' CLI not found — install the plugin manually after Hermes is set up:"
    log "         hermes plugins install $REPO_OWNER/$REPO_NAME"
  fi
fi

# ---------------------------------------------------------------------------
# 6. Configure Hermes: backup config.yaml, set ONLY stt.* keys
# ---------------------------------------------------------------------------
if [[ $DO_CONFIG -eq 1 ]]; then
  CONFIG_PATH="$HERMES_HOME/config.yaml"
  if [[ -f "$CONFIG_PATH" ]]; then
    BACKUP="$CONFIG_PATH.bak-$(date +%Y%m%d-%H%M%S)"
    run cp -p "$CONFIG_PATH" "$BACKUP"
    log "Backed up config to $BACKUP"
  fi
  CLI_QUOTED="\"$DATA_ROOT/bin/$CLI_NAME\""
  CMD_TEMPLATE="$CLI_QUOTED transcribe --input {input_path} --output {output_path} --language {language}"
  set_cfg() { # set_cfg <dotted.key> <value> [--force]
    local key="$1" val="$2" force="${3:-}"
    if [[ "$force" == "--force" ]]; then
      run hermes config set --force "$key" "$val" || log "WARNING: could not set $key"
    else
      run hermes config set "$key" "$val" || log "WARNING: could not set $key"
    fi
  }
  log "Configuring Hermes STT (stt.* keys only)…"
  set_cfg stt.enabled true
  set_cfg stt.provider tinyasr-stream
  set_cfg stt.streaming true
  set_cfg stt.language auto
  # stt.providers.* is a dynamic registry the config validator doesn't know:
  # --force writes the canonical path the runtime reads (speech/transcription/command.py).
  set_cfg stt.providers.tinyasr.type command --force
  set_cfg stt.providers.tinyasr.command "$CMD_TEMPLATE" --force
  set_cfg stt.providers.tinyasr.format txt --force
  set_cfg stt.providers.tinyasr.language auto --force
  set_cfg stt.providers.tinyasr.timeout 300 --force
  set_cfg stt.providers.tinyasr.normalize false --force
fi

# ---------------------------------------------------------------------------
# 7. Verify
# ---------------------------------------------------------------------------
if [[ $DRY_RUN -eq 0 ]]; then
  log "Running verification (loads models, reports languages)…"
  if "$DATA_ROOT/bin/$CLI_NAME" check >/dev/null 2>&1; then
    log "Verification OK."
  else
    log "WARNING: 'check' failed — models may be missing or corrupted. Try: $DATA_ROOT/bin/$CLI_NAME check"
  fi
fi

cat <<EOF

Done. Next steps:
  1. Restart the Hermes gateway so the plugin picks up the new config.
  2. Test dictation with the microphone button in Hermes Desktop.
  3. Switch language model later: re-run with --model <name> (see MODELS.md).
EOF