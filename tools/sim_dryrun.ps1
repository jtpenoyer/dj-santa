#requires -Version 5.1
<#
.SYNOPSIS
    Fake-clock simulation of DRY RUN 2 (spots 1-3 + the Faith Noel stinger) through the real DJSanta.ps1 functions.

.DESCRIPTION
    Loads the helper's functions, stubs only the edges (media session, per-app volume, MediaPlayer,
    the clock, Start-Sleep and HTTP), and plays Jeff's playlist with the real dry-run run of show
    (helper/run-of-show.dryrun.json), the real duration table (helper/track-durations.json) and
    real clip lengths. Live clips come from a FAKE Supabase dj_live_clips listing + fake raw URLs
    (Invoke-HttpGet is mocked; no network, no credits). The GitHub API answers 403 (rate limit) and
    the raw manifest is served from a local file, like dry run 1's failure.

    Checks: spot 1 only on Nat King Cole (title AND artist), ~90 s into the song, mid-clip Next to
    Faith Noel and an instant restore; stinger skipped cleanly while its file is missing (or played
    ~10 s before Faith Noel ends with -Scenario stinger); spot 2 starts ~5 s before the prior song
    ends; spot 3's lead-in starts ~5 s early ducked under the outro, then pause + bed + live clip;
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
    pwsh -NoProfile -File tools/sim_dryrun.ps1 -Scenario live -DurationErrorSec 1.5   # songs run 1.5 s longer than the table
