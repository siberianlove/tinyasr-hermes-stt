# TinyASR STT installer — Windows (PowerShell)
#
# Downloads the prebuilt native library + CLI (from this project's GitHub
# Releases) and the speech models (from upstream tinyasr, SHA-256 verified),
# lays them out under the plugin data root, installs the plugin, and
# configures Hermes (only stt.* keys touched).
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File install.ps1 [-Model <name>] [-Yes] [-NoConfig] [-NoPlugin] [-DryRun]
#
# Environment overrides:
#   $env:TINYASR_HOME        install root (default: %LOCALAPPDATA%\tinyasr-hermes-stt)
#   $env:TINYASR_ASSET_BASE  native-asset base URL (default: GitHub Releases)
#   $env:TINYASR_MODEL       default model name (same as -Model)
#   $env:HERMES_HOME         Hermes home (default: ~\.hermes)

[CmdletBinding()]
param(
    [string]$Model = "en-ru-uk",
    [switch]$Yes,
    [switch]$NoConfig,
    [switch]$NoPlugin,
    [switch]$DryRun
)

$ErrorActionPreference = "Stop"

# --- Config -----------------------------------------------------------------
$RepoOwner = "siberianlove"
$RepoName  = "tinyasr-hermes-stt"
$ReleaseTag = if ($env:TINYASR_RELEASE_TAG) { $env:TINYASR_RELEASE_TAG } else { "v1.0.0" }
$UpstreamRev = "525b2b7746dc7d08d89227741956cae111c31232"
$UpstreamModelBase = "https://raw.githubusercontent.com/dkaraush/tinyasr/$UpstreamRev/models"

if ($env:TINYASR_MODEL) { $Model = $env:TINYASR_MODEL }
$AssetBase = if ($env:TINYASR_ASSET_BASE) { $env:TINYASR_ASSET_BASE } else {
    "https://github.com/$RepoOwner/$RepoName/releases/download/$ReleaseTag"
}

function Log($msg)  { Write-Host "==> $msg" }
function Die($msg)  { Write-Error "ERROR: $msg"; exit 1 }
function Run([scriptblock]$sb, [string]$desc) {
    if ($DryRun) { Log "DRY-RUN: $desc" } else { & $sb }
}

# --- 0. Platform -------------------------------------------------------------
$ARCH_ID = switch ($env:PROCESSOR_ARCHITECTURE) {
    "AMD64" { "x86_64" }
    "ARM64" { "aarch64" }
    default { Die "unsupported architecture: $env:PROCESSOR_ARCHITECTURE" }
}
$TARGET = "$ARCH_ID-pc-windows-msvc"
$LIB_ASSET = "libtinyasr-$TARGET.dll"
$CLI_ASSET = "tinyasr-hermes-stt-$TARGET.exe"

# --- 1. Paths ----------------------------------------------------------------
if ($env:TINYASR_HOME) {
    $DataRoot = $env:TINYASR_HOME
} else {
    $DataRoot = Join-Path $env:LOCALAPPDATA $RepoName
}
$HermesHome = if ($env:HERMES_HOME) { $env:HERMES_HOME } else { Join-Path $HOME ".hermes" }

Log "Platform : Windows/$ARCH_ID -> $TARGET"
Log "Data root: $DataRoot"
Log "Model    : $Model"
Log "Assets   : $AssetBase"

if (-not $DryRun) {
    New-Item -ItemType Directory -Force -Path (Join-Path $DataRoot "bin")    | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $DataRoot "lib")    | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $DataRoot "models") | Out-Null
}

$Tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("tinyasr-" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $Tmp | Out-Null

function Fetch($url, $dest) {
    if ($DryRun) { return }
    try { Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing }
    catch { Die "could not fetch $url ($_)" }
}

function Verify-File($file, $expected) {
    $actual = (Get-FileHash -Algorithm SHA256 -Path $file).Hash.ToLower()
    if ($actual -ne $expected.ToLower()) {
        Die "SHA-256 mismatch for '$(Split-Path $file -Leaf)': expected $expected, got $actual"
    }
    Log "SHA-256 OK: $(Split-Path $file -Leaf)"
}

# --- 2. Native library + CLI --------------------------------------------------
Log "Downloading release assets ($TARGET)…"
Fetch "$AssetBase/SHA256SUMS" (Join-Path $Tmp "SHA256SUMS")
$sums = @{}
if (-not $DryRun) {
    Get-Content (Join-Path $Tmp "SHA256SUMS") | ForEach-Object {
        if ($_ -match '^([a-fA-F0-9]{64})\s+\*?(.+)$') { $sums[$Matches[2].Trim()] = $Matches[1] }
    }
}

foreach ($asset in @($LIB_ASSET, $CLI_ASSET)) {
    $dest = Join-Path $Tmp $asset
    Fetch "$AssetBase/$asset" $dest
    if (-not $DryRun) {
        if (-not $sums.ContainsKey($asset)) { Die "no checksum for '$asset' in SHA256SUMS — release is malformed" }
        Verify-File $dest $sums[$asset]
    }
}

if (-not $DryRun) {
    Copy-Item (Join-Path $Tmp $LIB_ASSET) (Join-Path $DataRoot "lib\tinyasr.dll") -Force
    Copy-Item (Join-Path $Tmp $CLI_ASSET) (Join-Path $DataRoot "bin\tinyasr-hermes-stt.exe") -Force
    Log "Installed tinyasr.dll + tinyasr-hermes-stt.exe"
}

# --- 3. Models (SHA-256 pinned in pins.txt) -----------------------------------
# pins.txt: local copy when run from a clone; when piped (irm | iex) there
# is no script root, so fetch the pins from the release tag (direct download,
# also in DryRun, so pin checks stay meaningful).
$PinsFile = $null
if ($PSScriptRoot) {
    $localPins = Join-Path $PSScriptRoot "pins.txt"
    if (Test-Path $localPins) { $PinsFile = $localPins }
}
if (-not $PinsFile) {
    $PinsFile = Join-Path $Tmp "pins.txt"
    try {
        Invoke-WebRequest -Uri "https://raw.githubusercontent.com/$RepoOwner/$RepoName/$ReleaseTag/installer/pins.txt" -OutFile $PinsFile -UseBasicParsing
    } catch { Die "could not fetch pins.txt from the $ReleaseTag release ($_)" }
}
$pins = @{}
Get-Content $PinsFile | ForEach-Object {
    if ($_ -match '^([a-fA-F0-9]{64})\s+(\S+)$') { $pins[$Matches[2]] = $Matches[1] }
}

function Install-Model($archive, $outName) {
    $gz = Join-Path $Tmp $archive
    $out = Join-Path $DataRoot "models\$outName"
    if (-not $pins.ContainsKey($archive)) {
        Die "model '$archive' has no SHA-256 pin in pins.txt — refusing to install an unpinned model"
    }
    Log "Downloading model $archive…"
    Fetch "$UpstreamModelBase/$archive" $gz
    if (-not $DryRun) {
        Verify-File $gz $pins[$archive]
        # gunzip via .NET GZipStream
        $in  = [System.IO.File]::OpenRead($gz)
        $outS = [System.IO.File]::Create($out)
        $gzS = New-Object System.IO.Compression.GZipStream($in, [System.IO.Compression.CompressionMode]::Decompress)
        $gzS.CopyTo($outS); $gzS.Dispose(); $outS.Dispose(); $in.Dispose()
        Log "Model OK: $out"
    }
}

Install-Model "$Model.tzf.gz" "$Model.tzf"
Install-Model "silero_vad.onnx.gz" "silero_vad.onnx"

# --- 4. ffmpeg check -----------------------------------------------------------
if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) {
    Log "WARNING: ffmpeg not found. Install with: winget install ffmpeg"
}

# --- 5. Plugin install -----------------------------------------------------------
if (-not $NoPlugin) {
    if (Get-Command hermes -ErrorAction SilentlyContinue) {
        Log "Installing plugin $RepoOwner/$RepoName…"
        Run { hermes plugins install "$RepoOwner/$RepoName" } "hermes plugins install $RepoOwner/$RepoName"
    } else {
        Log "WARNING: 'hermes' CLI not found — install the plugin manually later."
    }
}

# --- 6. Configure Hermes (stt.* only) -----------------------------------------------
if (-not $NoConfig) {
    $configPath = Join-Path $HermesHome "config.yaml"
    if (Test-Path $configPath) {
        $backup = "$configPath.bak-" + (Get-Date -Format "yyyyMMdd-HHmmss")
        Run { Copy-Item $configPath $backup } "backup config to $backup"
    }
    $cliQuoted = "`"$DataRoot\bin\tinyasr-hermes-stt.exe`""
    $cmdTemplate = "$cliQuoted transcribe --input {input_path} --output {output_path} --language {language}"
    # Third element: $true -> pass --force (stt.providers.* is a dynamic registry
    # the config validator doesn't recognize; --force writes the canonical path).
    $cfg = @(
        @("stt.enabled", "true", $false),
        @("stt.provider", "tinyasr-stream", $false),
        @("stt.streaming", "true", $false),
        @("stt.language", "auto", $false),
        @("stt.providers.tinyasr.type", "command", $true),
        @("stt.providers.tinyasr.command", $cmdTemplate, $true),
        @("stt.providers.tinyasr.format", "txt", $true),
        @("stt.providers.tinyasr.language", "auto", $true),
        @("stt.providers.tinyasr.timeout", "300", $true),
        @("stt.providers.tinyasr.normalize", "false", $true)
    )
    Log "Configuring Hermes STT (stt.* keys only)…"
    foreach ($kv in $cfg) {
        if ($kv[2]) {
            Run { hermes config set --force $kv[0] $kv[1] } "hermes config set --force $($kv[0])"
        } else {
            Run { hermes config set $kv[0] $kv[1] } "hermes config set $($kv[0])"
        }
    }
}

# --- 7. Verify ----------------------------------------------------------------------
if (-not $DryRun) {
    Log "Running verification…"
    $checkExe = Join-Path $DataRoot "bin\tinyasr-hermes-stt.exe"
    try { & $checkExe check | Out-Null; Log "Verification OK." }
    catch { Log "WARNING: 'check' failed — try: $checkExe check" }
}

Write-Host @"

Done. Next steps:
  1. Restart the Hermes gateway so the plugin picks up the new config.
  2. Test dictation with the microphone button in Hermes Desktop.
  3. Switch language model later: re-run with -Model <name> (see MODELS.md).
"@