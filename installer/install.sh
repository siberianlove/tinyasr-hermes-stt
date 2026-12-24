#!/usr/bin/env bash
# TinyASR STT installer — macOS / Linux
#
# Downloads the prebuilt native library + CLI (from this project's GitHub
# Releases) and the speech models (from upstream tinyasr, SHA-256 verified),
# lays them out under the plugin data root, installs the plugin, and
# configures Hermes (backing up config.yaml first; only stt.* keys touched).
#
# Usage:
#   bash install.sh [--model <name>] [--language <code>] [--yes] [--no-config]
#                   [--no-plugin] [--release-tag <tag>] [--dry-run]
#
# Model selection priority: --model > TINYASR_MODEL env > interactive prompt
# (when a terminal is available) > already-installed model > built-in default.
# --yes skips the interactive prompt.
# Language priority: --language > TINYASR_LANGUAGE env > interactive prompt
# (multi-language models only) > auto default. auto = detect per utterance;
# --language also accepts a comma-separated subset (e.g. en,de).
#
# Environment overrides:
#   TINYASR_HOME         install root (default: platform data dir)
#   TINYASR_ASSET_BASE   native-asset base URL (default: GitHub Releases)
#   TINYASR_MODEL        model name (same as --model; skips the prompt)
#   TINYASR_LANGUAGE     language code (same as --language; skips the prompt)
#   HERMES_HOME          Hermes home (default: ~/.hermes)
set -euo pipefail

# ---------------------------------------------------------------------------
# Config
# ---------------------------------------------------------------------------
REPO_OWNER="siberianlove"
REPO_NAME="tinyasr-hermes-stt"
RELEASE_TAG="${TINYASR_RELEASE_TAG:-v1.0.6}"
UPSTREAM_TINYASR_REV="b73ffea21edba35461d3d651cb6f12960325fe7a"
UPSTREAM_MODEL_BASE="https://raw.githubusercontent.com/dkaraush/tinyasr/${UPSTREAM_TINYASR_REV}/models"
DEFAULT_MODEL="en-ru-uk"
DEFAULT_LANGUAGE="auto"

MODEL="$DEFAULT_MODEL"
MODEL_EXPLICIT=0
LANGUAGE="$DEFAULT_LANGUAGE"
LANGUAGE_EXPLICIT=0
DO_CONFIG=1
DO_PLUGIN=1
ASSUME_YES=0
DRY_RUN=0

usage() { sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --model)       MODEL="$2"; MODEL_EXPLICIT=1; shift 2 ;;
    --language)    LANGUAGE="$2"; LANGUAGE_EXPLICIT=1; shift 2 ;;
    --yes|-y)      ASSUME_YES=1; shift ;;
    --no-config)   DO_CONFIG=0; shift ;;
    --no-plugin)   DO_PLUGIN=0; shift ;;
    --release-tag) RELEASE_TAG="$2"; shift 2 ;;
    --dry-run|-n)  DRY_RUN=1; shift ;;
    --help|-h)     usage; exit 0 ;;
    *) echo "unknown option: $1 (see --help)" >&2; exit 2 ;;
  esac
done
if [[ $MODEL_EXPLICIT -eq 0 && -n "${TINYASR_MODEL:-}" ]]; then
  MODEL="$TINYASR_MODEL"
  MODEL_EXPLICIT=1
fi
if [[ $LANGUAGE_EXPLICIT -eq 0 && -n "${TINYASR_LANGUAGE:-}" ]]; then
  LANGUAGE="$TINYASR_LANGUAGE"
  LANGUAGE_EXPLICIT=1
fi

ASSET_BASE="${TINYASR_ASSET_BASE:-https://github.com/$REPO_OWNER/$REPO_NAME/releases/download/$RELEASE_TAG}"

log()  { printf '==> %s\n' "$*"; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }
run()  { if [[ $DRY_RUN -eq 1 ]]; then log "DRY-RUN: $*"; else "$@"; fi; }

