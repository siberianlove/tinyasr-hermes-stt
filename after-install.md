# TinyASR STT — next steps

The plugin is installed, but the native library and speech models are
NOT downloaded yet (they are platform-specific and large, so they are
fetched separately).

## 1. Run the installer

From the plugin directory (where this file lives):

```bash
# macOS / Linux
bash installer/install.sh

# Windows (PowerShell)
powershell -ExecutionPolicy Bypass -File installer\install.ps1
```

The installer downloads the prebuilt native library + CLI for your
OS/architecture and the speech models (with SHA-256 verification),
then configures Hermes (backing up `config.yaml` first).

Use `--model <name>` to pick a different language model (see MODELS.md).

## 2. Restart the Hermes gateway

```bash
hermes gateway restart   # or restart the Desktop app
```

## 3. Verify

Say the dictation mic button — you should see live partial text.
Or run:

```bash
tinyasr-hermes-stt check   # from the install root's bin/ directory
```

## Manual configuration (if the installer skipped it)

In `~/.hermes/config.yaml`:

```yaml
stt:
  enabled: true
  provider: tinyasr-stream
  streaming: true
  language: auto        # or a fixed code: ru, en, uk, ...
```