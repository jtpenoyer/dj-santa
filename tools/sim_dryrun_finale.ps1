#requires -Version 5.1
<#
.SYNOPSIS
    Fake-clock simulation of the 3rd-bingo path with no hotkeys (Jeff t330u, t336u, t338u): 3rd tail -> awards jump to Santa Tell Me ->
    awards songs -> Santa Baby 1:09: Santa chimney clip + chimney reaction (ducked) -> pause -> sincere sign-off -> advance to
    Josh Garrels Silent Night -> resume -> encore after Hosanna -> autopilot stops.
    Run: pwsh -NoProfile -File tools/sim_awards_finale.ps1 [-Encore] [-GoodbyeBed]   (-Encore swaps in a dummy encore; -GoodbyeBed adds a dummy goodbye bed)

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
<#
.SYNOPSIS
    Dry-run finale test (Jeff t346u): the DRY-RUN list + config.dryrun.json, starting at Santa Baby (or a manual jump to it).
.DESCRIPTION
    -Scenario start   : DryRunStartTitle 'Santa Baby', DryRunStartArtist 'Galactic Groove'; playlist begins on Santa Baby.
    -Scenario flag    : "DryRunFinale": true, no start song; playlist begins on Santa Baby.
    -Scenario jump    : "DryRunFinale": true; playlist begins on Pass Me A Pint; Jeff jumps manually to Santa Baby 20 s in.
    -Scenario tellme  : start song Santa Tell Me (slot 36); the five awards songs, then the finale.
    -Scenario off     : default dry run (no flag, no start song) starting on Santa Baby: no finale (the t346u failure).
    -Scenario night   : NIGHT list with DryRunFinale true: must be ignored (night behavior unchanged).
