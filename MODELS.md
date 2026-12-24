# Model catalog — TinyASR language models

All models are downloaded from the upstream repository
(https://github.com/dkaraush/tinyasr, GPL-3.0-or-later). They are NOT
hosted by this project. The VAD model (Silero, MIT) is universal —
the same file is used with every language model.

SHA-256 hashes are pinned in [`installer/pins.txt`](installer/pins.txt).
The installer verifies each download against these hashes and fails loudly
on mismatch (bump the plugin version if upstream changes a file).

Upstream revision pinned for downloads:
`169abbc3984a909935e89b4b538fa70844863233` (dkaraush/tinyasr `main`).

## Default model

| Model file | Languages | Download (upstream) | SHA-256 (of the `.gz`) |
|---|---|---|---|
| en-ru-uk.tzf.gz | en, ru, uk (auto-switch) | models/en-ru-uk.tzf.gz | `5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53` |
| silero_vad.onnx.gz | VAD (universal) | models/silero_vad.onnx.gz | `4f4fd094f7d05a852d037c5c190c91fd2c0b87047f4f788da63ad7322e7fbc13` |

Decompressed integrity (reference):

| Model file | SHA-256 (decompressed) |
|---|---|
| en-ru-uk.tzf | `78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69` |
| silero_vad.onnx | `f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31` |

## All pinned language models

Every language bundle shipped at the pinned upstream revision is pinned
in [`installer/pins.txt`](installer/pins.txt) — `install.sh --model <name>`
accepts any of them (model name = file stem without `.tzf.gz`). The VAD
model is universal and downloaded with every bundle.

| Model file | Languages | Size | SHA-256 (of the `.gz`) |
|---|---|---|---|
| am.tzf.gz | am | 35 MB | `51a75b6df8bdc1b1d220015c5a9849499dfe63b8e1c59b7e9d4fa5777f6bb827` |
| ar.tzf.gz | ar | 29 MB | `5fe1ead077de58c3ad899b9ca8f25bf64797872ca8f8a380d41a8ed927e8cbb4` |
| be.tzf.gz | be | 35 MB | `550c75a2e67f7d9a8f9a294a30d174ea3d4e6823035ce7905581f034c406f744` |
| bg-sr-hr-bs-sl-mk.tzf.gz | bg/sr/hr/bs/sl/mk | 35 MB | `633afa5ce0d5f8395bf340c40d74135e8c688e9039d7a29b2f3793ceb1fe55a9` |
| bn.tzf.gz | bn | 34 MB | `acf676cdf33b97072f83224a5af7af105f1a4d86d7e448b6a4afc5d387cba791` |
| el.tzf.gz | el | 34 MB | `d3f8672c1908d2bcc34c92ee33b32ea89deea0c0e94559b923d5b4a7f3cc2361` |
| en-es-it-pt.tzf.gz | en/es/it/pt | 30 MB | `7f2dcfcf16abd076769291aff538afa48ae08697c1ec69b90c7b9896f28b2e20` |
| en-fa.tzf.gz | en/fa | 28 MB | `026ec5da9f9eede7619f2c18e1fe2766a389dd6368f998572d2edc7cb9e36411` |
| en-km.tzf.gz | en/km | 28 MB | `3c967ecf85208ef859f8610084df306b844f01a82f072aeda1413f960774d590` |
| en-ru-uk.tzf.gz | en/ru/uk | 31 MB | `5215d4e6c90b9c119f1267862d83833ba5b6ea9c28c5df4ebefe4265e26f2f53` |
| fa.tzf.gz | fa | 34 MB | `aaec798b1752cac92070a21f76ade1eb5773d118990345006f92891978a81514` |
| fr-de.tzf.gz | fr/de | 30 MB | `bad824503ae2250abab9004e36e863746e540209e01200a2294314e185a6b226` |
| gu-bn-pa-si-or-as.tzf.gz | gu/bn/pa/si/or/as | 36 MB | `5199fb8981ed019731d7baa1b078043607814b9c10ee76f0ef741a4583d9c83d` |
| he.tzf.gz | he | 36 MB | `dcda824d137c690816796803af6dfccaab82beb3a1d9387e446803b12aa2d365` |
| hi-mr-ur.tzf.gz | hi/mr/ur | 30 MB | `5f537351717b1770462a9d5b5c073e02a8f861b7610afcf517f7b7127cff3840` |
| hu-fi-et.tzf.gz | hu/fi/et | 36 MB | `1a9748a89206e1dd0d34111d36e9c26e6ce81118da9258287601adcaaebca353` |
| id-ms.tzf.gz | id/ms | 29 MB | `6182c427226c7ac59e92690fb86cde8414eba8ecb41af1d048bfb19d0e552756` |
| ja.tzf.gz | ja | 36 MB | `a45ae9ceefd835f445129186d305162ee40a2c7603b2c8bd762e4a51cbb303d7` |
| ka-hy.tzf.gz | ka/hy | 35 MB | `28977ea8f4dae34968e1bc8f717dc8c34773fdbad97e5991c4fa369e22e5d73b` |
| kk-ky.tzf.gz | kk/ky | 36 MB | `8cebf29c2f128fbbeed46a93681f47303dc80d0418a723671ba56fe2c2da1f06` |
| ko.tzf.gz | ko | 36 MB | `90628502ceb88b0d06f7d47a0d01f2a2c5be7ff5df940050c8a58837396a24f0` |
| ku.tzf.gz | ku-Sorani, ku-Kurmanji | 35 MB | `9036cad19914bbdef6e57e75632c397bfea8a38fa2c247ac07098deb73e4b04a` |
| lt-lv.tzf.gz | lt/lv | 35 MB | `908d833e27a77289c20ff114b9567e45836d33eb7b79af037df649906b7d6991` |
| mn.tzf.gz | mn | 35 MB | `4ad0c074a4996f2e7de27a96504b5967fb53dc218b1c701c7c7b34d87f50f295` |
| my.tzf.gz | my | 34 MB | `d0deec7b8c745e5f66424c3b98e745d300b0c5f881372a040216dfcbdffda7ce` |
| nl-sv-no-da-is-af.tzf.gz | nl/sv/no/da/is/af | 36 MB | `f3953e13b986071c11fc333ae6d9ca973fc0a67e9364fb5203e4ac7082e8d234` |
| pl-cs-sk.tzf.gz | pl/cs/sk | 30 MB | `571550b959e5214de3d8426db75cf108eda63bb532795200c32f0838fbb91849` |
| ro-sq.tzf.gz | ro/sq | 35 MB | `3ded1e7a2330cf38ebabbf1521d90f91ab6f3c32fbf01be009910fc190546d91` |
| ta-te-kn-ml.tzf.gz | ta/te/kn/ml | 36 MB | `650a602c38c3472f0edc7aed79419fa059dc1b8887dc2e49e2333503add04853` |
| tg.tzf.gz | tg | 35 MB | `33eaf337b15c98673606e8865be06aa5847c329aed16fd623ac80cdf46592785` |
| th-lo.tzf.gz | th/lo | 35 MB | `eb8454822468b5d6b84846cd51ad92b1714278d435cefb818f8b43de68916e5c` |
| tk.tzf.gz | tk | 35 MB | `17c8a03f92f6a80f3d20536fea81b685b8fe801f7b2226c767cf0f27fb27c967` |
| tr-az.tzf.gz | tr/az | 29 MB | `84120b4649fa4d0d44888ef149d03cac9e4cdfd895d3dd17739f07cc63c85f67` |
| tt-ba.tzf.gz | tt/ba | 36 MB | `ef115fb5378a2dfed47504c39383fb64a57561fdc417044e1732a2959b7feb7c` |
| uz.tzf.gz | uz | 32 MB | `525696fb30a35ca5adb5615faec55553f451b9c2aa5401b33fa15bec2ae833b6` |
| vi.tzf.gz | vi | 35 MB | `3181dd5e2382c447fb09e204b90dd43f5cf93d44dab32ee20bb2b162cee139bb` |
| yue.tzf.gz | yue | 37 MB | `8e7cce5aed5c546930259bb7f0eb5073b72194c2a403775b5b30e00c32fec29e` |
| zh.tzf.gz | zh (Hans/Hant) | 35 MB | `5c381dab6ed388ac485c957835e3fe0d67edaebf00c98163b0666dabab478eea` |

Upstream also ships two auxiliary artifacts — `tinylid.bin.gz` (a standalone language-ID model) and `tinypar.tpar.gz` (paragraph splitting for long texts). The plugin pipeline does not download them: automatic detection works from the language bundles alone.

## Choosing a model at install time

```bash
installer/install.sh --model en-ru-uk   # default
installer/install.sh --model ja         # any pinned model from the table above
```

Without `--model` the installer asks interactively when a terminal is
available (Enter confirms the default or the already-installed model).
`--yes` / `-Yes`, CI, and a missing terminal skip the prompt and keep the
installed model, falling back to `en-ru-uk`. In the piped form (`curl | bash`)
flags go after `bash -s --`; on Windows (`irm | iex`) set `$env:TINYASR_MODEL`
instead.

The installer refuses any model without a SHA-256 pin in `pins.txt`.

Language selection follows the model: multi-language bundles prompt for the
language after the model (`--language` / `-Language` / `$env:TINYASR_LANGUAGE`,
default `auto` = detect per turn); single-language bundles stay on `auto`.
Codes are validated against the bundle's coverage — e.g. the `zh` bundle
accepts `zh-Hans` / `zh-Hant`, not bare `zh`. See README → Choosing a
language.

Multiple models may coexist in `<data-root>/models/`. The plugin uses:
1. `$TINYASR_ASR_MODEL` if set, else
2. the default model file, else
3. the first `*.tzf` found (sorted).

To switch models later: download another model into `models/`, then set
`TINYASR_ASR_MODEL` in the gateway environment (or run
`installer/install.sh --model <name>`).
