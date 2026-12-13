# Model catalog — TinyASR language models
#
# All models are downloaded from the upstream repository
# (https://github.com/dkaraush/tinyasr, GPL-3.0-or-later). They are NOT
# hosted by this project. The VAD model (Silero, MIT) is universal —
# the same file is used with every language model.
#
# SHA-256 hashes are pinned below. The installer verifies each download
# against these hashes and fails loudly on mismatch (bump the plugin
# version if upstream changes a file).
#
# TODO(P4): compute and fill in sha256 for each model after downloading
# from the pinned upstream revision.

| Model file | Languages | Download (upstream) | SHA-256 |
|---|---|---|---|
| en-ru-uk.tzf.gz | en, ru, uk (auto-switch) | models/en-ru-uk.tzf.gz | TBD-P4 |
| silero_vad.onnx.gz | VAD (universal) | models/silero_vad.onnx.gz | TBD-P4 |

Upstream revision pinned for downloads: see `pins.txt` in this directory
(commit SHA + model file hashes at that revision).

## Choosing a model at install time

```bash
installer/install.sh --model en-ru-uk   # default
```

Multiple models may coexist in `<data-root>/models/`. The plugin uses:
1. `$TINYASR_ASR_MODEL` if set, else
2. the default model file, else
3. the first `*.tzf` found (sorted).

To switch models later: download another model into `models/`, then set
`TINYASR_ASR_MODEL` in the gateway environment (or run
`installer/install.sh --model <name>`).