fetch() { # fetch <url> <dest>
  if command -v curl >/dev/null 2>&1; then
    curl -fsSL --retry 3 --connect-timeout 20 "$1" -o "$2"
  else
    wget -q "$1" -O "$2"
  fi
}

# choose_model <installed-model-or-empty>
# Prints the selected model name on stdout. The UI goes to /dev/tty so the
# prompt also works when the script itself is piped on stdin (curl | bash).
choose_model() {
  local installed="${1:-}"
  local default_model="${installed:-$DEFAULT_MODEL}"
  local models=() name answer m
  while IFS= read -r name; do
    [[ -n "$name" ]] && models+=("$name")
  done < <(sed -n 's/^[a-fA-F0-9]\{64\}  *\([^ ]*\)\.tzf\.gz$/\1/p' "$PINS_FILE" | sort)
  local count=${#models[@]}
  if ((count == 0)); then
    echo "$default_model"
    return 0
  fi

  local i c idx rows=$(( (count + 2) / 3 )) line cell
  {
    echo
    echo "Available language models ($count):"
    echo
    for ((i = 0; i < rows; i++)); do
      line="   "
      for ((c = 0; c < 3; c++)); do
        idx=$((c * rows + i))
        if ((idx < count)); then
          printf -v cell " %2d) %-18s" "$((idx + 1))" "${models[$idx]}"
          line+="$cell"
        fi
      done
      echo "${line%"${line##*[![:space:]]}"}"
    done
    echo
    if [[ -n "$installed" ]]; then
      echo "Currently installed: $installed"
      echo "Enter a number or a model name. Enter = keep installed model."
    else
      echo "Currently installed: none"
      echo "Enter a number or a model name. Enter = $DEFAULT_MODEL (default)."
    fi
  } > /dev/tty

  while true; do
    printf 'Select language model [%s]: ' "$default_model" > /dev/tty
    IFS= read -r answer < /dev/tty || answer=""
    if [[ -z "$answer" ]]; then
      echo "$default_model"
      return 0
    fi
    if [[ "$answer" =~ ^[0-9]+$ ]] && ((answer >= 1 && answer <= count)); then
      echo "${models[$((answer - 1))]}"
      return 0
    fi
    for m in "${models[@]}"; do
      if [[ "$answer" == "$m" ]]; then
        echo "$m"
        return 0
      fi
    done
    echo "Unknown model '$answer' — enter a number from 1-$count or a model name." > /dev/tty
  done
}

# model_languages <model>
# Prints the language codes a model bundle covers, space-separated. Bundle
# names are dash-joined ISO codes (en-ru-uk -> en ru uk); the zh bundle's
# CLI codes are zh-Hans / zh-Hant (bare zh is rejected by the engine).
model_languages() {
  local m="$1"
  if [[ "$m" == "zh" ]]; then
    echo "zh-Hans zh-Hant"
  else
    echo "$m" | tr '-' ' '
  fi
}

# choose_language <model>
# Prints the selected language code on stdout; auto is the default (Enter).
# The UI goes to /dev/tty so it also works when the script is piped.
choose_language() {
  local model="$1"
  local langs=() l answer i
  for l in $(model_languages "$model"); do langs+=("$l"); done
  local count=${#langs[@]}
  {
    echo
    echo "Model '$model' covers $((count + 1)) language options:"
    echo "   1) auto  (detect per utterance — default)"
    for i in "${!langs[@]}"; do
      echo "   $((i + 2))) ${langs[$i]}"
    done
    echo
    echo "Enter a number or a language code. Enter = auto."
  } > /dev/tty
  while true; do
    printf 'Select language [auto]: ' > /dev/tty
    IFS= read -r answer < /dev/tty || answer=""
    if [[ -z "$answer" ]]; then
      echo "auto"
      return 0
    fi
    if [[ "$answer" == "auto" ]]; then
      echo "auto"
      return 0
    fi
    if [[ "$answer" =~ ^[0-9]+$ ]] && ((answer >= 1 && answer <= count + 1)); then
      if ((answer == 1)); then
        echo "auto"
      else
        echo "${langs[$((answer - 2))]}"
      fi
      return 0
    fi
    for l in "${langs[@]}"; do
      if [[ "$answer" == "$l" ]]; then
        echo "$answer"
        return 0
      fi
    done
    echo "Unknown language '$answer' — enter a number from 1-$((count + 1)) or a code." > /dev/tty
  done
}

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

# ---------------------------------------------------------------------------
# 1b. Pins + model selection
# ---------------------------------------------------------------------------
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# pins.txt: use the local copy (clone/git flow) when available; when the
# script is piped (curl | bash / bash <(curl ...)) there is no script root,
# so fetch the pins from the release tag (small read-only metadata fetch,
# also performed in dry-run so pin checks stay meaningful). The interactive
# model list below is derived from the same file, so they cannot diverge.
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"
if [[ -n "${SCRIPT_DIR:-}" && -f "$SCRIPT_DIR/pins.txt" ]]; then
  PINS_FILE="$SCRIPT_DIR/pins.txt"
else
  PINS_FILE="$TMP_DIR/pins.txt"
  fetch "https://raw.githubusercontent.com/$REPO_OWNER/$REPO_NAME/$RELEASE_TAG/installer/pins.txt" "$PINS_FILE" \
    || die "could not fetch pins.txt from the $RELEASE_TAG release"
fi

# Model selection priority: --model > TINYASR_MODEL > interactive prompt (TTY)
# > already-installed model > built-in default. "Installed" mirrors the
# plugin's own resolution: the default model file if present, else the first
# *.tzf found (sorted).
installed_model=""
if [[ -f "$DATA_ROOT/models/$DEFAULT_MODEL.tzf" ]]; then
  installed_model="$DEFAULT_MODEL"
elif [[ -d "$DATA_ROOT/models" ]]; then
  installed_model="$(find "$DATA_ROOT/models" -maxdepth 1 -name '*.tzf' -type f -exec basename {} .tzf \; 2>/dev/null | sort | head -1 || true)"
fi

if [[ $MODEL_EXPLICIT -eq 0 ]]; then
  if [[ $ASSUME_YES -eq 0 ]] && (exec < /dev/tty) 2>/dev/null; then
    MODEL="$(choose_model "$installed_model")"
  else
    MODEL="${installed_model:-$DEFAULT_MODEL}"
    [[ -n "$installed_model" ]] && log "Keeping installed model: $MODEL (pass --model to change)"
  fi
fi

# Language selection priority: --language > TINYASR_LANGUAGE > interactive
# prompt (only for multi-language models) > auto. Explicit codes are
# validated against the model's coverage.
if [[ $LANGUAGE_EXPLICIT -eq 0 ]]; then
  lang_count=0
  for l in $(model_languages "$MODEL"); do lang_count=$((lang_count + 1)); done
  if (( lang_count > 1 )) && [[ $ASSUME_YES -eq 0 ]] && (exec < /dev/tty) 2>/dev/null; then
    LANGUAGE="$(choose_language "$MODEL")"
  fi
fi
if [[ "$LANGUAGE" != "auto" ]]; then
  # Comma-separated subset (e.g. en,de): validate + normalize each code
  # against the model's coverage.
  cleaned=""
  IFS=',' read -ra lang_codes <<< "$LANGUAGE"
  for code in "${lang_codes[@]}"; do
    code="${code// /}"
    [[ -z "$code" ]] && continue
    lang_ok=0
    for l in $(model_languages "$MODEL"); do
      [[ "$code" == "$l" ]] && lang_ok=1
    done
    if (( lang_ok == 0 )); then
      die "language '$code' is not covered by model '$MODEL' (available: auto, $(model_languages "$MODEL" | sed 's/ /, /g'))"
    fi
    cleaned="${cleaned:+$cleaned,}$code"
  done
  LANGUAGE="${cleaned:-auto}"
fi

log "Platform : $OS/$ARCH -> $TARGET"
log "Data root: $DATA_ROOT"
log "Model    : $MODEL"
log "Language : $LANGUAGE"
log "Assets   : $ASSET_BASE"

if [[ $DRY_RUN -eq 0 ]]; then
  mkdir -p "$DATA_ROOT/bin" "$DATA_ROOT/lib" "$DATA_ROOT/models"
fi

# ---------------------------------------------------------------------------
# 2. Native library + CLI from GitHub Releases (SHA256SUMS-verified)
# ---------------------------------------------------------------------------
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

log "Downloading release checksums + assets ($TARGET)…"
# Trust model (disclosure): the native lib + CLI are verified against the
# SHA256SUMS published with the same GitHub release — those digests are NOT
# independently pinned in this repository. Model archives ARE pinned in
# installer/pins.txt (reviewed source). Release assets carry SLSA provenance
# attestations (Rekor-tlogged); see README → Disclosure for verification.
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
# 3. Models from upstream tinyasr (pins.txt resolved above, for model choice)
# ---------------------------------------------------------------------------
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
# tinylid language-ID model: used by the v10 backend to pick a single
# language for auto / multi-language sessions. Harmless on v8 (ignored).
install_model "tinylid.bin.gz" "tinylid.bin"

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
# Resolve a release tag to the immutable commit SHA it points at, so the
# plugin is installed from that exact revision rather than the repo's
# default branch. The commits endpoint dereferences any ref (lightweight or
# annotated tag). Prints the commit SHA, or nothing if it cannot be resolved.
resolve_tag_sha() {
  local tag="$1" json
  json=$(curl -fsSL --connect-timeout 20 \
    "https://api.github.com/repos/${REPO_OWNER}/${REPO_NAME}/commits/${tag}?per_page=1" 2>/dev/null) || return 0
  printf '%s' "$json" | tr -d '\n ' | tr ',' '\n' | grep -m1 '"sha":"[0-9a-f]\{40\}"' | grep -o '[0-9a-f]\{40\}'
}

if [[ $DO_PLUGIN -eq 1 ]]; then
  if command -v hermes >/dev/null 2>&1; then
    plugin_ref=""
    for attempt in 1 2 3; do
      plugin_ref=$(resolve_tag_sha "$RELEASE_TAG")
      [[ -n $plugin_ref ]] && break
      [[ $attempt -lt 3 ]] && sleep 2
    done
    if [[ -n $plugin_ref ]]; then
      log "Installing plugin ${REPO_OWNER}/${REPO_NAME} at ${plugin_ref:0:12} (tag ${RELEASE_TAG})…"
      run hermes plugins install "$REPO_OWNER/$REPO_NAME" --ref "$plugin_ref" \
        || log "WARNING: plugin install failed (already installed?) — continuing"
    else
      log "WARNING: could not resolve tag ${RELEASE_TAG} to a commit SHA — plugin NOT installed."
      log "WARNING: the installer never installs the plugin from an unpinned revision."
      log "WARNING: install it manually once the network is available:"
      log "         hermes plugins install ${REPO_OWNER}/${REPO_NAME} --ref <commit-sha-of-${RELEASE_TAG}>"
    fi
  else
    log "WARNING: 'hermes' CLI not found — install the plugin manually after Hermes is set up:"
    log "         hermes plugins install $REPO_OWNER/$REPO_NAME --ref <commit-sha>"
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
  set_cfg stt.language "$LANGUAGE"
  # stt.providers.* is a dynamic registry the config validator doesn't know:
  # --force writes the canonical path the runtime reads (speech/transcription/command.py).
  set_cfg stt.providers.tinyasr.type command --force
  set_cfg stt.providers.tinyasr.command "$CMD_TEMPLATE" --force
  set_cfg stt.providers.tinyasr.format txt --force
  set_cfg stt.providers.tinyasr.language "$LANGUAGE" --force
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
  3. Switch language model later: re-run the installer and pick a model,
     or pass --model <name> (see MODELS.md).
  4. Change language later: re-run and pick, or pass --language <code>.
EOF