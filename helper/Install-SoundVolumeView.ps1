#requires -Version 5.1
<#
.SYNOPSIS
    Download official NirSoft SoundVolumeCommandLine (svcl.exe) as a ducking fallback.

.DESCRIPTION
    Fetches https://www.nirsoft.net/utils/svcl-x64.zip, verifies SHA256 of the zip
    and of the inner svcl.exe, and writes helper\vendor\svcl.exe.

    The autopilot uses svcl only when Core Audio COM cannot hold the Chrome
    session. A fade is a series of:
        svcl.exe /SetVolume "chrome.exe" <percent>
    Official docs: https://www.nirsoft.net/utils/sound_volume_command_line.html

    No ElevenLabs, no music change during this install.
#>
param(
    [string]$DestDir
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$helperDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $DestDir) { $DestDir = Join-Path $helperDir 'vendor' }

$Url = 'https://www.nirsoft.net/utils/svcl-x64.zip'
$ExpectedZipSha256 = '7BA008E9ECE8B3EDA323EF01711E4647EB7F40B28DC25F98B2ED6A738810BFCD'
$ExpectedExeSha256 = '0C4738296D253495BC995DA7B5938E27B306C8F204DC9F7D4D5D455F1D8D3E38'

function Get-Sha256Upper([string]$Path) {
    $hash = Get-FileHash -LiteralPath $Path -Algorithm SHA256
    return $hash.Hash.ToUpperInvariant()
}

if (-not (Test-Path -LiteralPath $DestDir)) {
    New-Item -ItemType Directory -Path $DestDir -Force | Out-Null
}

$zipPath = Join-Path $DestDir 'svcl-x64.zip'
$exePath = Join-Path $DestDir 'svcl.exe'

Write-Host "Downloading official NirSoft SoundVolumeCommandLine (x64)..."
Write-Host "  $Url"

# Prefer TLS 1.2 on Windows PowerShell 5.1.
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch { }

$tmp = $zipPath + '.part'
if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Force }
Invoke-WebRequest -Uri $Url -OutFile $tmp -UseBasicParsing
Move-Item -LiteralPath $tmp -Destination $zipPath -Force

$gotZip = Get-Sha256Upper $zipPath
Write-Host ("  zip SHA256: {0}" -f $gotZip)
if ($gotZip -ne $ExpectedZipSha256) {
    Remove-Item -LiteralPath $zipPath -Force -ErrorAction SilentlyContinue
    Write-Host "SHA256 of the zip does not match the pinned official 1.28 (2026-01-07) hash."
    Write-Host "Expected: $ExpectedZipSha256"
    Write-Host "Got:      $gotZip"
    Write-Host "NirSoft may have published a new build. Confirm the file on"
    Write-Host "  https://www.nirsoft.net/utils/sound_volume_command_line.html"
    Write-Host "then update the pinned hashes in this script and in helper\vendor\README.md."
    exit 1
}

$extract = Join-Path $DestDir '_extract_svcl'
if (Test-Path -LiteralPath $extract) { Remove-Item -LiteralPath $extract -Recurse -Force }
New-Item -ItemType Directory -Path $extract -Force | Out-Null
try {
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    [System.IO.Compression.ZipFile]::ExtractToDirectory($zipPath, $extract)
    $found = Get-ChildItem -LiteralPath $extract -Filter 'svcl.exe' -Recurse | Select-Object -First 1
    if (-not $found) {
        Write-Host "The official zip did not contain svcl.exe."
        exit 1
    }
    $gotExe = Get-Sha256Upper $found.FullName
    Write-Host ("  svcl.exe SHA256: {0}" -f $gotExe)
    if ($gotExe -ne $ExpectedExeSha256) {
        Write-Host "SHA256 of svcl.exe does not match the pinned official hash."
        Write-Host "Expected: $ExpectedExeSha256"
        Write-Host "Got:      $gotExe"
        exit 1
    }
    Copy-Item -LiteralPath $found.FullName -Destination $exePath -Force
} finally {
    if (Test-Path -LiteralPath $extract) { Remove-Item -LiteralPath $extract -Recurse -Force }
    if (Test-Path -LiteralPath $zipPath) { Remove-Item -LiteralPath $zipPath -Force }
}

Write-Host ("Installed {0}" -f $exePath)
Write-Host "The helper will use this if Core Audio COM cannot hold the Chrome session."
Write-Host "Test:  `"$exePath`" /Stdout /GetPercent chrome.exe   (while music plays)"
