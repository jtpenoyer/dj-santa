#requires -Version 5.1
<#
.SYNOPSIS
    Fake-clock simulation of the 3rd-bingo path with no hotkeys (Jeff t330u, t336u, t338u): 3rd tail -> awards jump to Santa Tell Me ->
    awards songs -> Santa Baby 1:09: Santa chimney clip + chimney reaction (ducked) -> pause -> sincere sign-off -> advance to
    Josh Garrels Silent Night -> resume -> encore after Hosanna -> autopilot stops.
    Run: pwsh -NoProfile -File tools/sim_awards_finale.ps1 [-Encore] [-GoodbyeBed]   (-Encore swaps in a dummy encore; -GoodbyeBed adds a dummy goodbye bed)
    Default run also covers Dec 18 reliability: bogus Santa Baby media timeline, vanished session after Hosanna, and Hosanna skipped/ended early.

.DESCRIPTION
    Same harness as tools/sim_full_dryrun.ps1 (fake media session, volume, clip players and clock; no network, no credits), but it runs
    helper/run-of-show.json (the night list) from Thomas Rhett (slot 23) through the final segment, and models the 1st-bingo jump
    by publishing the 1st-bingo clip (slot 'next') and dropping the skipped songs from the playlist.
    Cases (what the 1st bingo does):
      nominal    1st bingo inside Ben Rector (slot 27, about 1:15): jump past slots 28-31; spot 12 plays at its new break (Last Christmas into the Carol).
      late       1st bingo late, inside A Mad Russian's (slot 31, about 1:30): spots 12 (break A) and 13 already played in the buffer.
      early      1st bingo early, inside Bieber (slot 24): spot 10 guarantee, then the jump past slots 25-31.
      skipcarol  nominal, but the cyberpunk Carol (slot 33) is skipped on the first pass: the pair holds and plays on the repeat pass.
      third      nominal, but the 3rd bingo (the final clip) lands inside the Sugar Plum Fairy on the first pass.
    Checks (every scenario): spot 14 and S-JB each play exactly once, S-JB is the very next voice after spot 14's board, spot 14 starts on
    the cyberpunk Carol and S-JB on the Sugar Plum Fairy, and neither is consumed without playing.

.EXAMPLE
    pwsh -NoProfile -File tools/sim_pair.ps1 -Case nominal
    pwsh -NoProfile -File tools/sim_pair.ps1 -Case late -Live14