#>
param(
    [ValidateSet('start', 'flag', 'jump', 'tellme', 'off', 'night')]
    [string]$FinScenario = 'start',
    [string]$HelperPath = '',
    [switch]$Encore,              # add a dummy encore clip (the real encore is not recorded)
    [switch]$GoodbyeBed,          # add a dummy goodbye bed (the real goodbye bed is not recorded)
    [switch]$NoTails,             # hide the tail files: prefixes play alone (missing-tail fallback)
    [switch]$Live14,               # publish a live clip for board 14 (default: lead-in + stand-in)
    [double]$PollMs = 500,
    [double]$DetectLagSec = 0.6,
    [double]$DurationErrorSec = 0.0
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoSrc = Split-Path -Parent $PSScriptRoot
$src = Join-Path $repoSrc 'helper/DJSanta.ps1'
$src = Join-Path $repoSrc 'helper/DJSanta.ps1'; if ($HelperPath) { $src = $HelperPath }
$work = Join-Path ([IO.Path]::GetTempPath()) ("djfin-" + $FinScenario + "-" + [guid]::NewGuid().ToString('N').Substring(0, 6))
New-Item -ItemType Directory -Force -Path "$work/repo/helper/assets", "$work/repo/clips/final", "$work/live", "$work/cache", "$work/logs" | Out-Null
$listName = $(if ($FinScenario -eq 'night') { 'run-of-show.json' } else { 'run-of-show.dryrun.json' })
Copy-Item (Join-Path $repoSrc "helper/$listName") "$work/repo/helper/run-of-show.json"
Copy-Item (Join-Path $repoSrc 'helper/run-of-show.dryrun.json') "$work/repo/helper/"
New-Item -ItemType Directory -Force "$work/repo/clips/dryrun" | Out-Null
Copy-Item (Join-Path $repoSrc 'clips/dryrun/live-update-inserted-here.mp3') "$work/repo/clips/dryrun/"
Copy-Item (Join-Path $repoSrc 'helper/track-durations.json') "$work/repo/helper/"
function Probe([string]$f) { return [double]((& ffprobe -v error -show_entries format=duration -of csv=p=0 $f) | Select-Object -First 1) }
$script:ClipLen = @{}
$dry = Get-Content (Join-Path $repoSrc "helper/$listName") -Raw | ConvertFrom-Json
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
switch ($FinScenario) {
    'start'  { $cfg | Add-Member -Force NoteProperty DryRunStartTitle 'Santa Baby'; $cfg | Add-Member -Force NoteProperty DryRunStartArtist 'Galactic Groove' }
    'tellme' { $cfg | Add-Member -Force NoteProperty DryRunStartTitle 'Santa Tell Me'; $cfg | Add-Member -Force NoteProperty DryRunStartArtist 'Ariana Grande' }
    default  { $cfg | Add-Member -Force NoteProperty DryRunStartTitle ''; $cfg | Add-Member -Force NoteProperty DryRunStartArtist '' }
}
$cfg | Add-Member -Force NoteProperty DryRunFinale ($FinScenario -in @('flag', 'jump', 'night'))
$cfg | Add-Member -Force NoteProperty RunOfShowPath $(if ($FinScenario -eq 'night') { 'run-of-show.json' } else { 'run-of-show.dryrun.json' })
$cfg | ConvertTo-Json -Depth 5 | Set-Content "$work/config.json"
$EventKey = [string]$cfg.EventKey

$SimScenario = 'live'; $DropSlots = ''; $PS51Json = $false; $Missing = $false; $HelperPath = ''; $ShortClip = ''; $Timeline = 'none'; $StepCostMs = 60; $SyncCostSec = 0.5; $PauseLatencySec = 0.12; $SkipLatencySec = 0.6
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
$slotOrder = switch ($FinScenario) { 'jump' { @(39..48) } 'tellme' { @(36..48) } default { @(40..48) } }
$script:Playlist = @()
$passNo = 1
foreach ($sl in $slotOrder) {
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
$script:SupaRows = @(); $script:SupaDown = ($FinScenario -eq 'supadown'); $script:HttpLog = @{}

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
if (Get-Command Initialize-DryRunFinale -ErrorAction SilentlyContinue) { Initialize-DryRunFinale }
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
$script:Jumped = $false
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
$bingoSong = switch ('third') { 'late' { "A Mad Russian*" } 'early' { 'Santa Claus Is Coming To Town*' } default { 'Rudolph the Red-Nosed*' } }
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
    if ($FinScenario -eq 'jump' -and -not $script:Jumped -and $script:Playlist[$script:SongIx].Slot -eq 39 -and $script:Pos -ge 20 -and $script:MStatus -eq 'Playing') {
        $script:Jumped = $true; $script:SongIx++; $script:Pos = 0.0; Song-Started; $script:NoLag[$script:SongIx] = $true
        Ev ("[jeff] MANUAL JUMP -> {0} -- {1}" -f $script:Playlist[$script:SongIx].T, $script:Playlist[$script:SongIx].A)
    }
    foreach ($k in @($liveAt.Keys)) {
        if (-not $published.ContainsKey($k) -and $cur.T -like $liveAt[$k][0] -and $script:Pos -ge $liveAt[$k][1] -and $cur.Pass -eq 1) { Publish-FakeLive $k; $published[$k] = $true; if ($k -eq 'next') { $published['nextAt'] = $script:Now } }
    }
    if ($false -and -not $published.ContainsKey('final') -and $cur.T -like 'Dance of the Sugar Plum*' -and $cur.Pass -eq 1 -and $script:Pos -ge 5) { Publish-FakeLive '15' $true; $published['final'] = $true }
    # 2nd bingo: a second slot 'next' clip, published about 150 s after the 1st-bingo clip. It must play with NO tail.
    if ($published.ContainsKey('next') -and -not $published.ContainsKey('second') -and ($script:Now - $published['nextAt']).TotalSeconds -ge 150) { Publish-FakeLive 'next'; $published['second'] = $true }
}
$stoppedAt = $script:Now
$starts = @($script:Voice | Where-Object { $_.Kind -eq 'start' })
$names = @($starts | ForEach-Object { $_.Name })
$fail = @()
$lg = @(Get-Content "$work/logs/sim.log" -ErrorAction SilentlyContinue)
"  voice order: " + $(if ($names.Count) { ($starts | ForEach-Object { '{0} @{1} ({2:n1}s in, music {3}, vol {4:n2})' -f $_.Name, $_.Song, $_.Pos, $_.Music, $_.Duck }) -join ' > ' } else { '(none)' })
$lg | Where-Object { $_ -match 'DRY-RUN FINALE|DryRunFinale|START SONG|SANTA CUE|SIGNOFF|ADVANCE|ENCORE|Encore done|Run of show complete|goodbye bed|AWARDS' } | ForEach-Object { '  log: ' + ($_ -replace '^\S+ \S+ ', '') }
$ev = @($script:Events)
function EvIx([string]$pat, [int]$from) { for ($k = [Math]::Max(0, $from); $k -lt $ev.Count; $k++) { if ($ev[$k] -match $pat) { return $k } }; return -1 }
if ($FinScenario -in @('off', 'night')) {
    $fin = @($names | Where-Object { $_ -match 'santa-chimney|signoff|encore' })
    if ($fin.Count) { $fail += ("finale audio played without the finale test armed: {0}" -f ($fin -join ', ')) }
    if ($lg | Where-Object { $_ -match 'DRY-RUN FINALE \(' }) { $fail += 'DRY-RUN FINALE armed when it should not be' }
    if ($FinScenario -eq 'night' -and -not ($lg | Where-Object { $_ -match 'DryRunFinale is set but the run of show is' })) { $fail += 'night list: DryRunFinale not reported as ignored' }
    "  finale audio played: " + $(if ($fin.Count) { $fin -join ', ' } else { 'none' })
    "  autopilot running at end: $([bool]$script:Running)"
} else {
    if (-not ($lg | Where-Object { $_ -match 'DRY-RUN FINALE \(' })) { $fail += 'DRY-RUN FINALE not armed' }
    $want = @('santa-chimney.mp3', 'signoff-chimney-reaction.mp3', 'signoff-sincere.mp3', 'encore.mp3')
    if (($names -join '>') -ne ($want -join '>')) { $fail += ("voices are [{0}], want [{1}]" -f ($names -join ' > '), ($want -join ' > ')) }
    $santa = @($starts | Where-Object { $_.Name -eq 'santa-chimney.mp3' })
    $react = @($starts | Where-Object { $_.Name -eq 'signoff-chimney-reaction.mp3' })
    $sign = @($starts | Where-Object { $_.Name -eq 'signoff-sincere.mp3' })
    foreach ($v in @($santa + $react)) {
        if ($v.Slot -ne 40) { $fail += ("{0} played on slot {1}, want Santa Baby (40)" -f $v.Name, $v.Slot) }
        if ($v.Music -ne 'Playing') { $fail += ("{0} did not play over playing music" -f $v.Name) }
        if ([double]$v.Duck -lt 0.44 -or [double]$v.Duck -gt 0.51) { $fail += ("{0} music level {1:n2}, want 0.45-0.5" -f $v.Name, [double]$v.Duck) }
    }
    $cueLog = @($lg | Where-Object { $_ -match 'SANTA CUE: ([0-9.]+) s into Santa Baby' })
    if ($cueLog.Count -lt 1) { $fail += 'no Santa cue trigger logged' } else { [void]($cueLog[0] -match 'SANTA CUE: ([0-9.]+) s into'); $ct = [double]$Matches[1]; "  Santa cue triggered at {0:n1} s into Santa Baby (want 69)" -f $ct; if ($ct -lt 69.0 -or $ct -gt 70.5) { $fail += ("Santa cue at {0:n1} s" -f $ct) } }
    if ($santa.Count -eq 1) { "  Santa voice started {0:n1} s into Santa Baby, {1:n1} s after Go Live" -f $santa[0].Pos, ($santa[0].At - $script:T0).TotalSeconds }
    # Jeff t349u crossfades: the sign-off starts 1.5 s into crossfade 1, over the ducked Santa Baby that is fading out.
    foreach ($v in $sign) { if ($v.Music -ne 'Playing') { $fail += 'sign-off did not start over the fading Santa Baby (crossfade 1)' } }
    function LgT([string]$line) { if ($line -match '^\S+ \[(\d\d:\d\d:\d\d\.\d+)\]') { return [datetime]::ParseExact($Matches[1], 'HH:mm:ss.fff', $null) } ; return $null }
    function LgIx([string]$pat) { for ($k = 0; $k -lt $lg.Count; $k++) { if ($lg[$k] -match $pat) { return $k } }; return -1 }
    $seq = [ordered]@{}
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
    "  order: " + (($seq.Keys) -join ' < ')
    function LgDiff([int]$a, [int]$b) { $d = ((LgT $lg[$b]) - (LgT $lg[$a])).TotalSeconds; if ($d -lt 0) { $d += 86400 }; return $d }
    $reE = LgIx 'clip done: signoff-chimney-reaction'; $x1 = $seq['crossfade 1 start (goodbye bed in)']
    if ($reE -ge 0 -and $x1 -ge 0) { $d = LgDiff $x1 $reE; "  crossfade 1 starts {0:n2} s before the reaction ends (want about 0.4)" -f $d; if ($d -lt 0.1 -or $d -gt 0.8) { $fail += ("crossfade 1 starts {0:n2} s before the reaction end" -f $d) } }
    if ($x1 -ge 0 -and $seq['sign-off'] -ge 0) { $d = LgDiff $x1 $seq['sign-off']; "  sign-off starts {0:n2} s after crossfade 1 starts (want about 1.5)" -f $d; if ($d -lt 1.2 -or $d -gt 2.0) { $fail += ("sign-off starts {0:n2} s into crossfade 1" -f $d) } }
    if ($seq['crossfade 2 (Silent Night up, bed out)'] -ge 0 -and $seq['sign-off end'] -ge 0) { $d = LgDiff $seq['crossfade 2 (Silent Night up, bed out)'] $seq['sign-off end']; "  Silent Night comes up {0:n2} s before the sign-off ends (want about 2.0, Jeff t405u)" -f $d; if ($d -lt 1.5 -or $d -gt 2.6) { $fail += ("crossfade 2 starts {0:n2} s before the sign-off end" -f $d) } }
    if (@($lg | Where-Object { $_ -match '\[music\] PAUSED|pause before the sign-off' }).Count) { }
    if ($lg | Where-Object { $_ -match 'AWARDS JUMP' }) { $fail += 'an awards jump happened (should not in the finale test)' }
    if ($script:Running) { $fail += 'autopilot still running at the end (should stop after the encore)' }
    $gb = @($script:BedLog | Where-Object { $_.What -eq 'play' -and $_.File -like 'goodbye-bed*' })
    $ub = @($script:BedLog | Where-Object { $_.What -eq 'play' -and $_.File -like 'update-bed*' })
    "  bed starts: goodbye {0}, update {1}" -f $gb.Count, $ub.Count
    foreach ($b in $script:BedLog) { "    {0} {1} {2} (music {3})" -f $b.At.ToString('HH:mm:ss.fff'), $b.What, $b.File, $b.Music }
    if ($gb.Count -ne 1) { $fail += "goodbye bed started $($gb.Count) times (want 1)" }
    elseif ($gb[0].Music -ne 'Playing') { $fail += 'goodbye bed did not start under the playing (ducked) Santa Baby at crossfade 1' }
    if ($script:Violations.Count -gt 0) { $fail += 'bed/music overlap' }
}
"  events:"; $script:Events | Select-Object -Last 50 | ForEach-Object { "    " + $_ }
if ($fail.Count) { "DRYRUN FINALE ($FinScenario): FAIL - " + ($fail -join '; '); exit 1 } else { "DRYRUN FINALE ($FinScenario): PASS"; exit 0 }
