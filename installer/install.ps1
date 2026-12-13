# TinyASR STT installer — Windows
#
# Downloads the prebuilt native library + CLI and speech models for this
# machine, lays them out under the plugin data root, installs the plugin,
# and configures Hermes (with a config.yaml backup).
#
# Usage:
#   powershell -ExecutionPolicy Bypass -File install.ps1 [-Model <name>] [-Yes] [-NoConfig]
#
# Status: P1 skeleton. Download URLs, model SHA-256 pins and the config
# merge are filled in during P3/P4 (marked TODO).

param(
    [string]$Model = "en-ru-uk",
    [switch]$Yes,
    [switch]$NoConfig
)

$ErrorActionPreference = "Stop"

# ---------------------------------------------------------------------------
# Config (filled in at P5 when the repo + releases exist)
# ---------------------------------------------------------------------------
$RepoOwner = "siberianlove"          # TODO(P5): real GitHub owner
$RepoName = "tinyasr-hermes-stt"
$ReleaseTag = "v1.0.0"              # TODO(P5): first release tag

# ---------------------------------------------------------------------------
# Paths
# ---------------------------------------------------------------------------
if ($env:TINYASR_HOME) {
    $DataRoot = $env:TINYASR_HOME
} else {
    $DataRoot = Join-Path $env:LOCALAPPDATA "tinyasr-hermes-stt"
}
New-Item -ItemType Directory -Force -Path $DataRoot\bin, $DataRoot\lib, $DataRoot\models | Out-Null

Write-Host "==> Data root: $DataRoot"
Write-Host "==> Model:     $Model"

# ---------------------------------------------------------------------------
# TODO(P2/P3): download native lib (tinyasr.dll) + CLI
# (tinyasr-hermes-stt.exe) from GitHub Releases, verify checksums.
# TODO(P3): download models from upstream tinyasr with SHA-256 verification.
# TODO(P3): hermes plugins install; config.yaml backup + stt.* merge.
# TODO(P4): run "& $DataRoot\bin\tinyasr-hermes-stt.exe check" to verify.
# ---------------------------------------------------------------------------
Write-Error "TODO(P3): installer not implemented yet — see README.md for the manual path"