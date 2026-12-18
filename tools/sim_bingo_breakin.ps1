#requires -Version 5.1
<#
.SYNOPSIS
    Fake-clock simulation of the bingo break-in (Jeff t399u/t400u/t401u, Dec 16 2026 rehearsal) on the NIGHT list.

.DESCRIPTION
    Same harness as tools/sim_combined_bingo.ps1 (fake media session, volume, clip players and clock; no network, no credits),
    night list from Thomas Rhett (slot 23), no 1st-bingo jump. Sequence:
      1st bingo (slot next) 60 s into A Mad Russian's: plenty of song left -> breaks in mid-song, music ducked 6 dB below DuckLevel.
      2nd bingo (slot next) with about 38 s left in Last Christmas: nothing is pinned at that song's end -> takes that break
        (or, if the helper sees it too late, breaks in 20 s into the Carol).
      3rd bingo (slot 15, game over) with about 36 s left in the cyberpunk Carol (seen before spot 14's early start): spot 14 owns that break -> spot 14 plays there
        untouched, the 3rd bingo breaks in 20 s into the Sugar Plum Fairy, S-JB still plays at the Sugar Plum's end, then the awards jump.
    -Variant nopin: same, but the 3rd bingo comes in with 25 s left in Jingle Bell Rock (pass 1) after the pair played: takes that break, or (when an overtime spot owns that break) is held off it
        and breaks in 20 s into the next song.

.EXAMPLE
    pwsh -NoProfile -File tools/sim_bingo_breakin.ps1
#>
param(
    [ValidateSet('pinned', 'nopin')]
    [string]$Variant = 'pinned',
    [ValidateSet('nominal', 'late', 'early', 'skipcarol', 'third')]
    [string]$Case = 'late',
    [switch]$NoTails,             # hide the tail files: prefixes play alone (missing-tail fallback)
    [ValidateSet('combined', 'race', 'spaced', 'c23', 'c23race', 'c123', 'c123race', 'c123viac12', 'c123viac12race', 'misslot3', 'misslot3re')]
    [string]$Scenario2 = 'combined',  # combined: 2nd bingo while the 1st waits -> combined clip; race: combined lands after the 1st started; spaced: normal 2nd bingo
                                      # c23 / c23race: 3rd bingo while the normal 2nd waits -> combined 2nd+3rd (race: it lands after the 2nd started)
                                      # c123 / c123race: 2nd and 3rd bingo while the 1st waits -> combined 1st+2nd+3rd (race: after the 1st started)
                                      # c123viac12 / c123viac12race: combined 1st+2nd waiting, then the 3rd -> combined 1st+2nd+3rd replacing the c12 clip
                                      # misslot3 / misslot3re (Jeff t402u/t403u): normal 1st and 2nd, then the 3rd published to slot 'next' by mistake
                                      #   -> the helper's bingo count makes it game over; misslot3re: a slot 15 republish follows and must not double-trigger
    [switch]$DryRunList,           # use helper/run-of-show.dryrun.json (the dry-run list) instead of the night list
    [switch]$ThirdAfter,            # also publish the 3rd-bingo final clip in the Sugar Plum Fairy (first pass),
    [double]$PollMs = 500,
    [double]$DetectLagSec = 0.6,
    [double]$DurationErrorSec = 0.0
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoSrc = Split-Path -Parent $PSScriptRoot
$src = Join-Path $repoSrc 'helper/DJSanta.ps1'
$HelperPath = ''; $src = Join-Path $repoSrc 'helper/DJSanta.ps1'
$work = Join-Path ([IO.Path]::GetTempPath()) ("djbreakin-" + $Variant + "-" + [guid]::NewGuid().ToString('N').Substring(0, 6))
New-Item -ItemType Directory -Force -Path "$work/repo/helper/assets", "$work/repo/clips/final", "$work/live", "$work/cache", "$work/logs" | Out-Null
$rosName = $(if ($DryRunList) { 'run-of-show.dryrun.json' } else { 'run-of-show.json' })
Copy-Item (Join-Path $repoSrc "helper/$rosName") "$work/repo/helper/"
Copy-Item (Join-Path $repoSrc 'helper/track-durations.json') "$work/repo/helper/"
function Probe([string]$f) { return [double]((& ffprobe -v error -show_entries format=duration -of csv=p=0 $f) | Select-Object -First 1) }
$script:ClipLen = @{}
$dry = Get-Content (Join-Path $repoSrc "helper/$rosName") -Raw | ConvertFrom-Json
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
if ($NoTails) { Remove-Item -Force -ErrorAction SilentlyContinue "$work/repo/clips/final/bingo-1st-tail.mp3", "$work/repo/clips/final/bingo-3rd-tail.mp3" }
$cfg = Get-Content (Join-Path $repoSrc 'helper/config.dryrun.json') -Raw | ConvertFrom-Json
$cfg | Add-Member -Force NoteProperty CacheDir "$work/cache"
$cfg | Add-Member -Force NoteProperty LogDir "$work/logs"
$cfg | Add-Member -Force NoteProperty PollIntervalMilliseconds ([int]$PollMs)
$cfg | Add-Member -Force NoteProperty DryRunStartTitle "It's The Most Wonderful"
$cfg | Add-Member -Force NoteProperty DryRunStartArtist 'Thomas Rhett'
$cfg | Add-Member -Force NoteProperty RunOfShowPath $rosName
$cfg | ConvertTo-Json -Depth 5 | Set-Content "$work/config.json"
$EventKey = [string]$cfg.EventKey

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
# Night playlist from Thomas Rhett (slot 23). The 1st bingo is modelled by dropping the songs it jumps over; the final segment
# (slots 32-35) is appended once more as a repeat pass, then the awards songs.
# Dec 17, 2026 (Jeff t422u): there is NO 1st-bingo jump (the only jump is after the 3rd/final bingo, to Santa Tell Me), so no songs are dropped.
$dropList = @()
$slotOrder = @(23..35) + @(32..35) + @(36..37)
$script:Playlist = @()
$passNo = 1; $prev = 0
foreach ($sl in $slotOrder) {
    if ($sl -le $prev -and $sl -ge 32) { $passNo++ }
    $prev = $sl
    if ($dropList -contains $sl) { continue }
    if ($Case -eq 'skipcarol' -and $sl -eq 33 -and $passNo -eq 1) { continue }
    $t = @($tbl | Where-Object { [int]$_.slot -eq $sl })[0]
    $title = if ($t.PSObject.Properties.Name -contains 'catalog_title') { $t.catalog_title } else { $t.title }
    $artist = if ($t.PSObject.Properties.Name -contains 'catalog_artist') { $t.catalog_artist } else { $t.artist }
    $script:Playlist += @{ T = $title; A = $artist; L = [double]$t.seconds + $DurationErrorSec; Slot = $sl; Pass = $passNo }
}
$startIx = 0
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
    $rel = "live/$EventKey/$Slot-$stamp.mp3"; if ($Name) { $rel = "live/$EventKey/$Name" }; Copy-Item $FakeLiveClip "$work/live/$rel"
    $script:PublishedNames = @($script:PublishedNames) + [IO.Path]::GetFileName($rel)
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
    $script:Voice.Add([pscustomobject]@{ Kind = 'start'; At = $script:Now; Name = $Clip.Name; Ix = $script:SongIx; Song = $s.T; Slot = $s.Slot; Pass = $s.Pass; Pos = $script:Pos; Left = $s.L - $script:Pos; Duck = $script:VolFactor; Music = $script:MStatus })
    if ($NoTail) { & $realPlay -Clip $Clip -Volume $Volume -OnTick $OnTick -NoTail } else { & $realPlay -Clip $Clip -Volume $Volume -OnTick $OnTick }
    $s = $script:Playlist[$script:SongIx]
    $script:Voice.Add([pscustomobject]@{ Kind = 'end'; At = $script:Now; Name = $Clip.Name; Ix = $script:SongIx; Song = $s.T; Slot = $s.Slot; Pass = $s.Pass; Pos = $script:Pos; Left = $s.L - $script:Pos; Duck = $script:VolFactor; Music = $script:MStatus })
}
function Test-QuitKey { }
$script:LoopLastSync = $script:Now; $script:LoopLastStatus = $script:Now
$hasLoopFn = [bool](Get-Command Invoke-LoopIteration -ErrorAction SilentlyContinue)
$FakeLiveClip = Join-Path $repoSrc 'clips/raw/spot-03-live-SAMPLE.mp3'
$FakeFinalClip = Join-Path $repoSrc 'clips/raw/spot-03-live-SAMPLE.mp3'
function Publish-FakeLive([string]$Slot = '03', [bool]$Final = $false, [string]$Name = '') {
    $m = if (Test-Path "$work/live/manifest.json") { Get-Content "$work/live/manifest.json" -Raw | ConvertFrom-Json } else { [pscustomobject]@{ event_key = $EventKey; final = $false; live = @() } }
    $stamp = $script:Now.ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
    New-Item -ItemType Directory -Force "$work/live/live/$EventKey" | Out-Null
    $rel = "live/$EventKey/$Slot-$stamp.mp3"; if ($Name) { $rel = "live/$EventKey/$Name" }; Copy-Item $FakeLiveClip "$work/live/$rel"
    $script:PublishedNames = @($script:PublishedNames) + [IO.Path]::GetFileName($rel)
    $sha = (Get-FileHash "$work/live/$rel" -Algorithm SHA256).Hash.ToLower()
    $size = (Get-Item "$work/live/$rel").Length
    $created = ([DateTimeOffset]::Now).ToUniversalTime()
    $e = [pscustomobject]@{ slot = $Slot; event_key = $EventKey; file = $rel; size = $size; sha256 = $sha; created_at = $created; final = $Final; example = $false }
    $m.live = @($m.live) + $e
    $m | ConvertTo-Json -Depth 5 | Set-Content "$work/live/manifest.json"
    $script:SupaRows += [pscustomobject]@{ id = $script:SupaRows.Count + 1; event_key = $EventKey; slot = $Slot; url = "https://raw.githubusercontent.com/jtpenoyer/dj-santa/main/$rel"; sha256 = $sha; size_bytes = $size; duration_s = 20.0; created_at = $created }
    $script:ClipLen[[IO.Path]::GetFileName($rel)] = Probe $FakeLiveClip
    Ev ("[box] fake live clip published for slot {0}{1}: {2}" -f $Slot, $(if ($Final) { ' (FINAL)' } else { '' }), $rel)
    return [IO.Path]::GetFileName($rel)
}




function Started([string]$n) { return [bool](@($script:Voice | Where-Object { $_.Kind -eq 'start' -and $_.Name -eq $n }).Count) }
$script:PublishedNames = @()
$published = @{}
Sync-LiveClips
$end = $script:T0.AddMinutes(75)
while ($script:Now -lt $end) {
    if ($script:MStatus -eq 'Paused' -and $script:Now -ge $script:T0 -and $script:SongIx -eq $startIx -and $script:Pos -eq 0) { $script:MStatus = 'Playing'; Song-Started; $script:NoLag[$startIx] = $true; Ev ("[jeff] GO LIVE: play pressed on {0}" -f $script:Playlist[$startIx].T) }
    if ($script:Running) {
        if ($hasLoopFn) { Invoke-LoopIteration } else { Step-Autopilot; Sim-Advance ($PollMs / 1000.0) }
    } else { break }
    if ($script:SongIx -ge ($script:Playlist.Count - 1)) { break }
    $cur = $script:Playlist[$script:SongIx]
    $left = $cur.L - $script:Pos
    if (-not $published.ContainsKey('first') -and $cur.T -like 'A Mad Russian*' -and $script:Pos -ge 60.0 -and $cur.Pass -eq 1) { $published['first'] = Publish-FakeLive 'next' }
    if ($published.ContainsKey('first') -and -not $published.ContainsKey('second') -and (Started $published['first']) -and $cur.T -like 'Last Christmas*' -and $cur.Pass -eq 1 -and $left -le 38) { $published['second'] = Publish-FakeLive 'next' }
    if ($Variant -eq 'pinned' -and $published.ContainsKey('second') -and -not $published.ContainsKey('third') -and $cur.T -like 'Carol Of The Bells*' -and $cur.Pass -eq 1 -and $left -le 36) { $published['third'] = Publish-FakeLive '15' $true }
    if ($Variant -eq 'nopin' -and $published.ContainsKey('second') -and -not $published.ContainsKey('third') -and $cur.T -like 'Jingle Bell Rock*' -and $cur.Pass -eq 1 -and $left -le 25) { $published['third'] = Publish-FakeLive '15' $true }
}
$starts = @($script:Voice | Where-Object { $_.Kind -eq 'start' })
$names = @($starts | ForEach-Object { $_.Name })
$log = Get-Content "$work/logs/sim.log"
$fail = @()
$duckWant = [double]$script:Config.DuckLevel * [Math]::Pow(10.0, -6.0 / 20.0)
"=== Bingo break-in sim ($Variant), night list ==="
foreach ($v in $starts) { "  {0} voice start {1,-40} on slot {2} '{3}' (pass {4}) at {5,6:n1}s, {6,6:n1}s left, music {7}, duck {8:n2}" -f (Rel $v.At), $v.Name, $v.Slot, $v.Song, $v.Pass, $v.Pos, $v.Left, $v.Music, $v.Duck }
$log | Where-Object { $_ -match 'BINGO|break-in|PAIR|AWARDS JUMP|GAME OVER|keeps its own' } | ForEach-Object { '  log: ' + ($_ -replace '^\S+ \S+ ', '') }
function V([string]$n) { return @($starts | Where-Object { $_.Name -eq $n }) }
function NextAfter([string]$n) { $i = [array]::IndexOf($names, $n); if ($i -ge 0 -and $i + 1 -lt $names.Count) { return $names[$i + 1] } return '' }
function CheckBreakIn([string]$what, $v) {
    $f = @()
    if ($v.Music -ne 'Playing') { $f += "$what started with the music $($v.Music) (want Playing: ducked, not paused)" }
    if ([Math]::Abs([double]$v.Duck - $duckWant) -gt 0.02) { $f += ("$what started with the music at {0:n2} (want {1:n2}: 6 dB below DuckLevel)" -f $v.Duck, $duckWant) }
    if ($v.Pos -lt 19.5) { $f += ("$what broke in {0:n1}s into the song (want >= 20 s)" -f $v.Pos) }
    return $f
}
$v1 = V $published['first']
if ($v1.Count -ne 1) { $fail += "1st bingo played $($v1.Count) times (want 1)" }
else {
    if ($v1[0].Slot -ne 31 -or $v1[0].Left -lt 40) { $fail += ("1st bingo did not break into A Mad Russian's (slot {0}, {1:n1}s left)" -f $v1[0].Slot, $v1[0].Left) }
    $fail += CheckBreakIn '1st bingo' $v1[0]
    if ((NextAfter $published['first']) -ne 'bingo-1st-tail.mp3') { $fail += '1st bingo not followed by the 1st-bingo tail' }
}
$v2 = V $published['second']
if ($v2.Count -ne 1) { $fail += "2nd bingo played $($v2.Count) times (want 1)" }
else {
    $atBreak = ($v2[0].Slot -eq 32 -and $v2[0].Left -le 10) -or ($v2[0].Slot -eq 33 -and $v2[0].Pos -le 3)
    $late = ($v2[0].Slot -eq 33 -and $v2[0].Pos -ge 19.5 -and $v2[0].Music -eq 'Playing')
    if (-not ($atBreak -or $late)) { $fail += ("2nd bingo: want Last Christmas's end break (nothing pinned there) or 20 s into the Carol; got slot {0} at {1:n1}s ({2:n1}s left)" -f $v2[0].Slot, $v2[0].Pos, $v2[0].Left) }
    if (-not ($log | Where-Object { $_ -match 'BINGO AT THE SONG BREAK|BINGO BREAK-IN: ' + [regex]::Escape($published['second']) })) { $fail += 'no log line for the 2nd bingo decision' }
}
$p14 = @(V 'spot-14-leadin.mp3'); $psj = @(V 'stinger-jingle-bell-rock.mp3')
if ($p14.Count -ne 1 -or $p14[0].Slot -ne 28 -or $p14[0].Left -gt 10) { $fail += "spot 14 did not play once at its own break (end of the Carol): $(@($p14 | ForEach-Object { 'slot ' + $_.Slot + ' left ' + [int]$_.Left }) -join ', ')" }
# Post-rehearsal 2 (Jeff t448u): no spot 14 + S-JB pair, and the 3rd bingo jumps straight to Santa Tell Me. In the 'pinned'
# variant the 3rd bingo plays at the end of the cyberpunk Carol, so the jump leaves the Sugar Plum Fairy before S-JB's break.
$jumpedBeforeSj = [bool](@($log | Where-Object { $_ -match 'AWARDS JUMP: from Dance of the Sugar Plum Fairy' }).Count)
if ($jumpedBeforeSj -and $psj.Count -eq 0) { "  S-JB not played: the awards jump left the Sugar Plum Fairy right after the 3rd bingo (expected)" }
elseif ($psj.Count -ne 1 -or $psj[0].Slot -ne 34 -or $psj[0].Left -gt 10) { $fail += "S-JB did not play once at its own break (end of the Sugar Plum): $(@($psj | ForEach-Object { 'slot ' + $_.Slot + ' left ' + [int]$_.Left }) -join ', ')" }
$v3 = @($starts | Where-Object { $_.Name -like '15-*' })
if ($v3.Count -ne 1) { $fail += "3rd bingo (slot 15) played $($v3.Count) times (want 1)" }
else {
    if ((NextAfter $v3[0].Name) -ne 'bingo-3rd-tail.mp3') { $fail += "3rd bingo not followed by the 3rd-bingo tail (next: $(NextAfter $v3[0].Name))" }
    if ($Variant -eq 'pinned') {
        # Dec 17, 2026 pins: spot 14 moved to Egzod's Carol -> Underneath, and nothing is pinned at the end of the cyberpunk
        # Carol any more. Published with about 36 s left (not more than 40 s), the 3rd bingo takes that song-end break.
        $atBreak = ($v3[0].Slot -eq 33 -and $v3[0].Left -le 10) -or ($v3[0].Slot -eq 34 -and $v3[0].Pos -le 3)
        if (-not $atBreak) { $fail += ("3rd bingo did not take the end-of-Carol break (nothing pinned there): slot {0} at {1:n1}s" -f $v3[0].Slot, $v3[0].Pos) }
        if (-not ($log | Where-Object { $_ -match 'BINGO AT THE SONG BREAK' })) { $fail += 'no BINGO AT THE SONG BREAK log line for the 3rd bingo' }
    } else {
        # Jingle Bell Rock's end may belong to an overtime spot (SN, "next song break"): then the bingo is held off it and
        # breaks in 20 s into the next song; otherwise it takes that break as today.
        $held = @($log | Where-Object { $_ -match 'BINGO HELD OFF THE BREAK: the end of .Jingle Bell Rock' })
        if ($held.Count) {
            $fail += CheckBreakIn '3rd bingo' $v3[0]
            $owner = [regex]::Match($held[0], 'belongs to (spot|stinger) (\S+)').Groups[2].Value
            $ownerPlayed = @($starts | Where-Object { $_.Slot -eq 35 -and $_.Left -le 10 -and $_.At -lt $v3[0].At })
            if (-not $ownerPlayed.Count) { $fail += "Jingle Bell Rock's end was held for $owner but nothing played there" }
            else { "  held for {0}: {1} played at Jingle Bell Rock's end" -f $owner, $ownerPlayed[0].Name }
        } else {
            $ok3 = ($v3[0].Slot -eq 35 -and $v3[0].Left -le 10) -or ($v3[0].Pos -le 3)
            if (-not $ok3) { $fail += ("3rd bingo (nothing pinned at Jingle Bell Rock's end) did not take that break: slot {0} at {1:n1}s" -f $v3[0].Slot, $v3[0].Pos) }
        }
    }
}
if (-not ($log | Where-Object { $_ -match 'AWARDS JUMP' })) { $fail += 'no awards jump after the game over' }
if ($Variant -eq 'pinned') {
    $aj = @($log | Where-Object { $_ -match 'AWARDS JUMP: from' })
    # Post-rehearsal 2 (Jeff t448u): no spot 14 + S-JB pair; the 3rd bingo jumps straight to Santa Tell Me after its tail.
    if ($aj.Count -and $aj[0] -notmatch 'Dance of the Sugar Plum Fairy') { $fail += "awards jump not straight from Dance of the Sugar Plum Fairy (the song after the 3rd bingo's break): $($aj[0])" }
    if (@(V 'stinger-jingle-bell-rock.mp3').Count) { $fail += 'S-JB played before the awards jump (the jump should leave the Sugar Plum Fairy right after the 3rd bingo)' }
}
"  bed/music overlap violations: " + $script:Violations.Count
if ($script:Violations.Count) { $fail += "bed/music overlap violations: $($script:Violations.Count)" }
if ($fail.Count) { "RESULT: FAIL"; $fail | ForEach-Object { "  - $_" }; exit 1 } else { "RESULT: PASS"; exit 0 }
