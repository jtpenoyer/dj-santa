#requires -Version 5.1
<#
.SYNOPSIS
    Desk-test helper: fake a "live" leaderboard clip without GitHub or ElevenLabs.

.DESCRIPTION
    Copies an MP3 into the local desk-test live folder (default helper\desktest-live)
    with the structured name <slot>-<UTC time>.mp3 under <event_key>\, and appends an
    entry (slot, event_key, file, size, sha256, created_at, final, example) to that
    folder's manifest.json, exactly like tools/publish_live_clip.py does on GitHub.
    Point the helper at it with config.desktest.json (LiveSource = "local").

.EXAMPLE
    .\Add-TestLiveClip.ps1 -Slot 03
.EXAMPLE
    .\Add-TestLiveClip.ps1 -Slot 15 -Final
.EXAMPLE
    .\Add-TestLiveClip.ps1 -Slot 05 -BadHash      # should be rejected by the helper
.EXAMPLE
    .\Add-TestLiveClip.ps1 -Reset                 # clear the desk-test manifest
#>
param(
    [string]$Slot = '03',
    [string]$Path,
    [string]$EventKey = 'desk-test',
    [string]$LiveDir,
    [switch]$Final,
    [switch]$NotExample,
    [switch]$BadHash,
    [switch]$Reset
)

Set-StrictMode -Version Latest
# Windows PowerShell 5.1 quirk: without this, ConvertTo-Json can write arrays as {"value":[...],"Count":n}.
Remove-TypeData System.Array -ErrorAction SilentlyContinue
$helperDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $LiveDir) { $LiveDir = Join-Path $helperDir 'desktest-live' }
if (-not $Path) { $Path = Join-Path (Join-Path (Split-Path -Parent $helperDir) 'clips') 'leaderboard-example.mp3' }
if (-not (Test-Path -LiteralPath $LiveDir)) { New-Item -ItemType Directory -Path $LiveDir -Force | Out-Null }
$manifestPath = Join-Path $LiveDir 'manifest.json'

if ($Reset) {
    $empty = New-Object psobject -Property @{ event_key = $EventKey; final = $false; live = @() }
    ($empty | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $manifestPath -Encoding UTF8
    Write-Host "Desk-test manifest cleared: $manifestPath"
    exit 0
}
if (-not (Test-Path -LiteralPath $Path)) { Write-Host "MP3 not found: $Path"; exit 1 }

$stamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ')
$safeKey = $EventKey -replace '[^A-Za-z0-9_.-]', '_'
$rel = "{0}/{1}-{2}.mp3" -f $safeKey, $Slot, $stamp
$dest = Join-Path (Join-Path $LiveDir $safeKey) ("{0}-{1}.mp3" -f $Slot, $stamp)
if (-not (Test-Path -LiteralPath (Split-Path -Parent $dest))) { New-Item -ItemType Directory -Path (Split-Path -Parent $dest) -Force | Out-Null }
Copy-Item -LiteralPath $Path -Destination $dest -Force
$sha = (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash.ToLowerInvariant()
if ($BadHash) { $sha = ('0' * 64) }
$size = (Get-Item -LiteralPath $dest).Length

$manifest = $null
if (Test-Path -LiteralPath $manifestPath) {
    try { $manifest = (Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8) | ConvertFrom-Json } catch { $manifest = $null }
}
$entries = @()
if ($null -ne $manifest -and $manifest.PSObject.Properties.Name -contains 'live') { $entries = @($manifest.live) }
$entries += New-Object psobject -Property ([ordered]@{
    slot       = $Slot
    event_key  = $EventKey
    file       = $rel
    size       = $size
    sha256     = $sha
    created_at = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
    final      = [bool]$Final
    example    = -not [bool]$NotExample
})
$anyFinal = [bool]$Final
if ($null -ne $manifest -and $manifest.PSObject.Properties.Name -contains 'final' -and [bool]$manifest.final) { $anyFinal = $true }
$out = New-Object psobject -Property ([ordered]@{ event_key = $EventKey; final = $anyFinal; live = @($entries) })
$tmp = $manifestPath + '.tmp'
($out | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $tmp -Encoding UTF8
Move-Item -LiteralPath $tmp -Destination $manifestPath -Force
Write-Host ("Added live clip slot {0} -> {1} (final={2}, sha256 ok={3})" -f $Slot, $rel, [bool]$Final, (-not $BadHash))
Write-Host "The helper picks it up at its next sync (within SyncIntervalSeconds)."
