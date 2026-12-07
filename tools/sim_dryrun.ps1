#requires -Version 5.1
<#
.SYNOPSIS
    Fake-clock simulation of DRY RUN 1 (spots 1-3) through the real DJSanta.ps1 functions.

.DESCRIPTION
    Loads the helper's functions, stubs only the Windows edges (media session, per-app volume,
    MediaPlayer, the clock and Start-Sleep), and plays Jeff's playlist from track 2 with the
    real dry-run run of show (helper/run-of-show.dryrun.json) and real clip lengths.
    Live clips come from a LOCAL fake manifest (no GitHub, no credits).

    Checks: spot 1 only on Nat King Cole (title AND artist), mid-clip Next to Faith Noel and an
    instant restore; spot 2 at the night cadence; spot 3 as a split board with the bed running
    continuously under the lead-in and the live clip; the bed never plays while Apple Music is
    playing and is stopped before every resume; the autopilot stops after spot 3.

.EXAMPLE
    pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario live      # live clip published at Go Live + 7:30
    pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario missing   # no live clip -> lead-in + stand-in
    pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario nostandin # no live clip, no stand-in -> lead-in alone
    pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario late      # clip lands after spot 3 (ignored, logged)
    pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario stale     # clip seen, then a stale manifest copy omits it (still plays)