#>
param(
    [switch]$NoBreakIn,             # Jeff t400u: bingo break-in off (bingo_break_in.enabled = false: the old wait-for-a-break timing)
    [ValidateSet('third', 'afterpair')]
    [string]$Case = 'third',
    [switch]$DryRunList,          # Jeff t357u: run the DRY-RUN list (helper/run-of-show.dryrun.json), e.g. to test the pair catch-up in the dry run
    [switch]$Encore,              # add a dummy encore clip (the real encore is not recorded)
    [switch]$GoodbyeBed,          # add a dummy goodbye bed (the real goodbye bed is not recorded)
    [switch]$NoTails,             # hide the tail files: prefixes play alone (missing-tail fallback)
    [switch]$Live14,               # publish a live clip for board 14 (default: lead-in + stand-in)
    [double]$PollMs = 500,
    [double]$DetectLagSec = 0.6,
    [double]$DurationErrorSec = 0.0,
    [switch]$BogusSantaTimeline,  # Apple Music reports a playlist-level timeline (481.5 s at Santa Baby start)
    [switch]$VanishAfterHosanna,  # media session disappears after Hosanna (empty key / Present = $false)
    [switch]$SkipLastSong,        # Hosanna skipped / ended early
    [switch]$ReliabilityChild     # internal: this process is a child reliability case
)
# Default invocation covers the Dec 18 reliability cases unless a child/plain flag is set.
if (-not $ReliabilityChild -and -not $SkipLastSong) {
    if (-not $PSBoundParameters.ContainsKey('BogusSantaTimeline')) { $BogusSantaTimeline = $true }
    if (-not $PSBoundParameters.ContainsKey('VanishAfterHosanna')) { $VanishAfterHosanna = $true }
}
if ($SkipLastSong) { $VanishAfterHosanna = $true }
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoSrc = Split-Path -Parent $PSScriptRoot
$src = Join-Path $repoSrc 'helper/DJSanta.ps1'
$HelperPath = ''; $src = Join-Path $repoSrc 'helper/DJSanta.ps1'
$work = Join-Path ([IO.Path]::GetTempPath()) ("djpair-" + $Case + "-" + [guid]::NewGuid().ToString('N').Substring(0, 6))
New-Item -ItemType Directory -Force -Path "$work/repo/helper/assets", "$work/repo/clips/final", "$work/live", "$work/cache", "$work/logs" | Out-Null
Copy-Item (Join-Path $repoSrc 'helper/run-of-show.json') "$work/repo/helper/"
if ($DryRunList) { Copy-Item (Join-Path $repoSrc 'helper/run-of-show.dryrun.json') "$work/repo/helper/run-of-show.json" -Force }
Copy-Item (Join-Path $repoSrc 'helper/track-durations.json') "$work/repo/helper/"
function Probe([string]$f) { return [double]((& ffprobe -v error -show_entries format=duration -of csv=p=0 $f) | Select-Object -First 1) }
$script:ClipLen = @{}
$rosSrc = if ($DryRunList) { 'helper/run-of-show.dryrun.json' } else { 'helper/run-of-show.json' }
$dry = Get-Content (Join-Path $repoSrc $rosSrc) -Raw | ConvertFrom-Json
$rels = New-Object System.Collections.Generic.List[string]
foreach ($r in @('clips/evergreen-snowmen.mp3', 'helper/assets/update-bed.mp3')) { $rels.Add($r) }
foreach ($it in @($dry.items)) { foreach ($k in 'file', 'fallback', 'leadin', 'standin', 'sn_a', 'sn_b') { if (($it.PSObject.Properties.Name -contains $k) -and $it.$k) { $rels.Add([string]$it.$k) } } }
foreach ($st in @($dry.stingers)) { if ($st.file) { $rels.Add([string]$st.file) } }
$sgFb = $(if ($dry.finale.signoff.PSObject.Properties.Name -contains 'fallback') { $dry.finale.signoff.fallback } else { $null })
foreach ($r in @($dry.finale.reaction, $dry.finale.signoff.file, $sgFb)) { if ($r) { $rels.Add([string]$r) } }
if ($dry.finale.PSObject.Properties.Name -contains 'goodbye_bed' -and $dry.finale.goodbye_bed) { $rels.Add([string]$dry.finale.goodbye_bed) }
if ($dry.finale.PSObject.Properties.Name -contains 'encore' -and $dry.finale.encore) { $rels.Add([string]$dry.finale.encore) }
if ($dry.finale.PSObject.Properties.Name -contains 'santa_clip' -and $dry.finale.santa_clip) { $rels.Add([string]$dry.finale.santa_clip) }
if ($dry.awards -and $dry.awards.santa_cue -and $dry.awards.santa_cue.santa_file) { $rels.Add([string]$dry.awards.santa_cue.santa_file) }
if ($dry.finale.PSObject.Properties.Name -contains 'goodbye_bed' -and $dry.finale.goodbye_bed) { $rels.Add([string]$dry.finale.goodbye_bed) }
if ($dry.bingo_tails) { foreach ($k in 'first','third') { if ($dry.bingo_tails.$k) { $rels.Add([string]$dry.bingo_tails.$k) } } }   # bingo tails (Jeff t324u)
foreach ($r in ($rels | Select-Object -Unique)) {
    $p = Join-Path $repoSrc $r
    if (-not (Test-Path $p)) { continue }
    $dest = Join-Path "$work/repo" $r
    New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
    Copy-Item $p $dest
    $script:ClipLen[[IO.Path]::GetFileName($r)] = Probe $p
}
if ($GoodbyeBed) {
    $rosP = "$work/repo/helper/run-of-show.json"; $rosJ = Get-Content $rosP -Raw | ConvertFrom-Json
    $rosJ.finale | Add-Member -Force NoteProperty goodbye_bed 'helper/assets/goodbye-bed-SIM-DUMMY.mp3'
    Copy-Item (Join-Path $repoSrc 'helper/assets/update-bed.mp3') "$work/repo/helper/assets/goodbye-bed-SIM-DUMMY.mp3"
    $rosJ | ConvertTo-Json -Depth 10 | Set-Content $rosP
}
if ($NoTails) { Remove-Item -Force -ErrorAction SilentlyContinue "$work/repo/clips/final/bingo-1st-tail.mp3", "$work/repo/clips/final/bingo-3rd-tail.mp3" }
if ($Encore) {
    $rosP = "$work/repo/helper/run-of-show.json"; $rosJ = Get-Content $rosP -Raw | ConvertFrom-Json
    $rosJ.finale | Add-Member -Force NoteProperty encore 'clips/final/encore-SIM-DUMMY.mp3'
    Copy-Item (Join-Path $repoSrc 'clips/raw/spot-03-live-SAMPLE.mp3') "$work/repo/clips/final/encore-SIM-DUMMY.mp3"
    $rosJ | ConvertTo-Json -Depth 10 | Set-Content $rosP
    $script:ClipLen['encore-SIM-DUMMY.mp3'] = Probe "$work/repo/clips/final/encore-SIM-DUMMY.mp3"
}
$cfg = Get-Content (Join-Path $repoSrc 'helper/config.dryrun.json') -Raw | ConvertFrom-Json
$cfg | Add-Member -Force NoteProperty CacheDir "$work/cache"
$cfg | Add-Member -Force NoteProperty LogDir "$work/logs"
$cfg | Add-Member -Force NoteProperty PollIntervalMilliseconds ([int]$PollMs)
$cfg | Add-Member -Force NoteProperty DryRunStartTitle "It's The Most Wonderful"
$cfg | Add-Member -Force NoteProperty DryRunStartArtist 'Thomas Rhett'
if ($NoBreakIn) {   # Jeff t400u
    $nbP = "$work/repo/helper/run-of-show.json"; $nbJ = Get-Content $nbP -Raw | ConvertFrom-Json
    if ($nbJ.PSObject.Properties.Name -contains 'bingo_break_in') { $nbJ.bingo_break_in.enabled = $false; $nbJ | ConvertTo-Json -Depth 32 | Set-Content $nbP }
}
$cfg | Add-Member -Force NoteProperty RunOfShowPath 'run-of-show.json'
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
$slotOrder = @(23..35) + @(32..35) + @(36..48) + @(48)   # through the awards, closing set and Hosanna (+ a sentinel)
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
$script:Playlist += @{ T = 'END OF PLAYLIST (sentinel)'; A = 'none'; L = 99999.0; Slot = 99; Pass = 1 }
$script:EndReachedAt = [datetime]::MaxValue.AddDays(-1)
$startIx = 0
$script:T0 = [datetime]::Now.AddMinutes(-30)             # Go Live; ~30 min before the real clock (clip age checks)
$script:Now = $script:T0.AddSeconds(-30)                 # helper started 30 s earlier
$script:SongIx = $startIx; $script:Pos = 0.0; $script:MStatus = 'Paused'
$script:SongStartAt = @{}
$script:NoLag = @{}
$script:SongAudible = @{}; $script:Blips = @()
$script:PendingSkipAt = $null
$script:LastSongSkipped = $false
$script:ExtraAudible = 0.0
$script:BedUnderMusic = 0.0
$script:Events = New-Object System.Collections.Generic.List[string]
$script:SnBedTrack = $true; $script:SnBedSamples = New-Object System.Collections.Generic.List[object]
$script:Violations = New-Object System.Collections.Generic.List[string]
$script:BedPlayers = New-Object System.Collections.Generic.List[object]
$script:BedLog = New-Object System.Collections.Generic.List[object]
$script:BedVol = New-Object System.Collections.Generic.List[object]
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
            if ($SkipLastSong -and -not $script:LastSongSkipped -and $script:Playlist[$script:SongIx].T -like 'Hosanna*' -and $script:Pos -ge 12.0) {
                $script:LastSongSkipped = $true
                $script:SongIx = $script:Playlist.Count - 1
                $script:Pos = 0.0
                $script:MStatus = 'Stopped'
                $script:EndReachedAt = $script:Now
                Ev '[music] Hosanna skipped/ended early; media session gone'
            }
            elseif ($VanishAfterHosanna -and $script:Playlist[$script:SongIx].T -like 'Hosanna*' -and $script:Pos -ge $script:Playlist[$script:SongIx].L) {
                # Night model: Hosanna is last; Chrome/Apple Music tears the media session down instead of advancing.
                $script:SongIx = $script:Playlist.Count - 1
                $script:Pos = 0.0
                $script:MStatus = 'Stopped'
                $script:EndReachedAt = $script:Now
                Ev '[music] playlist ended after Hosanna; media session gone'
            }
            elseif ($script:Pos -ge $script:Playlist[$script:SongIx].L) {
                $script:SongIx++; $script:Pos = 0.0; Song-Started
                if ($script:SongIx -ge ($script:Playlist.Count - 1)) { $script:EndReachedAt = $script:Now; Ev '[music] playlist ended after Hosanna' }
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
    $playlistEnded = ($ix -ge ($script:Playlist.Count - 1)) -or $script:LastSongSkipped
    if (($VanishAfterHosanna -or $SkipLastSong) -and $playlistEnded) {
        return @{ Present = $false; Status = 'None'; Title = ''; Artist = ''; Key = ''; HasTimeline = $false; PositionSec = -1.0; EndSec = -1.0; Info = $null }
    }
    # The media session shows the NEW title only DetectLagSec after the audio changed (never during a pause).
    if ($ix -gt 0 -and $script:Pos -lt $DetectLagSec -and $script:MStatus -eq 'Playing' -and $script:SongStartAt.ContainsKey($ix) -and -not $script:NoLag.ContainsKey($ix)) { $ix = $ix - 1 }
    $s = $script:Playlist[$ix]
    $hasTl = $false; $pos = -1.0; $endS = -1.0
    if ($Timeline -ne 'none') { $hasTl = $true; $endS = $s.L; if ($Timeline -eq 'good') { $pos = if ($ix -eq $script:SongIx) { $script:Pos } else { $s.L } } else { $pos = 0.5 } }
    if ($BogusSantaTimeline -and $s.T -like 'Santa Baby*') {
        # Dec 18: Windows media timeline reported playlist-level cumulative values (481.5 s at Santa Baby start).
        $hasTl = $true
        $endS = 1800.0
        $pos = 481.5 + $(if ($ix -eq $script:SongIx) { [double]$script:Pos } else { 0.0 })
    }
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
    $o = [pscustomobject]@{ Volume = 0.0; _start = $script:Now; _offset = 0.0; _playing = $false; File = [IO.Path]::GetFileName($Path) }
    $o | Add-Member -Force ScriptProperty Volume { [double]$this._vol } { $this._vol = [double]$args[0]; if ($this._playing) { $script:BedVol.Add([pscustomobject]@{ At = $script:Now; File = $this.File; Vol = [double]$args[0] }) } }
    $o | Add-Member -Force NoteProperty _vol 0.0
    $o | Add-Member ScriptProperty Position { if ($this._playing) { [TimeSpan]::FromSeconds($this._offset + ($script:Now - $this._start).TotalSeconds) } else { [TimeSpan]::FromSeconds($this._offset) } } { param($v) $this._offset = $v.TotalSeconds; $this._start = $script:Now }
    $o | Add-Member ScriptMethod Play { $this._start = $script:Now; $this._playing = $true; Ev ("[bed] player play {0} at {1:n2}s (music {2})" -f $this.File, $this._offset, $script:MStatus); $script:BedLog.Add([pscustomobject]@{ At = $script:Now; What = 'play'; File = $this.File; Music = $script:MStatus; Vol = [double]$this.Volume; Off = [double]$this._offset }) }
    $o | Add-Member ScriptMethod Pause { $this._playing = $false }
    $o | Add-Member ScriptMethod Stop { if ($this._playing) { Ev ("[bed] player stop {0} (vol {1:n3})" -f $this.File, $this.Volume); $script:BedLog.Add([pscustomobject]@{ At = $script:Now; What = 'stop'; File = $this.File; Music = $script:MStatus; Vol = [double]$this.Volume; Off = 0.0 }) }; $this._playing = $false; $this._offset = 0.0 }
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
function Publish-FakeLive([string]$Slot = '03', [bool]$Final = $false) {
    $m = if (Test-Path "$work/live/manifest.json") { Get-Content "$work/live/manifest.json" -Raw | ConvertFrom-Json } else { [pscustomobject]@{ event_key = $EventKey; final = $false; live = @() } }
    $stamp = $script:Now.ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
    New-Item -ItemType Directory -Force "$work/live/live/$EventKey" | Out-Null
    $rel = "live/$EventKey/$Slot-$stamp.mp3"; Copy-Item $FakeLiveClip "$work/live/$rel"
    $sha = (Get-FileHash "$work/live/$rel" -Algorithm SHA256).Hash.ToLower()
    $size = (Get-Item "$work/live/$rel").Length
    $created = ([DateTimeOffset]::Now).ToUniversalTime()
    $e = [pscustomobject]@{ slot = $Slot; event_key = $EventKey; file = $rel; size = $size; sha256 = $sha; created_at = $created; final = $Final; example = $false }
    $m.live = @($m.live) + $e
    $m | ConvertTo-Json -Depth 5 | Set-Content "$work/live/manifest.json"
    $script:SupaRows += [pscustomobject]@{ id = $script:SupaRows.Count + 1; event_key = $EventKey; slot = $Slot; url = "https://raw.githubusercontent.com/jtpenoyer/dj-santa/main/$rel"; sha256 = $sha; size_bytes = $size; duration_s = 20.0; created_at = $created }
    $script:ClipLen["$Slot-$stamp.mp3"] = Probe $FakeLiveClip
    Ev ("[box] fake live clip published for slot {0}{1}: {2}" -f $Slot, $(if ($Final) { ' (FINAL)' } else { '' }), $rel)
}



# When is the 1st-bingo clip (and, for 'third', the 3rd-bingo final clip) published? (song title pattern, seconds into it)
$bingoSong = switch ($Case) { 'late' { "A Mad Russian*" } 'early' { 'Santa Claus Is Coming To Town*' } default { 'Rudolph the Red-Nosed*' } }
$published = @{}
$liveAt = @{ 'next' = @($bingoSong, 60.0) }
if ($Live14) { $liveAt['14'] = @('Carol Of The Bells*', 20.0) }
Sync-LiveClips
$end = $script:T0.AddMinutes(130)
while ($script:Now -lt $end) {
    if ($script:MStatus -eq 'Paused' -and $script:Now -ge $script:T0 -and $script:SongIx -eq $startIx -and $script:Pos -eq 0) { $script:MStatus = 'Playing'; Song-Started; $script:NoLag[$startIx] = $true; Ev ("[jeff] GO LIVE: play pressed on {0}" -f $script:Playlist[$startIx].T) }
    if ($script:Running) {
        if ($hasLoopFn) { Invoke-LoopIteration } else { Step-Autopilot; Sim-Advance ($PollMs / 1000.0) }
    } else { break }
    if ($script:SongIx -ge ($script:Playlist.Count - 1)) { $script:MStatus = 'Stopped'; if (-not $script:Running) { break }; if (($script:Now - $script:EndReachedAt).TotalSeconds -gt 120) { break } }
    $cur = $script:Playlist[$script:SongIx]
    foreach ($k in @($liveAt.Keys)) {
        if (-not $published.ContainsKey($k) -and $cur.T -like $liveAt[$k][0] -and $script:Pos -ge $liveAt[$k][1] -and $cur.Pass -eq 1) { Publish-FakeLive $k; $published[$k] = $true; if ($k -eq 'next') { $published['nextAt'] = $script:Now } }
    }
    if ($Case -eq 'third' -and -not $published.ContainsKey('final') -and $cur.T -like 'Dance of the Sugar Plum*' -and $cur.Pass -eq 1 -and $script:Pos -ge 5) { Publish-FakeLive '15' $true; $published['final'] = $true }
    # Jeff t357u 'afterpair': the 3rd bingo lands on the Deep House Jingle Bell Rock AFTER the pair played on the repeat pass.
    if ($Case -eq 'afterpair' -and -not $published.ContainsKey('final') -and $cur.T -like 'Jingle Bell Rock (Deep House*' -and $cur.Pass -ge 2 -and $script:Pos -ge 20) { Publish-FakeLive '15' $true; $published['final'] = $true }
    # 2nd bingo: a second slot 'next' clip, published about 150 s after the 1st-bingo clip. It must play with NO tail.
    if ($published.ContainsKey('next') -and -not $published.ContainsKey('second') -and ($script:Now - $published['nextAt']).TotalSeconds -ge 150) { Publish-FakeLive 'next'; $published['second'] = $true }
}
$stoppedAt = $script:Now
$starts = @($script:Voice | Where-Object { $_.Kind -eq 'start' })
$names = @($starts | ForEach-Object { $_.Name })
# Checks (Jeff t330u, t336u, t338u): 3rd tail -> Santa Tell Me -> ... -> Santa Baby, Santa cue at 1:09 (Santa + reaction, ducked)
# -> pause -> sincere sign-off -> advance to Garrels Silent Night -> resume -> encore after Hosanna -> stop. No hotkey.
$fail = @()
$i3 = -1; for ($j = 0; $j -lt $names.Count; $j++) { if ($names[$j] -like '15-*' -and $names[$j] -notlike '*signoff*') { $i3 = $j; break } }
if ($i3 -lt 0) { $fail += 'no 3rd-bingo final clip played' }
else {
    if ($names[$i3 + 1] -ne 'bingo-3rd-tail.mp3') { $fail += 'the 3rd-bingo tail did not follow the final prefix' }
    $after = @($starts | Select-Object -Skip ($i3 + 2))
    $ev = @($script:Events)
    $finNames = @($after | ForEach-Object { $_.Name })
    "  voices after the 3rd tail: " + (($after | ForEach-Object { '{0} @{1} ({2:n1}s in, music {3}, vol {4:n2})' -f $_.Name, $_.Song, $_.Pos, $_.Music, $_.Duck }) -join ' > ')
    $wantV = @('santa-chimney.mp3', 'signoff-chimney-reaction.mp3', 'signoff-sincere.mp3')
    $lgAll = @(Get-Content "$work/logs/sim.log" -ErrorAction SilentlyContinue)
    $catchup = [bool](@($lgAll | Where-Object { $_ -match '3RD BINGO before the spot 14 \+ S-JB pair' }).Count)
    # Dec 17, 2026 pins: spot 14 plays at Egzod's Carol -> Underneath, well before the Sugar Plum Fairy, so a 3rd bingo
    # inside the Sugar Plum finds spot 14 already played and only S-JB still owed.
    $c14Before = [bool](@($lgAll | Where-Object { $_ -match '3RD BINGO before the spot 14 \+ S-JB pair \(spot 14 played: True' }).Count)
    if ($catchup) {
        # Jeff t357u: 3rd bingo before the pair -> 3rd tail, spot 14 lead-in only, S-JB, then the awards
        if ($c14Before) { $wantV = @('stinger-jingle-bell-rock.mp3') + $wantV } else { $wantV = @('spot-14-leadin.mp3', 'stinger-jingle-bell-rock.mp3') + $wantV }
        "  PAIR CATCH-UP (Jeff t357u): the 3rd bingo landed before the pair; expecting tail -> spot 14 lead-in -> S-JB -> awards"
    }
    $wantV += $(if ($Encore) { 'encore-SIM-DUMMY.mp3' } else { 'encore.mp3' })   # Jeff's encore (t341u); -Encore swaps in a dummy
    if (($finNames -join '>') -ne ($wantV -join '>')) { $fail += ("voices after the 3rd tail are [{0}], want [{1}]" -f ($finNames -join ' > '), ($wantV -join ' > ')) }
    $santa = @($after | Where-Object { $_.Name -eq 'santa-chimney.mp3' })
    $react = @($after | Where-Object { $_.Name -eq 'signoff-chimney-reaction.mp3' })
    $sign = @($after | Where-Object { $_.Name -eq 'signoff-sincere.mp3' })
    foreach ($v in @($santa + $react)) {
        if ($v.Slot -ne 40 -or $v.Song -notlike 'Santa Baby*') { $fail += ("{0} played on slot {1} {2}, want Santa Baby (slot 40)" -f $v.Name, $v.Slot, $v.Song) }
        if ($v.Music -ne 'Playing') { $fail += ("{0} did not play over playing music" -f $v.Name) }
        if ([double]$v.Duck -lt 0.44 -or [double]$v.Duck -gt 0.51) { $fail += ("{0} music level {1:n2}, want a slight duck 0.45-0.5" -f $v.Name, [double]$v.Duck) }
    }
    if ($santa.Count -eq 1) {
        "  Santa cue: santa-chimney.mp3 started {0:n1} s into Santa Baby (want 69)" -f $santa[0].Pos
        # The cue fires at 69 s; the slight duck fade (700 ms) + pre-roll (200 ms) + file open come before the voice.
        if ([double]$santa[0].Pos -lt 68.5 -or [double]$santa[0].Pos -gt 71.5) { $fail += ("Santa voice at {0:n1} s, want the 69 s cue (voice within ~2.5 s after it)" -f $santa[0].Pos) }
        $cueLog = @(Get-Content "$work/logs/sim.log" -ErrorAction SilentlyContinue | Where-Object { $_ -match 'SANTA CUE: ([0-9.]+) s into Santa Baby' })
        if ($cueLog.Count -lt 1) { $fail += 'no Santa cue trigger logged' }
        else { [void]($cueLog[0] -match 'SANTA CUE: ([0-9.]+) s into'); $ct = [double]$Matches[1]; "  Santa cue triggered at {0:n1} s into Santa Baby (want 69)" -f $ct; if ($ct -lt 69.0 -or $ct -gt 69.6) { $fail += ("Santa cue triggered at {0:n1} s, want 69 s" -f $ct) } }
        if ($BogusSantaTimeline) {
            $rej = @(Get-Content "$work/logs/sim.log" -ErrorAction SilentlyContinue | Where-Object { $_ -match 'ignoring media timeline' })
            if ($rej.Count -lt 1) { $fail += 'bogus Santa Baby timeline was not rejected' }
            if ($santa.Count -eq 1 -and [double]$santa[0].Pos -lt 68.5) { $fail += ("Santa cue fired early at {0:n1} s with a bogus playlist-level timeline" -f $santa[0].Pos) }
        }
    }
    if ($react.Count -eq 1 -and $santa.Count -eq 1) {
        $se = @($script:Voice | Where-Object { $_.Kind -eq 'end' -and $_.Name -eq 'santa-chimney.mp3' })
        if ($se.Count -ge 1) { $gap = ($react[0].At - $se[0].At).TotalSeconds; "  gap Santa end -> reaction start: {0:n2} s" -f $gap; if ($gap -lt 0.3 -or $gap -gt 0.8) { $fail += ("gap before the reaction {0:n2} s, want about 0.4 s" -f $gap) } }
        $re = @($script:Voice | Where-Object { $_.Kind -eq 'end' -and $_.Name -eq 'signoff-chimney-reaction.mp3' })
        if ($re.Count -ge 1) { "  reaction ends {0:n1} s into Santa Baby ({1:n1} s before the 2:09 end)" -f ($re[0].Pos), (129.0 - $re[0].Pos) }
    }
    # Jeff t349u crossfades: the sign-off starts 1.5 s into crossfade 1, while the ducked Santa Baby is still fading out.
    foreach ($v in $sign) { if ($v.Music -ne 'Playing') { $fail += 'sign-off did not start over the fading Santa Baby (crossfade 1)' } }
    # Order (Jeff t349u): tail end < [pair catch-up] < jump < Santa < reaction < crossfade 1 (bed in) < sign-off < Santa Baby paused
    # < advance to Silent Night < crossfade 2 (Silent Night up, bed out) < sign-off end < encore
    function LgT([string]$line) { if ($line -match '^\S+ \[(\d\d:\d\d:\d\d\.\d+)\]') { return [datetime]::ParseExact($Matches[1], 'HH:mm:ss.fff', $null) } ; return $null }
    function LgIx([string]$pat) { for ($k = 0; $k -lt $lgAll.Count; $k++) { if ($lgAll[$k] -match $pat) { return $k } }; return -1 }
    $iTailL = LgIx 'clip done: bingo-3rd-tail'
    if ($NoTails) { $iTailL = LgIx 'SPOT .*GAME OVER' }
    $seq = [ordered]@{}
    $seq['3rd tail end'] = $iTailL
    if ($catchup -and -not $c14Before) {
        $seq['spot 14 lead-in after the 3rd tail'] = LgIx 'playing spot-14-leadin\.mp3'
        $seq['S-JB after the spot 14 lead-in'] = LgIx 'playing stinger-jingle-bell-rock\.mp3'
    } elseif ($catchup) {
        $seq['S-JB after the 3rd tail (spot 14 already played)'] = LgIx 'playing stinger-jingle-bell-rock\.mp3'
    }
    $seq['awards jump'] = LgIx 'AWARDS JUMP: (from|already on)'
    $seq['Santa clip'] = LgIx 'clip start: santa-chimney'
    $seq['reaction'] = LgIx 'clip start: signoff-chimney-reaction'
    $seq['crossfade 1 start (goodbye bed in)'] = LgIx 'CROSSFADE 1: starts'
    $seq['sign-off'] = LgIx 'clip start: signoff-sincere'
    $seq['Santa Baby paused (crossfade 1 done)'] = LgIx 'CROSSFADE 1 done'
    $seq['advance to Silent Night'] = LgIx 'ADVANCE: from Santa Baby'
    $seq['crossfade 2 (Silent Night up, bed out)'] = LgIx 'CROSSFADE 2: '
    $seq['sign-off end'] = LgIx 'clip done: signoff-sincere'
    $seq['encore'] = LgIx 'SPOT \(encore'
    $prevK = $null; $prevV = -1
    foreach ($k in $seq.Keys) {
        $v = $seq[$k]
        if ($v -lt 0) { $fail += "order: no $k"; continue }
        if ($v -le $prevV) { $fail += "order: $k is not after $prevK" }
        $prevV = $v; $prevK = $k
    }
    "  order: " + (($seq.Keys | ForEach-Object { $_ }) -join ' < ')
    # crossfade timing
    $reE = LgIx 'clip done: signoff-chimney-reaction'
    $x1 = $seq['crossfade 1 start (goodbye bed in)']
    if ($reE -ge 0 -and $x1 -ge 0) { $d = ((LgT $lgAll[$reE]) - (LgT $lgAll[$x1])).TotalSeconds; if ($d -lt 0) { $d += 86400 }
        "  crossfade 1 starts {0:n2} s before the reaction ends (want about 0.4)" -f $d
        if ($d -lt 0.1 -or $d -gt 0.8) { $fail += ("crossfade 1 starts {0:n2} s before the reaction end" -f $d) } }
    $sgS = $seq['sign-off']
    if ($x1 -ge 0 -and $sgS -ge 0) { $d = ((LgT $lgAll[$sgS]) - (LgT $lgAll[$x1])).TotalSeconds; if ($d -lt 0) { $d += 86400 }
        "  sign-off starts {0:n2} s after crossfade 1 starts (want about 1.5)" -f $d
        if ($d -lt 1.2 -or $d -gt 2.0) { $fail += ("sign-off starts {0:n2} s into crossfade 1" -f $d) } }
    $x2 = $seq['crossfade 2 (Silent Night up, bed out)']; $sgE = $seq['sign-off end']
    if ($x2 -ge 0 -and $sgE -ge 0) { $d = ((LgT $lgAll[$sgE]) - (LgT $lgAll[$x2])).TotalSeconds; if ($d -lt 0) { $d += 86400 }
        "  Silent Night comes up {0:n2} s before the sign-off ends (want about 2.0; Jeff t405u: crossfade starts 2 s before the sign-off end)" -f $d
        if ($d -lt 1.5 -or $d -gt 2.6) { $fail += ("crossfade 2 starts {0:n2} s before the sign-off end" -f $d) } }
    if ($catchup) {
        $l14 = @($starts | Where-Object { $_.Name -eq 'spot-14-leadin.mp3' })
        $jb = @($starts | Where-Object { $_.Name -eq 'stinger-jingle-bell-rock.mp3' })
        if ($l14.Count -ne 1) { $fail += "spot 14 lead-in played $($l14.Count) times (want 1)" }
        # Jeff t401u: when the pair's pinned breaks already passed in this pass, the PAIR SAFETY NET plays spot 14 at the next
        # break and S-JB at the break after it (the finale never stalls more than one song) instead of waiting for the next pass.
        $pairNet = [bool](@($lgAll | Where-Object { $_ -match 'PAIR SAFETY NET: ' }).Count)
        if ($pairNet) { "  pair safety net used: spot 14 on '{0}', S-JB on '{1}'" -f $(if ($l14.Count) { $l14[0].Song } else { '-' }), $(if ($jb.Count) { $jb[0].Song } else { '-' }) }
        if ($l14.Count -ne 1) { }
        elseif ($pairNet) { if ($jb.Count -eq 1 -and $jb[0].Ix -ne ($l14[0].Ix + 1)) { $fail += "safety net: S-JB not at the break right after spot 14's (songs $($l14[0].Ix) / $($jb[0].Ix))" } }
        elseif ($l14[0].Song -notlike 'Carol Of The Bells*') { $fail += "spot 14 lead-in on '$($l14[0].Song)'" }
        if ($jb.Count -ne 1) { $fail += "S-JB played $($jb.Count) times (want 1)" }
        elseif (-not $pairNet -and $jb[0].Song -notlike 'Dance of the Sugar Plum*') { $fail += "S-JB on '$($jb[0].Song)'" }
        $between = @($after | Where-Object { $_.Name -ne 'spot-14-leadin.mp3' -and $_.Name -ne 'stinger-jingle-bell-rock.mp3' -and $_.Name -notlike 'santa-*' -and $_.Name -notlike 'signoff-*' -and $_.Name -notlike 'encore*' })
        if ($between.Count) { $fail += ("unexpected voices after the 3rd tail: {0}" -f (($between | ForEach-Object { $_.Name }) -join ', ')) }
        if (@($starts | Where-Object { $_.Name -like 'missed-update-*' }).Count) { $fail += 'a missed-update stand-in played after the game was over' }
        if (-not $c14Before -and -not (@($lgAll | Where-Object { $_ -match 'PAIR AFTER 3RD BINGO: spot 14 lead-in only' }).Count)) { $fail += 'no lead-in-only log for the catch-up spot 14' }
    } elseif (@($starts | Where-Object { $_.Name -eq 'spot-14-leadin.mp3' }).Count -ne 1) { $fail += 'spot 14 lead-in did not play exactly once' }
    # songs from the awards jump to Hosanna
    $aw = @(); $seenJump = $false
    $evAw = @($ev)
    if (@($lgAll | Where-Object { $_ -match 'AWARDS JUMP: already on Santa Tell Me' }).Count) {
        # Jeff t357u: after the pair catch-up (or when the 3rd bingo lands on the Deep House Jingle Bell Rock) Santa Tell Me follows
        # naturally; build the song list from the helper log instead of the Next events.
        $aw += 'Santa Tell Me'; $seenJump = $true
        $evAw = @($lgAll | Where-Object { $_ -match 'AWARDS JUMP: already on' } | Select-Object -First 1)
        $ix = [array]::IndexOf($lgAll, $evAw[0])
        $evAw = @($lgAll[$ix..($lgAll.Count - 1)] | ForEach-Object { if ($_ -match 'Track change \(\d+ since last spot\): (.+?) --') { 'song starts: ' + $Matches[1] + ' --' } elseif ($_ -match 'ADVANCE: reached (.+?) --') { 'song starts: ' + $Matches[1] + ' --' } else { '' } })
    }
    foreach ($e in $evAw) {
        if (-not $seenJump -and $e -match 'Next -> Santa Tell Me') { $seenJump = $true; $aw += 'Santa Tell Me'; continue }
        if ($seenJump -and $e -match '(song starts|Next ->):? (.+?) --') { $aw += $Matches[2]; if ($Matches[2] -like 'Hosanna*') { break } }
        elseif ($seenJump -and $e -match 'Next -> (.+?) --') { $aw += $Matches[1] }
    }
    "  songs after the 3rd tail: " + ($aw -join ' > ')
    $want = @('Santa Tell Me', 'Feliz Navidad', 'Mele Kalikimaka', 'Pass Me A Pint', 'Santa Baby', 'Silent Night')
    for ($k = 0; $k -lt $want.Count; $k++) { if ($aw.Count -le $k -or $aw[$k] -notlike ($want[$k] + '*')) { $fail += ("awards order broken at position {0}: want {1}" -f ($k + 1), $want[$k]); break } }
    if (-not ($aw | Where-Object { $_ -like 'Hosanna*' })) { $fail += 'Hosanna not reached' }
    foreach ($v in $after) { if ($v.Slot -ge 36 -and $v.Slot -le 39) { $fail += ("clip {0} played during the awards (slot {1})" -f $v.Name, $v.Slot) } }
    $enc = @($starts | Where-Object { $_.Name -like 'encore*' })
    if ($true) {
        if ($enc.Count -ne 1) { $fail += "encore played $($enc.Count) times (want 1)" }
        elseif ($starts.Count -gt 0 -and $starts[-1].Name -ne $enc[0].Name) { $fail += 'encore was not the last voice' }
    }
    "  encore voices: " + $(if ($enc.Count) { ($enc | ForEach-Object { $_.Name }) -join ', ' } else { '(none)' })
    $encLog = @(Get-Content "$work/logs/sim.log" -ErrorAction SilentlyContinue | Where-Object { $_ -match 'ENCORE:' })
    if ($VanishAfterHosanna -and -not $SkipLastSong) {
        if (-not ($encLog | Where-Object { $_ -match 'duration table' })) { $fail += 'encore did not fire via the Hosanna duration-table timer after the media session vanished' }
        if (@($encLog | Where-Object { $_ -match 'playing the encore|no encore clip' }).Count -gt 1) { $fail += 'encore fired more than once after the media session vanished' }
    }
    if ($SkipLastSong) {
        if (-not ($encLog | Where-Object { $_ -match 'media session ended|duration table|Hosanna ended' })) { $fail += 'encore fallback did not fire after Hosanna was skipped/ended early' }
        if ($enc.Count -ne 1) { $fail += "skip/early-end encore played $($enc.Count) times (want 1)" }
    }
}
$lg = @(Get-Content "$work/logs/sim.log" -ErrorAction SilentlyContinue)
$lg | Where-Object { $_ -match 'AWARDS|CLOSING|ENCORE|GAME OVER|bingo splice|Encore done' } | ForEach-Object { '  log: ' + ($_ -replace '^\S+ \S+ ', '') }
if (-not ($lg | Where-Object { $_ -match 'AWARDS JUMP: (reached|already on)' })) { $fail += 'no awards jump to Santa Tell Me logged' }
$songs = @(Get-Content "$work/logs/sim.log" -ErrorAction SilentlyContinue | Where-Object { $_ -match 'song starts|Next ->' })
if ($script:Running) { $fail += 'autopilot still running at the end (should stop after the encore)' }
"  events:"; $script:Events | Select-Object -Last 60 | ForEach-Object { "    " + $_ }
"  music events (songs started / Next):"; $songs | ForEach-Object { '    ' + $_ } | Select-Object -Last 16
# ---- Beds (Jeff t342u): one update bed for every bed use, the separate goodbye bed only under the sign-off ----
"  bed events:"
foreach ($b in $script:BedLog) { "    {0} {1} {2} (music {3}, vol {4:n3}, offset {5:n2}s)" -f $b.At.ToString('HH:mm:ss.fff'), $b.What, $b.File, $b.Music, $b.Vol, $b.Off }
$bedPlays = @($script:BedLog | Where-Object { $_.What -eq 'play' })
$gbPlays = @($bedPlays | Where-Object { $_.File -like 'goodbye-bed*' })
$ubPlays = @($bedPlays | Where-Object { $_.File -like 'update-bed*' })
$other = @($bedPlays | Where-Object { $_.File -notlike 'goodbye-bed*' -and $_.File -notlike 'update-bed*' })
if ($other.Count) { $fail += ("unexpected bed file played: {0}" -f (($other | ForEach-Object { $_.File }) -join ', ')) }
$vs = @($script:Voice | Where-Object { $_.Kind -eq 'start' })
$ve = @($script:Voice | Where-Object { $_.Kind -eq 'end' })
$soS = @($vs | Where-Object { $_.Name -eq 'signoff-sincere.mp3' }) | Select-Object -First 1
$soE = @($ve | Where-Object { $_.Name -eq 'signoff-sincere.mp3' }) | Select-Object -First 1
$enS = @($vs | Where-Object { $_.Name -like 'encore*' }) | Select-Object -First 1
# goodbye bed (Jeff t349u): exactly one start, at the start of crossfade 1 (under the ducked, fading Santa Baby), -17 dB
if ($gbPlays.Count -ne 1) { $fail += "goodbye bed started $($gbPlays.Count) times (want 1)" }
else {
    $g = $gbPlays[0]
    if ($g.Music -ne 'Playing') { $fail += 'goodbye bed did not start under the playing (ducked) Santa Baby at crossfade 1' }
    if ($null -eq $soS) { $fail += 'no sign-off voice' }
    else {
        $lead = ($soS.At - $g.At).TotalSeconds
        $lead = ($soS.At - $g.At).TotalSeconds
        "  goodbye bed: started {0:n2}s before the sign-off voice (want about 1.5, crossfade 1)" -f $lead
        if ($lead -lt 1.2 -or $lead -gt 2.0) { $fail += ("goodbye bed lead before the sign-off {0:n2}s (want 1.2-2.0)" -f $lead) }
        # fade-in: smoothstep over santa_to_bed_ms (3500 ms)
        $gbDb = [double](Get-Content "$work/repo/helper/run-of-show.json" -Raw | ConvertFrom-Json).finale.goodbye_bed_gain_db
        $tgt = [double]$script:Config.Volume * [Math]::Pow(10.0, $gbDb / 20.0)
        $full = @($script:BedVol | Where-Object { $_.File -like 'goodbye-bed*' -and $_.At -ge $g.At -and $_.Vol -ge 0.98 * $tgt }) | Select-Object -First 1
        if ($full) { $fi = ($full.At - $g.At).TotalMilliseconds; "  goodbye bed: fade-in reached full level after {0:n0} ms (want about 3500)" -f $fi; if ($fi -lt 3200 -or $fi -gt 3800) { $fail += ("goodbye bed fade-in {0:n0} ms" -f $fi) } }
        else { $fail += ("goodbye bed never reached its {0} dB level" -f $gbDb) }
        $pk = ($script:BedVol | Where-Object { $_.File -like 'goodbye-bed*' } | Measure-Object -Property Vol -Maximum).Maximum
        "  goodbye bed: peak volume {0:n3} (target {1:n3} = {2} dB re voice)" -f $pk, $tgt, $gbDb
        if ([Math]::Abs($pk - $tgt) -gt 0.003) { $fail += ("goodbye bed level is not {0} dB" -f $gbDb) }
        if ($gbDb -ne -17) { $fail += ("goodbye_bed_gain_db is {0}, want -17 (Jeff t349u)" -f $gbDb) }
    }
    # stopped before the music resumes into Silent Night
    $gStop = @($script:BedLog | Where-Object { $_.What -eq 'stop' -and $_.File -like 'goodbye-bed*' -and $_.At -ge $g.At }) | Select-Object -First 1
    $res = @($script:Events | Where-Object { $_ -match '\[music\] RESUMED' })
    if ($null -eq $gStop) { $fail += 'goodbye bed never stopped' }
    else {
        if ($soE -and $gStop.At -gt $soE.At.AddSeconds(0.05)) { $fail += 'goodbye bed stopped after the sign-off ended' }
        if ($soE -and $gStop.At -lt $soE.At.AddSeconds(-3.0)) { $fail += 'goodbye bed stopped more than 3 s before the sign-off ended' }
        $resAfter = @($script:Events | Where-Object { $_ -match '\[music\] RESUMED' -and $_ -match 'signoff' })
        if ($soE) { "  goodbye bed: stopped {0:n2}s after the sign-off ended" -f ($gStop.At - $soE.At).TotalSeconds }
    }
}
# the goodbye bed must not be running while Silent Night / later music plays
$gbAny = @($bedPlays | Where-Object { $_.File -like 'goodbye-bed*' })
# update bed: only under boards before the awards and under the encore
foreach ($u in $ubPlays) {
    if ($soS -and $enS -and $u.At -gt $soS.At.AddSeconds(-30) -and $u.At -lt $enS.At.AddSeconds(-1)) { $fail += ("update bed started at {0} during the sign-off / closing" -f $u.At.ToString('HH:mm:ss')) }
}
if ($enS) {
    $ubEnc = @($ubPlays | Where-Object { [Math]::Abs(($_.At - $enS.At).TotalSeconds) -lt 3 })
    "  update bed starts: {0} total; near the encore: {1}; goodbye bed starts: {2}" -f $ubPlays.Count, $ubEnc.Count, $gbPlays.Count
}
if ($script:Violations.Count -gt 0) { $fail += 'bed/music overlap' }
if ($fail.Count) { "AWARDS/FINALE: FAIL - " + ($fail -join '; '); exit 1 }
"AWARDS/FINALE: PASS"
if (-not $ReliabilityChild -and -not $SkipLastSong) {
    "RELIABILITY: running Hosanna skip/early-end fallback case"
    $childArgs = @('-NoProfile', '-File', $PSCommandPath, '-SkipLastSong', '-ReliabilityChild', '-Case', $Case)
    if ($DryRunList) { $childArgs += '-DryRunList' }
    if ($Encore) { $childArgs += '-Encore' }
    if ($GoodbyeBed) { $childArgs += '-GoodbyeBed' }
    if ($NoTails) { $childArgs += '-NoTails' }
    if ($Live14) { $childArgs += '-Live14' }
    if ($NoBreakIn) { $childArgs += '-NoBreakIn' }
    $pwshExe = (Get-Process -Id $PID).Path
    & $pwshExe @childArgs
    if ($LASTEXITCODE -ne 0) { "AWARDS/FINALE: FAIL - skip/early-end reliability case"; exit 1 }
    "RELIABILITY: PASS (bogus Santa Baby timeline, vanished session after Hosanna, skip/early-end fallback)"
}
exit 0
