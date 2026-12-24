# TinyASR STT installer — Windows (PowerShell)
#
# Downloads the prebuilt native library + CLI (from this project's GitHub
# Releases) and the speech models (from upstream tinyasr, SHA-256 verified),
# lays them out under the plugin data root, installs the plugin, and
# configures Hermes (only stt.* keys touched).
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File install.ps1 [-Model <name>] [-Language <code>] [-Yes] [-NoConfig] [-NoPlugin] [-DryRun]
#
# Model selection priority: -Model > $env:TINYASR_MODEL > interactive prompt
# (console available) > already-installed model > built-in default.
# -Yes skips the interactive prompt.
# Language priority: -Language > $env:TINYASR_LANGUAGE > interactive prompt
# (multi-language models only) > auto default. auto = detect per utterance;
# -Language also accepts a comma-separated subset (e.g. en,de).
#
# Environment overrides:
#   $env:TINYASR_HOME        install root (default: %LOCALAPPDATA%\tinyasr-hermes-stt)
#   $env:TINYASR_ASSET_BASE  native-asset base URL (default: GitHub Releases)
#   $env:TINYASR_MODEL       model name (same as -Model; skips the prompt)
#   $env:TINYASR_LANGUAGE    language code (same as -Language; skips the prompt)
#   $env:HERMES_HOME         Hermes home (default: ~\.hermes)

[CmdletBinding()]
param(
    [string]$Model = "",
    [string]$Language = "",
    [switch]$Yes,
    [switch]$NoConfig,
    [switch]$NoPlugin,
    [switch]$DryRun
)

# -Model/-Language count as explicit only when the user actually passed them;
# the empty defaults mean "not specified" and let the resolution chain below run.
$ModelExplicit = $PSBoundParameters.ContainsKey('Model')
$LanguageExplicit = $PSBoundParameters.ContainsKey('Language')

$ErrorActionPreference = "Stop"

# --- Config -----------------------------------------------------------------
$RepoOwner = "siberianlove"
$RepoName  = "tinyasr-hermes-stt"
$ReleaseTag = if ($env:TINYASR_RELEASE_TAG) { $env:TINYASR_RELEASE_TAG } else { "v1.0.6" }
$UpstreamRev = "b73ffea21edba35461d3d651cb6f12960325fe7a"
$UpstreamModelBase = "https://raw.githubusercontent.com/dkaraush/tinyasr/$UpstreamRev/models"

if (-not $ModelExplicit -and $env:TINYASR_MODEL) { $Model = $env:TINYASR_MODEL; $ModelExplicit = $true }
if (-not $LanguageExplicit -and $env:TINYASR_LANGUAGE) { $Language = $env:TINYASR_LANGUAGE; $LanguageExplicit = $true }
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

$Tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("tinyasr-" + [System.Guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Force -Path $Tmp | Out-Null

# pins.txt: local copy when run from a clone; when piped (irm | iex) there
# is no script root, so fetch the pins from the release tag (direct download,
# also in DryRun, so pin checks stay meaningful). The interactive model list
# below is derived from the same file, so they cannot diverge.
$PinsFile = $null
if ($PSScriptRoot) {
    $localPins = Join-Path $PSScriptRoot "pins.txt"
    if (Test-Path $localPins) { $PinsFile = $localPins }
}
if (-not $PinsFile) {
    $PinsFile = Join-Path $Tmp "pins.txt"
    try {
        Invoke-WebRequest -Uri "https://raw.githubusercontent.com/$RepoOwner/$RepoName/$ReleaseTag/installer/pins.txt" -OutFile $PinsFile -UseBasicParsing
    } catch { Die "could not fetch pins.txt from the $ReleaseTag release ($_)"; }
}
$pins = @{}
Get-Content $PinsFile | ForEach-Object {
    if ($_ -match '^([a-fA-F0-9]{64})\s+(\S+)$') { $pins[$Matches[2]] = $Matches[1] }
}

# --- Model selection -----------------------------------------------------------
# Priority: -Model > $env:TINYASR_MODEL > interactive prompt (console) >
# already-installed model > built-in default. "Installed" mirrors the plugin's
# own resolution: the default model file if present, else the first *.tzf sorted.
function Choose-Model {
    param([string]$InstalledModel, [string]$DefaultModel, [hashtable]$Pins)
    $models = @($Pins.Keys | Where-Object { $_ -like '*.tzf.gz' } | ForEach-Object { $_ -replace '\.tzf\.gz$', '' } | Sort-Object)
    $default = if ($InstalledModel) { $InstalledModel } else { $DefaultModel }
    if ($models.Count -eq 0) { return $default }

    $rows = [Math]::Ceiling($models.Count / 3)
    Write-Host ""
    Write-Host "Available language models ($($models.Count)):"
    Write-Host ""
    for ($i = 0; $i -lt $rows; $i++) {
        $line = "   "
        for ($c = 0; $c -lt 3; $c++) {
            $idx = $c * $rows + $i
            if ($idx -lt $models.Count) { $line += (" {0,2}) {1,-18}" -f ($idx + 1), $models[$idx]) }
        }
        Write-Host $line.TrimEnd()
    }
    Write-Host ""
    if ($InstalledModel) {
        Write-Host "Currently installed: $InstalledModel"
        Write-Host "Enter a number or a model name. Enter = keep installed model."
    } else {
        Write-Host "Currently installed: none"
        Write-Host "Enter a number or a model name. Enter = $DefaultModel (default)."
    }
    while ($true) {
        $answer = $null
        try { $answer = Read-Host "Select language model [$default]" } catch { return $default }
        if ([string]::IsNullOrWhiteSpace($answer)) { return $default }
        $answer = $answer.Trim()
        $n = 0
        if ([int]::TryParse($answer, [ref]$n) -and $n -ge 1 -and $n -le $models.Count) { return $models[$n - 1] }
        $match = $models | Where-Object { $_ -eq $answer }
        if ($match) { return $match }
        Write-Host "Unknown model '$answer' — enter a number from 1-$($models.Count) or a model name."
    }
}

# Get-ModelLanguages <model> — language codes a bundle covers. Bundle names
# are dash-joined ISO codes (en-ru-uk -> en, ru, uk); the zh bundle's CLI
# codes are zh-Hans / zh-Hant (bare zh is rejected by the engine).
function Get-ModelLanguages($model) {
    if ($model -eq "zh") { return @("zh-Hans", "zh-Hant") }
    return @($model -split '-')
}

# Choose-Language <model> — prompts for the language; auto is the default.
function Choose-Language {
    param([string]$Model)
    $langs = @(Get-ModelLanguages $Model)
    Write-Host ""
    Write-Host "Model '$Model' covers $($langs.Count + 1) language options:"
    Write-Host "   1) auto  (detect per utterance — default)"
    for ($i = 0; $i -lt $langs.Count; $i++) { Write-Host ("   {0}) {1}" -f ($i + 2), $langs[$i]) }
    Write-Host ""
    Write-Host "Enter a number or a language code. Enter = auto."
    while ($true) {
        $answer = $null
        try { $answer = Read-Host "Select language [auto]" } catch { return "auto" }
        if ([string]::IsNullOrWhiteSpace($answer)) { return "auto" }
        $answer = $answer.Trim()
        if ($answer -eq "auto") { return "auto" }
        $n = 0
        if ([int]::TryParse($answer, [ref]$n) -and $n -ge 1 -and $n -le $langs.Count + 1) {
            if ($n -eq 1) { return "auto" }
            return $langs[$n - 2]
        }
        if ($langs -contains $answer) { return $answer }
        Write-Host "Unknown language '$answer' — enter a number from 1-$($langs.Count + 1) or a code."
    }
}

$DefaultModel = "en-ru-uk"
$installedModel = ""
$modelsDir = Join-Path $DataRoot "models"
if (Test-Path (Join-Path $modelsDir "$DefaultModel.tzf")) {
    $installedModel = $DefaultModel
} elseif (Test-Path $modelsDir) {
    $existing = @(Get-ChildItem $modelsDir -Filter *.tzf -File -ErrorAction SilentlyContinue | ForEach-Object { $_.BaseName } | Sort-Object)
    if ($existing.Count -gt 0) { $installedModel = $existing[0] }
}

if (-not $ModelExplicit) {
    if (-not $Yes -and [Environment]::UserInteractive) {
        $Model = Choose-Model -InstalledModel $installedModel -DefaultModel $DefaultModel -Pins $pins
    } elseif ($installedModel) {
        $Model = $installedModel
        Log "Keeping installed model: $Model (pass -Model to change)"
    } else {
        $Model = $DefaultModel
    }
}

# Language selection priority: -Language > $env:TINYASR_LANGUAGE > interactive
# prompt (multi-language models only) > auto. Explicit codes are validated
# against the model's coverage.
$DefaultLanguage = "auto"
if (-not $LanguageExplicit) {
    $modelLangs = @(Get-ModelLanguages $Model)
    if (-not $Yes -and [Environment]::UserInteractive -and $modelLangs.Count -gt 1) {
        $Language = Choose-Language -Model $Model
    } else {
        $Language = $DefaultLanguage
    }
}
if ($Language -ne "auto") {
    # Comma-separated subset (e.g. en,de): validate + normalize each code
    # against the model's coverage.
    $cleaned = @()
    foreach ($code in ($Language -split ',')) {
        $code = $code.Trim()
        if (-not $code) { continue }
        if (-not (@(Get-ModelLanguages $Model) -contains $code)) {
            Die "language '$code' is not covered by model '$Model' (available: auto, $((Get-ModelLanguages $Model) -join ', '))"
        }
        $cleaned += $code
    }
    $Language = if ($cleaned.Count) { $cleaned -join ',' } else { "auto" }
}

Log "Platform : Windows/$ARCH_ID -> $TARGET"
Log "Data root: $DataRoot"
Log "Model    : $Model"
Log "Language : $Language"
Log "Assets   : $AssetBase"

if (-not $DryRun) {
    New-Item -ItemType Directory -Force -Path (Join-Path $DataRoot "bin")    | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $DataRoot "lib")    | Out-Null
    New-Item -ItemType Directory -Force -Path (Join-Path $DataRoot "models") | Out-Null
}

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
# Trust model (disclosure): the native lib + CLI are verified against the
# SHA256SUMS published with the same GitHub release — those digests are not
# independently pinned in this repository. Model archives ARE pinned in
# installer/pins.txt (reviewed source). Release assets carry SLSA provenance
# attestations (Rekor-tlogged); see README → Disclosure for verification.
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

# --- 3. Models (SHA-256 pinned in pins.txt — resolved above for model choice) --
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
# tinylid language-ID model: used by the v10 backend to pick a single
# language for auto / multi-language sessions. Harmless on v8 (ignored).
Install-Model "tinylid.bin.gz" "tinylid.bin"

# --- 4. ffmpeg check -----------------------------------------------------------
if (-not (Get-Command ffmpeg -ErrorAction SilentlyContinue)) {
    Log "WARNING: ffmpeg not found. Install with: winget install ffmpeg"
}

# --- 5. Plugin install -----------------------------------------------------------
if (-not $NoPlugin) {
    if (Get-Command hermes -ErrorAction SilentlyContinue) {
        # Resolve the release tag to an immutable commit SHA so the plugin is
        # installed from that exact revision, not the default branch. The
        # commits endpoint dereferences any ref (lightweight or annotated tag).
        $pluginRef = $null
        for ($attempt = 1; $attempt -le 3 -and -not $pluginRef; $attempt++) {
            try {
                $commits = Invoke-RestMethod -Uri "https://api.github.com/repos/$RepoOwner/$RepoName/commits/${ReleaseTag}?per_page=1" -UseBasicParsing
                $pluginRef = $commits[0].sha
            } catch {
                if ($attempt -lt 3) { Start-Sleep -Seconds 2 }
            }
        }
        if ($pluginRef) {
            Log "Installing plugin $RepoOwner/$RepoName at $($pluginRef.Substring(0,12)) (tag $ReleaseTag)…"
            Run { hermes plugins install "$RepoOwner/$RepoName" --ref $pluginRef } "hermes plugins install $RepoOwner/$RepoName --ref $pluginRef"
        } else {
            Log "WARNING: could not resolve tag $ReleaseTag to a commit SHA — plugin NOT installed."
            Log "WARNING: the installer never installs the plugin from an unpinned revision."
            Log "WARNING: install it manually: hermes plugins install $RepoOwner/$RepoName --ref <commit-sha-of-$ReleaseTag>"
        }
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
        @("stt.language", $Language, $false),
        @("stt.providers.tinyasr.type", "command", $true),
        @("stt.providers.tinyasr.command", $cmdTemplate, $true),
        @("stt.providers.tinyasr.format", "txt", $true),
        @("stt.providers.tinyasr.language", $Language, $true),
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
  3. Switch language model later: re-run the installer and pick a model,
     or pass -Model <name> (see MODELS.md).
  4. Change language later: re-run and pick, or pass -Language <code>.
"@