#>
param(
    [ValidateSet('live', 'missing', 'nostandin', 'late', 'stale')]
    [string]$Scenario = 'live',
    [double]$PublishAtMin = 7.5,
    [double]$SkipLatencySec = 0.6,
    [string]$FakeLiveClip = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoSrc = Split-Path -Parent $PSScriptRoot
$src = Join-Path $repoSrc 'helper/DJSanta.ps1'
$work = Join-Path ([IO.Path]::GetTempPath()) ("djdry-" + $Scenario)
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force -Path "$work/repo/helper/assets", "$work/repo/clips/final", "$work/live", "$work/cache", "$work/logs" | Out-Null
Copy-Item (Join-Path $repoSrc 'helper/run-of-show.dryrun.json') "$work/repo/helper/"
$ros = Get-Content "$work/repo/helper/run-of-show.dryrun.json" -Raw | ConvertFrom-Json

# Real clip lengths (ffprobe on the repo files).
function Probe([string]$rel) {
    $f = Join-Path $repoSrc $rel
    if (-not (Test-Path $f)) { throw "missing $f" }
    return [double]((& ffprobe -v error -show_entries format=duration -of csv=p=0 $f) | Select-Object -First 1)
}
$script:Durations = @{}
$rels = @('clips/final/spot-01-opener.mp3', 'clips/final/spot-02-santa-back.mp3', 'clips/final/spot-03-leadin.mp3', 'clips/evergreen-snowmen.mp3', 'helper/assets/update-bed.mp3')
foreach ($r in $rels) {
    if ($Scenario -eq 'nostandin' -and $r -eq 'clips/evergreen-snowmen.mp3') { continue }
    $dest = Join-Path "$work/repo" $r
    New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
    Copy-Item (Join-Path $repoSrc $r) $dest
    $script:Durations[[IO.Path]::GetFileName($r)] = Probe $r
}
if (-not $FakeLiveClip) { $FakeLiveClip = Join-Path $repoSrc 'clips/raw/spot-03-live-SAMPLE.mp3' }

$cfg = Get-Content (Join-Path $repoSrc 'helper/config.dryrun.json') -Raw | ConvertFrom-Json
$cfg.LiveSource = 'local'
$cfg | Add-Member -Force NoteProperty LocalLiveDir "$work/live"
$cfg | Add-Member -Force NoteProperty CacheDir "$work/cache"
$cfg | Add-Member -Force NoteProperty LogDir "$work/logs"
$cfg | ConvertTo-Json -Depth 5 | Set-Content "$work/config.json"

# Load the helper's functions and pre-function $script: assignments.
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

# ---------------- fake world ----------------
# Jeff's playlist from track 2 (screenshot lengths, seconds).
$script:Playlist = @(
    @{ T = 'Somewhere in My Memory (Chorus & Orchestra Version)'; A = 'John Williams'; L = 63 },
    @{ T = 'The Christmas Song (Merry Christmas to You)'; A = 'Nat King Cole'; L = 192 },
    @{ T = 'Faith Noel'; A = 'Trans-Siberian Orchestra'; L = 272 },
    @{ T = 'We Wish You a Merry Christmas'; A = 'Relient K'; L = 132 },
    @{ T = 'Jingle Bell Rock'; A = 'Bobby Helms'; L = 130 },
    @{ T = 'Run Run Rudolph'; A = 'Kelly Clarkson'; L = 147 },
    @{ T = 'Holly Jolly Christmas'; A = 'Michael Buble'; L = 121 },
    @{ T = 'Deck The Halls'; A = 'Pentatonix'; L = 166 },
    @{ T = 'Santa Claus Is Comin to Town'; A = 'AFROPIANO'; L = 216 },
    @{ T = 'God Rest Ye (feat. Debra Fotheringham)'; A = 'Kaskade'; L = 177 }
)
# Go Live = Jeff presses play on track 2. Anchored ~15 min before the real clock so the helper's
# LiveMaxAgeMinutes check ([DateTimeOffset]::Now) sees realistic clip ages.
$script:T0 = [datetime]::Now.AddMinutes(-15)
$script:Now = $script:T0.AddSeconds(-30)             # helper started 30 s earlier
$script:SongIx = 0; $script:Pos = 0.0; $script:MStatus = 'Paused'
$script:PendingSkipAt = $null
$script:Events = New-Object System.Collections.Generic.List[string]
$script:Violations = New-Object System.Collections.Generic.List[string]
$script:BedPlayers = New-Object System.Collections.Generic.List[object]
$script:VolHeld = $false; $script:VolFactor = 1.0
$script:Published = $false; $script:Staled = $false; $script:SpotFires = @()

function Rel([datetime]$t) { $d = $t - $script:T0; $sign = ''; if ($d.TotalSeconds -lt 0) { $sign = '-'; $d = $d.Negate() }; return ('{0}+{1:mm\:ss\.f}' -f $sign, $d) -replace '^\+', '+' }
function Ev([string]$m) { $script:Events.Add(("{0,-9} {1}" -f (Rel $script:Now), $m)) }
function Get-Date { param([string]$Format) if ($Format) { return $script:Now.ToString($Format) } return $script:Now }
function Bed-Audible { foreach ($p in $script:BedPlayers) { if ($p._playing -and [double]$p.Volume -gt 0.0005) { return $true } }; return $false }
function Bed-Playing { foreach ($p in $script:BedPlayers) { if ($p._playing) { return $true } }; return $false }
function Sim-Advance([double]$sec) {
    $steps = [Math]::Max(1, [int][Math]::Ceiling($sec / 0.05))
    $dt = $sec / $steps
    for ($i = 0; $i -lt $steps; $i++) {
        $script:Now = $script:Now.AddSeconds($dt)
        if ($null -ne $script:PendingSkipAt -and $script:Now -ge $script:PendingSkipAt) {
            $script:PendingSkipAt = $null; $script:SongIx++; $script:Pos = 0.0
            Ev ("[music] Next -> {0} -- {1}" -f $script:Playlist[$script:SongIx].T, $script:Playlist[$script:SongIx].A)
        }
        if ($script:MStatus -eq 'Playing') {
            $script:Pos += $dt
            if ($script:Pos -ge $script:Playlist[$script:SongIx].L) {
                $script:SongIx++; $script:Pos = 0.0
                Ev ("[music] song starts: {0} -- {1}" -f $script:Playlist[$script:SongIx].T, $script:Playlist[$script:SongIx].A)
            }
            if (Bed-Playing) { $script:Violations.Add(("{0} bed player running while Apple Music is Playing" -f (Rel $script:Now))) }
        }
    }
}
function Start-Sleep { param([int]$Milliseconds = 0, [int]$Seconds = 0) Sim-Advance ($Milliseconds / 1000.0 + $Seconds) }
function Get-SessionSnapshot {
    $s = $script:Playlist[$script:SongIx]
    return @{ Present = $true; Status = $script:MStatus; Title = $s.T; Artist = $s.A; Key = ("{0}|{1}" -f $s.T, $s.A); HasTimeline = $false; PositionSec = -1.0; EndSec = -1.0; Info = $null }
}
function Get-BrowserMediaSession { return New-Object psobject -Property @{ AppId = 'chrome'; Status = $script:MStatus } }
function Pause-BrowserMusic { if ($script:MStatus -eq 'Playing') { $script:MStatus = 'Paused'; Ev '[music] PAUSED'; Sim-Advance 0.25; return 'session' }; return '' }
function Resume-BrowserMusic {
    param($How)
    if (Bed-Playing) { $script:Violations.Add(("{0} resume called while the bed is still running" -f (Rel $script:Now))) }
    $script:MStatus = 'Playing'; Ev ("[music] RESUMED (bed running: {0})" -f (Bed-Playing))
}
function Skip-BrowserTrack { $script:PendingSkipAt = $script:Now.AddSeconds($SkipLatencySec); Ev '[music] Next pressed'; return 'session' }
function Enter-BrowserVolume { $script:VolHeld = $true; $script:VolumeHeld = $true; $script:VolFactor = 1.0; return $true }
function Invoke-VolumeFade {
    param([double]$FromFactor, [double]$TargetFactor, [int]$Ms, [string]$Label)
    if (-not $script:VolumeHeld) { return }
    $script:VolFactor = $TargetFactor
    Ev ("[volume] {0} -> {1:n2} over {2} ms" -f $Label, $TargetFactor, $Ms)
    if ($Ms -gt 0) { Sim-Advance ($Ms / 1000.0) }
}
function Restore-BrowserVolume { param([switch]$Silent) $script:VolFactor = 1.0; $script:VolumeHeld = $false; $script:VolHeld = $false }
function Initialize-BrowserVolume { $script:VolumeApiOk = $true }
function Restore-SavedDuckState { }
function Save-RemoteFile { throw 'offline in sim' }
function Write-Host { param($Object) }
function Open-ClipPlayer {
    param([string]$Path, [double]$Volume = 1.0)
    $name = [IO.Path]::GetFileName($Path)
    $d = 0.0
    if ($script:Durations.ContainsKey($name)) { $d = $script:Durations[$name] } else { $d = [double]((& ffprobe -v error -show_entries format=duration -of csv=p=0 $Path) | Select-Object -First 1) }
    Sim-Advance 0.08
    return New-Object psobject -Property @{ Player = $null; Path = $Path; Name = $name; Duration = [TimeSpan]::FromSeconds($d) }
}
function Close-ClipPlayer { param($Clip) }
function Play-ClipPlayer {
    param($Clip, [double]$Volume, [scriptblock]$OnTick, [switch]$NoTail)
    Write-DjLog ("  playing {0} ({1:n2}s) at voice volume {2:n2}" -f $Clip.Name, $Clip.Duration.TotalSeconds, $Volume)
    Ev ("VOICE START {0} ({1:n2}s)  music={2} duck={3:n2} bedAudible={4}" -f $Clip.Name, $Clip.Duration.TotalSeconds, $script:MStatus, $script:VolFactor, (Bed-Audible))
    $pos = 0.0; $len = $Clip.Duration.TotalSeconds
    while ($pos -lt $len -and $script:Running) {
        if ($null -ne $OnTick) { & $OnTick $pos }
        Sim-Advance 0.04; $pos += 0.04
    }
    Ev ("VOICE END   {0}  music={1} bedAudible={2}" -f $Clip.Name, $script:MStatus, (Bed-Audible))
    if (-not $NoTail) { Sim-Advance 0.15 }
}
function Play-Mp3File { param([string]$Path, [double]$Volume) $c = Open-ClipPlayer -Path $Path -Volume $Volume; Play-ClipPlayer -Clip $c -Volume $Volume }
function New-BedPlayer {
    param([string]$Path)
    $o = [pscustomobject]@{ Volume = 0.0; _start = $script:Now; _offset = 0.0; _playing = $false }
    $o | Add-Member ScriptProperty Position { if ($this._playing) { [TimeSpan]::FromSeconds($this._offset + ($script:Now - $this._start).TotalSeconds) } else { [TimeSpan]::FromSeconds($this._offset) } } { param($v) $this._offset = $v.TotalSeconds; $this._start = $script:Now }
    $o | Add-Member ScriptMethod Play { $this._start = $script:Now; $this._playing = $true; Ev ("[bed] player play at {0:n2}s" -f $this._offset) }
    $o | Add-Member ScriptMethod Stop { if ($this._playing) { Ev ("[bed] player stop (vol {0:n3})" -f $this.Volume) }; $this._playing = $false; $this._offset = 0.0 }
    $o | Add-Member ScriptMethod Close { $this._playing = $false }
    Sim-Advance 0.05
    $script:BedPlayers.Add($o)
    return $o
}

function Publish-FakeLive([string]$Slot = '03', [string]$Key = 'clb-dryrun-1') {
    $m = if (Test-Path "$work/live/manifest.json") { Get-Content "$work/live/manifest.json" -Raw | ConvertFrom-Json } else { [pscustomobject]@{ event_key = $Key; final = $false; live = @() } }
    $stamp = $script:Now.ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
    New-Item -ItemType Directory -Force "$work/live/live/$Key" | Out-Null
    $rel = "live/$Key/$Slot-$stamp.mp3"; Copy-Item $FakeLiveClip "$work/live/$rel"
    $sha = (Get-FileHash "$work/live/$rel" -Algorithm SHA256).Hash.ToLower()
    $created = ([DateTimeOffset]$script:Now).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ssZ")
    $e = [pscustomobject]@{ slot = $Slot; event_key = $Key; file = $rel; size = (Get-Item "$work/live/$rel").Length; sha256 = $sha; created_at = $created; final = $false; example = $false }
    $m.live = @($m.live) + $e
    $m | ConvertTo-Json -Depth 5 | Set-Content "$work/live/manifest.json"
    $script:Durations["$Slot-$stamp.mp3"] = [double]((& ffprobe -v error -show_entries format=duration -of csv=p=0 $FakeLiveClip) | Select-Object -First 1)
    Ev ("[box] fake live clip published for slot {0}: {1}" -f $Slot, $rel)
}

$script:Config = Read-Config -Path "$work/config.json"
$script:IsDryRun = $false
$script:LogPath = "$work/logs/sim.log"
$script:StartedAt = $script:Now; $script:LastTrackChangeAt = $script:Now
Read-RunOfShow; Read-State; Sync-MissingCanned
$script:SessionApiOk = $true; $script:TimelineTypeOk = $true; $script:VolumeApiOk = $true

# Wrap Invoke-Spot to record fire times.
$realInvoke = ${function:Invoke-Spot}
function Invoke-Spot { param([string]$Reason) $script:SpotFires += ("{0}  {1} on '{2}'" -f (Rel $script:Now), $Reason, $script:Playlist[$script:SongIx].T); & $realInvoke -Reason $Reason }

$publishAt = $script:T0.AddMinutes($PublishAtMin)
if ($Scenario -eq 'late') { $publishAt = $script:T0.AddMinutes(16) }
$end = $script:T0.AddMinutes(20)
$lastSync = $script:Now
Sync-LiveClips
while ($script:Now -lt $end) {
    if ($script:MStatus -eq 'Paused' -and $script:Now -ge $script:T0 -and $script:SongIx -eq 0 -and $script:Pos -eq 0) { $script:MStatus = 'Playing'; Ev '[jeff] GO LIVE: play pressed on track 2' }
    if (($Scenario -eq 'live' -or $Scenario -eq 'late' -or $Scenario -eq 'stale') -and -not $script:Published -and $script:Now -ge $publishAt) { $script:Published = $true; Publish-FakeLive }
    if ($Scenario -eq 'stale' -and $script:Published -and -not $script:Staled -and $script:Now -ge $publishAt.AddMinutes(2)) {
        $script:Staled = $true
        [pscustomobject]@{ event_key = 'clb-dryrun-1'; final = $false; live = @() } | ConvertTo-Json -Depth 5 | Set-Content "$work/live/manifest.json"
        Ev '[box] manifest copy goes STALE (live list empty, like an old raw CDN copy)'
    }
    if (($script:Now - $lastSync).TotalSeconds -ge [int]$script:Config.SyncIntervalSeconds) { Sync-LiveClips; $lastSync = $script:Now }
    if ($script:Running) { Step-Autopilot }
    elseif (-not $script:Published -and $Scenario -eq 'late') { }
    else { if (-not $script:Published) { break } }
    Sim-Advance 0.5
    if (-not $script:Running -and $script:Published) { break }
}
if (-not $script:Running -and $Scenario -eq 'late') {
    # keep syncing a bit after the stop to show the late clip is only logged
    for ($k = 0; $k -lt 4; $k++) { Sim-Advance 20; Sync-LiveClips }
}

"=== DRY RUN 1 sim: $Scenario (skip latency ${SkipLatencySec}s) ==="
"--- spot fire times (relative to Go Live) ---"
$script:SpotFires
"--- events ---"
$script:Events
"--- helper log (sim) ---"
Get-Content "$work/logs/sim.log" | ForEach-Object { $_ -replace '^\d{4}-\d{2}-\d{2} ', '' }
"--- result ---"
"running=$($script:Running) consumed=$($script:State.consumed -join ',') played_live=$($script:State.played_live -join ',') spots=$($script:State.spots_played)"
if ($script:Violations.Count -gt 0) { "BED/MUSIC VIOLATIONS:"; $script:Violations | Select-Object -First 10 } else { "bed/music overlap violations: 0" }
