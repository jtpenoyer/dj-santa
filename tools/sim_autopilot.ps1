#requires -Version 5.1
<#
.SYNOPSIS
    Clock-and-player simulation of DJSanta.ps1 (no Windows audio, no GitHub, no credits).

.DESCRIPTION
    Loads the autopilot's functions, stubs the media session and Core Audio volume
    APIs, and runs a whole night on a fake clock. Use it to check run-of-show order,
    duck vs pause, fallback, and the finale. Not a substitute for Jeff's desk test.

.EXAMPLE
    pwsh -NoProfile -File tools/sim_autopilot.ps1
    pwsh -NoProfile -File tools/sim_autopilot.ps1 -Scenario duckpause
#>
param(
    [string]$Scenario = 'normal',
    [int]$SongSec = 220,
    [switch]$NoTimeline,
    [switch]$StuckTitle,
    [switch]$VolumeFails
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$src = Join-Path (Split-Path -Parent $PSScriptRoot) 'helper/DJSanta.ps1'
if (-not (Test-Path -LiteralPath $src)) { throw "helper not found: $src" }
$work = Join-Path ([IO.Path]::GetTempPath()) ("djsim-" + $Scenario)
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force -Path "$work/repo/helper","$work/repo/clips/show","$work/live","$work/cache","$work/logs" | Out-Null
Copy-Item (Join-Path (Split-Path $src) 'run-of-show.json') "$work/repo/helper/"
$ros = Get-Content "$work/repo/helper/run-of-show.json" -Raw | ConvertFrom-Json
# This sim checks the night cadence with generic songs; the opener marker / mid-clip Next and the
# early starts and the pinned breaks are covered by tools/sim_dryrun.ps1 and tools/check_pins.ps1, so strip the trigger here (no Cole in this playlist).
foreach ($it in $ros.items) { foreach ($k in 'trigger', 'skip_next') { if ($it.PSObject.Properties.Name -contains $k) { $it.PSObject.Properties.Remove($k) } } }
$ros | ConvertTo-Json -Depth 8 | Set-Content "$work/repo/helper/run-of-show.json"
foreach ($it in $ros.items) { if ($it.kind -eq 'canned') { $f = Join-Path "$work/repo" $it.file; New-Item -ItemType Directory -Force (Split-Path $f) | Out-Null; Set-Content -Path $f -Value $it.id } }
Set-Content -Path (Join-Path "$work/repo" $ros.finale.signoff.file) -Value 'signoff'
if ($ros.bingo_tails) { foreach ($k in 'first','third') { $f = Join-Path "$work/repo" $ros.bingo_tails.$k; New-Item -ItemType Directory -Force (Split-Path $f) | Out-Null; Set-Content -Path $f -Value 'bingo-tail' } }   # bingo tails (Jeff t324u)
foreach ($sp in $ros.spares) { Set-Content -Path (Join-Path "$work/repo" $sp.file) -Value $sp.file }

@{ LiveSource='local'; LocalLiveDir="$work/live"; CacheDir="$work/cache"; LogDir="$work/logs"
   EventKey='sim'; DryRun=$false; LiveMaxAgeMinutes=100000; AllowExampleLeaderboard=$false
   DuckLevel=0.40; FadeDownMs=40; FadeUpMs=40; PreRollMs=0; TailMs=0
   PinnedBreaks=$false   # generic songs: the pinned song breaks (tools/check_pins.ps1) are not exercised here
   PauseFadeDownMs=20; PauseFadeInMs=20; DuckVoiceVolume=1.0 } | ConvertTo-Json | Set-Content "$work/config.json"

# Load functions and pre-function $script: assignments (skip ones that need MyInvocation).
$ast = [System.Management.Automation.Language.Parser]::ParseFile($src, [ref]$null, [ref]$null)
$seenFn = $false
foreach ($st in $ast.EndBlock.Statements) {
    if ($st -is [System.Management.Automation.Language.FunctionDefinitionAst]) {
        $seenFn = $true
        . ([scriptblock]::Create($st.Extent.Text))
    } elseif (-not $seenFn -and $st -is [System.Management.Automation.Language.AssignmentStatementAst] -and
              $st.Extent.Text -like '$script:*' -and $st.Extent.Text -notmatch 'MyInvocation|HelperDir|RepoRoot') {
        . ([scriptblock]::Create($st.Extent.Text))
    }
}
$script:HelperDir = "$work/repo/helper"
$script:RepoRoot = "$work/repo"
$ResetState = $true

# ---- fake world ----
$script:T0 = [datetime]'2026-12-18T19:00:00'
$script:Now = $script:T0
function Get-Date { param([string]$Format) if ($Format) { return $script:Now.ToString($Format) } return $script:Now }
$script:Song = 1; $script:Pos = 0.0; $script:MStatus = 'Playing'; $script:Played = @()
$script:VolHeld = $false; $script:VolFactor = 1.0; $script:VolOrig = 0.8; $script:DuckFileWrites = 0
function Get-SessionSnapshot {
    $title = "Song $($script:Song)"; if ($StuckTitle) { $title = 'Apple Music' }
    return @{ Present=$true; Status=$script:MStatus; Title=$title; Artist='Artist'; Key="$title|Artist"; HasTimeline=(-not $NoTimeline); PositionSec=$script:Pos; EndSec=[double]$SongSec; Info=$null }
}
function Get-BrowserMediaSession { return New-Object psobject -Property @{ AppId = 'msedge'; Status = $script:MStatus } }
function Pause-BrowserMusic { if ($script:MStatus -eq 'Playing') { $script:MStatus='Paused'; $script:Played += ("{0:hh\:mm\:ss}   [PAUSE]" -f ($script:Now - $script:T0)); return 'session' }; return '' }
function Resume-BrowserMusic { param($How) $script:MStatus='Playing'; $script:Played += ("{0:hh\:mm\:ss}   [RESUME fadeFactor={1:n2}]" -f ($script:Now - $script:T0), $script:VolFactor) }
function Play-Mp3File { param($Path,$Volume) $script:Played += ("{0:hh\:mm\:ss} song{1}@{2:n0}s vol={3:n2} duck={4:n2}  {5}" -f ($script:Now - $script:T0), $script:Song, $script:Pos, $Volume, $script:VolFactor, (Split-Path -Leaf $Path)); $script:Now = $script:Now.AddSeconds(14) }
# Split boards / bed (DJSanta.ps1 opens clips first and plays them with Play-ClipPlayer).
function Open-ClipPlayer { param([string]$Path, [double]$Volume = 1.0) return New-Object psobject -Property @{ Player = $null; Path = $Path; Name = (Split-Path -Leaf $Path); Duration = [TimeSpan]::FromSeconds(14) } }
function Close-ClipPlayer { param($Clip) }
function Play-ClipPlayer { param($Clip, [double]$Volume, [scriptblock]$OnTick, [switch]$NoTail) Play-Mp3File -Path $Clip.Path -Volume $Volume }
function New-BedPlayer { param([string]$Path) $o = [pscustomobject]@{ Volume = 0.0; Position = [TimeSpan]::Zero }; $o | Add-Member ScriptMethod Play { $script:Played += ("{0:hh\:mm\:ss}   [BED on]" -f ($script:Now - $script:T0)) }; $o | Add-Member ScriptMethod Stop { }; $o | Add-Member ScriptMethod Close { }; return $o }
function Invoke-Download { throw 'offline in sim' }
function Save-RemoteFile { throw 'offline in sim' }
function Write-Host { param($Object) }

# Stub Core Audio: make the type look loaded and redirect the real helpers if VolumeFails.
$script:VolumeApiOk = -not $VolumeFails
function Enter-BrowserVolume {
    if ($VolumeFails) { Write-DjLog "  could not hold the browser audio session (sim)"; return $false }
    $script:VolHeld = $true; $script:VolumeHeld = $true; $script:VolFactor = 1.0; $script:DuckFileWrites += 1
    Write-DjLog "  holding browser volume: msedge pid=1 vol=0.8 peak=0.4 active"
    return $true
}
function Invoke-VolumeFade {
    param([double]$FromFactor, [double]$TargetFactor, [int]$Ms, [string]$Label)
    if (-not $script:VolumeHeld) { return }
    $script:VolFactor = $TargetFactor
    $script:Played += ("{0:hh\:mm\:ss}   [FADE {1} -> {2:n2}]" -f ($script:Now - $script:T0), $Label, $TargetFactor)
    if ($Ms -gt 0) { $script:Now = $script:Now.AddMilliseconds($Ms) }
}
function Restore-BrowserVolume {
    param([switch]$Silent)
    if (-not $script:VolumeHeld -and -not $script:VolHeld) { return }
    $script:VolFactor = 1.0; $script:VolumeHeld = $false; $script:VolHeld = $false
    $script:Played += ("{0:hh\:mm\:ss}   [RESTORE volume]" -f ($script:Now - $script:T0))
    if (-not $Silent) { Write-DjLog "  restored the original browser volume." }
}
function Initialize-BrowserVolume { $script:VolumeApiOk = -not $VolumeFails }
function Restore-SavedDuckState { }

function Publish([string]$Slot, [switch]$Final, [string]$Key = 'sim', [switch]$Bad) {
    $clip = Join-Path $work 'x.mp3'; Set-Content $clip ("clip $Slot $script:Now")
    $m = if (Test-Path "$work/live/manifest.json") { Get-Content "$work/live/manifest.json" -Raw | ConvertFrom-Json } else { [pscustomobject]@{ event_key=$Key; final=$false; live=@() } }
    $stamp = $script:Now.ToString('yyyyMMddTHHmmss')
    New-Item -ItemType Directory -Force "$work/live/$Key" | Out-Null
    $rel = "$Key/$Slot-$stamp.mp3"; Copy-Item $clip "$work/live/$rel"
    $sha = (Get-FileHash "$work/live/$rel" -Algorithm SHA256).Hash.ToLower(); if ($Bad) { $sha = '0'*64 }
    $created = ([DateTimeOffset]::UtcNow.AddMinutes(-300) + ($script:Now - $script:T0)).ToString('o')
    $e = [pscustomobject]@{ slot=$Slot; event_key=$Key; file=$rel; size=(Get-Item "$work/live/$rel").Length; sha256=$sha; created_at=$created; final=[bool]$Final; example=$false }
    $m.live = @($m.live) + $e; if ($Final) { $m.final = $true }
    $m | ConvertTo-Json -Depth 5 | Set-Content "$work/live/manifest.json"
    $script:Played += ("{0:hh\:mm\:ss}   [box publishes slot {1}{2}]" -f ($script:Now - $script:T0), $Slot, $(if($Final){' FINAL'}else{''}))
}

$script:Config = Read-Config -Path "$work/config.json"
$script:IsDryRun = $false
$script:LogPath = "$work/logs/sim.log"
$script:StartedAt = $script:Now; $script:LastTrackChangeAt = $script:Now
Read-RunOfShow; Read-State
$script:SessionApiOk = $true; $script:TimelineTypeOk = $true; $script:VolumeApiOk = -not $VolumeFails

$sched = @{}; $finalAt = 200
switch ($Scenario) {
    'normal'    { $sched = @{ 10='03'; 21='05'; 33='07'; 45='09'; 57='11'; 69='13'; 76='14'; 95='OT2'; 108='OT4' }; $finalAt = 120 }
    'missing'   { $sched = @{ 10='03'; 33='07' }; $finalAt = 50 }
    'duckpause' { $sched = @{ 10='03' }; $finalAt = 25 }
    'volfail'   { $sched = @{ 10='03' }; $finalAt = 25; $VolumeFails = $true; $script:VolumeApiOk = $false }
}
$end = $script:T0.AddMinutes(150)
$lastSync = $script:Now; $done = @{}
while ($script:Running -and $script:Now -lt $end) {
    $min = [int][Math]::Floor(($script:Now - $script:T0).TotalMinutes)
    if ($sched.ContainsKey($min) -and -not $done.ContainsKey($min)) {
        $done[$min] = 1; Publish $sched[$min]
    }
    if ($min -ge $finalAt -and -not $done.ContainsKey('F')) { $done['F']=1; Publish '15' -Final }
    if (($script:Now - $lastSync).TotalSeconds -ge 60) { Sync-LiveClips; $lastSync = $script:Now }
    Step-Autopilot
    $script:Now = $script:Now.AddSeconds(0.5)
    if ($script:MStatus -eq 'Playing') { $script:Pos += 0.5; if ($script:Pos -ge $SongSec) { $script:Song++; $script:Pos = 0 } }
}

"=== $Scenario (song ${SongSec}s, timeline=$(-not $NoTimeline), volFail=$VolumeFails) ==="
$script:Played
"--- running=$($script:Running) consumed=$($script:State.consumed -join ',') volHeld=$($script:VolumeHeld) factor=$($script:VolFactor)"
