#requires -Version 5.1
<#
.SYNOPSIS
    Fake-clock simulation of the FULL dry run (helper/run-of-show.dryrun.json, Jeff t246u) through the real DJSanta.ps1 functions.

.DESCRIPTION
    Reuses the Santa-handoff / dry-run sim harness: fake media session, volume, clip players and clock; no network, no credits.
    Uses helper/config.dryrun.json and helper/run-of-show.dryrun.json and copies every clip file those lists reference.
    Starts on Somewhere in My Memory (slot 2) unless -StartAt says otherwise, and runs until the autopilot stops.
    -LiveSlots publishes a fake live clip (the spot 3 live-middle sample) for those live boards, e.g. '03,05,07';
    boards without a live clip should play lead-in + stand-in.
    Checks: every item and stinger in the dry-run list is consumed exactly once, in order; nothing from the first
    unrecorded night item onward plays; stingers/spots start on their pinned songs; the autopilot stops after the last item.

.EXAMPLE
    pwsh -NoProfile -File tools/sim_full_dryrun.ps1
    pwsh -NoProfile -File tools/sim_full_dryrun.ps1 -LiveSlots 03,05,07
#>
param(
    [ValidateSet('night', 'night-restart', 'night-no3', 'night-one', 'night-none', 'dry', 'dry-sim', 'dry-sim-none')]
    [string]$MissScenario = 'night',
    [double]$PollMs = 500
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoSrc = Split-Path -Parent $PSScriptRoot
$src = Join-Path $repoSrc 'helper/DJSanta.ps1'
$HelperPath = ''; $src = Join-Path $repoSrc 'helper/DJSanta.ps1'
$StartAt = 'jw'; $LiveSlots = ''
$work = Join-Path ([IO.Path]::GetTempPath()) ("djmissed-" + $MissScenario + "-" + [guid]::NewGuid().ToString('N').Substring(0, 6))
New-Item -ItemType Directory -Force -Path "$work/repo/helper/assets", "$work/repo/clips/final", "$work/live", "$work/cache", "$work/logs" | Out-Null
$nightCase = $MissScenario -like 'night*'
$listSrc = $(if ($nightCase) { 'helper/run-of-show.json' } else { 'helper/run-of-show.dryrun.json' })
Copy-Item (Join-Path $repoSrc $listSrc) "$work/repo/helper/run-of-show.json"
Copy-Item (Join-Path $repoSrc $listSrc) "$work/repo/helper/run-of-show.dryrun.json"
foreach ($n in 1, 2, 3) {
    $r = "clips/final/missed-update-$n.mp3"
    $take = switch ($MissScenario) { 'night-one' { $n -eq 1 } 'night-none' { $false } 'dry-sim-none' { $false } default { $true } }
    if ($MissScenario -eq 'night-no3' -and $n -eq 3) { $take = $false }
    if ($take -and (Test-Path (Join-Path $repoSrc $r))) { Copy-Item (Join-Path $repoSrc $r) "$work/repo/clips/final/" }
}
Copy-Item (Join-Path $repoSrc 'helper/track-durations.json') "$work/repo/helper/"
function Probe([string]$f) { return [double]((& ffprobe -v error -show_entries format=duration -of csv=p=0 $f) | Select-Object -First 1) }
$script:ClipLen = @{}
$dry = Get-Content (Join-Path $repoSrc $listSrc) -Raw | ConvertFrom-Json
$rels = New-Object System.Collections.Generic.List[string]
foreach ($r in @('clips/evergreen-snowmen.mp3', 'helper/assets/update-bed.mp3')) { $rels.Add($r) }
foreach ($it in @($dry.items)) { foreach ($k in 'file', 'fallback', 'leadin', 'standin', 'sn_a', 'sn_b') { if (($it.PSObject.Properties.Name -contains $k) -and $it.$k) { $rels.Add([string]$it.$k) } } }
foreach ($st in @($dry.stingers)) { if ($st.file) { $rels.Add([string]$st.file) } }
if ($dry.bingo_tails) { foreach ($k in 'first','third') { if ($dry.bingo_tails.$k) { $rels.Add([string]$dry.bingo_tails.$k) } } }   # bingo tails (Jeff t324u)
foreach ($r in ($rels | Select-Object -Unique)) {
    $p = Join-Path $repoSrc $r
    if (-not (Test-Path $p)) { continue }
    $dest = Join-Path "$work/repo" $r
    New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
    Copy-Item $p $dest
    $script:ClipLen[[IO.Path]::GetFileName($r)] = Probe $p
}
$cfgSrc = $(if ($nightCase) { 'helper/config.json' } else { 'helper/config.dryrun.json' })
$cfg = Get-Content (Join-Path $repoSrc $cfgSrc) -Raw | ConvertFrom-Json
if ($nightCase) { $cfg | Add-Member -Force NoteProperty RunOfShowPath 'run-of-show.json' }
$cfg | Add-Member -Force NoteProperty CacheDir "$work/cache"
$cfg | Add-Member -Force NoteProperty LogDir "$work/logs"
$cfg | Add-Member -Force NoteProperty PollIntervalMilliseconds ([int]$PollMs)
$cfg | Add-Member -Force NoteProperty DryRunSimulateMissed ($MissScenario -like 'dry-sim*')
$cfg | ConvertTo-Json -Depth 5 | Set-Content "$work/config.json"
$EventKey = [string]$cfg.EventKey
$StartAt = 'jw'; $LiveSlots = ''; $StartTitle = ''; $StartArtist = ''; $DurationErrorSec = 0.0; $BingoEarly = $false; $DetectLagSec = 0.6; $StepCostMs = 60; $SyncCostSec = 0.5; $PauseLatencySec = 0.12; $SkipLatencySec = 0.6; $Timeline = 'none'; $ShortClip = ''; $Missing = $false; $PS51Json = $false; $DropSlots = ''; $HelperPath = ''
$StartAt = 'jw'; $LiveSlots = ''; $StartTitle = ''; $StartArtist = ''
$Scenario = 'live'; $DropSlots = ''; $PS51Json = $false; $Missing = $false; $HelperPath = ''; $ShortClip = ''; $Timeline = 'none'; $StepCostMs = 60; $SyncCostSec = 0.5; $PauseLatencySec = 0.12; $SkipLatencySec = 0.6
$NewSession = $false; $NewSessionOtherDevice = $false; $NoVolume = $false; $SilentClip = ''; $ShortClip = ''
$CoarseTickSec = 0; $UseTimeline = $false; $SplitPauseAt = 'before'
$ast = [System.Management.Automation.Language.Parser]::ParseFile($src, [ref]$null, [ref]$null)
$seenFn = $false
foreach ($st in $ast.EndBlock.Statements) {
    if ($st -is [System.Management.Automation.Language.FunctionDefinitionAst]) {
        $seenFn = $true
        . ([scriptblock]::Create($st.Extent.Text))
    } elseif ($st -is [System.Management.Automation.Language.AssignmentStatementAst] -and
              $st.Extent.Text -like '$script:*' -and $st.Extent.Text -notmatch 'MyInvocation|HelperDir|RepoRoot|\$script:Config\s*=|LogPath\s*=') {
        if (-not $seenFn -or $st.Extent.Text -like '$script:TelemetryWorkerScript*') { . ([scriptblock]::Create($st.Extent.Text)) }
    }
}
$script:HelperDir = "$work/repo/helper"
if ($PS51Json) {
    # Windows PowerShell 5.1 sends a top-level JSON array down the pipeline as ONE object (no unrolling).
    function ConvertFrom-Json {
        param([Parameter(ValueFromPipeline = $true)][string]$InputObject)
        process {
            if ($InputObject.TrimStart().StartsWith('[')) { $o = @(Microsoft.PowerShell.Utility\ConvertFrom-Json -InputObject $InputObject); Write-Output -NoEnumerate $o }
            else { Microsoft.PowerShell.Utility\ConvertFrom-Json -InputObject $InputObject }
        }
    }
}

$script:RepoRoot = "$work/repo"
$ResetState = $true
# ---------------- fake world ----------------
# Jeff's playlist as Apple Music shows it (catalog titles/artists), lengths from the duration table
# (+ DurationErrorSec, to test a table that is a bit off).
$tbl = (Get-Content (Join-Path $repoSrc 'helper/track-durations.json') -Raw | ConvertFrom-Json).tracks
$script:Playlist = @()
$dropList = @($DropSlots.Split(',') | Where-Object { $_ } | ForEach-Object { [int]$_ })
foreach ($t in @($tbl | Select-Object -First 36)) {
    if ($dropList -contains [int]$t.slot) { continue }
    $title = if ($t.PSObject.Properties.Name -contains 'catalog_title') { $t.catalog_title } else { $t.title }
    $artist = if ($t.PSObject.Properties.Name -contains 'catalog_artist') { $t.catalog_artist } else { $t.artist }
    $script:Playlist += @{ T = $title; A = $artist; L = [double]$t.seconds + $DurationErrorSec }
}
$startIx = @{ faithhill = 0; jw = 1; cole = 2 }[$StartAt]
$script:T0 = [datetime]::Now.AddMinutes(-30)             # Go Live; ~30 min before the real clock (clip age checks)
$script:Now = $script:T0.AddSeconds(-30)                 # helper started 30 s earlier
$script:SongIx = $startIx; $script:Pos = 0.0; $script:MStatus = 'Paused'
$script:SongStartAt = @{}
$script:NoLag = @{}
$script:SongAudible = @{}; $script:Blips = @()
$script:PendingSkipAt = $null
$script:ExtraAudible = 0.0
$script:BedUnderMusic = 0.0
$script:Events = New-Object System.Collections.Generic.List[string]
$script:SnBedTrack = $true; $script:SnBedSamples = New-Object System.Collections.Generic.List[object]
$script:Violations = New-Object System.Collections.Generic.List[string]
$script:BedPlayers = New-Object System.Collections.Generic.List[object]
$script:VolHeld = $false; $script:VolFactor = 1.0
$script:Published = $false; $script:SpotFires = @()
$script:SupaRows = @(); $script:SupaDown = ($Scenario -eq 'supadown'); $script:HttpLog = @{}

function Rel([datetime]$t) { $d = $t - $script:T0; $sign = ''; if ($d.TotalSeconds -lt 0) { $sign = '-'; $d = $d.Negate() }; return ('{0}+{1:mm\:ss\.f}' -f $sign, $d) -replace '^\+', '+' }
function Ev([string]$m) { $script:Events.Add(("{0,-9} {1}" -f (Rel $script:Now), $m)) }
function Get-Date { param([string]$Format) if ($Format) { return $script:Now.ToString($Format) } return $script:Now }
function Bed-Audible { foreach ($p in $script:BedPlayers) { if ($p._playing -and [double]$p.Volume -gt 0.0005) { return $true } }; return $false }
function Bed-Playing { foreach ($p in $script:BedPlayers) { if ($p._playing) { return $true } }; return $false }
function Bed-Level { $m = 0.0; foreach ($p in $script:BedPlayers) { if ($p._playing -and [double]$p.Volume -gt $m) { $m = [double]$p.Volume } }; return $m }
function Bed-Target { return [double]$script:Config.Volume * [Math]::Pow(10.0, [double]$script:Config.UpdateBedGainDb / 20.0) }
function Song-Started { $script:SongStartAt[$script:SongIx] = $script:Now }
function Sim-Advance([double]$sec) {
    $steps = [Math]::Max(1, [int][Math]::Ceiling($sec / 0.05))
    $dt = $sec / $steps
    for ($i = 0; $i -lt $steps; $i++) {
        $script:Now = $script:Now.AddSeconds($dt)
        if ($null -ne $script:PendingSkipAt -and $script:Now -ge $script:PendingSkipAt) {
            $script:PendingSkipAt = $null; $script:SongIx++; $script:Pos = 0.0; Song-Started; $script:NoLag[$script:SongIx] = $true
            Ev ("[music] Next -> {0} -- {1}" -f $script:Playlist[$script:SongIx].T, $script:Playlist[$script:SongIx].A)
        }
        if ($script:MStatus -eq 'Playing') {
            $script:Pos += $dt
            if ($script:Pos -ge $script:Playlist[$script:SongIx].L) {
                $script:SongIx++; $script:Pos = 0.0; Song-Started
                Ev ("[music] song starts: {0} -- {1}" -f $script:Playlist[$script:SongIx].T, $script:Playlist[$script:SongIx].A)
            }
            $script:SongAudible[$script:SongIx] = $dt * $script:VolFactor + $(if ($script:SongAudible.ContainsKey($script:SongIx)) { $script:SongAudible[$script:SongIx] } else { 0.0 })
            if ($null -ne $script:SpotWatch -and ($NewSession -or $NewSessionOtherDevice) -and -not $script:NewSessionAdded -and $script:SongStartAt.ContainsKey($script:SongIx) -and
                ($script:Now - $script:SongStartAt[$script:SongIx]).TotalSeconds -ge 0.5 -and $script:Playlist[$script:SongIx].T -like 'Jingle Bell Rock*') {
                $script:NewSessionAdded = $true
                if ($NewSession) { $script:FakeSessions += @{ Id = 'chrome#77'; App = 'chrome'; Dev = 'Sim Speakers'; Vol = 1.0; Orig = 1.0; Held = $false; Active = $true } }
                else { $script:FakeSessions += @{ Id = 'discord#9'; App = 'discord'; Dev = 'Other Speakers'; Vol = 1.0; Orig = 1.0; Held = $false; Active = $true } }
                Ev ("[sessions] NEW session appeared: {0}" -f $script:FakeSessions[-1].Id)
            }
            if ($script:SnBedTrack) { $script:SnBedSamples.Add(@(($script:Now - $script:T0).TotalSeconds, $script:SongIx, $script:Pos, $script:MStatus, [double](Bed-Level), [double]$script:VolFactor, [bool](Bed-Playing))) }
            foreach ($x in $script:FakeSessions) {
                if ($x.Id -ne 'chrome#2' -and $x.App -eq 'chrome') { $script:ExtraAudible += $dt * $x.Vol }
            }
            if (Bed-Playing) {
                # Dry run 5 (Jeff t193u): the bed may run under the DUCKED outgoing song (split board early start) and during the
                # end crossfade (bed out while music fades in). A violation is the bed audible while the music is near full level.
                if ($script:VolFactor -gt 0.9 -and (Bed-Level) -gt 0.5 * (Bed-Target)) {
                    $script:Violations.Add(("{0} bed audible while Apple Music plays at {1:n2}" -f (Rel $script:Now), $script:VolFactor))
                } else { $script:BedUnderMusic = $script:BedUnderMusic + $dt }
            }
        }
    }
}
function Start-Sleep { param([int]$Milliseconds = 0, [int]$Seconds = 0) Sim-Advance ($Milliseconds / 1000.0 + $Seconds) }
function Get-SessionSnapshot {
    Sim-Advance ($StepCostMs / 1000.0)
    $ix = $script:SongIx
    # The media session shows the NEW title only DetectLagSec after the audio changed (never during a pause).
    if ($ix -gt 0 -and $script:Pos -lt $DetectLagSec -and $script:MStatus -eq 'Playing' -and $script:SongStartAt.ContainsKey($ix) -and -not $script:NoLag.ContainsKey($ix)) { $ix = $ix - 1 }
    $s = $script:Playlist[$ix]
    $hasTl = $false; $pos = -1.0; $endS = -1.0
    if ($Timeline -ne 'none') { $hasTl = $true; $endS = $s.L; if ($Timeline -eq 'good') { $pos = if ($ix -eq $script:SongIx) { $script:Pos } else { $s.L } } else { $pos = 0.5 } }
    return @{ Present = $true; Status = $script:MStatus; Title = $s.T; Artist = $s.A; Key = ("{0}|{1}" -f $s.T, $s.A); HasTimeline = $hasTl; PositionSec = $pos; EndSec = $endS; Info = $null }
}
function Get-BrowserMediaSession { return New-Object psobject -Property @{ AppId = 'chrome'; Status = $script:MStatus } }
function Pause-BrowserMusic {
    if ($script:MStatus -eq 'Playing') {
        Sim-Advance $PauseLatencySec
        $script:MStatus = 'Paused'
        $blip = 0.0
        if ($script:Pos -lt 10.0 -and $script:SongAudible.ContainsKey($script:SongIx)) { $blip = $script:SongAudible[$script:SongIx] }
        Ev ("[music] PAUSED ({0:n1}s left in '{1}'; per-app volume {2:n2}; audible new-song audio before the pause: {3:n2} s)" -f ($script:Playlist[$script:SongIx].L - $script:Pos), $script:Playlist[$script:SongIx].T, $script:VolFactor, $blip)
        $script:Blips += $blip
        Sim-Advance 0.25; return 'session'
    }
    return ''
}
function Resume-BrowserMusic {
    param($How)
    $script:MStatus = 'Playing'; Ev ("[music] RESUMED (bed running: {0})" -f (Bed-Playing))
}
function Skip-BrowserTrack { $script:PendingSkipAt = $script:Now.AddSeconds($SkipLatencySec); Ev '[music] Next pressed'; return 'session' }
function Enter-BrowserVolume { if ($NoVolume) { return $false }; if (-not $script:VolumeHeld) { $script:VolFactor = 1.0 }; $script:VolHeld = $true; $script:VolumeHeld = $true; return $true }
function Invoke-VolumeFade {
    param([double]$FromFactor, [double]$TargetFactor, [int]$Ms, [string]$Label)
    if (-not $script:VolumeHeld) { return }
    Ev ("[volume] {0} -> {1:n2} over {2} ms" -f $Label, $TargetFactor, $Ms)
    if ($Ms -le 0 -or $FromFactor -eq $TargetFactor) { $script:VolFactor = $TargetFactor; return }
    $steps = [int][Math]::Ceiling($Ms / 40.0)
    for ($i = 1; $i -le $steps; $i++) {
        $u = $i / $steps; $e = $u * $u * (3.0 - 2.0 * $u)
        $script:VolFactor = $FromFactor + ($TargetFactor - $FromFactor) * $e
        if ($i -lt $steps) { Sim-Advance 0.04 }
    }
    $script:VolFactor = $TargetFactor
}
function Restore-BrowserVolume { param([switch]$Silent) $script:VolFactor = 1.0; $script:VolumeHeld = $false; $script:VolHeld = $false; Restore-FakeSessions }
function Initialize-BrowserVolume { $script:VolumeApiOk = $true }
function Restore-SavedDuckState { }
function Write-Host { param($Object) }
# Telemetry: queue only (no background runspace in the sim); rows are counted at the end.
function Start-TelemetryWorker { $script:TelemetryQueue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'; $script:TelemetryStats = @{ Sent = 0; Failed = 0; Dropped = 0; LastError = '' } }
function Stop-TelemetryWorker { }
# HTTP: fake Supabase REST, fake raw URLs, GitHub API rate-limited (403), raw manifest from a local file.
function Invoke-HttpGet {
    param([string]$Url, [string]$Accept = '*/*', [string]$ETag = '', [string]$OutFile = '', [hashtable]$Headers = $null, [int]$TimeoutMs = 20000)
    $kind = 'other'
    if ($Url -like '*/rest/v1/dj_live_clips*') { $kind = 'supabase' } elseif ($Url -like 'https://api.github.com/*') { $kind = 'api' } elseif ($Url -like '*manifest.json*') { $kind = 'rawmanifest' } elseif ($Url -like 'https://raw.githubusercontent.com/jtpenoyer/dj-santa/main/live/*') { $kind = 'rawclip' }
    $script:HttpLog[$kind] = 1 + $(if ($script:HttpLog.ContainsKey($kind)) { $script:HttpLog[$kind] } else { 0 })
    switch ($kind) {
        'supabase' {
            if ($script:SupaDown) { throw (New-Object System.Exception ("HTTP 503 for {0}" -f $Url)) }
            if (-not $Headers -or -not $Headers.ContainsKey('apikey')) { throw 'no apikey header' }
            $sorted = @($script:SupaRows | Sort-Object { $_.created_at } -Descending)
            return @{ Status = 200; ETag = ''; Text = (ConvertTo-Json -InputObject @($sorted) -Depth 5) }
        }
        'api' { throw (New-Object System.Exception ("HTTP 403 for {0}" -f $Url)) }
        'rawmanifest' {
            $p = "$work/live/manifest.json"
            $txt = if (Test-Path $p) { Get-Content $p -Raw } else { '{"event_key":"' + $EventKey + '","final":false,"live":[]}' }
            return @{ Status = 200; ETag = ''; Text = $txt }
        }
        'rawclip' {
            $rel = $Url.Substring('https://raw.githubusercontent.com/jtpenoyer/dj-santa/main/'.Length)
            Copy-Item "$work/live/$rel" $OutFile -Force
            return @{ Status = 200; ETag = ''; Text = $null }
        }
        default { throw "offline in sim: $Url" }
    }
}
# Audio diagnostics: the real helper functions run; only the Core Audio edges are faked.
function Test-AudioDiagReady { return $true }
function Invoke-OwnMeterOpen { return "own session powershell pid=1 Active volume=1 muted=no meter=ok device='Sim Speakers' (default multimedia)" }
function Get-OwnMeterPeak { if ($script:CurClipName -and $SilentClip -and $script:CurClipName -eq $SilentClip) { return 0.0 } return 0.31 }
function Close-OwnMeter { }
function Invoke-OwnRepair { return 'nothing to change' }
function Get-HeldNowText { return ("chrome pid=2 original=1 now={0:n2}" -f $script:VolFactor) }
function Get-SessionsBriefText { return "chrome#2[HELD] Active peak=0.4 vol=0.4 dev='Sim Speakers' | powershell#1[HELPER] Active peak=0.3 vol=1 dev='Sim Speakers'" }
function Get-DefaultOutputName { return 'Sim Speakers' }
# Mid-spot session adoption (scenario B): fake render sessions. chrome#2 is held from the spot start.
$script:FakeSessions = @(@{ Id = 'chrome#2'; App = 'chrome'; Dev = 'Sim Speakers'; Vol = 1.0; Orig = 1.0; Held = $false; Active = $true; Base = $true })
$script:NewSessionAdded = $false; $script:AdoptLog = @()
function Sync-FakeHeld { foreach ($x in $script:FakeSessions) { if ($x.Held) { $x.Vol = $x.Orig * $script:VolFactor } } }
function Get-HeldFactor { Sync-FakeHeld; foreach ($x in $script:FakeSessions) { if ($x.Held -and $x.Id -eq 'chrome#2') { return $x.Vol / $x.Orig } }; return [double]$script:VolFactor }
function Invoke-AdoptMusicSessions {
    param([double]$Factor)
    Sync-FakeHeld
    foreach ($x in $script:FakeSessions) { if ($x.ContainsKey("Base") -and $script:VolumeHeld) { $x.Held = $true } }
    $heldDevs = @($script:FakeSessions | Where-Object { $_.Held } | ForEach-Object { $_.Dev })
    $out = @()
    foreach ($x in $script:FakeSessions) {
        if ($x.Held -or -not $x.Active) { continue }
        $browser = ($x.App -eq 'chrome')
        if (-not $browser) { continue }                                   # only browser/music sessions
        if ($heldDevs -notcontains $x.Dev -and -not $browser) { continue }
        $x.Orig = $x.Vol
        $x.Vol = $x.Orig * $Factor
        $x.Held = $true
        $out += ("{0} on '{1}' original={2:n2} -> {3:n2}" -f $x.Id, $x.Dev, $x.Orig, $x.Vol)
    }
    if ($out.Count) { $script:AdoptLog += ($out -join ' | '); Ev ("[sessions] adopted: {0} (level {1:n2})" -f ($out -join ' | '), $Factor) }
    return ($out -join ' | ')
}
function Restore-FakeSessions { foreach ($x in $script:FakeSessions) { if ($x.Held) { $x.Vol = $x.Orig; $x.Held = $false } } }
function Open-ClipPlayer {
    param([string]$Path, [double]$Volume = 1.0)
    Write-DjLog ("  " + (Get-ClipFileInfoText $Path))
    $name = [IO.Path]::GetFileName($Path)
    $d = 0.0
    if ($script:ClipLen.ContainsKey($name)) { $d = $script:ClipLen[$name] } else { $d = Probe $Path }
    Sim-Advance 0.08
    return New-Object psobject -Property @{ Player = $null; Path = $Path; Name = $name; Duration = [TimeSpan]::FromSeconds($d) }
}
function Close-ClipPlayer { param($Clip) }
function Play-ClipPlayer {
    param($Clip, [double]$Volume, [scriptblock]$OnTick, [switch]$NoTail)
    Write-DjLog ("  playing {0} ({1:n2}s) at voice volume {2:n2}" -f $Clip.Name, $Clip.Duration.TotalSeconds, $Volume)
    Ev ("VOICE START {0} ({1:n2}s)  music={2} duck={3:n2} bedAudible={4}  [{5:n1}s left in '{6}']" -f $Clip.Name, $Clip.Duration.TotalSeconds, $script:MStatus, $script:VolFactor, (Bed-Audible), ($script:Playlist[$script:SongIx].L - $script:Pos), $script:Playlist[$script:SongIx].T)
    $len = $Clip.Duration.TotalSeconds; $clipStart = $script:Now; $pos = 0.0
    $script:CurClipName = $Clip.Name
    if ($ShortClip -and $Clip.Name -eq $ShortClip) { $len = [Math]::Max(1.0, $len - 3.0) }
    $probe = New-ClipAudioProbe -Clip $Clip -Volume $Volume
    while ($pos -lt $len -and $script:Running) {
        Update-ClipAudioProbe -Probe $probe -Pos $pos
        if ($null -ne $OnTick) { & $OnTick $pos }
        Sim-Advance 0.04; $pos = ($script:Now - $clipStart).TotalSeconds   # wall clock: a slow tick does not stretch the clip
    }
    Complete-ClipAudioProbe -Probe $probe -Pos $pos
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



$script:Config = Read-Config -Path "$work/config.json"
$script:IsDryRun = $false
$script:LogPath = "$work/logs/sim.log"
$script:StartedAt = $script:Now; $script:LastTrackChangeAt = $script:Now
Read-RunOfShow; Read-State; Sync-MissingCanned; Read-TrackDurations
if (-not (Initialize-StartSong)) { "START SONG ERROR (see log):"; Get-Content "$work/logs/sim.log" | Select-Object -Last 8; exit 2 }
Start-TelemetryWorker
$script:SessionApiOk = $true; $script:TimelineTypeOk = $true; $script:VolumeApiOk = $true

$FakeLiveClip = Join-Path $repoSrc 'clips/raw/spot-03-live-SAMPLE.mp3'
function Publish-FakeLive([string]$Slot = '03') {
    # What tools/publish_live_clip.py does: git file + manifest entry (fallback), then the Supabase row.
    $m = if (Test-Path "$work/live/manifest.json") { Get-Content "$work/live/manifest.json" -Raw | ConvertFrom-Json } else { [pscustomobject]@{ event_key = $EventKey; final = $false; live = @() } }
    $stamp = $script:Now.ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
    New-Item -ItemType Directory -Force "$work/live/live/$EventKey" | Out-Null
    $rel = "live/$EventKey/$Slot-$stamp.mp3"; Copy-Item $FakeLiveClip "$work/live/$rel"
    $sha = (Get-FileHash "$work/live/$rel" -Algorithm SHA256).Hash.ToLower()
    $size = (Get-Item "$work/live/$rel").Length
    $created = ([DateTimeOffset]::Now).ToUniversalTime()   # real clock: the helper checks clip age against the real clock.ToString("yyyy-MM-ddTHH:mm:ss.fffZ")
    $e = [pscustomobject]@{ slot = $Slot; event_key = $EventKey; file = $rel; size = $size; sha256 = $sha; created_at = $created; final = $false; example = $false }
    $m.live = @($m.live) + $e
    $m | ConvertTo-Json -Depth 5 | Set-Content "$work/live/manifest.json"
    $script:SupaRows += [pscustomobject]@{ id = $script:SupaRows.Count + 1; event_key = $EventKey; slot = $Slot; url = "https://raw.githubusercontent.com/jtpenoyer/dj-santa/main/$rel"; sha256 = $sha; size_bytes = $size; duration_s = 20.0; created_at = $created }
    $script:ClipLen["$Slot-$stamp.mp3"] = Probe $FakeLiveClip
    Ev ("[box] fake live clip published for slot {0}: {1} (Supabase row + manifest)" -f $Slot, $rel)
}


$script:Voice = New-Object System.Collections.Generic.List[object]
$realPlay = ${function:Play-ClipPlayer}
function Play-ClipPlayer {
    param($Clip, [double]$Volume, [scriptblock]$OnTick, [switch]$NoTail)
    $s = $script:Playlist[$script:SongIx]
    $script:Voice.Add([pscustomobject]@{ Kind = 'start'; At = $script:Now; Name = $Clip.Name; Ix = $script:SongIx; Song = $s.T; Pos = $script:Pos; Left = $s.L - $script:Pos; Duck = $script:VolFactor; Music = $script:MStatus })
    if ($NoTail) { & $realPlay -Clip $Clip -Volume $Volume -OnTick $OnTick -NoTail } else { & $realPlay -Clip $Clip -Volume $Volume -OnTick $OnTick }
    $s = $script:Playlist[$script:SongIx]
    $script:Voice.Add([pscustomobject]@{ Kind = 'end'; At = $script:Now; Name = $Clip.Name; Ix = $script:SongIx; Song = $s.T; Pos = $script:Pos; Left = $s.L - $script:Pos; Duck = $script:VolFactor; Music = $script:MStatus })
}
function Test-QuitKey { }
$script:LoopLastSync = $script:Now; $script:LoopLastStatus = $script:Now
$hasLoopFn = [bool](Get-Command Invoke-LoopIteration -ErrorAction SilentlyContinue)
$liveList = @($LiveSlots.Split(',') | Where-Object { $_ } | ForEach-Object { $_.Trim() })
# Each live clip is published shortly before its own board (a newer later-slot clip would supersede earlier ones).
$publishSong = @{ '03' = 'Run Run Rudolph*'; '05' = 'I Saw Three Ships*'; '07' = 'All I Want For Christmas*'; '09' = 'NUTCRACKER MARCH*'; '11' = 'Here Comes Santa Claus*' }
if ($BingoEarly) { $liveList += 'next'; $publishSong['next'] = "It's The Most Wonderful*" }
$publishedSlots = @{}
Sync-LiveClips
$end = $script:T0.AddMinutes(150)
while ($script:Now -lt $end) {
    if ($script:MStatus -eq 'Paused' -and $script:Now -ge $script:T0 -and $script:SongIx -eq $startIx -and $script:Pos -eq 0) { $script:MStatus = 'Playing'; Song-Started; $script:NoLag[$startIx] = $true; Ev ("[jeff] GO LIVE: play pressed on {0}" -f $script:Playlist[$startIx].T) }
    if ($script:Running) {
        if ($hasLoopFn) { Invoke-LoopIteration } else { Step-Autopilot; Sim-Advance ($PollMs / 1000.0) }
    } else { break }
    if ($script:SongIx -ge ($script:Playlist.Count - 1)) { break }
    foreach ($sl in $liveList) {
        if (-not $publishedSlots.ContainsKey($sl) -and $publishSong.ContainsKey($sl) -and $script:Playlist[$script:SongIx].T -like $publishSong[$sl] -and $script:Pos -ge 30) { Publish-FakeLive $sl; $publishedSlots[$sl] = $true }
    }
}
$stoppedAt = $script:Now

# ---- results ----
$fails = New-Object System.Collections.Generic.List[string]
"=== Missed-update stand-in sim (Jeff t349u/t352u): scenario $MissScenario; list $listSrc ==="
$starts = @($script:Voice | Where-Object { $_.Kind -eq 'start' })
foreach ($v in $starts) { "  {0} {1,-32} on '{2}' music {3}" -f (Rel $v.At), $v.Name, $v.Song, $v.Music }
$log = @(Get-Content "$work/logs/sim.log")
$log | Where-Object { $_ -match 'NO LIVE CLIP|missed-update|Resumed saved|stand-in' } | ForEach-Object { '  log: ' + ($_ -replace '^\S+ \S+ ', '') }
$lead = @($starts | Where-Object { $_.Name -match '^spot-\d\d-leadin\.mp3$' })
"  boards (lead-ins) played: $($lead.Count)"
$seq = @()
for ($i = 0; $i -lt $starts.Count; $i++) {
    if ($starts[$i].Name -match '^spot-(\d\d)-leadin\.mp3$') {
        $nxt = $(if ($i + 1 -lt $starts.Count) { $starts[$i + 1] } else { $null })
        $after = $(if ($null -ne $nxt -and $nxt.Name -notmatch 'leadin|stinger|^spot-|^sn-|^santa|^\d\d-') { $nxt.Name } else { '(lead-in alone)' })
        $bed = $(if ($null -ne $nxt -and $after -ne '(lead-in alone)') { $nxt.Music } else { '' })
        $seq += [pscustomobject]@{ Board = $Matches[1]; After = $after; Music = $bed }
    }
}
foreach ($x in $seq) { "  board {0}: then {1} (music {2})" -f $x.Board, $x.After, $x.Music }
$got = @($seq | ForEach-Object { $_.After })
$want = switch ($MissScenario) {
    # Jeff t355u order: 1, 3, 2, 1, ...
    'night'         { @('missed-update-1.mp3', 'missed-update-3.mp3', 'missed-update-2.mp3', 'missed-update-1.mp3', 'missed-update-3.mp3', 'missed-update-2.mp3', 'missed-update-1.mp3') }
    'night-restart' { @('missed-update-1.mp3', 'missed-update-3.mp3', 'missed-update-2.mp3', 'missed-update-1.mp3', 'missed-update-3.mp3', 'missed-update-2.mp3', 'missed-update-1.mp3') }
    'night-no3'     { @('missed-update-1.mp3', 'missed-update-2.mp3', 'missed-update-1.mp3', 'missed-update-2.mp3', 'missed-update-1.mp3', 'missed-update-2.mp3', 'missed-update-1.mp3') }
    'night-one'     { @(1..7 | ForEach-Object { 'missed-update-1.mp3' }) }
    'night-none'    { @(1..7 | ForEach-Object { '(lead-in alone)' }) }
    'dry'           { @(1..7 | ForEach-Object { 'live-update-inserted-here.mp3' }) }
    'dry-sim'       { @('missed-update-1.mp3', 'missed-update-3.mp3', 'missed-update-2.mp3', 'missed-update-1.mp3', 'missed-update-3.mp3', 'missed-update-2.mp3', 'missed-update-1.mp3') }
    'dry-sim-none'  { @(1..7 | ForEach-Object { '(lead-in alone)' }) }
}
if ($MissScenario -eq 'night-restart') {
    # restart check: the rotation state is saved in the helper state file
    $st = @(Get-ChildItem "$work/cache" -Filter 'state-*.json' -ErrorAction SilentlyContinue)
    if ($st.Count -lt 1) { $fails.Add('no state file saved') } else { $sj = Get-Content $st[0].FullName -Raw | ConvertFrom-Json; "  state file: missed_next={0} missed_last={1}" -f $sj.missed_next, $sj.missed_last; if (-not $sj.missed_last) { $fails.Add('rotation state not saved') } }
}
if ($got.Count -ne 7) { $fails.Add("boards found: $($got.Count) (want 7)") }
for ($i = 0; $i -lt [Math]::Min($got.Count, $want.Count); $i++) { if ($got[$i] -ne $want[$i]) { $fails.Add("board $($seq[$i].Board): $($got[$i]) (want $($want[$i]))") } }
foreach ($x in $seq) { if ($x.After -like 'missed-update-*' -and $x.Music -ne 'Paused') { $fails.Add("stand-in after board $($x.Board) played with music $($x.Music) (want Paused, over the bed)") } }
if ($MissScenario -in @('night-none', 'dry-sim-none')) {
    if (-not ($log | Where-Object { $_ -match 'no missed-update stand-in is recorded yet' })) { $fails.Add('missing fallback log line') }
}
if (@($starts | Where-Object { $_.Name -like 'evergreen*' }).Count) { $fails.Add('a placeholder clip played') }
if ($script:Violations.Count -gt 0) { $fails.Add('bed/music overlap') }
"  stand-ins played: " + (($got | Where-Object { $_ -like 'missed-update-*' }) -join ', ')
if ($fails.Count) { "MISSED STAND-IN ($MissScenario): FAIL"; $fails | ForEach-Object { "  - $_" }; exit 1 } else { "MISSED STAND-IN ($MissScenario): PASS"; exit 0 }