#>
param(
    [ValidateSet('live', 'missing', 'nostandin', 'late', 'supadown', 'stinger')]
    [string]$Scenario = 'live',
    [ValidateSet('later', 'songend')]
    [string]$SplitPauseAt = 'later',
    [ValidateSet('faithhill', 'jw', 'cole')]
    [string]$StartAt = 'jw',
    [double]$PublishAtMin = 11.0,
    [double]$SkipLatencySec = 0.6,
    [double]$DurationErrorSec = 0.0,
    [string]$FakeLiveClip = ''
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoSrc = Split-Path -Parent $PSScriptRoot
$src = Join-Path $repoSrc 'helper/DJSanta.ps1'
$work = Join-Path ([IO.Path]::GetTempPath()) ("djdry2-{0}-{1}-{2}-{3}" -f $Scenario, $StartAt, $SplitPauseAt, ($DurationErrorSec.ToString([Globalization.CultureInfo]::InvariantCulture) -replace '[^0-9a-z-]', 'p'))
if (Test-Path $work) { Remove-Item -Recurse -Force $work }
New-Item -ItemType Directory -Force -Path "$work/repo/helper/assets", "$work/repo/clips/final", "$work/live", "$work/cache", "$work/logs" | Out-Null
Copy-Item (Join-Path $repoSrc 'helper/run-of-show.dryrun.json') "$work/repo/helper/"
Copy-Item (Join-Path $repoSrc 'helper/track-durations.json') "$work/repo/helper/"

function Probe([string]$f) { return [double]((& ffprobe -v error -show_entries format=duration -of csv=p=0 $f) | Select-Object -First 1) }
$script:ClipLen = @{}
$rels = @('clips/final/spot-01-opener.mp3', 'clips/final/spot-02-santa-back.mp3', 'clips/final/spot-03-leadin.mp3', 'clips/evergreen-snowmen.mp3', 'helper/assets/update-bed.mp3')
foreach ($r in $rels) {
    if ($Scenario -eq 'nostandin' -and $r -eq 'clips/evergreen-snowmen.mp3') { continue }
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

$cfg = Get-Content (Join-Path $repoSrc 'helper/config.dryrun.json') -Raw | ConvertFrom-Json
$cfg | Add-Member -Force NoteProperty CacheDir "$work/cache"
$cfg | Add-Member -Force NoteProperty LogDir "$work/logs"
$cfg | Add-Member -Force NoteProperty SplitPauseAt $SplitPauseAt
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
$script:RepoRoot = "$work/repo"
$ResetState = $true

# ---------------- fake world ----------------
# Jeff's playlist as Apple Music shows it (catalog titles/artists), lengths from the duration table
# (+ DurationErrorSec, to test a table that is a bit off).
$tbl = (Get-Content (Join-Path $repoSrc 'helper/track-durations.json') -Raw | ConvertFrom-Json).tracks
$script:Playlist = @()
foreach ($t in @($tbl | Select-Object -First 12)) {
    $title = if ($t.PSObject.Properties.Name -contains 'catalog_title') { $t.catalog_title } else { $t.title }
    $artist = if ($t.PSObject.Properties.Name -contains 'catalog_artist') { $t.catalog_artist } else { $t.artist }
    $script:Playlist += @{ T = $title; A = $artist; L = [double]$t.seconds + $DurationErrorSec }
}
$startIx = @{ faithhill = 0; jw = 1; cole = 2 }[$StartAt]
$script:T0 = [datetime]::Now.AddMinutes(-30)             # Go Live; ~30 min before the real clock (clip age checks)
$script:Now = $script:T0.AddSeconds(-30)                 # helper started 30 s earlier
$script:SongIx = $startIx; $script:Pos = 0.0; $script:MStatus = 'Paused'
$script:SongStartAt = @{}
$script:PendingSkipAt = $null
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
function Song-Started { $script:SongStartAt[$script:SongIx] = $script:Now }
function Sim-Advance([double]$sec) {
    $steps = [Math]::Max(1, [int][Math]::Ceiling($sec / 0.05))
    $dt = $sec / $steps
    for ($i = 0; $i -lt $steps; $i++) {
        $script:Now = $script:Now.AddSeconds($dt)
        if ($null -ne $script:PendingSkipAt -and $script:Now -ge $script:PendingSkipAt) {
            $script:PendingSkipAt = $null; $script:SongIx++; $script:Pos = 0.0; Song-Started
            Ev ("[music] Next -> {0} -- {1}" -f $script:Playlist[$script:SongIx].T, $script:Playlist[$script:SongIx].A)
        }
        if ($script:MStatus -eq 'Playing') {
            $script:Pos += $dt
            if ($script:Pos -ge $script:Playlist[$script:SongIx].L) {
                $script:SongIx++; $script:Pos = 0.0; Song-Started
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
function Pause-BrowserMusic { if ($script:MStatus -eq 'Playing') { $script:MStatus = 'Paused'; Ev ("[music] PAUSED ({0:n1}s left in the song)" -f ($script:Playlist[$script:SongIx].L - $script:Pos)); Sim-Advance 0.25; return 'session' }; return '' }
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
function Open-ClipPlayer {
    param([string]$Path, [double]$Volume = 1.0)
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
$lastSync = $script:Now
Sync-LiveClips
while ($script:Now -lt $end) {
    if ($script:MStatus -eq 'Paused' -and $script:Now -ge $script:T0 -and $script:SongIx -eq $startIx -and $script:Pos -eq 0) { $script:MStatus = 'Playing'; Song-Started; Ev ("[jeff] GO LIVE: play pressed on {0}" -f $script:Playlist[$startIx].T) }
    if (@('live', 'late', 'supadown', 'stinger') -contains $Scenario -and -not $script:Published -and $script:Now -ge $publishAt) { $script:Published = $true; Publish-FakeLive }
    if (($script:Now - $lastSync).TotalSeconds -ge [int]$script:Config.SyncIntervalSeconds) { Sync-LiveClips; $lastSync = $script:Now }
    if ($script:Running) { Step-Autopilot; Send-Heartbeat }
    elseif (-not $script:Published -and $Scenario -eq 'late') { }
    else { if (-not $script:Published) { break } }
    Sim-Advance 0.5
    if (-not $script:Running -and $script:Published) { break }
}
if (-not $script:Running -and $Scenario -eq 'late') {
    for ($k = 0; $k -lt 4; $k++) { Sim-Advance 20; Sync-LiveClips }
}

"=== DRY RUN 2 sim: $Scenario, start at $StartAt (skip latency ${SkipLatencySec}s, table error ${DurationErrorSec}s) ==="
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
"running=$($script:Running) consumed=$($script:State.consumed -join ',') played_live=$($script:State.played_live -join ',') spots=$($script:State.spots_played)"
if ($script:Violations.Count -gt 0) { "BED/MUSIC VIOLATIONS:"; $script:Violations | Select-Object -First 10 } else { "bed/music overlap violations: 0" }
