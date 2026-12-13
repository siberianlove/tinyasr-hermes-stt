# Model catalog — TinyASR language models

All models are downloaded from the upstream repository
(https://github.com/dkaraush/tinyasr, GPL-3.0-or-later). They are NOT
hosted by this project. The VAD model (Silero, MIT) is universal —
the same file is used with every language model.

SHA-256 hashes are pinned in [`installer/pins.txt`](installer/pins.txt).
The installer verifies each download against these hashes and fails loudly
on mismatch (bump the plugin version if upstream changes a file).

Upstream revision pinned for downloads:
`525b2b7746dc7d08d89227741956cae111c31232` (dkaraush/tinyasr `main`).

## Pinned models (installed by default)

| Model file | Languages | Download (upstream) | SHA-256 (of the `.gz`) |
|---|---|---|---|
| en-ru-uk.tzf.gz | en, ru, uk (auto-switch) | models/en-ru-uk.tzf.gz | `5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53` |
| silero_vad.onnx.gz | VAD (universal) | models/silero_vad.onnx.gz | `4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13` |

Decompressed integrity (reference):

| Model file | SHA-256 (decompressed) |
|---|---|
| en-ru-uk.tzf | `78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69` |
| silero_vad.onnx | `f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31` |

## Other upstream models

The pinned upstream revision ships many more language bundles (Greek,
Turkish, Hungarian/Finnish/Estonian, Indic, Baltic, and more — see the
upstream `models/` directory). They are **not pinned by default**; to offer
one, add its `.gz` SHA-256 to `installer/pins.txt` and reference it with
`--model <name>`. The installer refuses to install any model without a pin.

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