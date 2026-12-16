#requires -Version 5.1
<#
.SYNOPSIS
    Fake-clock simulation of DRY RUN 3 (spots 1-3 + the Faith Noel stinger, PINNED breaks) through the real DJSanta.ps1 functions.

.DESCRIPTION
    Loads the helper's functions, stubs only the edges (media session, per-app volume, MediaPlayer,
    the clock, Start-Sleep and HTTP), and plays Jeff's playlist with the real dry-run run of show
    (helper/run-of-show.dryrun.json), the real duration table (helper/track-durations.json) and
    real clip lengths. Live clips come from a FAKE Supabase dj_live_clips listing + fake raw URLs
    (Invoke-HttpGet is mocked; no network, no credits). The GitHub API answers 403 (rate limit) and
    the raw manifest is served from a local file, like dry run 1's failure.

    Checks: spot 1 only on Nat King Cole (title AND artist), ~90 s into the song, mid-clip Next to
    Faith Noel and an instant restore; stinger skipped cleanly while its file is missing (or played
    ~10 s before Faith Noel ends with -Scenario stinger); spot 2 is pinned to the Relient K -> Jingle Bell Rock break and starts ~5 s before Relient K
    ends; spot 3 is pinned to the Run Run Rudolph -> Holly Jolly Christmas break (lead-in ~5 s early, ducked under the outro), then pause + bed + live clip;
    the bed never plays while Apple Music is playing and is stopped before every resume; telemetry
    rows queued for every track change / spot / clip; the autopilot stops after spot 3.

.EXAMPLE
    pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario live              # Supabase row at Go Live + 11:00
    pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario live -StartAt cole
    pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario missing           # no live clip -> lead-in + stand-in
    pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario nostandin         # no live clip, no stand-in -> lead-in alone (ducked)
    pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario late              # clip lands after spot 3 (ignored, logged)
    pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario supadown          # Supabase down -> GitHub manifest fallback
    pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario stinger           # a stinger file exists -> plays before Relient K
    pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario live -DropSlots 5       # Relient K never plays: spot 2 fires late at the next break (logged)
    pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario live -DurationErrorSec 1.5   # songs run 1.5 s longer than the table
#>
param(
    [ValidateSet('live', 'missing', 'nostandin', 'late', 'supadown', 'stinger')]
    [string]$Scenario = 'live',
    # Table slots removed from the simulated playlist (comma list), e.g. '5' = Relient K never plays: a missed pin.
    [string]$DropSlots = '',
    [ValidateSet('before', 'later', 'songend')]
    [string]$SplitPauseAt = 'before',
    [ValidateSet('faithhill', 'jw', 'cole')]
    [string]$StartAt = 'jw',
    [double]$PublishAtMin = 11.0,
    [double]$SkipLatencySec = 0.6,
    [double]$DurationErrorSec = 0.0,
    [string]$FakeLiveClip = '',
    # --- environment realism (dry run 2 lessons) ---
    [string]$HelperPath = '',                 # helper script to load (default: the repo's); use an older copy to reproduce a bug
    [double]$PollMs = 500,                    # main-loop sleep when idle (PollIntervalMilliseconds)
    [double]$StepCostMs = 60,                 # time one media-session snapshot takes (WinRT calls)
    [double]$SyncCostSec = 0.5,               # time a live-clip sync blocks the loop (HTTP); dry run 2 heartbeats show passes <= ~0.5 s even across syncs. Use 2.5-6 as a stress test
    [double]$CoarseTickSec = 0,               # >0: force the loop to sleep this long every pass (coarse-tick hypothesis)
    [ValidateSet('none', 'stale', 'good')]
    [string]$Timeline = 'none',               # player timeline: none (Apple Music web desk test), stale (position stuck at 0), good
    [double]$DetectLagSec = 0.6,              # how long after the audio changes the media session shows the new title
    [double]$PauseLatencySec = 0.12,          # TryPauseAsync -> audio actually stops
    [switch]$UseTimeline,                     # config UseTimelineForTrackEnd=true (the dry run 2 setting; reproduces a stale player timeline)
    [switch]$NoVolume,                        # per-app volume unavailable (Core Audio hold fails)
    [string]$SilentClip = '',                 # clip file name whose audio session stays silent (peak 0): the helper must log it and NOT report played=True
    [string]$ShortClip = '',                  # clip file name that stops 3 s early (position short of its length): not played either
    [switch]$NewSession,                      # scenario B: a NEW Chrome audio session (other renderer pid) opens 0.5 s after the song
                                              # change inside spot 2, at full volume; the helper must adopt it (duck it) mid-spot
    [switch]$NewSessionOtherDevice,           # like -NewSession, but the new session is a non-browser app on another device: not adopted
    [switch]$PS51Json,                        # emulate Windows PowerShell 5.1: a top-level JSON array is ONE object through ConvertFrom-Json
    [double]$MinGapOverride = -1,             # override MinGapMinutes from the config (e.g. 5 vs 4)
    [string]$ConfigName = 'config.dryrun.json',
    [switch]$PlainPause,                      # spot 3 is a plain live pause board (no lead-in/stand-in), like the night's boards
    [string]$ConfigOverride = ''                         # extra config overrides: 'Key=Value;Key=Value'
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoSrc = Split-Path -Parent $PSScriptRoot
$src = Join-Path $repoSrc 'helper/DJSanta.ps1'
if ($HelperPath) { $src = $HelperPath }
$tag = ('{0}-{1}-{2}-e{3}-t{4}-c{5}-g{6}-{7}{8}{9}-l{10}-p{11}-s{12}-y{13}-u{14}-{15}' -f $Scenario, $StartAt, $SplitPauseAt, $DurationErrorSec, ($Timeline + $(if ($UseTimeline) { 'TL' } else { '' })), $CoarseTickSec, $MinGapOverride, $(if ($NoVolume) { 'nv' } else { 'v' }), $(if ($PS51Json) { '51' } else { '' }), $(if ($HelperPath) { 'alt' } else { '' }), $DetectLagSec, $PollMs, $StepCostMs, $SyncCostSec, $PauseLatencySec, $(if ($HelperPath) { [IO.Path]::GetFileNameWithoutExtension($HelperPath) } else { 'repo' })) -replace '[^0-9A-Za-z-]', 'p'
$tag = ($tag + $(if ($PlainPause) { "-pp" } else { "" }) + "-" + $ConfigOverride + $(if ($UseTimeline) { "-tl" } else { "" })) -replace '[^0-9A-Za-z.-]', '_'
$work = Join-Path ([IO.Path]::GetTempPath()) ("djdry2-" + $tag)
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force -Path "$work/repo/helper/assets", "$work/repo/clips/final", "$work/live", "$work/cache", "$work/logs" | Out-Null
Copy-Item (Join-Path $repoSrc 'helper/run-of-show.dryrun.json') "$work/repo/helper/"
Copy-Item (Join-Path $repoSrc 'helper/run-of-show.dryrun.json') "$work/repo/helper/run-of-show.json"
if ($PlainPause) {
    foreach ($f in 'run-of-show.dryrun.json', 'run-of-show.json') {
        $j = Get-Content "$work/repo/helper/$f" -Raw | ConvertFrom-Json
        foreach ($it in $j.items) { if ($it.kind -eq 'live') { foreach ($k in 'leadin', 'standin', 'missing') { if ($it.PSObject.Properties.Name -contains $k) { $it.PSObject.Properties.Remove($k) } } } }
        $j | ConvertTo-Json -Depth 8 | Set-Content "$work/repo/helper/$f"
    }
}
Copy-Item (Join-Path $repoSrc 'helper/track-durations.json') "$work/repo/helper/"

function Probe([string]$f) { return [double]((& ffprobe -v error -show_entries format=duration -of csv=p=0 $f) | Select-Object -First 1) }
$script:ClipLen = @{}
$rels = @('clips/final/spot-01-opener.mp3', 'clips/final/spot-02-santa-back.mp3', 'clips/final/spot-03-leadin.mp3', 'clips/evergreen-snowmen.mp3', 'clips/dryrun/live-update-inserted-here.mp3', 'helper/assets/update-bed.mp3')
foreach ($r in $rels) {
    if ($Scenario -eq 'nostandin' -and ($r -eq 'clips/evergreen-snowmen.mp3' -or $r -eq 'clips/dryrun/live-update-inserted-here.mp3')) { continue }
    $dest = Join-Path "$work/repo" $r
    New-Item -ItemType Directory -Force (Split-Path $dest) | Out-Null
    Copy-Item (Join-Path $repoSrc $r) $dest
    $script:ClipLen[[IO.Path]::GetFileName($r)] = Probe (Join-Path $repoSrc $r)
}
if ($Scenario -eq 'stinger') {
    # Stand-in audio for the not-yet-recorded stinger (sim only): the spot 3 lead-in file.
    Copy-Item (Join-Path $repoSrc 'clips/final/spot-03-leadin.mp3') "$work/repo/clips/final/stinger-faith-noel.mp3"
    $script:ClipLen['stinger-faith-noel.mp3'] = $script:ClipLen['spot-03-leadin.mp3']
}
if (-not $FakeLiveClip) { $FakeLiveClip = Join-Path $repoSrc 'clips/raw/spot-03-live-SAMPLE.mp3' }

$cfg = Get-Content (Join-Path $repoSrc ('helper/' + $ConfigName)) -Raw | ConvertFrom-Json
$cfg | Add-Member -Force NoteProperty CacheDir "$work/cache"
$cfg | Add-Member -Force NoteProperty LogDir "$work/logs"
$cfg | Add-Member -Force NoteProperty SplitPauseAt $SplitPauseAt
if ($UseTimeline) { $cfg | Add-Member -Force NoteProperty UseTimelineForTrackEnd $true }
if ($MinGapOverride -ge 0) { $cfg | Add-Member -Force NoteProperty MinGapMinutes $MinGapOverride }
$cfg | Add-Member -Force NoteProperty PollIntervalMilliseconds ([int]$PollMs)
foreach ($kvText in @($ConfigOverride.Split(';') | Where-Object { $_ })) { $kvParts = $kvText.Split('=', 2); $cfg | Add-Member -Force NoteProperty $kvParts[0] ([double]::Parse($kvParts[1], [Globalization.CultureInfo]::InvariantCulture)) }
$cfg | ConvertTo-Json -Depth 5 | Set-Content "$work/config.json"
$EventKey = [string]$cfg.EventKey

# Load the helper's functions and pre-function $script: assignments.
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
foreach ($t in @($tbl | Select-Object -First 12)) {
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

function Publish-FakeLive([string]$Slot = '03') {
    # What tools/publish_live_clip.py does: git file + manifest entry (fallback), then the Supabase row.
    $m = if (Test-Path "$work/live/manifest.json") { Get-Content "$work/live/manifest.json" -Raw | ConvertFrom-Json } else { [pscustomobject]@{ event_key = $EventKey; final = $false; live = @() } }
    $stamp = $script:Now.ToUniversalTime().ToString('yyyyMMddTHHmmssZ')
    New-Item -ItemType Directory -Force "$work/live/live/$EventKey" | Out-Null
    $rel = "live/$EventKey/$Slot-$stamp.mp3"; Copy-Item $FakeLiveClip "$work/live/$rel"
    $sha = (Get-FileHash "$work/live/$rel" -Algorithm SHA256).Hash.ToLower()
    $size = (Get-Item "$work/live/$rel").Length
    $created = ([DateTimeOffset]$script:Now).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ss.fffZ")
    $e = [pscustomobject]@{ slot = $Slot; event_key = $EventKey; file = $rel; size = $size; sha256 = $sha; created_at = $created; final = $false; example = $false }
    $m.live = @($m.live) + $e
    $m | ConvertTo-Json -Depth 5 | Set-Content "$work/live/manifest.json"
    $script:SupaRows += [pscustomobject]@{ id = $script:SupaRows.Count + 1; event_key = $EventKey; slot = $Slot; url = "https://raw.githubusercontent.com/jtpenoyer/dj-santa/main/$rel"; sha256 = $sha; size_bytes = $size; duration_s = 20.0; created_at = $created }
    $script:ClipLen["$Slot-$stamp.mp3"] = Probe $FakeLiveClip
    Ev ("[box] fake live clip published for slot {0}: {1} (Supabase row + manifest)" -f $Slot, $rel)
}

$script:Config = Read-Config -Path "$work/config.json"
$script:IsDryRun = $false
$script:LogPath = "$work/logs/sim.log"
$script:StartedAt = $script:Now; $script:LastTrackChangeAt = $script:Now
Read-RunOfShow; Read-State; Sync-MissingCanned; Read-TrackDurations; Start-TelemetryWorker
$script:SessionApiOk = $true; $script:TimelineTypeOk = $true; $script:VolumeApiOk = $true

# Wrap Invoke-Spot to record fire times (and how far into / before the end of the song).
$realInvoke = ${function:Invoke-Spot}
function Invoke-Spot {
    param([string]$Reason, $SongEndAt = $null, $Plan = $null)
    $s = $script:Playlist[$script:SongIx]
    $script:SpotFires += ("{0}  {1} | '{2}' at {3:n1}s, {4:n1}s before its real end" -f (Rel $script:Now), $Reason, $s.T, $script:Pos, ($s.L - $script:Pos))
    & $realInvoke -Reason $Reason -SongEndAt $SongEndAt -Plan $Plan
}

$publishAt = $script:T0.AddMinutes($PublishAtMin)
if ($Scenario -eq 'late') { $publishAt = $script:T0.AddMinutes(24) }
$end = $script:T0.AddMinutes(28)
# Real loop pieces: sync costs time (HTTP), the quit-key check is stubbed, and a coarse tick can be forced.
$realSync = ${function:Sync-LiveClips}
function Sync-LiveClips { Sim-Advance $SyncCostSec; & $realSync }
function Test-QuitKey { }
$hasLoopFn = [bool](Get-Command Invoke-LoopIteration -ErrorAction SilentlyContinue)
if ($hasLoopFn) {
    if ($CoarseTickSec -gt 0) { function Get-LoopSleepMs { return [int]($CoarseTickSec * 1000) } }
    $script:LoopLastSync = $script:Now; $script:LoopLastStatus = $script:Now
} else {
    $lastSync = $script:Now   # older helper: no Invoke-LoopIteration; mirror its loop
}
Sync-LiveClips
while ($script:Now -lt $end) {
    if ($script:MStatus -eq 'Paused' -and $script:Now -ge $script:T0 -and $script:SongIx -eq $startIx -and $script:Pos -eq 0) { $script:MStatus = 'Playing'; Song-Started; $script:NoLag[$startIx] = $true; Ev ("[jeff] GO LIVE: play pressed on {0}" -f $script:Playlist[$startIx].T) }
    if (@('live', 'late', 'supadown', 'stinger') -contains $Scenario -and -not $script:Published -and $script:Now -ge $publishAt) { $script:Published = $true; Publish-FakeLive }
    if ($script:Running) {
        if ($hasLoopFn) { Invoke-LoopIteration }
        else {
            if (($script:Now - $lastSync).TotalSeconds -ge [int]$script:Config.SyncIntervalSeconds) { Sync-LiveClips; $lastSync = $script:Now }
            Step-Autopilot; Send-Heartbeat
            if ($CoarseTickSec -gt 0) { Sim-Advance $CoarseTickSec } else { Sim-Advance ($PollMs / 1000.0) }
        }
    }
    elseif (-not $script:Published -and $Scenario -eq 'late') { Sim-Advance 0.5 }
    else { if (-not $script:Published) { break } else { Sim-Advance 0.5 } }
    if (-not $script:Running -and $script:Published) { break }
}
if (-not $script:Running -and $Scenario -eq 'late') {
    for ($k = 0; $k -lt 4; $k++) { Sim-Advance 20; Sync-LiveClips }
}

"=== DRY RUN sim: $Scenario, start at $StartAt (skip latency ${SkipLatencySec}s, table error ${DurationErrorSec}s; timeline=$Timeline, poll ${PollMs} ms, step ${StepCostMs} ms, sync ${SyncCostSec}s, coarse tick ${CoarseTickSec}s, detect lag ${DetectLagSec}s, no-volume=$NoVolume, PS5.1 json=$PS51Json, helper=$(Split-Path -Leaf $src), MinGap=$($script:Config.MinGapMinutes)) ==="
"--- spot fire times (relative to Go Live) ---"
$script:SpotFires
"--- events ---"
$script:Events
"--- helper log (sim) ---"
Get-Content "$work/logs/sim.log" | ForEach-Object { $_ -replace '^\d{4}-\d{2}-\d{2} ', '' }
"--- telemetry rows queued ---"
$rows = @()
$item = $null
while ($script:TelemetryQueue.TryDequeue([ref]$item)) { $rows += ($item | ConvertFrom-Json) }
($rows | Group-Object kind | ForEach-Object { "{0}={1}" -f $_.Name, $_.Count }) -join '  '
$rows | Where-Object { $_.kind -ne 'heartbeat' } | ForEach-Object { "  {0} {1,-12} {2} {3} {4}" -f $(if ($_.at -is [datetime]) { $_.at.ToString('HH:mm:ss.fff') } else { ([string]$_.at).Substring(11, 12) }), $_.kind, $_.slot, $(if ($_.title) { $_.title + ' -- ' + $_.artist } else { '' }), $(if ($_.detail) { ([string]$_.detail).Substring(0, [Math]::Min(110, ([string]$_.detail).Length)) } else { '' }) }
"--- http calls ---"
($script:HttpLog.GetEnumerator() | Sort-Object Name | ForEach-Object { "{0}={1}" -f $_.Name, $_.Value }) -join '  '
"--- result ---"
"clip results: " + ((@($script:SpotClipLog) | ForEach-Object { "{0} pos={1:n2}/{2:n2} peak={3:n2} ok={4}" -f $_.Name, $_.Pos, $_.Dur, $_.PeakMax, $_.Ok }) -join ' | ')
"audible new-song audio before each pause (s): " + $(if ($script:Blips.Count) { ($script:Blips | ForEach-Object { $_.ToString('0.00') }) -join ', ' } else { 'n/a (no pause)' })
"running=$($script:Running) consumed=$($script:State.consumed -join ',') played_live=$($script:State.played_live -join ',') spots=$($script:State.spots_played)"
if ($script:Violations.Count -gt 0) { "BED/MUSIC VIOLATIONS:"; $script:Violations | Select-Object -First 10 } else { "bed/music overlap violations: 0" }
