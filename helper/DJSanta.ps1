#requires -Version 5.1
<#
.SYNOPSIS
    DJ Elf King autopilot for Christmas Lights Bingo.

.DESCRIPTION
    Runs unattended for the whole event. It watches the browser's Apple Music
    playback through the Windows media session API, counts songs, and at a song
    boundary plays the next DJ spot from the run of show (helper\run-of-show.json).

    Canned (non-leaderboard) spots duck the browser's audio session to DuckLevel
    and talk over the new song's intro, like a radio talk-up, then fade the music
    back up. Live leaderboard updates, and the final clip plus sign-off, pause
    the music fully and resume with a short fade-in. If the per-app volume
    session cannot be found, that spot falls back to a full pause.

    Live leaderboard clips are pulled from the "live" list in manifest.json on
    GitHub every SyncIntervalSeconds. Only clips whose event_key matches this
    night's EventKey, and whose size and SHA-256 match the manifest, are played.
    When the manifest's "final" flag is set, the helper pauses, plays the final
    live clip and the sign-off, fades the music back in, and stops.

    Split live boards: a live slot with a "leadin" in the run of show plays the
    pre-recorded lead-in and then the newest verified live clip back to back,
    with the update bed (helper\assets\update-bed.mp3) running continuously
    under both while Apple Music is paused. The bed never starts while music is
    playing and is always stopped before Apple Music resumes. No live clip ready:
    lead-in + the slot's stand-in (or the lead-in alone, logged).

    Opener marker: a run-of-show item with a "trigger" (title AND artist) waits
    for that song, ducks over it, and can press Next mid-clip ("skip_next").

    Only one key: Q quits (this console window must be focused).
    Everything is logged to helper\logs\autopilot-<time>.log.
    Full details: docs\autopilot.md.

    Run via Start-DJSanta.bat (STA mode, -ExecutionPolicy Bypass).
    Windows PowerShell 5.1, no installs required.

.PARAMETER DryRun
    Force dry-run: play spots without pausing or resuming Apple Music.

.PARAMETER Live
    Force live mode even if the config has DryRun set to true.

.PARAMETER ConfigPath
    Optional path to a config JSON file. Defaults to config.json beside this script.

.PARAMETER ResetState
    Ignore the saved progress for this EventKey and start the show from spot 1.
#>
param(
    [switch]$DryRun,
    [switch]$Live,
    [string]$ConfigPath,
    [switch]$ResetState
)

# MediaPlayer needs STA. The .bat already passes -STA; this is a safety net.
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $arg = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', $MyInvocation.MyCommand.Path)
    if ($DryRun) { $arg += '-DryRun' }
    if ($Live) { $arg += '-Live' }
    if ($ResetState) { $arg += '-ResetState' }
    if ($ConfigPath) { $arg += @('-ConfigPath', $ConfigPath) }
    & powershell.exe $arg
    exit $LASTEXITCODE
}

Set-StrictMode -Version Latest
# Windows PowerShell 5.1 quirk: without this, ConvertTo-Json can write arrays as {"value":[...],"Count":n}.
Remove-TypeData System.Array -ErrorAction SilentlyContinue

$script:HelperDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:RepoRoot = Split-Path -Parent $script:HelperDir
$script:Running = $true
$script:IsDryRun = $true
$script:LogPath = $null

# Media session
$script:SessionApiOk = $false
$script:SessionManager = $null
$script:AsTaskMethod = $null
$script:TimelineTypeOk = $false

# Show state
$script:Show = $null              # run-of-show items (ordered)
$script:Finale = $null
$script:Spares = @()
$script:State = $null             # persisted progress
$script:StartedAt = Get-Date
$script:LastSpotAt = $null        # $null until the first spot plays
$script:SongsSinceSpot = 0
$script:DueSince = $null
$script:PausedSince = $null
$script:SkipChangeUntil = $null   # ignore the boundary we already used (pre-end trigger)
$script:SkipTune = $null            # Jeff pt408u: paced-jump settings from run-of-show skip_jumps (Read-RunOfShow)
$script:LastTrackKey = $null
$script:LastTrackChangeAt = Get-Date
$script:LastPositionSec = -1.0
$script:CurrentTitle = '(none)'
$script:CurrentStatus = 'unknown'
$script:Mode = 'session'          # session | timeonly
$script:RecentFiles = @()
$script:SeenPlaying = $false
$script:SawNotPlaying = $false
$script:TitleStuck = $false
$script:RecentBoundaryAt = $null
$script:StopAfterLastItem = $false
$script:ShowName = ''
$script:OpenerSeenAt = $null      # opener marker title seen at a boundary (fires once Playing)
$script:OpenerGaveUp = $false
$script:Opener = $null            # mid-clip skip state while the opener plays
$script:Bed = $null               # update bed players while a live board plays
$script:LiveSeen = @{}
$script:BreaksSeen = @{}          # pinned break key -> times seen this run (first_pass_only)
$script:LastBreak = $null         # @{ FromTitle; FromArtist; At } for the song change just seen
$script:UsedBreakKey = ''         # key of the song whose end already carried a spot (one spot per break)
$script:PinNote = ''              # why the last pinned check said 'due'
$script:PinLogged = @{}
$script:FirstPlayingAt = $null    # first time the helper saw music playing (opener wait clock)            # live clip name -> first time it was verified from the manifest

# Live clips
$script:LiveClips = @()           # verified, event-matching clips on disk
$script:FinalFlag = $false
$script:BingoBreakIn = $null       # Jeff t399u/t400u/t401u: run-of-show 'bingo_break_in' settings (Read-RunOfShow)
$script:BingoHold = $false        # a waiting bingo is held off this song's end (a pinned spot/stinger owns it, or it breaks in mid-song)
$script:BreakInClip = $null       # the bingo clip a mid-song break-in is playing (Get-SpotPlan picks exactly this clip)
$script:LastSpotEndAt = $null     # end of the last spot/stinger/break-in (a break-in never lands right on top of one)
$script:PairNet14Key = ''          # Jeff t399u/t403u: key of the song whose end carried spot 14 via the pair safety net
$script:LastSyncMessage = 'not yet'
$script:LastSyncAt = $null
$script:RejectedLogged = @{}
$script:ManifestETag = ''
$script:ManifestVia = 'local'
$script:ApiBackoffUntil = $null
$script:LastGitHubManifestAt = $null
$script:SupabaseFailing = $false
$script:SupabaseErrorLoggedAt = $null

# Telemetry (Supabase dj_helper_events, fire-and-forget from a background runspace)
$script:TelemetryQueue = $null
$script:TelemetryStats = $null
$script:TelemetryPs = $null
$script:TelemetryHandle = $null
$script:LastHeartbeatAt = $null

# Track clock (early starts) and stingers
$script:Stingers = @()
$script:Durations = @()
$script:Track = $null            # current track: Key, Title, Artist, StartAt, PlayedSec, LastAt, Duration, Valid, Why
$script:SpotWatch = $null        # track changes / played time observed while a spot plays
$script:PostSpot = $null         # SpotWatch handed to the track clock after a spot
$script:SplitPending = $null     # split board with the lead-in ducked under the outro: fade-to-silence + pause schedule
$script:FineWait = $false        # Step-Autopilot: poll fast (a spot/stinger may fire within seconds)
$script:DeferSync = $false       # Step-Autopilot: do not start a (possibly slow) sync right now
$script:EarlyCancelled = $false  # Invoke-Spot: an early start was cancelled (track no longer playing)
$script:LastEarlyDiagAt = $null
$script:EarlyDiagKey = ''
$script:LastTimelineText = 'none'
$script:LoopLastSync = $null
$script:LoopLastStatus = $null
$script:SpotTickBed = $false
$script:SpotTickOpener = $false
$script:SpotTickSn = $false
$script:DryRunFinaleMode = $false   # Jeff t346u: dry-run finale test armed
$script:FxReact = $null             # Jeff t349u: reaction-tail crossfade state while the Santa cue spot plays
$script:FxState = $null             # Jeff t349u: sign-off crossfade state
$script:CloseAdv = $null
$script:LastSvclSetAt = $null
$script:StartJump = $null         # dry run start song (DryRunStartTitle/Artist): @{ Slot; Label; Done }
$script:SnPlan = $null            # SN sequence phase state
$script:ClipAbort = $false        # set to cut the clip now playing
$script:SpotClipLog = @()   # Play-Clip appends here; the SN sequence can run before the first Invoke-Spot sets it

# Per-app (Core Audio) volume
$script:VolumeApiOk = $false
$script:VolumeHeld = $false
$script:VolumeBackend = $null   # 'com' or 'svcl'
$script:LastVolumeError = ''
$script:DumpedSessions = $false
$script:SvclPath = $null
$script:SvclTargets = @()
$script:SvclOriginals = @{}
$script:SvclOriginalPercent = 100

# ---------------------------------------------------------------------------
# Config and logging
# ---------------------------------------------------------------------------

function Get-DefaultConfig {
    return @{
        SongsBetweenSpots         = 2
        MinGapMinutes             = 4
        MaxGapMinutes             = 10
        MaxBoundaryWaitSeconds    = 240
        UseTimelineForTrackEnd    = $false   # fallback only (songs missing from the duration table); the table clock is primary
        PinnedBreaks              = $true    # run-of-show items with 'breaks' fire at their pinned song break; the min/max gap rule only drives unpinned items and degraded modes
        PinsEndAfterSlot          = 35       # no pinned spot fires while the playing song's playlist slot (track-durations.json) is past this (awards, closing set)
        EndOfTrackLeadSeconds     = 1.0
        AssumedSongMinutes        = 3.5
        TrackStuckMinutes         = 8
        PausedGraceSeconds        = 90
        FirstSpotOnFirstBoundary  = $true
        FirstSpotMaxWaitMinutes   = 4
        WelcomeAtPlaylistStart    = $true
        BrowserAppIdMatch         = 'chrome|msedge|firefox|microsoftedge|opera|brave|msedgewebview2|applemusic|amplibraryagent'
        AudioSessionMatch         = ''
        Volume                    = 0.85
        DryRun                    = $true
        AllowExampleLeaderboard   = $false
        EventKey                  = 'clb-2026-12-18'
        LiveSource                = 'github'
        ManifestUrl               = 'https://raw.githubusercontent.com/jtpenoyer/dj-santa/main/manifest.json'
        ManifestCacheBust         = $true
        UseGitHubApi              = $true
        GitHubRepo                = 'jtpenoyer/dj-santa'
        GitHubBranch              = 'main'
        LocalLiveDir              = ''
        SyncIntervalSeconds       = 60
        LiveMaxAgeMinutes         = 25
        DownloadMissingCanned     = $true
        RunOfShowPath             = ''
        CacheDir                  = ''
        LogDir                    = ''
        ResumeState               = $true
        ResumeStateMaxAgeHours    = 6
        PollIntervalMilliseconds  = 500
        StatusEverySeconds        = 15
        DuckLevel                 = 0.40
        FadeDownMs                = 700
        FadeUpMs                  = 1800
        PreRollMs                 = 200
        TailMs                    = 400
        PauseFadeDownMs           = 250
        PauseFadeInMs             = 900
        DuckVoiceVolume           = 1.0
        DefaultCannedMode         = 'duck'
        DefaultLiveMode           = 'pause'
        OpenerMaxWaitMinutes      = 12
        OpenerSkipLatencySeconds  = 0.0
        SnAEarlySeconds           = 5.0      # SN sequence (Jeff t284u): SN-A voice starts this many s before the Grinch ends (over the update bed)
        SnASpeechEndSeconds       = 9.43     # SN-A: speech ends this far into clips/final/sn-a.mp3 (measured; file is 10.06 s)
        SnAOutAtSongSeconds       = 2.0      # SN-A speech ends this far into Silent Night (the hold is derived from it)
        SnDetectLagSeconds        = 1.0      # song-change detection lag; the Grinch end is the clock end minus this
        SnHoldPauseLeadSeconds    = 0.5      # fade the Grinch to silence and pause this long before its (lag-corrected) end
        SnMuteFadeMs              = 250      # that fade
        SnResumeFadeMs            = 300      # Silent Night fades 0 -> duck over this when it comes back
        SnBedFadeOutMs            = 1200     # the bed fades out over this when Silent Night comes back
        SnResumeLatencyMs         = 0        # desk-calibrate: resume call to audible Silent Night start
        SnScratchAtSeconds        = 15.0     # SN-B's record-scratch onset lands this far into Silent Night
        SnBScratchOffsetSeconds   = 0.60     # scratch onset inside clips/final/sn-b.mp3 (measured)
        SnBLastWordSeconds        = 13.39    # SN-B's last word ends this far into the file (measured; file is 14.05 s)
        SkipLeadSeconds           = 0.6      # SN sequence: press Next this many s before SN-B's last word ends (about the skip latency, so the next song starts right after it)
        SnRestoreMs               = 50       # SN sequence: near-instant volume restore at the skip (0-100 ms, not FadeUpMs)
        SnLateMaxSeconds          = 6.0      # SN sequence: Silent Night first seen later than this into the song -> the bit is skipped (logged)
        DryRunStartTitle          = ''       # dry run start song (Jeff t282u): case-insensitive substring of the title; blank = from the top
        DryRunStartArtist         = ''       # ... and of the artist (both must match exactly one track-durations.json entry)
        DryRunSimulateMissed      = $false   # Jeff t349u: dry run only: exercise the missed-update stand-in path instead of the generic dry-run clip
        DryRunFinale              = $false   # Jeff t346u: dry-run finale test: arm the awards/closing stage from the start (no 3rd bingo needed)
        StartJumpMaxSkips         = 60       # safety cap on Next presses while jumping to the start song
        SnMaxSlot                 = 31       # SN stage guard: only while the playing song's slot is <= this (build stage; never the closing-set Garrels)
        UpdateBedFile             = 'helper/assets/update-bed.mp3'
        UpdateBedEnabled          = $true
        UpdateBedGainDb           = -22.0
        UpdateBedFadeInMs         = 400
        UpdateBedLeadMs           = 700
        UpdateBedFadeOutMs        = 120
        UpdateBedLoopStartSec     = 0.15
        UpdateBedLoopEndSec       = 87.5
        UpdateBedCrossfadeMs      = 250
        LiveJoinGapMs             = 0
        # Live-clip manifest in Supabase (anon key only; the key is public, same as the leaderboard site).
        SupabaseUrl               = 'https://kyzbktbicjmxcgkcdrvh.supabase.co'
        SupabaseAnonKey           = ''
        SupabaseTable             = 'dj_live_clips'
        LiveUrlPrefix             = 'https://raw.githubusercontent.com/jtpenoyer/dj-santa/'
        GitHubManifestFallback    = $true
        GitHubManifestIntervalSeconds = 180
        # Telemetry: fire-and-forget rows to Supabase (never blocks playback).
        TelemetryEnabled          = $true
        TelemetryTable            = 'dj_helper_events'
        HeartbeatSeconds          = 60
        # Early starts: count played time from each detected track start against a duration table.
        TrackDurationsPath        = 'track-durations.json'
        EarlyStartEnabled         = $true
        EarlyStartSeconds         = 5.0
        SplitLeadInEarly          = $true
        SplitPauseAt              = 'before'   # dry run 5 (Jeff t192u): split boards reach silence BEFORE the song end; 'songend' and 'later' kept as options
        SplitSilenceLeadSeconds   = 0.8    # 'before': the music reaches 0 this many seconds before the predicted song end
        # Quiet pauses: fade the per-app volume to 0 so it ends at the predicted song end, then pause.
        PauseFadeLeadMs           = 500
        PauseNoVolumeLeadSeconds  = 0.3
        PauseEndBiasSeconds       = 0.0   # tuning knob: end the fade/pause this many seconds BEFORE the predicted song end (dry run 2: songs ran ~0.6 s longer than predicted, so 0 is already early)
        # Fine polling: when a spot/stinger is due or could become due and the song ends within
        # lead + FineWindowSeconds, the loop polls every FinePollMilliseconds instead of PollIntervalMilliseconds.
        FineWindowSeconds         = 25.0
        FinePollMilliseconds      = 100
        TrackOverrunSeconds       = 3.0
        OddPauseSeconds           = 2.0
    }
}

function Read-Config {
    param([string]$Path)
    $config = Get-DefaultConfig
    if (-not $Path) { $Path = Join-Path $script:HelperDir 'config.json' }
    elseif (-not [IO.Path]::IsPathRooted($Path)) {
        $candidate = Join-Path $script:HelperDir $Path
        if (Test-Path -LiteralPath $candidate) { $Path = $candidate }
    }
    $script:ConfigFileUsed = $Path
    if (Test-Path -LiteralPath $Path) {
        try {
            $json = (Get-Content -LiteralPath $Path -Raw -Encoding UTF8) | ConvertFrom-Json
            foreach ($key in @($config.Keys)) {
                if ($json.PSObject.Properties.Name -contains $key) { $config[$key] = $json.$key }
            }
        } catch {
            Write-Host ("WARNING: Could not read config at {0}: {1}. Using defaults." -f $Path, $_.Exception.Message)
        }
    } else {
        Write-Host ("Config not found at {0}. Using defaults." -f $Path)
    }

    if ([string]::IsNullOrWhiteSpace([string]$config.CacheDir)) { $config.CacheDir = Join-Path $script:HelperDir 'cache' }
    if ([string]::IsNullOrWhiteSpace([string]$config.LogDir)) { $config.LogDir = Join-Path $script:HelperDir 'logs' }
    if ([string]::IsNullOrWhiteSpace([string]$config.RunOfShowPath)) { $config.RunOfShowPath = Join-Path $script:HelperDir 'run-of-show.json' }
    elseif (-not [IO.Path]::IsPathRooted([string]$config.RunOfShowPath)) { $config.RunOfShowPath = Join-Path $script:HelperDir ([string]$config.RunOfShowPath) }
    if ([string]::IsNullOrWhiteSpace([string]$config.LocalLiveDir)) { $config.LocalLiveDir = Join-Path $script:HelperDir 'desktest-live' }

    $config.PinnedBreaks = [bool]$config.PinnedBreaks
    $config.PinsEndAfterSlot = [int]$config.PinsEndAfterSlot
    $config.SongsBetweenSpots = [int]$config.SongsBetweenSpots
    $config.MinGapMinutes = [double]$config.MinGapMinutes
    $config.MaxGapMinutes = [double]$config.MaxGapMinutes
    $config.MaxBoundaryWaitSeconds = [int]$config.MaxBoundaryWaitSeconds
    $config.EndOfTrackLeadSeconds = [double]$config.EndOfTrackLeadSeconds
    $config.AssumedSongMinutes = [double]$config.AssumedSongMinutes
    $config.TrackStuckMinutes = [double]$config.TrackStuckMinutes
    $config.PausedGraceSeconds = [int]$config.PausedGraceSeconds
    $config.FirstSpotMaxWaitMinutes = [double]$config.FirstSpotMaxWaitMinutes
    $config.SyncIntervalSeconds = [int]$config.SyncIntervalSeconds
    $config.LiveMaxAgeMinutes = [double]$config.LiveMaxAgeMinutes
    $config.PollIntervalMilliseconds = [int]$config.PollIntervalMilliseconds
    $config.StatusEverySeconds = [int]$config.StatusEverySeconds
    $config.ResumeStateMaxAgeHours = [double]$config.ResumeStateMaxAgeHours
    $config.Volume = [double]$config.Volume
    $config.DuckLevel = [double]$config.DuckLevel
    $config.FadeDownMs = [int]$config.FadeDownMs
    $config.FadeUpMs = [int]$config.FadeUpMs
    $config.PreRollMs = [int]$config.PreRollMs
    $config.TailMs = [int]$config.TailMs
    $config.PauseFadeDownMs = [int]$config.PauseFadeDownMs
    $config.PauseFadeInMs = [int]$config.PauseFadeInMs
    $config.DuckVoiceVolume = [double]$config.DuckVoiceVolume
    $config.OpenerMaxWaitMinutes = [double]$config.OpenerMaxWaitMinutes
    $config.OpenerSkipLatencySeconds = [double]$config.OpenerSkipLatencySeconds
    $config.SnAEarlySeconds = [double]$config.SnAEarlySeconds
    $config.SnASpeechEndSeconds = [double]$config.SnASpeechEndSeconds
    $config.SnAOutAtSongSeconds = [double]$config.SnAOutAtSongSeconds
    $config.SnDetectLagSeconds = [double]$config.SnDetectLagSeconds
    $config.SnHoldPauseLeadSeconds = [double]$config.SnHoldPauseLeadSeconds
    $config.SnResumeLatencyMs = [double]$config.SnResumeLatencyMs
    $config.SnScratchAtSeconds = [double]$config.SnScratchAtSeconds
    $config.SnBScratchOffsetSeconds = [double]$config.SnBScratchOffsetSeconds
    $config.SnBLastWordSeconds = [double]$config.SnBLastWordSeconds
    $config.SnMuteFadeMs = [int]$config.SnMuteFadeMs
    $config.SnResumeFadeMs = [int]$config.SnResumeFadeMs
    $config.SnBedFadeOutMs = [int]$config.SnBedFadeOutMs
    $config.SkipLeadSeconds = [double]$config.SkipLeadSeconds
    $config.SnRestoreMs = [int]$config.SnRestoreMs
    $config.SnLateMaxSeconds = [double]$config.SnLateMaxSeconds
    $config.SnMaxSlot = [int]$config.SnMaxSlot
    $config.DryRunStartTitle = [string]$config.DryRunStartTitle
    $config.DryRunStartArtist = [string]$config.DryRunStartArtist
    $config.DryRunFinale = [bool]$config.DryRunFinale
    $config.DryRunSimulateMissed = [bool]$config.DryRunSimulateMissed
    $config.StartJumpMaxSkips = [int]$config.StartJumpMaxSkips
    $config.UpdateBedGainDb = [double]$config.UpdateBedGainDb
    $config.UpdateBedFadeInMs = [int]$config.UpdateBedFadeInMs
    $config.UpdateBedLeadMs = [int]$config.UpdateBedLeadMs
    $config.UpdateBedFadeOutMs = [int]$config.UpdateBedFadeOutMs
    $config.UpdateBedLoopStartSec = [double]$config.UpdateBedLoopStartSec
    $config.UpdateBedLoopEndSec = [double]$config.UpdateBedLoopEndSec
    $config.UpdateBedCrossfadeMs = [int]$config.UpdateBedCrossfadeMs
    $config.LiveJoinGapMs = [int]$config.LiveJoinGapMs
    $config.GitHubManifestIntervalSeconds = [int]$config.GitHubManifestIntervalSeconds
    if ($config.GitHubManifestIntervalSeconds -lt 60) { $config.GitHubManifestIntervalSeconds = 60 }
    $config.HeartbeatSeconds = [int]$config.HeartbeatSeconds
    if ($config.HeartbeatSeconds -lt 15) { $config.HeartbeatSeconds = 15 }
    $config.EarlyStartSeconds = [double]$config.EarlyStartSeconds
    if ($config.EarlyStartSeconds -lt 0) { $config.EarlyStartSeconds = 0 }
    if ($config.EarlyStartSeconds -gt 20) { $config.EarlyStartSeconds = 20 }
    $config.PauseFadeLeadMs = [int]$config.PauseFadeLeadMs
    if ($config.PauseFadeLeadMs -lt 0) { $config.PauseFadeLeadMs = 0 }
    if ($config.PauseFadeLeadMs -gt 3000) { $config.PauseFadeLeadMs = 3000 }
    $config.PauseNoVolumeLeadSeconds = [double]$config.PauseNoVolumeLeadSeconds
    $config.PauseEndBiasSeconds = [double]$config.PauseEndBiasSeconds
    if ($config.PauseEndBiasSeconds -lt 0) { $config.PauseEndBiasSeconds = 0 }
    if ($config.PauseEndBiasSeconds -gt 2) { $config.PauseEndBiasSeconds = 2 }
    if ($config.PauseNoVolumeLeadSeconds -lt 0) { $config.PauseNoVolumeLeadSeconds = 0 }
    $config.FineWindowSeconds = [double]$config.FineWindowSeconds
    if ($config.FineWindowSeconds -lt 0) { $config.FineWindowSeconds = 0 }
    $config.FinePollMilliseconds = [int]$config.FinePollMilliseconds
    if ($config.FinePollMilliseconds -lt 20) { $config.FinePollMilliseconds = 20 }
    if ($config.FinePollMilliseconds -gt 250) { $config.FinePollMilliseconds = 250 }
    $config.TrackOverrunSeconds = [double]$config.TrackOverrunSeconds
    $config.OddPauseSeconds = [double]$config.OddPauseSeconds
    $config.SplitPauseAt = ([string]$config.SplitPauseAt).ToLowerInvariant()
    if (@('before', 'songend', 'later') -notcontains $config.SplitPauseAt) { $config.SplitPauseAt = 'before' }
    $config.SplitSilenceLeadSeconds = [double]$config.SplitSilenceLeadSeconds
    if ($config.SplitSilenceLeadSeconds -lt 0) { $config.SplitSilenceLeadSeconds = 0 }
    if ($config.SplitSilenceLeadSeconds -gt 2) { $config.SplitSilenceLeadSeconds = 2 }
    $config.SupabaseUrl = ([string]$config.SupabaseUrl).TrimEnd('/')
    $config.SupabaseAnonKey = ([string]$config.SupabaseAnonKey).Trim()
    if (-not [IO.Path]::IsPathRooted([string]$config.TrackDurationsPath)) { $config.TrackDurationsPath = Join-Path $script:HelperDir ([string]$config.TrackDurationsPath) }
    if ($config.UpdateBedFadeOutMs -gt 150) { $config.UpdateBedFadeOutMs = 150 }   # the bed must be gone fast
    if ($config.UpdateBedFadeOutMs -lt 0) { $config.UpdateBedFadeOutMs = 0 }
    $config.DefaultCannedMode = (Normalize-PlayMode ([string]$config.DefaultCannedMode) 'duck')
    $config.DefaultLiveMode = (Normalize-PlayMode ([string]$config.DefaultLiveMode) 'pause')
    $config.LiveSource = ([string]$config.LiveSource).ToLowerInvariant()
    $config.AudioSessionMatch = [string]$config.AudioSessionMatch
    if ($config.Volume -lt 0) { $config.Volume = 0 }
    if ($config.Volume -gt 1) { $config.Volume = 1 }
    if ($config.DuckLevel -lt 0.05) { $config.DuckLevel = 0.05 }
    if ($config.DuckLevel -gt 1) { $config.DuckLevel = 1 }
    if ($config.FadeDownMs -lt 50) { $config.FadeDownMs = 50 }
    if ($config.FadeUpMs -lt 50) { $config.FadeUpMs = 50 }
    if ($config.PreRollMs -lt 0) { $config.PreRollMs = 0 }
    if ($config.TailMs -lt 0) { $config.TailMs = 0 }
    if ($config.PauseFadeDownMs -lt 0) { $config.PauseFadeDownMs = 0 }
    if ($config.PauseFadeInMs -lt 0) { $config.PauseFadeInMs = 0 }
    if ($config.DuckVoiceVolume -lt 0) { $config.DuckVoiceVolume = 0 }
    if ($config.DuckVoiceVolume -gt 1) { $config.DuckVoiceVolume = 1 }
    if ($config.SongsBetweenSpots -lt 1) { $config.SongsBetweenSpots = 1 }
    if ($config.MinGapMinutes -lt 0) { $config.MinGapMinutes = 0 }
    if ($config.MaxGapMinutes -lt $config.MinGapMinutes) { $config.MaxGapMinutes = $config.MinGapMinutes }
    if ($config.MaxBoundaryWaitSeconds -lt 10) { $config.MaxBoundaryWaitSeconds = 10 }
    if ($config.AssumedSongMinutes -lt 0.5) { $config.AssumedSongMinutes = 0.5 }
    if ($config.SyncIntervalSeconds -lt 15) { $config.SyncIntervalSeconds = 15 }
    if ($config.PollIntervalMilliseconds -lt 200) { $config.PollIntervalMilliseconds = 200 }
    if ($config.StatusEverySeconds -lt 5) { $config.StatusEverySeconds = 5 }
    return $config
}

function Ensure-Directory {
    param([string]$Path)
    if ([string]::IsNullOrWhiteSpace($Path)) { return }
    if (-not (Test-Path -LiteralPath $Path)) { New-Item -ItemType Directory -Path $Path -Force | Out-Null }
}

function Write-DjLog {
    param([string]$Message)
    $line = "[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss.fff'), $Message
    Write-Host $line
    if ($script:LogPath) {
        try {
            $stamped = "{0} {1}" -f (Get-Date -Format 'yyyy-MM-dd'), $line
            Add-Content -LiteralPath $script:LogPath -Value $stamped -Encoding UTF8
        } catch { }
    }
}

function Unblock-HelperFiles {
    foreach ($dir in @($script:HelperDir, $script:RepoRoot)) {
        if (-not (Test-Path -LiteralPath $dir)) { continue }
        Get-ChildItem -Path $dir -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -match '\.(ps1|bat|psm1|psd1|json|cs)$' } |
            ForEach-Object { try { Unblock-File -Path $_.FullName -ErrorAction SilentlyContinue } catch { } }
    }
}

function Enable-Tls12 {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch { }
}

function ConvertFrom-Iso8601 {
    # Accepts a string, or a DateTime that PowerShell 7's ConvertFrom-Json already parsed.
    param($Value)
    if ($null -eq $Value) { return $null }
    if ($Value -is [DateTimeOffset]) { return $Value }
    if ($Value -is [DateTime]) { return (New-Object DateTimeOffset($Value)) }
    $Value = [string]$Value
    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    try {
        return [DateTimeOffset]::Parse($Value, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::AssumeUniversal)
    } catch {
        try { return [DateTimeOffset]::Parse($Value) } catch { return $null }
    }
}

function ConvertFrom-JsonArray {
    # Windows PowerShell 5.1 emits a top-level JSON array as ONE object, so @($text | ConvertFrom-Json)
    # wraps it a second time and every row looks like an array (no 'slot' etc.). Flatten so callers get the rows
    # on 5.1 and 7 alike.
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return @() }
    $parsed = $Text | ConvertFrom-Json
    $flat = New-Object System.Collections.Generic.List[object]
    foreach ($item in @($parsed)) {
        if ($null -eq $item) { continue }
        if ($item -is [System.Array]) { foreach ($sub in $item) { if ($null -ne $sub) { $flat.Add($sub) } } }
        else { $flat.Add($item) }
    }
    return $flat.ToArray()
}

function Get-Prop {
    param($Object, [string]$Name, $Default = $null)
    if ($null -eq $Object) { return $Default }
    if ($Object.PSObject.Properties.Name -contains $Name) {
        $v = $Object.$Name
        if ($null -eq $v) { return $Default }
        return $v
    }
    return $Default
}

function Resolve-RepoPath {
    param([string]$Rel)
    if ([string]::IsNullOrWhiteSpace($Rel)) { return $null }
    return (Join-Path $script:RepoRoot ($Rel.Replace('/', [string][IO.Path]::DirectorySeparatorChar)))
}

# ---------------------------------------------------------------------------
# WinRT media session API (PS 5.1)
# ---------------------------------------------------------------------------

function Initialize-WinRtAwaiter {
    $dllCandidates = @(
        'System.Runtime.WindowsRuntime',
        (Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\System.Runtime.WindowsRuntime.dll'),
        (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\System.Runtime.WindowsRuntime.dll')
    )
    $loaded = $false
    foreach ($item in $dllCandidates) {
        try {
            if ($item -eq 'System.Runtime.WindowsRuntime') {
                Add-Type -AssemblyName System.Runtime.WindowsRuntime -ErrorAction Stop
            } elseif (Test-Path -LiteralPath $item) {
                Add-Type -Path $item -ErrorAction Stop
            } else { continue }
            $loaded = $true
            break
        } catch { }
    }
    if ($loaded) {
        $script:AsTaskMethod = [System.WindowsRuntimeSystemExtensions].GetMethods() |
            Where-Object {
                $_.Name -eq 'AsTask' -and
                $_.GetParameters().Count -eq 1 -and
                $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1'
            } | Select-Object -First 1
    }
}

function Wait-WinRtAsync {
    param([Parameter(Mandatory = $true)]$Operation, [Type]$ResultType)
    if ($null -ne $script:AsTaskMethod -and $null -ne $ResultType) {
        $asTask = $script:AsTaskMethod.MakeGenericMethod($ResultType)
        $netTask = $asTask.Invoke($null, @($Operation))
        if (-not $netTask.Wait(5000)) { throw "Timed out waiting for a WinRT operation." }
        if ($netTask.IsFaulted) {
            if ($netTask.Exception.InnerException) { throw $netTask.Exception.InnerException }
            throw $netTask.Exception
        }
        return $netTask.Result
    }
    $deadline = (Get-Date).AddSeconds(5)
    while ($Operation.Status.ToString() -eq 'Started') {
        if ((Get-Date) -gt $deadline) { throw "Timed out waiting for a WinRT operation." }
        Start-Sleep -Milliseconds 20
    }
    if ($Operation.Status.ToString() -ne 'Completed') { throw ("WinRT operation did not complete: {0}" -f $Operation.Status) }
    return $Operation.GetResults()
}

function Initialize-MediaSessionApi {
    try {
        Initialize-WinRtAwaiter
        $null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
        $null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media.Control, ContentType = WindowsRuntime]
        try {
            $null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionTimelineProperties, Windows.Media.Control, ContentType = WindowsRuntime]
            $script:TimelineTypeOk = $true
        } catch { $script:TimelineTypeOk = $false }
        $op = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()
        $script:SessionManager = Wait-WinRtAsync -Operation $op -ResultType ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
        $script:SessionApiOk = $true
        Write-DjLog "Media session API ready."
    } catch {
        $script:SessionApiOk = $false
        Write-DjLog ("WARNING: media session API unavailable ({0}). Using TIME-ONLY mode with the Play/Pause media key." -f $_.Exception.Message)
    }
}

function Get-BrowserMediaSession {
    if (-not $script:SessionApiOk -or $null -eq $script:SessionManager) { return $null }
    try {
        $match = [string]$script:Config.BrowserAppIdMatch
        $candidates = @()
        foreach ($session in $script:SessionManager.GetSessions()) {
            $appId = ''
            try { $appId = [string]$session.SourceAppUserModelId } catch { $appId = '' }
            if ([string]::IsNullOrWhiteSpace($appId) -or $appId -notmatch $match) { continue }
            $status = 'Unknown'
            try { $status = $session.GetPlaybackInfo().PlaybackStatus.ToString() } catch { }
            $candidates += New-Object psobject -Property @{ Session = $session; AppId = $appId; Status = $status }
        }
        if ($candidates.Count -eq 0) { return $null }
        $playing = @($candidates | Where-Object { $_.Status -eq 'Playing' })
        if ($playing.Count -gt 0) { return $playing[0] }
        $paused = @($candidates | Where-Object { $_.Status -eq 'Paused' })
        if ($paused.Count -gt 0) { return $paused[0] }
        return $candidates[0]
    } catch {
        return $null
    }
}

function Get-SessionSnapshot {
    # Returns a hashtable describing what the browser is playing right now.
    $snap = @{ Present = $false; Status = 'None'; Title = ''; Artist = ''; Key = ''; HasTimeline = $false; PositionSec = -1.0; EndSec = -1.0; Info = $null }
    $info = Get-BrowserMediaSession
    if ($null -eq $info) { return $snap }
    $snap.Present = $true
    $snap.Info = $info
    $snap.Status = [string]$info.Status
    try {
        $props = Wait-WinRtAsync -Operation ($info.Session.TryGetMediaPropertiesAsync()) -ResultType ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])
        if ($null -ne $props) {
            $snap.Title = [string]$props.Title
            $snap.Artist = [string]$props.Artist
        }
    } catch { }
    if (-not [string]::IsNullOrWhiteSpace($snap.Title)) { $snap.Key = "{0}|{1}" -f $snap.Title, $snap.Artist }
    if ($script:TimelineTypeOk) {
        try {
            $tl = $info.Session.GetTimelineProperties()
            $end = $tl.EndTime.TotalSeconds - $tl.StartTime.TotalSeconds
            $pos = $tl.Position.TotalSeconds - $tl.StartTime.TotalSeconds
            if ($snap.Status -eq 'Playing') {
                # Chromium only refreshes Position occasionally; extrapolate from LastUpdatedTime.
                $age = ([DateTimeOffset]::Now - $tl.LastUpdatedTime).TotalSeconds
                if ($age -gt 0 -and $age -lt 900) { $pos = $pos + $age }
            }
            if ($end -ge 20 -and $end -le 1800 -and $pos -ge 0) {
                $snap.HasTimeline = $true
                $snap.PositionSec = [Math]::Min($pos, $end)
                $snap.EndSec = $end
            }
        } catch { }
    }
    return $snap
}

function Initialize-MediaKeys {
    if (([System.Management.Automation.PSTypeName]'DjMediaKeys2').Type) { return }
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class DjMediaKeys2 {
    public const byte VK_MEDIA_PLAY_PAUSE = 0xB3;
    public const byte VK_MEDIA_NEXT_TRACK = 0xB0;
    public const uint KEYEVENTF_EXTENDEDKEY = 0x0001;
    public const uint KEYEVENTF_KEYUP = 0x0002;
    [DllImport("user32.dll")]
    public static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);
    public static void PlayPause() {
        keybd_event(VK_MEDIA_PLAY_PAUSE, 0, KEYEVENTF_EXTENDEDKEY, UIntPtr.Zero);
        keybd_event(VK_MEDIA_PLAY_PAUSE, 0, KEYEVENTF_EXTENDEDKEY | KEYEVENTF_KEYUP, UIntPtr.Zero);
    }
    public static void NextTrack() {
        keybd_event(VK_MEDIA_NEXT_TRACK, 0, KEYEVENTF_EXTENDEDKEY, UIntPtr.Zero);
        keybd_event(VK_MEDIA_NEXT_TRACK, 0, KEYEVENTF_EXTENDEDKEY | KEYEVENTF_KEYUP, UIntPtr.Zero);
    }
}
"@
}

function Send-MediaNextTrack {
    try {
        Initialize-MediaKeys
        [DjMediaKeys2]::NextTrack()
    } catch {
        Write-DjLog ("Media Next key failed: {0}" -f $_.Exception.Message)
    }
}

# Press Next on the browser's media session (opener mid-clip skip). Returns 'session', 'mediakey' or ''.
function Skip-BrowserTrack {
    $info = Get-BrowserMediaSession
    if ($null -ne $info) {
        try {
            $ok = Wait-WinRtAsync -Operation $info.Session.TrySkipNextAsync() -ResultType ([bool])
            if ($ok) { return 'session' }
            Write-DjLog "TrySkipNextAsync returned false; using the Next media key."
        } catch {
            Write-DjLog ("TrySkipNextAsync failed ({0}); using the Next media key." -f $_.Exception.Message)
        }
    }
    Send-MediaNextTrack
    return 'mediakey'
}

function Send-MediaPlayPause {
    try {
        Initialize-MediaKeys
        [DjMediaKeys2]::PlayPause()
    } catch {
        Write-DjLog ("Media key failed: {0}" -f $_.Exception.Message)
    }
}

# Returns 'session' or 'mediakey' when we paused the music, or '' when we did not.
function Pause-BrowserMusic {
    $info = Get-BrowserMediaSession
    if ($null -ne $info) {
        if ([string]$info.Status -ne 'Playing') {
            Write-DjLog ("Browser session is {0}; not pausing." -f $info.Status)
            return ''
        }
        try {
            $ok = Wait-WinRtAsync -Operation $info.Session.TryPauseAsync() -ResultType ([bool])
            if ($ok) { Start-Sleep -Milliseconds 250; return 'session' }
            Write-DjLog "TryPauseAsync returned false; using the media key."
        } catch {
            Write-DjLog ("TryPauseAsync failed ({0}); using the media key." -f $_.Exception.Message)
        }
        Send-MediaPlayPause
        Start-Sleep -Milliseconds 250
        return 'mediakey'
    }
    if ($script:SessionApiOk) {
        # API works but no browser session: nothing to pause (no music). Do not toggle blindly.
        Write-DjLog "No browser media session found; not pausing."
        return ''
    }
    Write-DjLog "Time-only mode: pausing with the Play/Pause media key."
    Send-MediaPlayPause
    Start-Sleep -Milliseconds 250
    return 'mediakey'
}

function Resume-BrowserMusic {
    param([string]$How)
    if ($How -eq 'mediakey') { Send-MediaPlayPause; return }
    $info = Get-BrowserMediaSession
    if ($null -ne $info) {
        try {
            $ok = Wait-WinRtAsync -Operation $info.Session.TryPlayAsync() -ResultType ([bool])
            if ($ok) { return }
            Write-DjLog "TryPlayAsync returned false; using the media key."
        } catch {
            Write-DjLog ("TryPlayAsync failed ({0}); using the media key." -f $_.Exception.Message)
        }
    } else {
        Write-DjLog "Browser session vanished while paused; using the media key to resume."
    }
    Send-MediaPlayPause
    # Verify once, so a swallowed key press does not leave dead air.
    Start-Sleep -Milliseconds 1200
    $check = Get-BrowserMediaSession
    if ($null -ne $check -and [string]$check.Status -eq 'Paused') {
        Write-DjLog "Still paused after resume; retrying TryPlayAsync once."
        try { [void](Wait-WinRtAsync -Operation $check.Session.TryPlayAsync() -ResultType ([bool])) } catch { }
    }
}


function Normalize-PlayMode {
    param([string]$Value, [string]$Default)
    $v = ([string]$Value).Trim().ToLowerInvariant()
    if ($v -eq 'duck' -or $v -eq 'pause') { return $v }
    return $Default
}

function Get-DefaultPlayMode {
    param([string]$Kind)
    if ($Kind -eq 'live' -or $Kind -eq 'finale') { return [string]$script:Config.DefaultLiveMode }
    return [string]$script:Config.DefaultCannedMode
}

function Get-DuckStatePath {
    return (Join-Path $script:Config.CacheDir 'duck-state.json')
}

function Initialize-BrowserVolume {
    if (([System.Management.Automation.PSTypeName]'DjBrowserVolume').Type) {
        $script:VolumeApiOk = $true
        return
    }
    $cs = Join-Path $script:HelperDir 'DjBrowserVolume.cs'
    if (-not (Test-Path -LiteralPath $cs)) {
        Write-DjLog "DjBrowserVolume.cs is missing; ducking will fall back to a full pause."
        $script:VolumeApiOk = $false
        return
    }
    try {
        Add-Type -Path $cs -ErrorAction Stop
        $script:VolumeApiOk = $true
        Write-DjLog "Core Audio per-app volume ready (radio-style ducking)."
    } catch {
        $script:VolumeApiOk = $false
        $script:LastVolumeError = $_.Exception.Message
        Write-DjLog ("Core Audio per-app volume unavailable ({0}); ducking will fall back to a full pause." -f $_.Exception.Message)
    }
}

function Get-SvclPath {
    $candidates = @(
        (Join-Path $script:HelperDir 'vendor\svcl.exe'),
        (Join-Path $script:HelperDir 'vendor\svcl-x64\svcl.exe')
    )
    foreach ($p in $candidates) {
        if (Test-Path -LiteralPath $p) { return $p }
    }
    return $null
}

function Initialize-SvclBackend {
    $script:SvclPath = Get-SvclPath
    if ($script:SvclPath) {
        Write-DjLog ("SoundVolumeCommandLine fallback ready ({0})." -f $script:SvclPath)
    } else {
        Write-DjLog "Optional ducking fallback not installed. If Core Audio fails, run helper\Install-SoundVolumeView.bat once (official NirSoft svcl.exe, SHA256-checked)."
    }
}

function Get-SvclTargets {
    $blob = '{0} {1}' -f [string]$script:Config.BrowserAppIdMatch, [string]$script:Config.AudioSessionMatch
    $list = New-Object System.Collections.Generic.List[string]
    if ($blob -match 'chrome|chromium') { [void]$list.Add('chrome.exe') }
    if ($blob -match 'msedge|microsoftedge') { [void]$list.Add('msedge.exe') }
    if ($blob -match 'firefox|mozilla') { [void]$list.Add('firefox.exe') }
    if ($blob -match 'opera') { [void]$list.Add('opera.exe') }
    if ($blob -match 'brave') { [void]$list.Add('brave.exe') }
    if ($list.Count -eq 0) { [void]$list.Add('chrome.exe') }
    return @($list)
}

function Invoke-Svcl {
    param([Parameter(Mandatory = $true)][string[]]$SvclArgs)
    if (-not $script:SvclPath) { throw 'svcl.exe is not installed' }
    $output = & $script:SvclPath @SvclArgs 2>&1 | Out-String
    return @{ ExitCode = [int]$LASTEXITCODE; Output = $output.Trim() }
}

function Get-SvclPercent {
    param([string]$Target)
    $r = Invoke-Svcl -SvclArgs @('/Stdout', '/GetPercent', $Target)
    $text = [string]$r.Output
    $n = $null
    if ($text -match '([0-9]+(?:\.[0-9]+)?)') {
        $n = [double]$Matches[1]
    } elseif ($r.ExitCode -ge 0 -and $r.ExitCode -le 1000) {
        # Without a parseable stdout, NirSoft returns percent * 10 as the exit code.
        $n = $r.ExitCode / 10.0
    }
    if ($null -eq $n) { return $null }
    if ($n -lt 0) { $n = 0 }
    if ($n -gt 100) { $n = 100 }
    return [double]$n
}

function Set-SvclPercent {
    param([string]$Target, [double]$Percent)
    if ($Percent -lt 0) { $Percent = 0 }
    if ($Percent -gt 100) { $Percent = 100 }
    $ival = [int][Math]::Round($Percent)
    $r = Invoke-Svcl -SvclArgs @('/Stdout', '/SetVolume', $Target, [string]$ival)
    if ($r.ExitCode -ne 0) {
        Write-DjLog ("  svcl /SetVolume {0} {1} exit={2} {3}" -f $Target, $ival, $r.ExitCode, $r.Output)
    }
}

function Enter-SvclVolume {
    if (-not $script:SvclPath) { return $false }
    $targets = @(Get-SvclTargets)
    $originals = @{}
    foreach ($tgt in $targets) {
        try {
            $pct = Get-SvclPercent -Target $tgt
        } catch {
            Write-DjLog ("  svcl /GetPercent {0} failed: {1}" -f $tgt, $_.Exception.Message)
            continue
        }
        if ($null -eq $pct) {
            Write-DjLog ("  svcl could not read a volume for {0}" -f $tgt)
            continue
        }
        $originals[$tgt] = [double]$pct
    }
    if ($originals.Count -eq 0) { return $false }
    $script:SvclOriginals = $originals
    $script:SvclTargets = @($originals.Keys)
    $script:SvclOriginalPercent = [double]@($originals.Values)[0]
    $script:VolumeHeld = $true
    $script:VolumeBackend = 'svcl'
    Save-DuckStateFile
    $bits = @($originals.Keys | ForEach-Object { "{0} at {1:n0}%" -f $_, $originals[$_] })
    Write-DjLog ("  holding browser volume via svcl.exe: {0}" -f ($bits -join ', '))
    return $true
}

function Invoke-SvclFade {
    param([double]$FromFactor, [double]$TargetFactor, [int]$Ms, [string]$Label)
    if (-not $script:VolumeHeld) { return }
    $names = @($script:SvclTargets)
    if ($Ms -le 0 -or $FromFactor -eq $TargetFactor) {
        foreach ($tgt in $names) {
            $orig = [double]$script:SvclOriginals[$tgt]
            Set-SvclPercent -Target $tgt -Percent ($orig * $TargetFactor)
        }
        return
    }
    $stepMs = 40
    $steps = [int][Math]::Ceiling($Ms / $stepMs)
    if ($steps -lt 1) { $steps = 1 }
    Write-DjLog ("  fade {0} over {1} ms (svcl.exe)" -f $Label, $Ms)
    for ($i = 1; $i -le $steps; $i++) {
        $u = $i / $steps
        $ease = $u * $u * (3.0 - 2.0 * $u)
        $factor = $FromFactor + (($TargetFactor - $FromFactor) * $ease)
        foreach ($tgt in $names) {
            $orig = [double]$script:SvclOriginals[$tgt]
            Set-SvclPercent -Target $tgt -Percent ($orig * $factor)
        }
        if ($i -lt $steps) { Start-Sleep -Milliseconds $stepMs }
        if (-not $script:Running) { break }
    }
    if ($script:Running) {
        foreach ($tgt in $names) {
            $orig = [double]$script:SvclOriginals[$tgt]
            Set-SvclPercent -Target $tgt -Percent ($orig * $TargetFactor)
        }
    }
}

function Restore-SvclVolume {
    param([switch]$Silent)
    try {
        foreach ($tgt in @($script:SvclTargets)) {
            if ($script:SvclOriginals.ContainsKey($tgt)) {
                Set-SvclPercent -Target $tgt -Percent ([double]$script:SvclOriginals[$tgt])
            }
        }
        if (-not $Silent) { Write-DjLog "  restored the original browser volume (svcl.exe)." }
    } catch {
        Write-DjLog ("  svcl restore failed: {0}" -f $_.Exception.Message)
    } finally {
        $script:VolumeHeld = $false
        $script:VolumeBackend = $null
        $script:SvclTargets = @()
        $script:SvclOriginals = @{}
        Clear-DuckStateFile
    }
}

function Get-BrowserAppIdHint {
    $info = Get-BrowserMediaSession
    if ($null -eq $info) { return '' }
    return [string]$info.AppId
}

function Clear-DuckStateFile {
    $path = Get-DuckStatePath
    if (Test-Path -LiteralPath $path) {
        try { Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue } catch { }
    }
}

function Save-DuckStateFile {
    if (-not $script:VolumeHeld) { return }
    if ($script:VolumeBackend -eq 'svcl') {
        try {
            $rows = @()
            foreach ($tgt in @($script:SvclTargets)) {
                $orig = 100
                if ($script:SvclOriginals.ContainsKey($tgt)) { $orig = [double]$script:SvclOriginals[$tgt] }
                $rows += [pscustomobject]@{ name = $tgt; original = $orig }
            }
            $obj = [pscustomobject]@{
                backend  = 'svcl'
                targets  = $rows
                event_key = [string]$script:Config.EventKey
                savedAt  = [DateTimeOffset]::Now.ToString('o')
            }
            $path = Get-DuckStatePath
            $tmp = $path + '.tmp'
            ($obj | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $tmp -Encoding UTF8
            Move-Item -LiteralPath $tmp -Destination $path -Force
        } catch {
            Write-DjLog ("Could not write duck-state file: {0}" -f $_.Exception.Message)
        }
        return
    }
    try {
        $payload = [DjBrowserVolume]::HeldStateJson()
        # Stamp EventKey and a time so a stale file from another night is obvious in the log.
        $obj = $payload | ConvertFrom-Json
        $obj | Add-Member -NotePropertyName backend -NotePropertyValue 'com' -Force
        $obj | Add-Member -NotePropertyName event_key -NotePropertyValue ([string]$script:Config.EventKey) -Force
        $obj | Add-Member -NotePropertyName savedAt -NotePropertyValue ([DateTimeOffset]::Now.ToString('o')) -Force
        $path = Get-DuckStatePath
        $tmp = $path + '.tmp'
        ($obj | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $tmp -Encoding UTF8
        Move-Item -LiteralPath $tmp -Destination $path -Force
    } catch {
        Write-DjLog ("Could not write duck-state file: {0}" -f $_.Exception.Message)
    }
}

function Restore-SavedDuckState {
    # Called at startup in case a previous run crashed while the browser was ducked.
    $path = Get-DuckStatePath
    if (-not (Test-Path -LiteralPath $path)) { return }
    $keepFile = $false
    try {
        $obj = (Get-Content -LiteralPath $path -Raw -Encoding UTF8) | ConvertFrom-Json
        $backend = [string](Get-Prop $obj 'backend' 'com')
        if ($backend -eq 'svcl') {
            if (-not $script:SvclPath) { Initialize-SvclBackend }
            if (-not $script:SvclPath) {
                Write-DjLog ("A svcl duck-state file exists at {0} but svcl.exe is not installed; leaving it in place." -f $path)
                $keepFile = $true
                return
            }
            $targets = @(Get-Prop $obj 'targets' @())
            foreach ($row in $targets) {
                $name = [string](Get-Prop $row 'name' '')
                $original = [double](Get-Prop $row 'original' 100)
                if ($name) {
                    Set-SvclPercent -Target $name -Percent $original
                    Write-DjLog ("Restored browser volume after an interrupted duck (svcl.exe): {0} to {1:n0}%" -f $name, $original)
                }
            }
            return
        }
        if (-not $script:VolumeApiOk) {
            Write-DjLog ("A duck-state file exists at {0} but Core Audio is unavailable; leaving it in place." -f $path)
            $keepFile = $true
            return
        }
        $sessions = @(Get-Prop $obj 'sessions' @())
        if ($sessions.Count -eq 0) { Clear-DuckStateFile; return }
        $regex = [string]$script:Config.BrowserAppIdMatch
        $restored = 0
        foreach ($row in $sessions) {
            $instanceId = [string](Get-Prop $row 'instanceId' '')
            $procId = [uint32]0
            try { $procId = [uint32](Get-Prop $row 'pid' 0) } catch { $procId = [uint32]0 }
            $original = [float](Get-Prop $row 'original' 1)
            $desc = [DjBrowserVolume]::RestoreSaved($instanceId, $procId, $original, $regex)
            if ($desc) {
                Write-DjLog ("Restored browser volume after an interrupted duck: {0}" -f $desc)
                $restored += 1
            }
        }
        if ($restored -eq 0) {
            Write-DjLog "A duck-state file was found but the original browser session is gone; music volume may need a manual nudge in the mixer."
        }
    } catch {
        Write-DjLog ("Could not apply saved duck-state: {0}" -f $_.Exception.Message)
    } finally {
        if (-not $keepFile) { Clear-DuckStateFile }
    }
}

function Enter-BrowserVolume {
    # Hold the playing browser session(s) and remember their original per-app volume.
    if ($script:VolumeHeld) { return $true }
    if ($script:VolumeApiOk) {
        try {
            $desc = [DjBrowserVolume]::Hold(
                [string]$script:Config.BrowserAppIdMatch,
                (Get-BrowserAppIdHint),
                [string]$script:Config.AudioSessionMatch)
            $script:VolumeHeld = $true
            $script:VolumeBackend = 'com'
            Save-DuckStateFile
            Write-DjLog ("  holding browser volume: {0}" -f $desc)
            return $true
        } catch {
            $script:LastVolumeError = $_.Exception.Message
            Write-DjLog ("  could not hold the browser audio session ({0})" -f $_.Exception.Message)
            if (-not $script:DumpedSessions) {
                $script:DumpedSessions = $true
                try {
                    $dump = [DjBrowserVolume]::ListSessionsText()
                    Write-DjLog "  --- audio session dump (once) ---"
                    foreach ($line in ($dump -split "`r?`n")) {
                        if ($line) { Write-DjLog ("  " + $line) }
                    }
                    Write-DjLog "  --- end dump; or run helper\List-AudioSessions.bat while music plays ---"
                } catch {
                    Write-DjLog ("  session dump failed: {0}" -f $_.Exception.Message)
                }
            }
            try { [DjBrowserVolume]::Release() } catch { }
            $script:VolumeHeld = $false
            $script:VolumeBackend = $null
            Write-DjLog "  Core Audio hold failed; trying svcl.exe fallback if it is installed."
        }
    }
    if (Enter-SvclVolume) { return $true }
    return $false
}

function Invoke-VolumeFade {
    param([double]$FromFactor, [double]$TargetFactor, [int]$Ms, [string]$Label)
    if (-not $script:VolumeHeld) { return }
    if ($script:VolumeBackend -eq 'svcl') {
        Invoke-SvclFade -FromFactor $FromFactor -TargetFactor $TargetFactor -Ms $Ms -Label $Label
        return
    }
    if ($Ms -le 0 -or $FromFactor -eq $TargetFactor) {
        [DjBrowserVolume]::SetRelative([float]$TargetFactor)
        return
    }
    $stepMs = 40
    $steps = [int][Math]::Ceiling($Ms / $stepMs)
    if ($steps -lt 1) { $steps = 1 }
    Write-DjLog ("  fade {0} over {1} ms" -f $Label, $Ms)
    for ($i = 1; $i -le $steps; $i++) {
        $t = $i / $steps
        $ease = $t * $t * (3.0 - 2.0 * $t)   # smoothstep
        $v = $FromFactor + (($TargetFactor - $FromFactor) * $ease)
        [DjBrowserVolume]::SetRelative([float]$v)
        if ($i -lt $steps) { Start-Sleep -Milliseconds $stepMs }
        if (-not $script:Running) { break }
    }
    if ($script:Running) { [DjBrowserVolume]::SetRelative([float]$TargetFactor) }
}

function Restore-BrowserVolume {
    param([switch]$Silent)
    if ($script:VolumeBackend -eq 'svcl') {
        Restore-SvclVolume -Silent:$Silent
        return
    }
    $typeReady = [bool]([System.Management.Automation.PSTypeName]'DjBrowserVolume').Type
    if (-not $script:VolumeHeld -and (-not $typeReady -or -not [DjBrowserVolume]::IsHeld)) {
        Clear-DuckStateFile
        return
    }
    if (-not $typeReady) {
        $script:VolumeHeld = $false
        Clear-DuckStateFile
        return
    }
    try {
        [DjBrowserVolume]::Restore()
        if (-not $Silent) { Write-DjLog "  restored the original browser volume." }
    } catch {
        Write-DjLog ("  restore of browser volume failed: {0}" -f $_.Exception.Message)
        try { [DjBrowserVolume]::Release() } catch { }
    } finally {
        $script:VolumeHeld = $false
        $script:VolumeBackend = $null
        Clear-DuckStateFile
    }
}


# ---------------------------------------------------------------------------
# Run of show and persisted state
# ---------------------------------------------------------------------------

function Read-RunOfShow {
    $path = [string]$script:Config.RunOfShowPath
    $ros = (Get-Content -LiteralPath $path -Raw -Encoding UTF8) | ConvertFrom-Json
    $items = @()
    $index = 0
    foreach ($it in @($ros.items)) {
        $items += New-Object psobject -Property @{
            Id       = [string]$it.id
            Kind     = [string]$it.kind
            Type     = [string](Get-Prop $it 'type' '')
            File     = [string](Get-Prop $it 'file' '')
            Fallback = [string](Get-Prop $it 'fallback' '')
            Mode     = (Normalize-PlayMode ([string](Get-Prop $it 'mode' '')) (Get-DefaultPlayMode ([string]$it.kind)))
            Order    = $index
            Trigger  = (Get-Prop $it 'trigger' $null)       # @{ title; artist } opener marker
            SkipNext = (Get-Prop $it 'skip_next' $null)     # @{ hit_seconds; margin_seconds } mid-clip Next
            LeadIn   = [string](Get-Prop $it 'leadin' '')   # split live board: pre-recorded lead-in
            StandIn  = [string](Get-Prop $it 'standin' '')  # played after the lead-in when no live clip is ready
            Missing  = [string](Get-Prop $it 'missing' '')  # 'standin' (default with a lead-in) or 'next-canned'
            Bed      = [bool](Get-Prop $it 'bed' ([string]$it.kind -eq 'live'))
            Breaks   = @(Read-PinBreaks (Get-Prop $it 'breaks' @()))   # pinned song breaks (alternatives, first seen wins)
            OnMiss   = ([string](Get-Prop $it 'on_miss' 'next-break')).ToLowerInvariant()   # next-break (default) | skip
            FirstPassOnly = [bool](Get-Prop $it 'first_pass_only' $false)
            AnyBreak = [bool](Get-Prop $it 'any_break' $false)
            MinSongs = [int](Get-Prop $it 'min_songs' 2)
            Song     = (Get-Prop $it 'song' $null)         # kind 'sn': @{ title; artist } (Nat King Cole: Silent Night)
            SnA      = [string](Get-Prop $it 'sn_a' '')
            SnB      = [string](Get-Prop $it 'sn_b' '')
            From     = (Get-Prop $it 'from' $null)         # kind 'sn': the song before it (Grinch); the bit starts SnAEarlySeconds before its end
            SkipLead = (Get-Prop $it 'skip_lead_seconds' $null)   # optional per-item override of SkipLeadSeconds
            BeforeFirstBingo = [bool](Get-Prop $it 'before_first_bingo' $false)   # spot 10 guarantee (Jeff t279u)
            Pair     = [string](Get-Prop $it 'pair' '')   # pair guarantee (Jeff t296u): the stinger that must follow this spot (spot 14 -> S-JB); the 1st-bingo clip never takes its slot
        }
        $index += 1
    }
    $script:Show = $items
    $script:StopAfterLastItem = [bool](Get-Prop $ros 'stop_after_last_item' $false)
    $script:ShowName = [string](Get-Prop $ros 'name' '')
    $script:Finale = New-Object psobject -Property @{
        LiveSlot        = [string](Get-Prop (Get-Prop $ros 'finale' $null) 'live_slot' '15')
        SignoffFile     = [string](Get-Prop (Get-Prop (Get-Prop $ros 'finale' $null) 'signoff' $null) 'file' '')
        SignoffFallback = [string](Get-Prop (Get-Prop (Get-Prop $ros 'finale' $null) 'signoff' $null) 'fallback' '')
        Reaction        = [string](Get-Prop (Get-Prop $ros 'finale' $null) 'reaction' '')   # Elf King chimney reaction, played right before the sign-off (Jeff t280u)
        Mode            = (Normalize-PlayMode ([string](Get-Prop (Get-Prop $ros 'finale' $null) 'mode' '')) (Get-DefaultPlayMode 'finale'))
        SantaClip       = [string](Get-Prop (Get-Prop $ros 'finale' $null) 'santa_clip' '')   # Jeff's Santa v4 chimney clip, before the reaction (optional)
        Encore          = [string](Get-Prop (Get-Prop $ros 'finale' $null) 'encore' '')        # easter-egg encore after Hosanna (optional)
        GoodbyeBed      = [string](Get-Prop (Get-Prop $ros 'finale' $null) 'goodbye_bed' '')
        GoodbyeBedGainDb = [double](Get-Prop (Get-Prop $ros 'finale' $null) 'goodbye_bed_gain_db' -22.0)
    }
    # Jeff t349u: rotating Elf King stand-ins for a missed live update (played after the board's lead-in, over the update bed).
    $script:MissedStandIns = @(@(Get-Prop $ros 'missed_update_standins' @()) | ForEach-Object { [string]$_ } | Where-Object { $_ })
    if ($script:MissedStandIns.Count -eq 0) { $script:MissedStandIns = @('clips/final/missed-update-1.mp3', 'clips/final/missed-update-3.mp3', 'clips/final/missed-update-2.mp3') }
    # Jeff t349u: finale crossfades (Santa Baby -> goodbye bed -> Silent Night) and the encore bed fade. All in finale.crossfade.
    $fx = Get-Prop (Get-Prop $ros 'finale' $null) 'crossfade' $null
    $script:FinaleX = New-Object psobject -Property @{
        Enabled             = [bool](Get-Prop $fx 'enabled' $true)
        SantaToBedMs        = [int](Get-Prop $fx 'santa_to_bed_ms' 3500)
        ReactionOverlapMs   = [int](Get-Prop $fx 'reaction_overlap_ms' 400)
        SignoffIntoXfadeMs  = [int](Get-Prop $fx 'signoff_start_into_crossfade_ms' 1500)
        BedToSilentNightMs  = [int](Get-Prop $fx 'bed_to_silent_night_ms' 4000)
        SilentNightLeadMs   = [int](Get-Prop $fx 'silent_night_crossfade_before_signoff_end_ms' 5500)
        EncoreBedFadeInMs   = [int](Get-Prop $fx 'encore_bed_fade_in_ms' 2500)
        EncoreBedFadeOutMs  = [int](Get-Prop $fx 'encore_bed_fade_out_ms' 3000)
    }
    # Awards and closing (Jeff t330u, Dec 15): no hotkeys. After the 3rd-bingo prefix + tail the helper jumps to the
    # awards song; the awards block plays straight through with no clips; the closing finale (Santa clip, chimney
    # reaction, sign-off) plays when the closing song starts; the encore plays when the last song ends.
    $aw = Get-Prop $ros 'awards' $null
    $script:Awards = New-Object psobject -Property @{
        Enabled      = [bool](Get-Prop $aw 'enabled' $true)
        JumpTitle    = [string](Get-Prop (Get-Prop $aw 'jump_to' $null) 'title' 'Santa Tell Me')
        JumpArtist   = [string](Get-Prop (Get-Prop $aw 'jump_to' $null) 'artist' 'Ariana Grande')
        CloseTitle   = [string](Get-Prop (Get-Prop $aw 'closing_song' $null) 'title' 'Silent Night')
        CloseArtist  = [string](Get-Prop (Get-Prop $aw 'closing_song' $null) 'artist' 'Josh Garrels')
        LastTitle    = [string](Get-Prop (Get-Prop $aw 'last_song' $null) 'title' 'Hosanna')
        LastArtist   = [string](Get-Prop (Get-Prop $aw 'last_song' $null) 'artist' 'Josh Garrels')
        MaxSkips     = [int](Get-Prop $aw 'jump_max_skips' 40)
        # Jeff pt408u: paced jumps (see Get-SkipTune). jump_max_skips is kept only as a floor for the confirmed-advance ceiling.
        # Jeff t336u: Santa chimney clip at 1:09 of Santa Baby (Galactic Groove), ducked slightly, then the reaction.
        CueTitle     = [string](Get-Prop (Get-Prop $aw 'santa_cue' $null) 'title' 'Santa Baby')
        CueArtist    = [string](Get-Prop (Get-Prop $aw 'santa_cue' $null) 'artist' 'Galactic Groove')
        CueAtSec     = [double](Get-Prop (Get-Prop $aw 'santa_cue' $null) 'at_seconds' 69.0)
        CueDuck      = [double](Get-Prop (Get-Prop $aw 'santa_cue' $null) 'duck_level' 0.47)
        CueGapMs     = [int](Get-Prop (Get-Prop $aw 'santa_cue' $null) 'gap_ms' 400)
        CueSantaFile = [string](Get-Prop (Get-Prop $aw 'santa_cue' $null) 'santa_file' 'clips/final/santa-chimney.mp3')
    }
    $script:SantaCueDone = $false      # Santa + reaction played in Santa Baby
    $script:SantaBabySeen = $false
    $script:SignoffPaused = $false     # music paused for the sincere sign-off (kept ducked until then)
    $script:GoodbyeBedOn = $false
    $script:GameOverDone = $false      # 3rd-bingo prefix + tail played
    $script:AwardsJumpPending = $false
    $script:PairCatchup = $false       # Jeff t357u: 3rd bingo before the spot 14 + S-JB pair -> play the pair before the awards jump
    $script:PairCatchupSince = $null
    $script:ClosingDone = $false       # closing finale played
    $script:EncoreDone = $false
    $script:LastSongSeen = $false      # the last song (Hosanna) has been playing
    # Paced jumps (Jeff pt408u): run-of-show "skip_jumps"; defaults when the section is missing.
    $sj = Get-Prop $ros 'skip_jumps' $null
    $maxAdv = [int](Get-Prop $sj 'max_confirmed_advances' 60)
    if ([int]$script:Awards.MaxSkips -gt $maxAdv) { $maxAdv = [int]$script:Awards.MaxSkips }
    $script:SkipTune = @{
        MinInterval      = [Math]::Max(0.0, [double](Get-Prop $sj 'skip_min_interval_seconds' 1.5))
        ChangeTimeout    = [Math]::Max(1.0, [double](Get-Prop $sj 'skip_change_timeout_seconds' 6.0))
        MaxRetries       = [Math]::Max(0, [int](Get-Prop $sj 'skip_max_retries_per_track' 3))
        MaxAdvances      = [Math]::Max(1, $maxAdv)
        BudgetBase       = [Math]::Max(0.0, [double](Get-Prop $sj 'skip_budget_base_seconds' 20.0))
        BudgetPerTrack   = [Math]::Max(1.0, [double](Get-Prop $sj 'skip_budget_per_track_seconds' 8.0))
        ClosingBudgetMax = [Math]::Max(0.0, [double](Get-Prop $sj 'closing_advance_budget_max_seconds' 30.0))
    }
    # Bingo tails (Jeff t324u, Dec 15): the 1st- and 3rd-bingo live clips are only the night-of PREFIX (ending with the
    # team name). The helper plays the matching pre-recorded tail right after the prefix, with BingoTailJoinMs of silence
    # between them (about the 0.4 s seam of a split live board). 2nd bingo is all live: no tail.
    $bt = Get-Prop $ros 'bingo_tails' $null
    $script:BingoTails = New-Object psobject -Property @{
        First  = [string](Get-Prop $bt 'first' 'clips/final/bingo-1st-tail.mp3')
        Third  = [string](Get-Prop $bt 'third' 'clips/final/bingo-3rd-tail.mp3')
        JoinMs = [int](Get-Prop $bt 'join_ms' 400)
    }
    # Bingo break-in (Jeff t399u/t400u/t401u): a waiting bingo call breaks into the playing song (ducked extra_duck_db deeper than
    # DuckLevel) when more than min_remaining_seconds of it are left, never takes a pinned spot's or stinger's break, and otherwise
    # breaks in next_song_offset_seconds into the next song. Missing block = off (old behaviour: the bingo waits for a song break).
    $bb = Get-Prop $ros 'bingo_break_in' $null
    $script:BingoBreakIn = New-Object psobject -Property @{
        Enabled           = [bool](Get-Prop $bb 'enabled' $false)
        MinRemainingSec   = [double](Get-Prop $bb 'min_remaining_seconds' 40.0)
        NextSongOffsetSec = [double](Get-Prop $bb 'next_song_offset_seconds' 20.0)
        ExtraDuckDb       = [double](Get-Prop $bb 'extra_duck_db' 6.0)
        MinAfterSpotSec   = [double](Get-Prop $bb 'min_seconds_after_spot' 4.0)
        OwnedEndMarginSec = [double](Get-Prop $bb 'owned_end_margin_seconds' 8.0)
    }
    if ($script:BingoBreakIn.Enabled) {
        Write-DjLog ("  bingo break-in: on (more than {0:n0} s of the song left -> breaks in mid-song, music {1:n0} dB below the usual duck; otherwise the song break if no spot/stinger is pinned there, else {2:n0} s into the next song)" -f $script:BingoBreakIn.MinRemainingSec, $script:BingoBreakIn.ExtraDuckDb, $script:BingoBreakIn.NextSongOffsetSec)
    }
    $spares = @()
    foreach ($sp in @(Get-Prop $ros 'spares' @())) {
        $spares += New-Object psobject -Property @{
            File     = [string](Get-Prop $sp 'file' '')
            Fallback = [string](Get-Prop $sp 'fallback' '')
            Mode     = (Normalize-PlayMode ([string](Get-Prop $sp 'mode' '')) (Get-DefaultPlayMode 'canned'))
        }
    }
    $script:Spares = $spares
    $stingers = @()
    foreach ($st in @(Get-Prop $ros 'stingers' @())) {
        $stingers += New-Object psobject -Property @{
            Id         = [string](Get-Prop $st 'id' '')
            File       = [string](Get-Prop $st 'file' '')
            Track      = $(if ($null -ne (Get-Prop $st 'break' $null)) { (Get-Prop (Get-Prop $st 'break' $null) 'from' $null) } else { (Get-Prop $st 'track' $null) })
            To         = $(if ($null -ne (Get-Prop $st 'break' $null)) { (Get-Prop (Get-Prop $st 'break' $null) 'to' $null) } else { $null })
            BeforeEnd  = [double](Get-Prop $st 'before_end_seconds' 10)
            Mode       = (Normalize-PlayMode ([string](Get-Prop $st 'mode' '')) 'duck')
            DuckLevel  = (Get-Prop $st 'duck_level' $null)   # optional per-stinger duck depth (Jeff pt229u); $null = DuckLevel
            After      = [string](Get-Prop $st 'after' '')   # pair gate (Jeff t296u): plays only when this item id was the last spot played (S-JB after spot 14)
        }
    }
    $script:Stingers = $stingers
    Write-DjLog ("Run of show: {0} items ({1} canned, {2} live), {3} spares." -f $items.Count, @($items | Where-Object { $_.Kind -eq 'canned' }).Count, @($items | Where-Object { $_.Kind -eq 'live' }).Count, $spares.Count)
    if ($script:ShowName) { Write-DjLog ("Run of show name: {0} ({1})" -f $script:ShowName, $path) }
    foreach ($it in $items) {
        if ($null -ne $it.Trigger) { Write-DjLog ("  spot {0} waits for the opener marker: '{1}' by '{2}', {3:n0} s into the song" -f $it.Id, (Get-Prop $it.Trigger 'title' ''), (Get-Prop $it.Trigger 'artist' ''), [double](Get-Prop $it.Trigger 'after_seconds' 0)) }
        foreach ($alt in @($it.Breaks)) { Write-DjLog ("  spot {0} pinned: fires {1:n0} s before the end of {2}, ducking into {3}{4}" -f $it.Id, [double]$script:Config.EarlyStartSeconds, (Get-SongLabel $alt.From), (Get-SongLabel $alt.To), $(if ($it.FirstPassOnly) { ' (first pass only)' } else { '' })) }
        if ($it.AnyBreak) { Write-DjLog ("  spot {0} fires at the next song break once {1} songs have played since the last spot" -f $it.Id, $it.MinSongs) }
        if ($it.Kind -eq 'sn') { Write-DjLog ("  {0}: SN sequence into {1}: {2} then {3}; SN-A {4:n1} s before the end of the song before it" -f $it.Id, (Get-SongLabel $it.Song), $it.SnA, $it.SnB, [double]$script:Config.SnAEarlySeconds) }
        if ($it.BeforeFirstBingo) { Write-DjLog ("  spot {0} is guaranteed: if the 1st bingo comes first, it plays right before the 1st-bingo clip" -f $it.Id) }
        if ($it.Pair) { Write-DjLog ("  spot {0} is paired with stinger {1}: once per night (the stinger plays at its own break any time after it has played)" -f $it.Id, $it.Pair) }
        if ($it.LeadIn) { Write-DjLog ("  spot {0} is a split live board: lead-in {1}, stand-in {2}, bed {3}" -f $it.Id, $it.LeadIn, $(if ($it.StandIn) { $it.StandIn } else { '(none)' }), $it.Bed) }
    }
    foreach ($st in $stingers) {
        $sp = Get-CannedPath $st.File ''
        $state = 'ready'
        if (-not $sp) { $state = 'NOT RECORDED YET (will be skipped cleanly)' }
        $into = ''
        if ($null -ne $st.To) { $into = (", ducking into '{0}' by '{1}'" -f (Get-Prop $st.To 'title' ''), (Get-Prop $st.To 'artist' '')) }
        Write-DjLog ("  stinger {0}: pinned break, {1:n0} s before the end of '{2}' by '{3}'{4} -> {5} [{6}]" -f $st.Id, $st.BeforeEnd, (Get-Prop $st.Track 'title' ''), (Get-Prop $st.Track 'artist' ''), $into, $st.File, $state)
    }
    if ($script:StopAfterLastItem) { Write-DjLog "  stop_after_last_item: the autopilot stops after the last item (music keeps playing)." }
}

function Get-CannedPath {
    param([string]$File, [string]$Fallback)
    $primary = Resolve-RepoPath $File
    if ($primary -and (Test-Path -LiteralPath $primary)) { return $primary }
    $cached = $null
    if ($File) { $cached = Join-Path (Join-Path $script:Config.CacheDir 'canned') ($File.Replace('/', [string][IO.Path]::DirectorySeparatorChar)) }
    if ($cached -and (Test-Path -LiteralPath $cached)) { return $cached }
    $fb = Resolve-RepoPath $Fallback
    if ($fb -and (Test-Path -LiteralPath $fb)) { return $fb }
    return $null
}

function Get-RawBaseUrl {
    $trim = ([string]$script:Config.ManifestUrl).TrimEnd('/')
    $slash = $trim.LastIndexOf('/')
    if ($slash -gt 0) { return $trim.Substring(0, $slash) }
    return $trim
}

function Sync-MissingCanned {
    # Pull any canned show file that is missing locally from GitHub raw (best effort).
    if (-not [bool]$script:Config.DownloadMissingCanned) { return }
    $files = @()
    foreach ($it in $script:Show) {
        if ($it.Kind -eq 'canned' -and $it.File) { $files += $it.File }
        if ($it.Kind -eq 'sn') { if ($it.SnA) { $files += $it.SnA }; if ($it.SnB) { $files += $it.SnB } }
        if ($it.LeadIn) { $files += $it.LeadIn }
        if ($it.StandIn) { $files += $it.StandIn }
    }
    if ([bool]$script:Config.UpdateBedEnabled -and [string]$script:Config.UpdateBedFile) { $files += [string]$script:Config.UpdateBedFile }
    if ($script:Finale.SignoffFile) { $files += $script:Finale.SignoffFile }
    if ($script:Finale.Reaction) { $files += $script:Finale.Reaction }
    if ($script:BingoTails.First) { $files += $script:BingoTails.First }
    if ($script:BingoTails.Third) { $files += $script:BingoTails.Third }
    if ($script:Finale.SantaClip) { $files += $script:Finale.SantaClip }
    if ($script:Finale.Encore) { $files += $script:Finale.Encore }
    if ($script:Finale.GoodbyeBed) { $files += $script:Finale.GoodbyeBed }
    if ($script:Awards.CueSantaFile) { $files += $script:Awards.CueSantaFile }
    foreach ($sp in $script:Spares) { if ($sp.File) { $files += $sp.File } }
    $got = 0
    foreach ($rel in $files) {
        $primary = Resolve-RepoPath $rel
        if (Test-Path -LiteralPath $primary) { continue }
        $dest = Join-Path (Join-Path $script:Config.CacheDir 'canned') ($rel.Replace('/', [string][IO.Path]::DirectorySeparatorChar))
        if (Test-Path -LiteralPath $dest) { continue }
        try {
            Save-RemoteFile -RepoPath $rel -Url '' -OutFile $dest
            $got += 1
        } catch { }
    }
    if ($got -gt 0) { Write-DjLog ("Downloaded {0} missing canned clip(s) from GitHub." -f $got) }
    foreach ($it in $script:Show) {
        if ($it.Kind -ne 'canned') { continue }
        $p = Get-CannedPath $it.File $it.Fallback
        if (-not $p) { Write-DjLog ("WARNING: spot {0} has no audio file ({1}); it will be skipped." -f $it.Id, $it.File) }
        elseif ($it.Fallback -and $p -eq (Resolve-RepoPath $it.Fallback)) { Write-DjLog ("Note: spot {0} is using the stand-in {1}." -f $it.Id, $it.Fallback) }
    }
    foreach ($it in $script:Show) {
        if ($it.LeadIn -and -not (Get-CannedPath $it.LeadIn '')) { Write-DjLog ("WARNING: live slot {0} lead-in is missing ({1}); that slot falls back to a plain live clip / next canned spot." -f $it.Id, $it.LeadIn) }
        if ($it.StandIn -and -not (Get-CannedPath $it.StandIn '')) { Write-DjLog ("WARNING: live slot {0} stand-in is missing ({1}); without a live clip the lead-in plays alone." -f $it.Id, $it.StandIn) }
    }
    if ([bool]$script:Config.UpdateBedEnabled) {
        $bp = Get-CannedPath ([string]$script:Config.UpdateBedFile) ''
        if ($bp) { Write-DjLog ("Update bed: {0} at {1} dB re the voice." -f $bp, $script:Config.UpdateBedGainDb) }
        else { Write-DjLog ("WARNING: update bed file missing ({0}); live boards will play without a bed." -f $script:Config.UpdateBedFile) }
    }
}

function Get-StatePath {
    $safe = ([string]$script:Config.EventKey) -replace '[^A-Za-z0-9_.-]', '_'
    return (Join-Path $script:Config.CacheDir ("state-{0}.json" -f $safe))
}

function New-State {
    return New-Object psobject -Property @{
        event_key          = [string]$script:Config.EventKey
        consumed           = @()
        played_live        = @()
        last_live_created  = ''
        spare_index        = 0
        spots_played       = 0
        finale_done        = $false
        last_played        = ''     # id of the last spot/stinger played (a mid-song bingo break-in does not change it)
        missed_next        = 0      # Jeff t349u: next missed-update stand-in in the 1-2-3 rotation
        missed_last        = ''     # ... and the file played last time (no back-to-back repeat when another exists)
        updated            = [DateTimeOffset]::Now.ToString('o')
    }
}

function Read-State {
    $script:State = New-State
    $path = Get-StatePath
    if ($ResetState -or -not [bool]$script:Config.ResumeState -or -not (Test-Path -LiteralPath $path)) {
        if ($ResetState) { Write-DjLog "ResetState: starting the show from spot 1." }
        return
    }
    try {
        $s = (Get-Content -LiteralPath $path -Raw -Encoding UTF8) | ConvertFrom-Json
        $updated = ConvertFrom-Iso8601 ((Get-Prop $s 'updated' ''))
        if ($null -eq $updated -or ([DateTimeOffset]::Now - $updated).TotalHours -gt [double]$script:Config.ResumeStateMaxAgeHours) {
            Write-DjLog "Saved progress is old; starting the show from spot 1."
            return
        }
        if ([bool](Get-Prop $s 'finale_done' $false)) {
            Write-DjLog "Saved progress says the finale already played; starting fresh. (Use a new EventKey for a new night.)"
            return
        }
        $script:State.consumed = @(Get-Prop $s 'consumed' @())
        $script:State.played_live = @(Get-Prop $s 'played_live' @())
        $script:State.last_live_created = (Get-Prop $s 'last_live_created' '')
        $script:State.spare_index = [int](Get-Prop $s 'spare_index' 0)
        $script:State.spots_played = [int](Get-Prop $s 'spots_played' 0)
        $script:State.last_played = [string](Get-Prop $s 'last_played' '')
        $script:State.missed_next = [int](Get-Prop $s 'missed_next' 0)
        $script:State.missed_last = [string](Get-Prop $s 'missed_last' '')
        if ($script:State.spots_played -gt 0) { $script:LastSpotAt = Get-Date }
        Write-DjLog ("Resumed saved progress: {0} spot(s) played, done: {1}" -f $script:State.spots_played, ($script:State.consumed -join ','))
    } catch {
        Write-DjLog ("Could not read saved progress ({0}); starting fresh." -f $_.Exception.Message)
    }
}

function Save-State {
    try {
        $script:State.updated = [DateTimeOffset]::Now.ToString('o')
        $path = Get-StatePath
        $tmp = $path + '.tmp'
        $out = New-Object psobject -Property ([ordered]@{
            event_key         = [string]$script:State.event_key
            consumed          = [string[]]@($script:State.consumed)
            played_live       = [string[]]@($script:State.played_live)
            last_live_created = $script:State.last_live_created
            spare_index       = [int]$script:State.spare_index
            spots_played      = [int]$script:State.spots_played
            finale_done       = [bool]$script:State.finale_done
            last_played       = [string]$script:State.last_played
            missed_next       = [int](Get-Prop $script:State 'missed_next' 0)
            missed_last       = [string](Get-Prop $script:State 'missed_last' '')
            updated           = [string]$script:State.updated
        })
        ($out | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $tmp -Encoding UTF8
        Move-Item -LiteralPath $tmp -Destination $path -Force
    } catch {
        Write-DjLog ("Could not save progress: {0}" -f $_.Exception.Message)
    }
}

function Test-Consumed { param([string]$Id) return (@($script:State.consumed) -contains $Id) }
function Set-Consumed { param([string]$Id) if (-not (Test-Consumed $Id)) { $script:State.consumed = @($script:State.consumed) + $Id } }

# ---------------------------------------------------------------------------
# Live clips: sync, verify, select
# ---------------------------------------------------------------------------

function Get-FileSha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

# ---------------------------------------------------------------------------
# Telemetry: rows to Supabase dj_helper_events (anon key; never blocks playback)
# ---------------------------------------------------------------------------

$script:TelemetryWorkerScript = {
    param($Queue, $Stats, $Url, $Key)
    $pending = New-Object 'System.Collections.Generic.List[string]'
    $backoff = 0.0
    $nextTry = [DateTime]::UtcNow
    $post = {
        param([string]$Body)
        $req = [System.Net.WebRequest]::Create($Url)
        $req.Method = 'POST'
        $req.Timeout = 4000
        $req.ReadWriteTimeout = 4000
        $req.ContentType = 'application/json'
        $req.Headers['apikey'] = $Key
        $req.Headers['Authorization'] = 'Bearer ' + $Key
        $req.Headers['Prefer'] = 'return=minimal'
        $bytes = [System.Text.Encoding]::UTF8.GetBytes($Body)
        $req.ContentLength = $bytes.Length
        $rs = $req.GetRequestStream()
        try { $rs.Write($bytes, 0, $bytes.Length) } finally { $rs.Close() }
        $resp = $req.GetResponse()
        $resp.Close()
    }
    while ($true) {
        $item = $null
        while ($pending.Count -lt 400 -and $Queue.TryDequeue([ref]$item)) { $pending.Add($item) }
        while ($pending.Count -gt 300) { $pending.RemoveAt(0); $Stats.Dropped = [int]$Stats.Dropped + 1 }
        if ($pending.Count -gt 0 -and [DateTime]::UtcNow -ge $nextTry) {
            $batch = @($pending.ToArray() | Select-Object -First 50)
            try {
                & $post ('[' + ($batch -join ',') + ']')
                $pending.RemoveRange(0, $batch.Count)
                $Stats.Sent = [int]$Stats.Sent + $batch.Count
                $backoff = 0.0
            } catch {
                $msg = $_.Exception.Message
                $code = 0
                try { if ($null -ne $_.Exception.InnerException -and $null -ne $_.Exception.InnerException.Response) { $code = [int]$_.Exception.InnerException.Response.StatusCode } } catch { }
                if ($code -eq 0 -and $msg -match '\((\d{3})\)') { $code = [int]$Matches[1] }
                $Stats.Failed = [int]$Stats.Failed + 1
                $Stats.LastError = ("{0} {1}" -f $code, $msg)
                if ($code -ge 400 -and $code -lt 500 -and $code -ne 408 -and $code -ne 429) {
                    # A row the policy refuses: send the batch one by one once, then drop what still fails.
                    foreach ($one in $batch) {
                        try { & $post ('[' + $one + ']'); $Stats.Sent = [int]$Stats.Sent + 1 } catch { $Stats.Dropped = [int]$Stats.Dropped + 1 }
                    }
                    $pending.RemoveRange(0, $batch.Count)
                } else {
                    if ($backoff -le 0) { $backoff = 2.0 } else { $backoff = [Math]::Min(60.0, $backoff * 2.0) }
                    $nextTry = [DateTime]::UtcNow.AddSeconds($backoff)
                }
            }
        }
        if ($Stats.Stop) {
            if ($pending.Count -eq 0 -and $Queue.IsEmpty) { break }
            if ([DateTime]::UtcNow -ge $Stats.StopBy) { break }
        }
        Start-Sleep -Milliseconds 250
    }
}

function Start-TelemetryWorker {
    if (-not [bool]$script:Config.TelemetryEnabled) { Write-DjLog "Telemetry: off (TelemetryEnabled is false)."; return }
    if (-not $script:Config.SupabaseAnonKey -or -not $script:Config.SupabaseUrl) { Write-DjLog "Telemetry: off (no SupabaseAnonKey in the config)."; return }
    try {
        $script:TelemetryQueue = New-Object 'System.Collections.Concurrent.ConcurrentQueue[string]'
        $script:TelemetryStats = [hashtable]::Synchronized(@{ Sent = 0; Failed = 0; Dropped = 0; LastError = ''; Stop = $false; StopBy = [DateTime]::UtcNow })
        $url = "{0}/rest/v1/{1}" -f $script:Config.SupabaseUrl, $script:Config.TelemetryTable
        $rs = [runspacefactory]::CreateRunspace()
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript($script:TelemetryWorkerScript).AddArgument($script:TelemetryQueue).AddArgument($script:TelemetryStats).AddArgument($url).AddArgument($script:Config.SupabaseAnonKey)
        $script:TelemetryPs = $ps
        $script:TelemetryHandle = $ps.BeginInvoke()
        Write-DjLog ("Telemetry: on -> {0} (event {1}; heartbeat every {2} s)." -f $script:Config.TelemetryTable, $script:Config.EventKey, $script:Config.HeartbeatSeconds)
    } catch {
        $script:TelemetryQueue = $null
        Write-DjLog ("Telemetry: could not start ({0}); continuing without it." -f $_.Exception.Message)
    }
}

function Stop-TelemetryWorker {
    if ($null -eq $script:TelemetryStats -or $null -eq $script:TelemetryPs) { return }
    try {
        $script:TelemetryStats.StopBy = [DateTime]::UtcNow.AddSeconds(3)
        $script:TelemetryStats.Stop = $true
        [void]$script:TelemetryHandle.AsyncWaitHandle.WaitOne(3500)
        $script:TelemetryPs.Dispose()
    } catch { }
}

function Limit-Text {
    param($Text, [int]$Max)
    if ($null -eq $Text) { return $null }
    $t = [string]$Text
    if ($t.Length -gt $Max) { $t = $t.Substring(0, $Max) }
    return $t
}

function Write-Telemetry {
    # Enqueue only; the background runspace posts. Never throws, never waits.
    param([string]$Kind, [string]$Title = '', [string]$Artist = '', [string]$Slot = '', [string]$Detail = '', $At = $null)
    if ($null -eq $script:TelemetryQueue) { return }
    try {
        if ($null -eq $At) { $At = Get-Date }
        $slotV = $null
        if ($Slot -and $Slot -match '^[A-Za-z0-9_-]{1,16}$') { $slotV = $Slot }
        $row = [ordered]@{
            event_key = [string]$script:Config.EventKey
            at        = ([DateTime]$At).ToString('yyyy-MM-ddTHH:mm:ss.fffzzz', [Globalization.CultureInfo]::InvariantCulture)
            kind      = $Kind
            title     = $(if ($Title) { Limit-Text $Title 200 } else { $null })
            artist    = $(if ($Artist) { Limit-Text $Artist 200 } else { $null })
            slot      = $slotV
            detail    = $(if ($Detail) { Limit-Text $Detail 1000 } else { $null })
        }
        $script:TelemetryQueue.Enqueue(($row | ConvertTo-Json -Compress))
    } catch { }
}

function Get-TelemetrySummary {
    if ($null -eq $script:TelemetryStats) { return 'off' }
    $q = 0
    if ($null -ne $script:TelemetryQueue) { $q = $script:TelemetryQueue.Count }
    $s = ("sent {0}, queued {1}, failed {2}, dropped {3}" -f $script:TelemetryStats.Sent, $q, $script:TelemetryStats.Failed, $script:TelemetryStats.Dropped)
    if ($script:TelemetryStats.LastError -and [int]$script:TelemetryStats.Failed -gt 0) { $s += (" (last error: {0})" -f (Limit-Text $script:TelemetryStats.LastError 80)) }
    return $s
}

function Send-Heartbeat {
    $now = Get-Date
    if ($null -ne $script:LastHeartbeatAt -and ($now - $script:LastHeartbeatAt).TotalSeconds -lt [int]$script:Config.HeartbeatSeconds) { return }
    $script:LastHeartbeatAt = $now
    $tc = ''
    if ($null -ne $script:Track) {
        $d = 'unknown'
        if ($null -ne $script:Track.Duration) { $d = ("{0:n1}" -f $script:Track.Duration) }
        $tc = ("; track_played={0:n1}s of {1}; clock={2}" -f $script:Track.PlayedSec, $d, $(if ($script:Track.Valid) { 'ok' } else { $script:Track.Why }))
    }
    $t = ''; $a = ''
    if ($null -ne $script:Track) { $t = $script:Track.Title; $a = $script:Track.Artist }
    Write-Telemetry -Kind 'heartbeat' -Title $t -Artist $a -Detail ("status={0}; spots={1}; songs_since_spot={2}; gap_min={3:n1}; sync={4}{5}; timeline={6}; fine={7}; next_pin={8}" -f $script:CurrentStatus, [int]$script:State.spots_played, $script:SongsSinceSpot, (Get-GapMinutes), $script:LastSyncMessage, $tc, $script:LastTimelineText, [bool]$script:FineWait, (Get-PinText))
}

# ---------------------------------------------------------------------------
# Track durations and the track clock (early starts)
# ---------------------------------------------------------------------------

function ConvertTo-MatchKey { param($s) return ([regex]::Replace(([string]$s).ToLowerInvariant(), '[^a-z0-9]', '')) }

function Test-LooseContains {
    param([string]$A, [string]$B)
    if (-not $A -or -not $B) { return $false }
    if ($A -eq $B) { return $true }
    if ([Math]::Min($A.Length, $B.Length) -lt 4) { return $false }
    return ($A.IndexOf($B, [StringComparison]::Ordinal) -ge 0 -or $B.IndexOf($A, [StringComparison]::Ordinal) -ge 0)
}

function Read-TrackDurations {
    $script:Durations = @()
    $p = [string]$script:Config.TrackDurationsPath
    if (-not $p -or -not (Test-Path -LiteralPath $p)) { Write-DjLog ("Track durations: none ({0} not found); spots stay on song boundaries." -f $p); return }
    try {
        $j = (Get-Content -LiteralPath $p -Raw -Encoding UTF8) | ConvertFrom-Json
        $list = @()
        foreach ($t in @(Get-Prop $j 'tracks' @())) {
            $titles = @((ConvertTo-MatchKey (Get-Prop $t 'title' '')), (ConvertTo-MatchKey (Get-Prop $t 'catalog_title' ''))) | Where-Object { $_ }
            $artists = @((ConvertTo-MatchKey (Get-Prop $t 'artist' '')), (ConvertTo-MatchKey (Get-Prop $t 'catalog_artist' ''))) | Where-Object { $_ }
            $list += New-Object psobject -Property @{
                Titles = @($titles); Artists = @($artists)
                Label = ("{0} -- {1}" -f (Get-Prop $t 'title' ''), (Get-Prop $t 'artist' ''))
                Seconds = [double](Get-Prop $t 'seconds' 0)
                Slot = [int](Get-Prop $t 'slot' 0)
                Confirmed = [bool](Get-Prop $t 'confirmed' $false)
            }
        }
        $script:Durations = $list
        Write-DjLog ("Track durations: {0} tracks ({1} unconfirmed) from {2}" -f $list.Count, @($list | Where-Object { -not $_.Confirmed }).Count, $p)
    } catch {
        Write-DjLog ("Track durations unreadable ({0}); spots stay on song boundaries." -f $_.Exception.Message)
    }
}

function Get-TrackDuration {
    # Title AND artist (loose). Returns the table entry or $null.
    param([string]$Title, [string]$Artist)
    $nt = ConvertTo-MatchKey $Title
    $na = ConvertTo-MatchKey $Artist
    if (-not $nt -or -not $na) { return $null }
    $best = $null
    $bestScore = -1
    foreach ($d in $script:Durations) {
        if ($d.Seconds -le 0) { continue }
        $tScore = -1
        foreach ($x in $d.Titles) {
            if ($x -eq $nt) { $tScore = [Math]::Max($tScore, 1000 + $x.Length) }
            elseif (Test-LooseContains $x $nt) { $tScore = [Math]::Max($tScore, $x.Length) }
        }
        if ($tScore -lt 0) { continue }
        $aOk = $false
        foreach ($y in $d.Artists) { if (Test-LooseContains $y $na) { $aOk = $true } }
        if (-not $aOk) { continue }
        if ($tScore -gt $bestScore) { $bestScore = $tScore; $best = $d }
    }
    return $best
}

function Start-SpotWatch {
    $now = Get-Date
    $snap = $null
    try { $snap = Get-SessionSnapshot } catch { }
    $key = $null; $st = 'unknown'
    if ($null -ne $snap) { $key = $snap.Key; $st = $snap.Status }
    $script:SpotWatch = @{ Key = $key; Title = ''; Artist = ''; ChangedAt = $null; PlayedSec = 0.0; LastAt = $now; LastStatus = $st; LastPoll = $now }
}

function Watch-TrackDuringSpot {
    # Called from clip ticks: notices track changes and counts played time while a spot plays.
    $w = $script:SpotWatch
    if ($null -eq $w) { return }
    $now = Get-Date
    if (($now - $w.LastPoll).TotalMilliseconds -lt 250) { return }
    $w.LastPoll = $now
    $snap = $null
    try { $snap = Get-SessionSnapshot } catch { return }
    if ($null -eq $snap) { return }
    $dt = ($now - $w.LastAt).TotalSeconds
    if ($w.LastStatus -eq 'Playing' -and $dt -gt 0 -and $dt -lt 5) { $w.PlayedSec = [double]$w.PlayedSec + $dt }
    $w.LastAt = $now
    $w.LastStatus = $snap.Status
    if ($snap.Key -and $snap.Key -ne $w.Key) {
        $w.Key = $snap.Key
        $w.Title = $snap.Title
        $w.Artist = $snap.Artist
        $w.ChangedAt = $now
        $w.PlayedSec = 0.0
        Write-DjLog ("  track change during the spot: {0} -- {1}" -f $snap.Title, $snap.Artist)
    }
}

function Stop-SpotWatch {
    if ($null -ne $script:SpotWatch) { Watch-TrackDuringSpot }
    $script:PostSpot = $script:SpotWatch
    $script:SpotWatch = $null
}

function Format-Sec { param([double]$S) $m = [Math]::Floor($S / 60.0); return ("{0}:{1:00.0}" -f [int]$m, ($S - 60.0 * $m)) }

function Update-TrackClock {
    # Keeps played seconds for the current song, counted from its detected start.
    param($Snap, [bool]$Boundary, [DateTime]$Now)
    if (-not $Snap.Key) { return }
    $ps = $script:PostSpot
    $script:PostSpot = $null
    $newTrack = ($Boundary -or $null -eq $script:Track -or $Snap.Key -ne $script:Track.Key)
    if (-not $newTrack) {
        $t = $script:Track
        if ($null -ne $ps -and $ps.Key -eq $t.Key -and $null -eq $ps.ChangedAt) {
            $t.PlayedSec = [double]$t.PlayedSec + [double]$ps.PlayedSec
            if ($Snap.Status -eq 'Playing') { $t.PlayedSec += [Math]::Max(0.0, ($Now - $ps.LastAt).TotalSeconds) }
            $t.LastAt = $Now
            $t.LastStatus = $Snap.Status
            return
        }
        $dt = ($Now - $t.LastAt).TotalSeconds
        $t.LastAt = $Now
        if ($dt -lt 0) { $dt = 0 }
        if ($Snap.Status -eq 'Playing') {
            if ($dt -gt 5) { $dt = 5 }
            $t.PlayedSec = [double]$t.PlayedSec + $dt
        } elseif ($t.Valid) {
            $t.OddPause = [double]$t.OddPause + $dt
            if ($t.OddPause -ge [double]$script:Config.OddPauseSeconds) {
                $t.Valid = $false; $t.Why = 'paused'
                Write-DjLog ("  track clock: music {0} outside a spot; this song falls back to the song boundary." -f $Snap.Status)
            }
        }
        if ($t.Valid -and $null -ne $t.Duration -and $t.PlayedSec -gt ($t.Duration + [double]$script:Config.TrackOverrunSeconds)) {
            $t.Valid = $false; $t.Why = 'overran'
            Write-DjLog ("  track clock: played {0:n1}s, past the table length {1:n1}s; boundary fallback for this song." -f $t.PlayedSec, $t.Duration)
        }
        return
    }
    $start = $Now
    $played = 0.0
    $how = 'seen at boundary'
    $valid = $true
    $why = ''
    if ($null -ne $ps -and $ps.Key -eq $Snap.Key -and $null -ne $ps.ChangedAt) {
        $start = $ps.ChangedAt
        $played = [double]$ps.PlayedSec
        if ($Snap.Status -eq 'Playing') { $played += [Math]::Max(0.0, ($Now - $ps.LastAt).TotalSeconds) }
        $how = 'seen during a spot'
    } elseif (-not $Boundary) {
        $valid = $false; $why = 'start not seen'; $how = 'already playing when first seen'
    }
    $entry = Get-TrackDuration -Title $Snap.Title -Artist $Snap.Artist
    $dur = $null
    if ($null -ne $entry) { $dur = [double]$entry.Seconds }
    elseif ($valid) { $valid = $false; $why = 'duration unknown' }
    $script:Track = @{ Key = $Snap.Key; Title = $Snap.Title; Artist = $Snap.Artist; StartAt = $start; PlayedSec = $played; LastAt = $Now; LastStatus = $Snap.Status; Duration = $dur; Valid = $valid; Why = $why; OddPause = 0.0; StingerDone = @{} }
    $durTxt = 'no table length'
    if ($null -ne $entry) {
        $durTxt = ("length {0}{1}" -f (Format-Sec $dur), $(if ($entry.Confirmed) { '' } else { ' (UNCONFIRMED)' }))
        if ($valid) { $durTxt += ("; ends about {0}" -f $start.AddSeconds($dur - $played + ($Now - $start).TotalSeconds).ToString('HH:mm:ss')) }
    }
    $clock = 'early start ok'
    if (-not $valid) { $clock = ("song-boundary fallback: {0}" -f $why) }
    if ([bool]$script:Config.EarlyStartEnabled) { Write-DjLog ("  track clock: started {0} ({1}); {2}; {3}" -f $start.ToString('HH:mm:ss.fff'), $how, $durTxt, $clock) }
    $detail = ("start={0}; how={1}; duration={2}; clock={3}" -f $start.ToString('HH:mm:ss.fff'), $how, $(if ($null -ne $dur) { ([double]$dur).ToString('0.000', [Globalization.CultureInfo]::InvariantCulture) } else { 'unknown' }), $clock)
    Write-Telemetry -Kind 'track_change' -Title $Snap.Title -Artist $Snap.Artist -Detail $detail -At $start
}

# ---------------------------------------------------------------------------
# Pinned song breaks (Jeff, Dec 7 2026): each spot and stinger fires at a fixed, planned song break
# ---------------------------------------------------------------------------

function Read-PinBreaks {
    # run-of-show "breaks": [ { "from": {title, artist}, "to": {title, artist} }, ... ] -> alternatives
    param($List)
    $out = @()
    foreach ($b in @($List)) {
        if ($null -eq $b) { continue }
        $f = Get-Prop $b 'from' $null
        $t = Get-Prop $b 'to' $null
        if ($null -eq $f -or -not [string](Get-Prop $f 'title' '')) { continue }
        $fo = New-Object psobject -Property @{ title = [string](Get-Prop $f 'title' ''); artist = [string](Get-Prop $f 'artist' '') }
        $to = New-Object psobject -Property @{ title = [string](Get-Prop $t 'title' ''); artist = [string](Get-Prop $t 'artist' '') }
        $key = ("{0}|{1}>{2}|{3}" -f (ConvertTo-MatchKey $fo.title), (ConvertTo-MatchKey $fo.artist), (ConvertTo-MatchKey $to.title), (ConvertTo-MatchKey $to.artist))
        $out += New-Object psobject -Property @{ From = $fo; To = $to; Key = $key; ToSlot = -1 }
    }
    return $out
}

function Get-SongLabel {
    param($Song)
    return ("'{0}' by '{1}'" -f (Get-Prop $Song 'title' ''), (Get-Prop $Song 'artist' ''))
}

function Test-SongIs {
    # Title AND artist, loose (same rule as the opener marker).
    param([string]$Title, [string]$Artist, $Song)
    if ($null -eq $Song -or -not $Title) { return $false }
    return (Test-TrackMatch -Snap @{ Title = $Title; Artist = $Artist } -Trigger $Song)
}

function Get-TrackSlot {
    param([string]$Title, [string]$Artist)
    if (-not $Title) { return 0 }
    $e = Get-TrackDuration -Title $Title -Artist $Artist
    if ($null -eq $e) { return 0 }
    return [int]$e.Slot
}

function Get-AltToSlot {
    param($Alt)
    if ([int]$Alt.ToSlot -lt 0) { $Alt.ToSlot = [int](Get-TrackSlot -Title ([string]$Alt.To.title) -Artist ([string]$Alt.To.artist)) }
    return [int]$Alt.ToSlot
}

function Get-PinnedItem {
    # The next item when it is pinned (it has song breaks, or fires at the next break); otherwise $null and the
    # gap rule decides. Degraded modes (no media session, titles stuck, finale) also use the gap rule.
    if (-not [bool]$script:Config.PinnedBreaks) { return $null }
    if ((Test-FinalActive) -or $script:TitleStuck -or -not $script:SessionApiOk) { return $null }
    $cur = Get-FirstUnconsumed
    if ($null -eq $cur) { return $null }
    if ($null -ne $cur.Trigger -and -not $script:OpenerGaveUp) { return $null }   # the opener marker is handled separately
    if (@($cur.Breaks).Count -gt 0 -or $cur.AnyBreak) { return $cur }
    return $null
}

function Test-PinsPassed {
    # The playing song is at (non-strict) or beyond (strict) the landing song of every alternative: the break was missed.
    param($Item, [int]$CurSlot, [bool]$Strict)
    if ($CurSlot -le 0 -or @($Item.Breaks).Count -eq 0) { return $false }
    foreach ($alt in @($Item.Breaks)) {
        $ts = Get-AltToSlot $alt
        if ($ts -le 0) { return $false }
        if ($Strict) { if ($CurSlot -le $ts) { return $false } }
        elseif ($CurSlot -lt $ts) { return $false }
    }
    return $true
}

function Register-BreakSeen {
    # A song change was just seen: count it against every pinned break it matches (for first_pass_only).
    param([string]$PrevTitle, [string]$PrevArtist, $Snap)
    foreach ($it in @($script:Show)) {
        foreach ($alt in @($it.Breaks)) {
            if ((Test-SongIs $PrevTitle $PrevArtist $alt.From) -and (Test-SongIs $Snap.Title $Snap.Artist $alt.To)) {
                $n = 0
                if ($script:BreaksSeen.ContainsKey($alt.Key)) { $n = [int]$script:BreaksSeen[$alt.Key] }
                $script:BreaksSeen[$alt.Key] = $n + 1
            }
        }
    }
}

function Test-PinnedAtSongEnd {
    # Pre-end trigger: is the NEXT item pinned to the end of the song that is playing now?
    # -NoPodium: ignore a waiting bingo clip (Test-SongEndOwned asks whether the pin itself owns this break).
    param($Item, $Snap, [switch]$NoPodium)
    $script:PinNote = ''
    if (-not $Snap.Title) { return $false }
    $slot = Get-TrackSlot -Title $Snap.Title -Artist $Snap.Artist
    if ($slot -gt [int]$script:Config.PinsEndAfterSlot) { return $false }
    if ($script:UsedBreakKey -and $script:UsedBreakKey -eq [string]$Snap.Key) { return $false }   # one spot per break
    $clip = $null
    try { $clip = Get-LiveCandidate } catch { }
    if (-not $NoPodium -and -not $script:BingoHold -and $null -ne $clip -and $clip.Slot -eq 'next') { $script:PinNote = 'podium jump-in, at the next song break'; return $true }
    foreach ($alt in @($Item.Breaks)) {
        if (-not (Test-SongIs $Snap.Title $Snap.Artist $alt.From)) { continue }
        if ($Item.FirstPassOnly -and $script:BreaksSeen.ContainsKey($alt.Key)) { continue }
        $script:PinNote = ("pinned break {0} -> {1}" -f (Get-SongLabel $alt.From), (Get-SongLabel $alt.To))
        return $true
    }
    if ($Item.AnyBreak -and ($null -eq $script:LastSpotAt -or ($script:SongsSinceSpot + 1) -ge [int]$Item.MinSongs)) {
        $script:PinNote = ("next song break ({0} songs since the last spot)" -f ($script:SongsSinceSpot + 1))
        return $true
    }
    if (@('skip', 'wait') -notcontains $Item.OnMiss -and (Test-PinsPassed -Item $Item -CurSlot $slot -Strict $false)) {
        $script:PinNote = 'pinned break MISSED (a song was skipped or played out of order); firing at the next song break'
        return $true
    }
    return $false
}

function Get-PinnedBoundaryNote {
    # Song-boundary fallback: the early start did not fire (unknown length, unseen start, ...). A song just started;
    # is it the landing song of the next item's pin? Returns the reason text, or '' when not.
    param($Item, $Snap)
    if (-not $Snap.Title) { return '' }
    $slot = Get-TrackSlot -Title $Snap.Title -Artist $Snap.Artist
    if ($slot -gt [int]$script:Config.PinsEndAfterSlot) { return '' }
    $clip = $null
    try { $clip = Get-LiveCandidate } catch { }
    if (-not $script:BingoHold -and $null -ne $clip -and $clip.Slot -eq 'next') { return 'podium jump-in, at the song break' }
    foreach ($alt in @($Item.Breaks)) {
        if (-not (Test-SongIs $Snap.Title $Snap.Artist $alt.To)) { continue }
        if ($Item.FirstPassOnly -and $script:BreaksSeen.ContainsKey($alt.Key) -and [int]$script:BreaksSeen[$alt.Key] -gt 1) { continue }
        return ("pinned break {0} -> {1}, caught at the song boundary" -f (Get-SongLabel $alt.From), (Get-SongLabel $alt.To))
    }
    if ($Item.AnyBreak -and ($null -eq $script:LastSpotAt -or $script:SongsSinceSpot -ge [int]$Item.MinSongs)) {
        return ("song break ({0} songs since the last spot)" -f $script:SongsSinceSpot)
    }
    if (@('skip', 'wait') -notcontains $Item.OnMiss -and (Test-PinsPassed -Item $Item -CurSlot $slot -Strict $true)) {
        return 'pinned break MISSED (a song was skipped or played out of order); firing at this song break'
    }
    return ''
}

function Test-DueAtSongEnd {
    # Used by the pre-end trigger and by stingers: is a spot due at the end of the song playing now?
    param($Snap, [double]$Remaining)
    $it = Get-PinnedItem
    if ($null -eq $it) {
        $script:PinNote = ''
        if ($null -ne (Get-PendingOpener)) { return $false }   # opener pending: spot 1 waits for its marker, not this song end
        return (Test-SpotDueAtNextBoundary -AheadSeconds ([Math]::Max(0.0, $Remaining)))
    }
    return (Test-PinnedAtSongEnd -Item $it -Snap $Snap)
}

function Step-PinRetire {
    # Pinned items whose break can no longer happen are dropped (logged), so the plan stays on its breaks:
    # on_miss 'skip' items once the show has moved past their landing song, and first_pass_only items once
    # the break has been seen (the final segment is silent on repeats).
    param($Snap)
    for ($guard = 0; $guard -lt 8; $guard++) {
        $it = Get-PinnedItem
        if ($null -eq $it -or @($it.Breaks).Count -eq 0) { return }
        if (-not $Snap.Title) { return }
        $slot = Get-TrackSlot -Title $Snap.Title -Artist $Snap.Artist
        if ($slot -le 0 -or $slot -gt [int]$script:Config.PinsEndAfterSlot) { return }
        $why = ''
        if ($it.OnMiss -eq 'skip' -and (Test-PinsPassed -Item $it -CurSlot $slot -Strict $true)) {
            $why = 'its pinned break was passed (on_miss skip)'
        } elseif ($it.FirstPassOnly) {
            $all = $true
            foreach ($alt in @($it.Breaks)) { if (-not $script:BreaksSeen.ContainsKey($alt.Key)) { $all = $false } }
            $fresh = ($null -ne $script:RecentBoundaryAt -and ((Get-Date) - $script:RecentBoundaryAt).TotalSeconds -le 8)
            if ($all -and -not $fresh) { $why = 'its break already happened once (first pass only; silent on repeats)' }
        }
        if (-not $why) { return }
        Write-DjLog ("Spot {0} dropped: {1}." -f $it.Id, $why)
        Write-Telemetry -Kind 'heartbeat' -Detail ("spot {0} dropped: {1}" -f $it.Id, $why)
        Set-Consumed $it.Id
        Save-State
    }
}

function Get-PinText {
    $it = $null
    try { $it = Get-FirstUnconsumed } catch { }
    if ($null -eq $it) { return 'none' }
    if (@($it.Breaks).Count -gt 0) {
        $a = @($it.Breaks)[0]
        return ("{0}: {1} > {2}" -f $it.Id, (Get-Prop $a.From 'title' ''), (Get-Prop $a.To 'title' ''))
    }
    if ($it.AnyBreak) { return ("{0}: any break after {1} songs" -f $it.Id, $it.MinSongs) }
    if ($null -ne $it.Trigger) { return ("{0}: opener" -f $it.Id) }
    return ("{0}: gap rule" -f $it.Id)
}

function Get-EarlyLeadSeconds {
    # How long before the song's end the next due spot should start.
    $overhead = ([double]$script:Config.FadeDownMs + [double]$script:Config.PreRollMs) / 1000.0
    $early = [double]$script:Config.EarlyStartSeconds + $overhead
    $late = ([double]$script:Config.PauseFadeLeadMs / 1000.0) + [double]$script:Config.EndOfTrackLeadSeconds   # arm, then fade to silence, then pause at the end
    if (Test-FinalActive) { return $late }
    $cur = Get-FirstUnconsumed
    if ($null -eq $cur) { return $early }
    if ($cur.Kind -eq 'live') {
        if ($cur.LeadIn -and [bool]$script:Config.SplitLeadInEarly) { return $early }
        return $late
    }
    if ($cur.Mode -eq 'duck') { return $early }
    return $late
}

function Test-StingerGate {
    # Pair guarantee (Jeff t296u): a stinger with 'after' (S-JB after spot 14) is armed only once that item has played.
    # Loosened Dec 17, 2026 (story map confirmed, Jeff t420u): it no longer has to be the very next spot/stinger after it
    # (OT filler may play in between). Not armed: it stays pending (not consumed) and waits for its break on a later pass.
    param($St)
    if (-not $St.After) { return $true }
    # Loosened Dec 17, 2026 (story map confirmed, Jeff t420u): any time AFTER that item has played, not only right after it.
    return (Test-Consumed ([string]$St.After))
}

function Get-DueStinger {
    param($Snap, [double]$Remaining)
    foreach ($st in @($script:Stingers)) {
        if (-not $st.Id -or (Test-Consumed ('stinger:' + $st.Id))) { continue }
        if (-not (Test-TrackMatch -Snap $Snap -Trigger $st.Track)) { continue }
        if (-not (Test-StingerGate $st)) { continue }
        $lead = $st.BeforeEnd
        if ($st.Mode -eq 'duck') { $lead += ([double]$script:Config.FadeDownMs + [double]$script:Config.PreRollMs) / 1000.0 }
        if ($Remaining -gt $lead -or $Remaining -lt 1.0) { continue }
        $path = Get-CannedPath $st.File ''
        if (-not $path) {
            Write-DjLog ("Stinger {0} due ({1:n1}s left in the song) but {2} is not recorded yet; skipped." -f $st.Id, $Remaining, $st.File)
            Set-Consumed ('stinger:' + $st.Id); Save-State
            continue
        }
        if (-not $st.After -and (Test-DueAtSongEnd -Snap $Snap -Remaining $Remaining)) {   # a pair stinger has priority over a due spot (Jeff t296u)
            Write-DjLog ("Stinger {0} skipped: a spot is due at this song's end ({1})." -f $st.Id, $script:PinNote)
            Set-Consumed ('stinger:' + $st.Id); Save-State
            continue
        }
        $plan = New-Plan -Files @($path) -Label ("stinger {0}: {1}" -f $st.Id, (Split-Path -Leaf $path)) -Action 'stinger'
        $plan.Mode = $st.Mode
        $plan.CannedId = 'stinger:' + $st.Id
        if ($null -ne $st.DuckLevel) { $plan | Add-Member -NotePropertyName DuckLevel -NotePropertyValue ([double]$st.DuckLevel) -Force }
        return $plan
    }
    return $null
}

function Test-StingerNear {
    # True when an unplayed stinger for the current song could fire within $Window more seconds (fine polling).
    param($Snap, [double]$Remaining, [double]$Window)
    foreach ($st in @($script:Stingers)) {
        if (-not $st.Id -or (Test-Consumed ('stinger:' + $st.Id))) { continue }
        if (-not (Test-TrackMatch -Snap $Snap -Trigger $st.Track)) { continue }
        if (-not (Test-StingerGate $st)) { continue }
        $lead = $st.BeforeEnd
        if ($st.Mode -eq 'duck') { $lead += ([double]$script:Config.FadeDownMs + [double]$script:Config.PreRollMs) / 1000.0 }
        if ($Remaining -le ($lead + $Window) -and $Remaining -ge 1.0) { return $true }
    }
    return $false
}

# ---------------------------------------------------------------------------
# Live clips: Supabase manifest (primary), GitHub manifest (fallback)
# ---------------------------------------------------------------------------

function Test-LiveUrlAllowed {
    param([string]$Url)
    $prefix = [string]$script:Config.LiveUrlPrefix
    if (-not $Url) { return $false }
    if (-not $Url.StartsWith($prefix, [StringComparison]::Ordinal)) { return $false }
    if ($Url.Contains('..') -or $Url.Contains('?') -or $Url.Contains('#') -or $Url.Contains('%') -or $Url.Contains('\')) { return $false }
    if (-not $Url.EndsWith('.mp3', [StringComparison]::OrdinalIgnoreCase)) { return $false }
    try {
        $u = [Uri]$Url
        $p = [Uri]$prefix
        if ($u.Scheme -ne 'https' -or $u.Host -ne $p.Host) { return $false }
        if (-not $u.AbsolutePath.StartsWith($p.AbsolutePath, [StringComparison]::Ordinal)) { return $false }
    } catch { return $false }
    return $true
}

function Read-SupabaseLive {
    # Newest row per slot for tonight's event_key. Throws on failure.
    $base = [string]$script:Config.SupabaseUrl
    $key = [string]$script:Config.SupabaseAnonKey
    $u = "{0}/rest/v1/{1}?select=id,event_key,slot,url,sha256,size_bytes,duration_s,created_at&event_key=eq.{2}&order=created_at.desc&limit=60" -f $base, $script:Config.SupabaseTable, [Uri]::EscapeDataString([string]$script:Config.EventKey)
    $r = Invoke-HttpGet -Url $u -Accept 'application/json' -Headers @{ apikey = $key; Authorization = ('Bearer ' + $key) } -TimeoutMs 6000
    $rows = @(ConvertFrom-JsonArray -Text ([string]$r.Text))
    $out = @()
    $seenSlots = @{}
    foreach ($row in $rows) {
        if ($null -eq $row) { continue }
        $slot = [string](Get-Prop $row 'slot' '')
        if (-not $slot -or $seenSlots.ContainsKey($slot)) { continue }
        $seenSlots[$slot] = $true
        $ca = Get-Prop $row 'created_at' ''
        if ($ca -is [DateTime]) { $createdIso = ([DateTime]$ca).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss.fffZ') } else { $createdIso = [string]$ca }
        $size = 0
        $sb = Get-Prop $row 'size_bytes' $null
        if ($null -ne $sb) { $size = [long]$sb }
        $out += New-Object psobject -Property @{
            slot = $slot; event_key = [string](Get-Prop $row 'event_key' ''); url = [string](Get-Prop $row 'url' ''); file = ''
            sha256 = [string](Get-Prop $row 'sha256' ''); size = $size; created_at = $createdIso
            final = ($null -ne $script:Finale -and $slot -eq [string]$script:Finale.LiveSlot); example = $false; via = 'supabase'
        }
    }
    return $out
}

function Get-SlotOrder {
    param([string]$Slot)
    if ($Slot -eq 'next') { return -1 }
    foreach ($it in $script:Show) { if ($it.Id -eq $Slot) { return [int]$it.Order } }
    if ($Slot -match '^OT(\d+)$') { return 1000 + [int]$Matches[1] }
    if ($Slot -eq $script:Finale.LiveSlot) { return 5000 }
    return 4000
}

function Test-LiveEntryShape {
    # Returns '' if the entry is acceptable, else a reason string.
    param($Entry)
    $slot = [string](Get-Prop $Entry 'slot' '')
    $ek = [string](Get-Prop $Entry 'event_key' '')
    $file = [string](Get-Prop $Entry 'file' '')
    $url = [string](Get-Prop $Entry 'url' '')
    $sha = [string](Get-Prop $Entry 'sha256' '')
    $size = [long](Get-Prop $Entry 'size' 0)
    if (-not $slot) { return 'no slot' }
    if ($ek -ne [string]$script:Config.EventKey) { return ("event_key '{0}' is not tonight's '{1}'" -f $ek, $script:Config.EventKey) }
    if (-not $file -and -not $url) { return 'no file/url' }
    if (-not $sha -and $size -le 0) { return 'no sha256 or size' }
    if ($url -and -not (Test-LiveUrlAllowed $url)) { return ("url is not under {0} (or not a plain .mp3)" -f $script:Config.LiveUrlPrefix) }
    if ([string](Get-Prop $Entry 'via' '') -eq 'supabase' -and $sha -notmatch '^[0-9a-fA-F]{64}$') { return 'supabase row without a sha256' }
    if ([bool](Get-Prop $Entry 'example' $false) -and -not [bool]$script:Config.AllowExampleLeaderboard) { return 'example clip (AllowExampleLeaderboard is false)' }
    $name = [IO.Path]::GetFileName(($file, $url | Where-Object { $_ } | Select-Object -First 1))
    if (-not $name.StartsWith($slot + '-')) { return ("file name '{0}' does not start with slot '{1}-'" -f $name, $slot) }
    $created = ConvertFrom-Iso8601 ((Get-Prop $Entry 'created_at' ''))
    if ($null -eq $created) { return 'no created_at' }
    return ''
}

function Invoke-HttpGet {
    # Small HttpWebRequest wrapper (same behavior on PS 5.1 and 7): supports ETag / 304
    # and streams to a temp file. Returns @{ Status; ETag; Text }.
    param([string]$Url, [string]$Accept = '*/*', [string]$ETag = '', [string]$OutFile = '', [hashtable]$Headers = $null, [int]$TimeoutMs = 20000)
    $req = [System.Net.WebRequest]::Create($Url)
    $req.Method = 'GET'
    $req.UserAgent = 'DJElfKingAutopilot/2.0'
    $req.Accept = $Accept
    $req.Timeout = $TimeoutMs
    if ($null -ne $Headers) { foreach ($hk in $Headers.Keys) { $req.Headers[[string]$hk] = [string]$Headers[$hk] } }
    $req.ReadWriteTimeout = 30000
    $req.AutomaticDecompression = [System.Net.DecompressionMethods]::GZip -bor [System.Net.DecompressionMethods]::Deflate
    $req.Headers['Cache-Control'] = 'no-cache'
    if ($ETag) { $req.Headers['If-None-Match'] = $ETag }
    $resp = $null
    try {
        $resp = $req.GetResponse()
    } catch [System.Net.WebException] {
        $r = $_.Exception.Response
        if ($null -ne $r) {
            $code = [int]$r.StatusCode
            $r.Close()
            if ($code -eq 304) { return @{ Status = 304; ETag = $ETag; Text = $null } }
            throw (New-Object System.Exception ("HTTP {0} for {1}" -f $code, $Url))
        }
        throw
    }
    try {
        $result = @{ Status = [int]$resp.StatusCode; ETag = [string]$resp.Headers['ETag']; Text = $null }
        $stream = $resp.GetResponseStream()
        if ($OutFile) {
            Ensure-Directory (Split-Path -Parent $OutFile)
            $tmp = $OutFile + '.download'
            $fs = [System.IO.File]::Create($tmp)
            try { $stream.CopyTo($fs) } finally { $fs.Close() }
            if (Test-Path -LiteralPath $OutFile) { Remove-Item -LiteralPath $OutFile -Force }
            Move-Item -LiteralPath $tmp -Destination $OutFile -Force
        } else {
            $sr = New-Object System.IO.StreamReader($stream, [System.Text.Encoding]::UTF8)
            try { $result.Text = $sr.ReadToEnd() } finally { $sr.Close() }
        }
        return $result
    } finally {
        $resp.Close()
    }
}

function Get-GitHubApiUrl {
    param([string]$RepoPath)
    return ("https://api.github.com/repos/{0}/contents/{1}?ref={2}" -f $script:Config.GitHubRepo, $RepoPath.TrimStart('/'), $script:Config.GitHubBranch)
}

function Test-ApiUsable {
    if (@('github', 'supabase') -notcontains $script:Config.LiveSource -or -not [bool]$script:Config.UseGitHubApi) { return $false }
    if ($null -ne $script:ApiBackoffUntil -and (Get-Date) -lt $script:ApiBackoffUntil) { return $false }
    return $true
}

function Set-ApiBackoff {
    param([string]$Why)
    $script:ApiBackoffUntil = (Get-Date).AddMinutes(10)
    Write-DjLog ("GitHub API unavailable ({0}); using raw.githubusercontent.com for 10 min (it can lag up to 5 min)." -f $Why)
}

function Save-RemoteFile {
    # Download a repo file (live clip / canned clip): GitHub API first, raw URL as fallback.
    param([string]$RepoPath, [string]$Url, [string]$OutFile)
    if (-not $Url -and (Test-ApiUsable)) {
        try {
            [void](Invoke-HttpGet -Url (Get-GitHubApiUrl $RepoPath) -Accept 'application/vnd.github.raw' -OutFile $OutFile)
            return
        } catch {
            if ($_.Exception.Message -match 'HTTP (403|429)') { Set-ApiBackoff $_.Exception.Message }
        }
    }
    if (-not $Url) { $Url = (Get-RawBaseUrl) + '/' + $RepoPath.TrimStart('/') }
    [void](Invoke-HttpGet -Url $Url -OutFile $OutFile)
}

function Read-LiveManifest {
    # Returns the parsed manifest, or throws.
    if ($script:Config.LiveSource -eq 'local') {
        $p = Join-Path $script:Config.LocalLiveDir 'manifest.json'
        if (-not (Test-Path -LiteralPath $p)) { return (New-Object psobject -Property @{ live = @(); final = $false }) }
        return ((Get-Content -LiteralPath $p -Raw -Encoding UTF8) | ConvertFrom-Json)
    }
    $cachePath = Join-Path $script:Config.CacheDir 'manifest.json'
    if (Test-ApiUsable) {
        try {
            $etag = ''
            if ($script:ManifestETag -and (Test-Path -LiteralPath $cachePath)) { $etag = $script:ManifestETag }
            $r = Invoke-HttpGet -Url (Get-GitHubApiUrl 'manifest.json') -Accept 'application/vnd.github.raw' -ETag $etag
            if ($r.Status -eq 304) {
                $script:ManifestVia = 'api (unchanged)'
            } else {
                $parsed = $r.Text | ConvertFrom-Json   # validate before caching
                Set-Content -LiteralPath $cachePath -Value $r.Text -Encoding UTF8
                $script:ManifestETag = $r.ETag
                $script:ManifestVia = 'api'
                return $parsed
            }
            return ((Get-Content -LiteralPath $cachePath -Raw -Encoding UTF8) | ConvertFrom-Json)
        } catch {
            if ($_.Exception.Message -match 'HTTP (403|429)') { Set-ApiBackoff $_.Exception.Message }
            else { Write-DjLog ("GitHub API manifest fetch failed ({0}); trying raw." -f $_.Exception.Message) }
        }
    }
    $url = [string]$script:Config.ManifestUrl
    if ([bool]$script:Config.ManifestCacheBust) {
        $sep = '?'
        if ($url.Contains('?')) { $sep = '&' }
        $url = "{0}{1}t={2}" -f $url, $sep, [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
    }
    $r2 = Invoke-HttpGet -Url $url
    $parsed2 = $r2.Text | ConvertFrom-Json
    Set-Content -LiteralPath $cachePath -Value $r2.Text -Encoding UTF8
    $script:ManifestETag = ''
    $script:ManifestVia = 'raw'
    return $parsed2
}

function Sync-LiveClips {
    try {
        $entries = @()
        $m = $null
        $useSupa = ($script:Config.LiveSource -eq 'supabase' -and $script:Config.SupabaseAnonKey)
        if ($script:Config.LiveSource -eq 'supabase' -and -not $script:Config.SupabaseAnonKey -and -not $script:RejectedLogged.ContainsKey('nosupakey')) {
            $script:RejectedLogged['nosupakey'] = $true
            Write-DjLog "LiveSource is 'supabase' but SupabaseAnonKey is empty; using the GitHub manifest only."
        }
        $supaOk = $false
        if ($useSupa) {
            try {
                $entries += @(Read-SupabaseLive)
                $supaOk = $true
                if ($script:SupabaseFailing) { Write-DjLog "Supabase live-clip list is reachable again." }
                $script:SupabaseFailing = $false
            } catch {
                $script:SupabaseFailing = $true
                if ($null -eq $script:SupabaseErrorLoggedAt -or ((Get-Date) - $script:SupabaseErrorLoggedAt).TotalSeconds -ge 60) {
                    $script:SupabaseErrorLoggedAt = Get-Date
                    Write-Telemetry -Kind 'sync_error' -Detail ("supabase: {0}" -f $_.Exception.Message)
                    Write-DjLog ("Supabase live-clip read failed ({0}); the GitHub manifest is the fallback." -f $_.Exception.Message)
                }
            }
        }
        $ghEvery = [int]$script:Config.GitHubManifestIntervalSeconds
        if (-not $supaOk) { $ghEvery = 60 }
        $needGh = (-not $useSupa) -or ([bool]$script:Config.GitHubManifestFallback -and ($null -eq $script:LastGitHubManifestAt -or ((Get-Date) - $script:LastGitHubManifestAt).TotalSeconds -ge $ghEvery))
        if ($needGh) {
            try {
                $m = Read-LiveManifest
                $script:LastGitHubManifestAt = Get-Date
                foreach ($ge in @(Get-Prop $m 'live' @())) { $entries += $ge }
            } catch {
                $script:LastGitHubManifestAt = Get-Date
                if (-not $supaOk) { throw }
                Write-DjLog ("GitHub manifest fallback read failed ({0}); Supabase list is fine." -f $_.Exception.Message)
            }
        }
        $viaNow = $script:ManifestVia
        if ($supaOk) { $viaNow = 'supabase' }
        $liveDir = Join-Path (Join-Path $script:Config.CacheDir 'live') (([string]$script:Config.EventKey) -replace '[^A-Za-z0-9_.-]', '_')
        Ensure-Directory $liveDir
        $verified = @()
        $newCount = 0
        $finalEntry = $false
        $namesDone = @{}
        foreach ($e in $entries) {
            $why = Test-LiveEntryShape $e
            $file = [string](Get-Prop $e 'file' '')
            $url = [string](Get-Prop $e 'url' '')
            $tag = "{0}:{1}" -f (Get-Prop $e 'slot' '?'), ($file + $url)
            if ($why) {
                if (-not $script:RejectedLogged.ContainsKey($tag)) {
                    $script:RejectedLogged[$tag] = $true
                    # Other events' clips are expected (old nights, desk tests); log them quietly once.
                    Write-DjLog ("Ignoring live clip {0}: {1}" -f $tag, $why)
                }
                continue
            }
            $name = [IO.Path]::GetFileName(($file, $url | Where-Object { $_ } | Select-Object -First 1))
            if ($namesDone.ContainsKey($name)) { continue }
            $namesDone[$name] = $true
            $eVia = [string](Get-Prop $e 'via' '')
            if (-not $eVia) { $eVia = $script:ManifestVia }
            $dest = Join-Path $liveDir $name
            $sha = ([string](Get-Prop $e 'sha256' '')).ToLowerInvariant()
            $size = [long](Get-Prop $e 'size' 0)
            $ok = $false
            if (Test-Path -LiteralPath $dest) { $ok = Test-ClipVerified -Path $dest -Sha $sha -Size $size }
            if (-not $ok) {
                try {
                    if ($script:Config.LiveSource -eq 'local') {
                        $src = Join-Path $script:Config.LocalLiveDir ($file.Replace('/', [string][IO.Path]::DirectorySeparatorChar))
                        Copy-Item -LiteralPath $src -Destination ($dest + '.download') -Force
                        Move-Item -LiteralPath ($dest + '.download') -Destination $dest -Force
                    } else {
                        Save-RemoteFile -RepoPath $file -Url $url -OutFile $dest
                    }
                    $ok = Test-ClipVerified -Path $dest -Sha $sha -Size $size
                    if ($ok) { $newCount += 1; Write-DjLog ("Live clip ready: slot {0} -> {1}" -f $e.slot, $name) }
                    else {
                        $fk = 'fail:' + $name
                        if (-not $script:RejectedLogged.ContainsKey($fk)) { $script:RejectedLogged[$fk] = 0 }
                        $script:RejectedLogged[$fk] = [int]$script:RejectedLogged[$fk] + 1
                        if ([int]$script:RejectedLogged[$fk] -le 3) { Write-DjLog ("Live clip {0} FAILED verification (size/sha256 mismatch); not playing it, retrying next sync." -f $name) }
                        Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue
                    }
                } catch {
                    Write-DjLog ("Live clip {0} download failed: {1}" -f $name, $_.Exception.Message)
                    $ok = $false
                }
            }
            if (-not $ok) { continue }
            if (-not $script:LiveSeen.ContainsKey($name)) {
                $seenAt = Get-Date
                $script:LiveSeen[$name] = $seenAt
                $createdLocal = ConvertFrom-Iso8601 ($e.created_at)
                $lag = ''
                if ($null -ne $createdLocal) {
                    $lag = (" | published {0} | publish->seen {1:n0} s" -f $createdLocal.ToLocalTime().ToString('HH:mm:ss'), ([DateTimeOffset]$seenAt - $createdLocal).TotalSeconds)
                }
                Write-DjLog ("LIVE CLIP FIRST SEEN in manifest (via {0}): slot {1} -> {2}{3}" -f $eVia, $e.slot, $name, $lag)
                Write-Telemetry -Kind 'clip_seen' -Slot ([string]$e.slot) -Detail ("{0} via {1}{2}" -f $name, $eVia, $lag)
            }
            $isFinal = [bool](Get-Prop $e 'final' $false)
            if ($isFinal) { $finalEntry = $true }
            $verified += New-Object psobject -Property @{
                Name    = $name
                Slot    = [string]$e.slot
                Order   = Get-SlotOrder ([string]$e.slot)
                Created = ConvertFrom-Iso8601 ($e.created_at)
                Final   = $isFinal
                Path    = $dest
                Example = [bool](Get-Prop $e 'example' $false)
                Mode    = (Normalize-PlayMode ([string](Get-Prop $e 'mode' '')) '')
            }
        }
        # Sticky: a clip verified earlier stays playable even if this manifest copy omits it
        # (e.g. the API hit its rate limit and the raw CDN copy is minutes stale).
        foreach ($old in @($script:LiveClips)) {
            if (@($verified | Where-Object { $_.Name -eq $old.Name }).Count -gt 0) { continue }
            if (-not (Test-Path -LiteralPath $old.Path)) { continue }
            $verified += $old
            $kk = 'kept:' + $old.Name
            if (-not $script:RejectedLogged.ContainsKey($kk)) {
                $script:RejectedLogged[$kk] = $true
                Write-DjLog ("Keeping verified live clip {0}: this listing (via {1}) does not include it (stale copy?)." -f $old.Name, $viaNow)
            }
        }
        $script:LiveClips = $verified
        $topFinal = $false
        $mEvent = ''
        if ($null -ne $m) {
            $topFinal = [bool](Get-Prop $m 'final' $false)
            $mEvent = [string](Get-Prop $m 'event_key' '')
        }
        if ($topFinal -and $mEvent -and $mEvent -ne [string]$script:Config.EventKey) { $topFinal = $false }
        if (($topFinal -or $finalEntry) -and -not $script:FinalFlag) {
            $script:FinalFlag = $true
            Write-DjLog "FINAL flag is set in the manifest: finale at the next song boundary."
        }
        $script:LastSyncAt = Get-Date
        $script:LastSyncMessage = ("OK via {0}, {1} live clip(s) verified" -f $viaNow, $verified.Count)
        if ($newCount -gt 0) { $script:LastSyncMessage += (", {0} new" -f $newCount) }
    } catch {
        $script:LastSyncAt = Get-Date
        $script:LastSyncMessage = ("FAILED ({0})" -f $_.Exception.Message)
        Write-DjLog ("Sync failed, keeping what we have: {0}" -f $_.Exception.Message)
        Write-Telemetry -Kind 'sync_error' -Detail ([string]$_.Exception.Message)
    }
}

function Test-ClipVerified {
    param([string]$Path, [string]$Sha, [long]$Size)
    if (-not (Test-Path -LiteralPath $Path)) { return $false }
    $len = (Get-Item -LiteralPath $Path).Length
    if ($len -le 0) { return $false }
    if ($Size -gt 0 -and $len -ne $Size) { return $false }
    if ($Sha) { return ((Get-FileSha256 $Path) -eq $Sha) }
    return $true
}

function Get-FirstUnconsumed {
    param([string]$Kind)
    foreach ($it in $script:Show) {
        if (Test-Consumed $it.Id) { continue }
        if ($it.Kind -eq 'sn') { continue }   # song-triggered SN sequence: runs on its song, not at a break
        if ($Kind -and $it.Kind -ne $Kind) { continue }
        return $it
    }
    return $null
}

function Get-CombinedInfo {
    # Combined bingo clip names (Jeff pt376u, t377u): next-c12-<superseded>--<stamp>.mp3, next-c23-<superseded>--<stamp>.mp3,
    # next-c123-<superseded>--<stamp>.mp3. Returns @{ Kind = '12'|'23'|'123'; Superseded = '<clip>.mp3' } or $null.
    # The superseded clip may itself be a combined 1st+2nd clip (c123 replacing a waiting c12).
    param([string]$Name)
    $rx = '^next-c(123|23|12)-(next-\d{8}T\d{6}Z(?:-\d+)?|next-c12-next-\d{8}T\d{6}Z(?:-\d+)?--\d{8}T\d{6}Z(?:-\d+)?)--\d{8}T\d{6}Z(?:-\d+)?\.mp3$'
    if ([string]$Name -match $rx) { return @{ Kind = $Matches[1]; Superseded = ($Matches[2] + '.mp3') } }
    return $null
}

function Get-CombinedSuperseded {
    # Combined clip -> the waiting clip it replaces; '' otherwise.
    param([string]$Name)
    $i = Get-CombinedInfo $Name
    if ($null -eq $i) { return '' }
    return [string]$i.Superseded
}

function Test-CombinedDropped {
    # Race guard: a combined clip whose superseded clip already played (it started after the box checked) is dropped.
    param([string]$Name)
    $sup = Get-CombinedSuperseded $Name
    return [bool]($sup -and (@($script:State.played_live) -contains $sup))
}

function Test-CombinedFinal {
    # Combined clips that include the 3rd bingo (c23, c123) are played as the 3rd bingo (game over), like a slot 15 final clip.
    param([string]$Name)
    $i = Get-CombinedInfo $Name
    return [bool]($null -ne $i -and ($i.Kind -eq '23' -or $i.Kind -eq '123') -and -not (Test-CombinedDropped $Name))
}

function Get-PlayedBingoCount {
    # Bingos announced so far: each played slot 'next' / final clip counts the bingos it covers (combined c12 = 2, c123 = 3).
    $n = 0
    foreach ($x in @($script:State.played_live)) {
        $nm = [string]$x
        if ($nm -match '^next-c123-') { $n += 3 }
        elseif ($nm -match '^next-c(12|23)-') { $n += 2 }
        elseif ($nm.StartsWith('next-') -or $nm -match '^15-') { $n += 1 }
    }
    return $n
}

function Get-BingoClipCount {
    # Bingos one clip announces (Jeff t402u/t403u): combined c12 / c23 = 2, c123 = 3, any other slot 'next' / final clip = 1.
    param([string]$Name)
    if ([string]$Name -match '^next-c123-') { return 3 }
    if ([string]$Name -match '^next-c(12|23)-') { return 2 }
    return 1
}

function Write-LateFinalNote {
    # Jeff t402u/t403u: after game over, a slot 15 / final clip that has not played (e.g. a republish after the 3rd bingo already
    # played from slot 'next') is ignored: no second game over. Logged once per clip.
    if (-not $script:GameOverDone) { return }
    foreach ($c in @($script:LiveClips)) {
        if (-not ($c.Final -or $c.Slot -eq $script:Finale.LiveSlot -or (Test-CombinedFinal $c.Name))) { continue }
        if (@($script:State.played_live) -contains $c.Name) { continue }
        $k = 'latefinal:' + $c.Name
        if ($script:RejectedLogged.ContainsKey($k)) { continue }
        $script:RejectedLogged[$k] = $true
        Write-DjLog ("BINGO COUNT: final clip {0} (slot {1}) ignored: game over already played ({2} bingos announced); no second game over." -f $c.Name, $c.Slot, (Get-PlayedBingoCount))
        Write-Telemetry -Kind 'heartbeat' -Slot ([string]$c.Slot) -Detail ("final clip {0} ignored: game over already played" -f $c.Name)
    }
}

function Test-BreakInEnabled { return ($null -ne $script:BingoBreakIn -and [bool]$script:BingoBreakIn.Enabled) }

function Test-FinalActive {
    # FinalFlag (a 3rd-bingo clip is waiting), except while that clip is held off a pinned break (Jeff t400u): then the pinned
    # spot logic stays on and the bingo breaks in later. Identical to FinalFlag when the break-in is off.
    return ([bool]$script:FinalFlag -and -not [bool]$script:BingoHold)
}

function Test-BingoPlan {
    # A plan that announces a bingo: slot 'next' live clip, game over (3rd bingo) or the old finale with a final live clip.
    param($Plan)
    if ($null -eq $Plan) { return $false }
    if ($Plan.Action -eq 'gameover') { return $true }
    if ($Plan.Action -eq 'live' -and [string]$Plan.LiveSlot -eq 'next') { return $true }
    if ($Plan.Action -eq 'finale' -and [string]$Plan.LiveName) { return $true }
    return $false
}

function Get-PendingBingo {
    # Jeff t399u: the bingo clip waiting to play: slot 15 / final / combined final first, else the slot 'next' candidate; $null if none.
    if ($script:GameOverDone -or [bool]$script:State.finale_done) { return $null }
    $best = $null
    foreach ($c in @($script:LiveClips)) {
        if (-not ($c.Final -or $c.Slot -eq $script:Finale.LiveSlot -or (Test-CombinedFinal $c.Name))) { continue }
        if (@($script:State.played_live) -contains $c.Name) { continue }
        if ($null -eq $best -or $c.Created -gt $best.Created) { $best = $c }
    }
    if ($null -ne $best) { return $best }
    $live = Get-LiveCandidate
    if ($null -ne $live -and $live.Slot -eq 'next') { return $live }
    return $null
}

function Get-ClipSecondsEstimate {
    # Rough clip length from the file size (160 kbit/s; the live clips are 192 kbit/s, so this errs long). Missing: 0.
    param([string]$Path)
    if (-not $Path) { return 0.0 }
    try { return ([double](Get-Item -LiteralPath $Path).Length * 8.0 / 160000.0) } catch { return 0.0 }
}

function Get-BingoSecondsEstimate {
    # How long the bingo call for $Clip will talk: prefix + its tail (+ the spot 10 guarantee before a 1st bingo) + joins.
    param($Clip)
    $sec = Get-ClipSecondsEstimate $Clip.Path
    $isFinal = ($Clip.Final -or $Clip.Slot -eq $script:Finale.LiveSlot -or (Test-CombinedFinal $Clip.Name) -or ((Get-PlayedBingoCount) + (Get-BingoClipCount $Clip.Name)) -ge 3)
    if ($isFinal) { $sec += Get-ClipSecondsEstimate (Get-CannedPath $script:BingoTails.Third '') }
    elseif ($Clip.Slot -eq 'next' -and @(@($script:State.played_live) | Where-Object { ([string]$_).StartsWith('next-') }).Count -eq 0) {
        $ci = Get-CombinedInfo $Clip.Name
        if ($null -eq $ci) { $sec += Get-ClipSecondsEstimate (Get-CannedPath $script:BingoTails.First '') }
        foreach ($it in @($script:Show)) {
            if ($it.BeforeFirstBingo -and $it.Kind -eq 'canned' -and -not (Test-Consumed $it.Id)) { $sec += (Get-ClipSecondsEstimate (Get-CannedPath $it.File $it.Fallback)) + 3.0 }
        }
    }
    return ($sec + 2.0)
}

function Test-SongEndOwned {
    # Jeff t400u/t402u: does a pinned spot, a pinned stinger or the SN sequence own the break at the end of the playing song?
    # Returns the owner text, or ''. A bingo call never takes such a break.
    param($Snap)
    if ($null -eq $Snap -or -not $Snap.Title) { return '' }
    if ([bool]$script:Config.PinnedBreaks) {
        $cur = Get-FirstUnconsumed
        if ($null -ne $cur -and ($null -eq $cur.Trigger -or $script:OpenerGaveUp) -and (@($cur.Breaks).Count -gt 0 -or $cur.AnyBreak)) {
            $savedNote = $script:PinNote
            $own = Test-PinnedAtSongEnd -Item $cur -Snap $Snap -NoPodium
            $why = [string]$script:PinNote
            $script:PinNote = $savedNote
            if ($own) { return ("spot {0} ({1})" -f $cur.Id, $why) }
        }
    }
    foreach ($st in @($script:Stingers)) {
        if (-not $st.Id -or (Test-Consumed ('stinger:' + $st.Id))) { continue }
        if (-not (Test-TrackMatch -Snap $Snap -Trigger $st.Track)) { continue }
        if (-not (Test-StingerGate $st)) { continue }
        if (-not (Get-CannedPath $st.File '')) { continue }
        return ("stinger {0}" -f $st.Id)
    }
    foreach ($it in @($script:Show)) {
        if ($it.Kind -ne 'sn' -or (Test-Consumed $it.Id) -or $null -eq $it.From) { continue }
        if (Test-TrackMatch -Snap $Snap -Trigger $it.From) { return ("SN sequence {0}" -f $it.Id) }
    }
    return ''
}

function Step-BingoBreakIn {
    # Jeff t399u/t400u/t401u. Called from the pre-end section with the song's remaining seconds. Returns $true when a break-in played.
    #  - more than min_remaining_seconds left (and, when a pinned spot/stinger owns this song's end, room for the whole call before
    #    that spot's early start): break in now, once next_song_offset_seconds into the song and a few seconds after the last spot;
    #  - less left and nothing pinned at this song's end: the bingo takes the song break as before (BingoHold off);
    #  - less left and a pinned spot/stinger owns the end: it plays there untouched (BingoHold on), the bingo breaks in
    #    next_song_offset_seconds into the next song.
    param($Snap, [double]$Remaining, $Now)
    $script:BingoHold = $false
    if (-not (Test-BreakInEnabled)) { return $false }
    if ($script:GameOverDone -or $script:TitleStuck -or -not $script:SessionApiOk -or $Snap.Status -ne 'Playing' -or -not $Snap.Key) { return $false }
    $bingo = Get-PendingBingo
    if ($null -eq $bingo) { return $false }
    $cfg = $script:BingoBreakIn
    $played = Get-SongPlayedSec -Snap $Snap
    $owner = Test-SongEndOwned -Snap $Snap
    $need = [double]$cfg.MinRemainingSec
    if ($owner) {
        $talk = Get-BingoSecondsEstimate -Clip $bingo
        $overhead = ([double]$script:Config.FadeDownMs + [double]$script:Config.PreRollMs + [double]$script:Config.TailMs + [double]$script:Config.FadeUpMs) / 1000.0
        $need = [Math]::Max($need, $talk + $overhead + [double]$script:Config.EarlyStartSeconds + [double]$cfg.OwnedEndMarginSec)
    }
    $lk = 'bingobreak:' + $bingo.Name + ':' + [string]$Snap.Key
    if ($Remaining -gt $need) {
        $sinceSpot = 1.0e9
        if ($null -ne $script:LastSpotEndAt) { $sinceSpot = ($Now - [datetime]$script:LastSpotEndAt).TotalSeconds }
        if ($played -ge [double]$cfg.NextSongOffsetSec -and $sinceSpot -ge [double]$cfg.MinAfterSpotSec) {
            $why = ("BINGO BREAK-IN, {0:n1}s into '{1}', {2:n1}s left (need > {3:n0}s{4})" -f $played, $Snap.Title, $Remaining, $need, $(if ($owner) { '; its end belongs to ' + $owner } else { '' }))
            Write-DjLog ("BINGO BREAK-IN: {0} breaks into '{1}' now ({2:n1}s in, {3:n1}s left); the song's own break is untouched." -f $bingo.Name, $Snap.Title, $played, $Remaining)
            $script:BreakInClip = $bingo
            try { Invoke-Spot -Reason $why -BreakIn } finally { $script:BreakInClip = $null }
            return $true
        }
        $script:BingoHold = $true
        if (-not $script:RejectedLogged.ContainsKey($lk + ':wait')) {
            $script:RejectedLogged[$lk + ':wait'] = $true
            Write-DjLog ("BINGO WAITING: {0} breaks into '{1}' at {2:n0}s in (now {3:n1}s in, {4:n1}s left)." -f $bingo.Name, $Snap.Title, [double]$cfg.NextSongOffsetSec, $played, $Remaining)
        }
        return $false
    }
    if ($owner) {
        $script:BingoHold = $true
        if (-not $script:RejectedLogged.ContainsKey($lk + ':held')) {
            $script:RejectedLogged[$lk + ':held'] = $true
            Write-DjLog ("BINGO HELD OFF THE BREAK: the end of '{0}' belongs to {1}; {2} breaks in {3:n0}s into the next song ({4:n1}s left, needs > {5:n0}s to break in now)." -f $Snap.Title, $owner, $bingo.Name, [double]$cfg.NextSongOffsetSec, $Remaining, $need)
            Write-Telemetry -Kind 'heartbeat' -Detail ("bingo {0} held off the break ({1}); breaks in {2:n0}s into the next song" -f $bingo.Name, $owner, [double]$cfg.NextSongOffsetSec)
        }
        return $false
    }
    if (-not $script:RejectedLogged.ContainsKey($lk + ':break')) {
        $script:RejectedLogged[$lk + ':break'] = $true
        Write-DjLog ("BINGO AT THE SONG BREAK: {0:n1}s left in '{1}' (not more than {2:n0}s) and nothing is pinned at its end: {3} takes this break." -f $Remaining, $Snap.Title, $need, $bingo.Name)
    }
    return $false
}

function Get-LiveCandidate {
    # Newest verified live clip that is not played, not stale and not superseded.
    # -NoBingo: leave slot 'next' (bingo) clips out (Jeff t400u: a bingo held off a pinned break).
    param([switch]$NoBingo)
    $lastCreated = ConvertFrom-Iso8601 ($script:State.last_live_created)
    # Jeff t400u: with the bingo break-in on, bingo clips no longer move last_live_created (they do not take a board's slot);
    # an older slot 'next' clip is superseded by the newest PLAYED slot 'next' clip instead.
    $breakInOn = Test-BreakInEnabled
    $lastNext = $null
    if ($breakInOn) {
        foreach ($pc in @($script:LiveClips)) {
            if ($pc.Slot -ne 'next' -or -not (@($script:State.played_live) -contains $pc.Name)) { continue }
            if ($null -eq $lastNext -or $pc.Created -gt $lastNext) { $lastNext = $pc.Created }
        }
    }
    $firstLive = Get-FirstUnconsumed -Kind 'live'
    $minOrder = 999999
    if ($null -ne $firstLive) { $minOrder = [int]$firstLive.Order }
    else { $minOrder = 0 }   # no live slots left on the timeline: overtime extras (OT5, OT6...)
    $best = $null
    foreach ($c in $script:LiveClips) {
        if ($c.Final) { continue }                                  # finals wait for the finale
        # Combined bingo clips (Jeff pt376u, t377u): the clip named in the file name already played (it started after the
        # box checked) -> the combined clip is dropped; the normal single clip is published instead.
        $ci = Get-CombinedInfo $c.Name
        if ($null -ne $ci -and (Test-CombinedDropped $c.Name)) {
            $dk = 'combodrop:' + $c.Name
            if (-not $script:RejectedLogged.ContainsKey($dk)) {
                $script:RejectedLogged[$dk] = $true
                $need = if ($ci.Kind -eq '12') { "A normal 2nd-bingo clip (slot next) is needed." } else { "A normal 3rd-bingo clip (slot 15, final) is needed." }
                Write-DjLog ("COMBINED bingo clip {0} DROPPED: the clip it replaces ({1}) already played. {2}" -f $c.Name, $ci.Superseded, $need)
            }
            continue
        }
        if ($null -ne $ci -and ($ci.Kind -eq '23' -or $ci.Kind -eq '123')) { continue }   # played as the 3rd bingo (game over)
        if ($c.Slot -eq $script:Finale.LiveSlot) { continue }
        if ($NoBingo -and $c.Slot -eq 'next') { continue }
        if (@($script:State.played_live) -contains $c.Name) { continue }
        if ($breakInOn -and $c.Slot -eq 'next') {
            if ($null -ne $lastNext -and $c.Created -le $lastNext) { continue }   # superseded by a played bingo clip
        } elseif ($null -ne $lastCreated -and $c.Created -le $lastCreated) { continue }   # superseded
        $age = ([DateTimeOffset]::Now - $c.Created).TotalMinutes
        if ($age -gt [double]$script:Config.LiveMaxAgeMinutes) { continue }      # stale standings
        if ($c.Slot -ne 'next' -and $c.Order -lt $minOrder) { continue }         # for a slot already passed
        if ($null -eq $best -or $c.Created -gt $best.Created) { $best = $c }
    }
    return $best
}

function Get-NextSpare {
    $n = @($script:Spares).Count
    if ($n -eq 0) { return $null }
    for ($i = 0; $i -lt $n; $i++) {
        $idx = ([int]$script:State.spare_index + $i) % $n
        $sp = $script:Spares[$idx]
        $p = Get-CannedPath $sp.File $sp.Fallback
        if (-not $p) { continue }
        if ($n -gt 1 -and ($script:RecentFiles | Select-Object -Last 1) -eq $p) { continue }
        $script:State.spare_index = ($idx + 1) % $n
        return $p
    }
    return $null
}

function Add-BingoTail {
    # Appends the pre-recorded bingo tail after the live prefix at index $PrefixIndex (Jeff t324u). Missing tail: prefix alone.
    param($Plan, [int]$PrefixIndex, [string]$File, [string]$Which)
    $t = Get-CannedPath $File ''
    if (-not $t) {
        Write-DjLog ("BINGO TAIL missing for the {0} bingo ({1}); playing the live prefix alone." -f $Which, $File)
        return $Plan
    }
    $f = @($Plan.Files)
    $Plan.Files = @($f[0..$PrefixIndex]) + @($t) + @(if ($PrefixIndex + 1 -lt $f.Count) { $f[($PrefixIndex + 1)..($f.Count - 1)] })
    $Plan.BingoTailAt = $PrefixIndex + 1
    $Plan.Label = ([string]$Plan.Label) + (" + {0}-bingo tail {1}" -f $Which, [IO.Path]::GetFileName($t))
    return $Plan
}

# Decide what to play at this gap. Returns a plain plan object (Files, Label,
# Action + data); Apply-SpotPlan updates the saved progress afterwards.
function New-Plan {
    param([string[]]$Files, [string]$Label, [string]$Action)
    return New-Object psobject -Property @{
        Files = @($Files); Label = $Label; Action = $Action; IsFinale = ($Action -eq 'finale')
        LiveName = ''; LiveCreated = ''; LiveSlot = ''; LiveOrder = 0; CannedId = ''
        Mode = (Get-DefaultPlayMode $Action)
        BingoTailAt = -1
        Bed = $false; Split = $false; SkipNext = $null; Trigger = $null; ChainNext = $false
    }
}

function Get-ClosingPlan {
    # Sincere sign-off (Jeff t336u/t338u): plays alone over the paused music (goodbye bed under it when one is configured
    # and built). Jeff's recorded sign-off: clips/final/signoff-sincere.mp3.
    $files = @(); $label = 'SINCERE SIGN-OFF: '
    $signoff = Get-CannedPath $script:Finale.SignoffFile $script:Finale.SignoffFallback
    if ($signoff) {
        $files += $signoff; $label += [IO.Path]::GetFileName($signoff)
        if ($script:Finale.SignoffFile -and -not (Test-Path -LiteralPath (Resolve-RepoPath $script:Finale.SignoffFile))) { $label += ' (fallback)' }
    } else {
        Write-DjLog ("  sign-off file missing ({0}; fallback {1}); nothing to play." -f $script:Finale.SignoffFile, $script:Finale.SignoffFallback)
    }
    $plan = New-Plan -Files $files -Label $label -Action 'closing'
    $plan.Mode = 'pause'
    # Music is already paused and silent; keep it silent until the advance to Silent Night and the resume.
    $plan | Add-Member -NotePropertyName HoldDuck -NotePropertyValue $true -Force
    return $plan
}

function New-FinalPlan {
    # The 3rd-bingo plan for $FinalClip ($null: no final live clip): game over when the awards stage is on (Jeff t330u),
    # otherwise the old finale. Shared by the slot 15 / combined final path and the helper's own bingo count (Jeff t402u/t403u).
    param($FinalClip)
    $finalClip = $FinalClip
    $files = @()
    if ($script:Awards.Enabled) {
        # 3rd bingo / game over (Jeff t330u): prefix + 3rd-bingo tail only. Nothing finale-related plays here;
        # afterwards the helper jumps to the awards song and the Santa cue waits for 1:09 of Santa Baby.
        $label = 'GAME OVER (3rd bingo): '
        if ($null -ne $finalClip) { $files += $finalClip.Path; $label += ("final live {0}" -f $finalClip.Name) }
        else { $label += '(no final live clip)' }
        $plan = New-Plan -Files $files -Label $label -Action 'gameover'
        $plan.Mode = 'pause'
        if ($null -ne $finalClip) {
            $plan = Add-BingoTail -Plan $plan -PrefixIndex 0 -File $script:BingoTails.Third -Which '3rd'
            $plan.LiveName = $finalClip.Name
            if ($finalClip.Mode) { $plan.Mode = $finalClip.Mode }
        }
        return $plan
    }
    $label = 'FINALE: '
    if ($null -ne $finalClip) { $files += $finalClip.Path; $label += ("final live {0} + " -f $finalClip.Name) }
    else { $label += '(no final live clip, sign-off only) ' }
    $reaction = $null
    if ($script:Finale.Reaction) { $reaction = Get-CannedPath $script:Finale.Reaction '' }
    if ($reaction) { $files += $reaction; $label += 'chimney reaction + ' }
    $signoff = Get-CannedPath $script:Finale.SignoffFile $script:Finale.SignoffFallback
    if ($signoff) { $files += $signoff; $label += 'sign-off' }
    $plan = New-Plan -Files $files -Label $label -Action 'finale'
    $plan.Mode = [string]$script:Finale.Mode
    if ($null -ne $finalClip) {
        $plan = Add-BingoTail -Plan $plan -PrefixIndex 0 -File $script:BingoTails.Third -Which '3rd'
        $plan.LiveName = $finalClip.Name
        if ($finalClip.Mode) { $plan.Mode = $finalClip.Mode }
    }
    return $plan
}

function Get-SpotPlan {
    $comboFinal = @($script:LiveClips | Where-Object { Test-CombinedFinal $_.Name })
    # Jeff t400u: a bingo held off a pinned break (BingoHold) is invisible here: the pinned spot plays its own plan.
    $holdBingo = [bool]$script:BingoHold
    if ($holdBingo) { $comboFinal = @() }
    if (-not $script:FinalFlag -and $comboFinal.Count -gt 0 -and -not $script:GameOverDone) {
        # Spot 10 guarantee (Jeff t279u) also applies when a combined 1st+2nd+3rd clip is the 1st bingo.
        $cf = $comboFinal | Where-Object { (Get-CombinedInfo $_.Name).Kind -eq '123' } | Select-Object -First 1
        if ($null -ne $cf) {
            $g0 = Get-GuaranteePlan -Live ([pscustomobject]@{ Slot = 'next'; Name = $cf.Name })
            if ($null -ne $g0) { return $g0 }
        }
    }
    if (((Test-FinalActive) -or $comboFinal.Count -gt 0) -and -not ($script:Awards.Enabled -and $script:GameOverDone)) {
        $files = @()
        $finalClip = $null
        foreach ($c in $script:LiveClips) {
            $isComboFinal = Test-CombinedFinal $c.Name
            if (-not ($c.Final -or $c.Slot -eq $script:Finale.LiveSlot -or $isComboFinal)) { continue }
            if ($isComboFinal -and (@($script:State.played_live) -contains $c.Name)) { continue }
            if ($null -eq $finalClip -or $c.Created -gt $finalClip.Created) { $finalClip = $c }
        }
        if ($null -ne $finalClip -and (Test-CombinedFinal $finalClip.Name) -and -not $script:FinalFlag) {
            $script:FinalFlag = $true
            Write-DjLog ("COMBINED bingo clip {0} includes the 3rd bingo: game over at the next song boundary." -f $finalClip.Name)
        }
        return (New-FinalPlan -FinalClip $finalClip)
    }
    if ($script:Awards.Enabled -and $script:GameOverDone) {
        # Awards block and closing set: no spots, no live clips, no spares. Only the closing finale / encore (Step-Awards).
        return $null
    }

    $live = Get-LiveCandidate -NoBingo:$holdBingo
    if (-not $holdBingo -and $null -ne $script:BreakInClip -and $script:BreakInClip.Slot -eq 'next') { $live = $script:BreakInClip }   # mid-song break-in: exactly this bingo clip
    $current = Get-FirstUnconsumed
    $g = Get-GuaranteePlan -Live $live
    if ($null -ne $g) { return $g }
    if ($null -ne $live -and ($live.Slot -eq 'next' -or $null -eq $current -or $current.Kind -eq 'live' -or $live.Order -le $current.Order)) {
        if ($live.Slot -eq 'next') {
            # Helper bingo count (Jeff t402u/t403u): whatever slot it came in on, the clip that brings the bingos played to 3
            # is the 3rd bingo: game over (prefix + 3rd-bingo tail, then the awards jump / pair catch-up), never a podium call.
            $priorBingos = Get-PlayedBingoCount
            $addBingos = Get-BingoClipCount $live.Name
            if (($priorBingos + $addBingos) -ge 3) {
                Write-DjLog ("BINGO COUNT: slot 'next' clip {0} brings the bingos played to {1} (was {2}): it is the 3rd bingo -> GAME OVER (prefix + 3rd-bingo tail), whatever slot it came in on." -f $live.Name, ($priorBingos + $addBingos), $priorBingos)
                Write-Telemetry -Kind 'heartbeat' -Slot 'next' -Detail ("bingo count: {0} is bingo #{1} -> game over (slot next)" -f $live.Name, ($priorBingos + $addBingos))
                $gp = New-FinalPlan -FinalClip $live
                $gp.Label = ([string]$gp.Label) + ' [3rd bingo by the helper count, slot next]'
                $gp.LiveSlot = 'next'
                return $gp
            }
        }
        $plan = New-Plan -Files @($live.Path) -Label ("live {0} (slot {1})" -f $live.Name, $live.Slot) -Action 'live'
        $plan.LiveName = $live.Name
        if ($live.Slot -eq 'next') {
            $priorNext = @(@($script:State.played_live) | Where-Object { ([string]$_).StartsWith('next-') }).Count
            $ciNow = Get-CombinedInfo $live.Name
            if ($priorNext -eq 0 -and $null -ne $ciNow -and $ciNow.Kind -eq '12') {
                # Combined 1st+2nd bingo (Jeff t377u): the approved line closes on its own ("... Jingle UP!"); no 1st-bingo tail.
                Write-DjLog ("COMBINED 1st+2nd bingo clip {0}: no 1st-bingo tail (the combined line closes on its own)." -f $live.Name)
            } elseif ($priorNext -eq 0) {
                # 1st bingo: first podium jump-in (slot 'next'), live prefix + pre-recorded 1st-bingo tail.
                $plan = Add-BingoTail -Plan $plan -PrefixIndex 0 -File $script:BingoTails.First -Which '1st'
            }
        }
        $plan.LiveCreated = $live.Created.ToString('o')
        $plan.LiveSlot = $live.Slot
        $plan.LiveOrder = $live.Order
        $slotItem = $null
        foreach ($it in $script:Show) { if ($it.Id -eq $live.Slot) { $slotItem = $it; break } }
        if ($null -ne $slotItem -and $slotItem.Mode) { $plan.Mode = $slotItem.Mode }
        if ($live.Mode) { $plan.Mode = $live.Mode }
        if ($null -ne $slotItem) {
            $plan.Bed = [bool]$slotItem.Bed
            if ($slotItem.LeadIn) {
                $lead = Get-CannedPath $slotItem.LeadIn ''
                if ($lead) {
                    $plan.Files = @($lead, $live.Path)
                    $plan.Split = $true
                    $plan.Label = ("split board {0}: lead-in {1} + live {2}" -f $live.Slot, [IO.Path]::GetFileName($lead), $live.Name)
                } else {
                    Write-DjLog ("Lead-in for slot {0} is missing; playing the live clip alone." -f $live.Slot)
                }
            }
        }
        return $plan
    }

    # LIVE night list (Jeff t342u): no stand-ins, no substitute audio. A split live board with no live clip ready plays
    # its own pre-recorded lead-in alone (the board's own audio, not a substitute), so spot 14 still plays before S-JB.
    # A live slot with no lead-in and no live clip is skipped: the talk break does not happen, the music keeps playing.
    # (The dry-run list may still name the generic dry-run clip as a stand-in.)
    # The dry-run list is the only list that names a stand-in (the generic clips/dryrun/live-update-inserted-here.mp3); when the
    # slot names one, the older lead-in + stand-in branch below handles it.
    if (-not $current -or -not $current.StandIn -or (Test-MissedStandInPath)) {
    if ($null -ne $current -and $current.Kind -eq 'live') {
        $lead = $null
        if ($current.LeadIn) { $lead = Get-CannedPath $current.LeadIn '' }
        if ($lead) {
            # Jeff t349u: lead-in, then the next rotating Elf King missed-update stand-in (over the update bed, like a live update).
            $mp = $null
            if (Test-MissedStandInPath) { $mp = Get-MissedStandIn }
            if ($null -ne $mp) {
                Use-MissedStandIn $mp
                Write-DjLog ("NO LIVE CLIP for slot {0}; playing its lead-in {1} + missed-update stand-in {2} (rotation: {3} recorded; next starts at #{4})." -f $current.Id, [IO.Path]::GetFileName($lead), [IO.Path]::GetFileName($mp.Path), $mp.Count, ([int]$mp.Next + 1))
                if ([int]$mp.Count -eq 1) { Write-DjLog "  only one missed-update stand-in is recorded; it repeats if another live update is missed." }
                $plan = New-Plan -Files @($lead, $mp.Path) -Label ("split board {0}: lead-in {1} + MISSED-UPDATE STAND-IN {2}" -f $current.Id, [IO.Path]::GetFileName($lead), [IO.Path]::GetFileName($mp.Path)) -Action 'standin'
                $plan.CannedId = $current.Id
                $plan.Mode = $current.Mode
                $plan.Bed = [bool]$current.Bed
                $plan.Split = $true
                return $plan
            }
            if (Test-MissedStandInPath) { Write-DjLog ("NO LIVE CLIP for slot {0}; no missed-update stand-in is recorded yet ({1}); playing its lead-in {2} alone (no substitute audio)." -f $current.Id, (@($script:MissedStandIns) -join ', '), [IO.Path]::GetFileName($lead)) }
            else { Write-DjLog ("NO LIVE CLIP for slot {0}; playing its lead-in {1} alone (no substitute audio)." -f $current.Id, [IO.Path]::GetFileName($lead)) }
            $plan = New-Plan -Files @($lead) -Label ("split board {0}: lead-in {1} alone (no live clip)" -f $current.Id, [IO.Path]::GetFileName($lead)) -Action 'standin'
            $plan.CannedId = $current.Id
            $plan.Mode = $current.Mode
            $plan.Bed = [bool]$current.Bed
            $plan.Split = $true
            return $plan
        }
        Write-DjLog ("NO LIVE CLIP for slot {0} and no lead-in; skipping this talk break (no substitute audio). The music keeps playing." -f $current.Id)
        Set-Consumed $current.Id
        Save-State
        return $null
    }
    }

    # Dry-run list only: split live board with no live clip ready: lead-in + generic stand-in (or the lead-in alone).
    if ($null -ne $current -and $current.Kind -eq 'live' -and $current.LeadIn -and $current.Missing -ne 'next-canned') {
        $lead = Get-CannedPath $current.LeadIn ''
        if ($lead) {
            $files = @($lead)
            $label = ("split board {0}: lead-in {1}" -f $current.Id, [IO.Path]::GetFileName($lead))
            $stand = $null
            if ($current.StandIn) { $stand = Get-CannedPath $current.StandIn '' }
            if ($stand) {
                $files += $stand
                $label += (" + STAND-IN {0}" -f [IO.Path]::GetFileName($stand))
                Write-DjLog ("NO LIVE CLIP for slot {0} at its boundary; playing the lead-in + stand-in {1}." -f $current.Id, [IO.Path]::GetFileName($stand))
            } else {
                $label += ' (lead-in alone)'
                Write-DjLog ("NO LIVE CLIP and NO STAND-IN for slot {0}; playing the lead-in alone. A stand-in clip needs to be recorded." -f $current.Id)
            }
            $plan = New-Plan -Files $files -Label $label -Action 'standin'
            $plan.CannedId = $current.Id
            $plan.Mode = $current.Mode
            $plan.Bed = [bool]$current.Bed
            $plan.Split = $true
            return $plan
        }
    }

    # Pinned plan: a live slot with no clip and no lead-in/stand-in at its break is skipped, not held, so later
    # spots stay on their own breaks (borrowing the next canned clip would move it).
    if ($null -ne $current -and $current.Kind -eq 'live' -and [bool]$script:Config.PinnedBreaks -and (@($current.Breaks).Count -gt 0 -or $current.AnyBreak)) {
        Write-DjLog ("NO LIVE CLIP for pinned slot {0} at its break and no lead-in/stand-in; the slot is skipped (later spots stay on their pinned breaks)." -f $current.Id)
        Set-Consumed $current.Id
        Save-State
        return $null
    }
    # Next canned spot. If the current slot is live (clip not ready), hold it and borrow the next canned one.
    if ($null -ne $current -and $current.Kind -eq 'live') {
        Write-DjLog ("Live slot {0} has no clip yet; holding it and playing the next canned spot." -f $current.Id)
    }
    foreach ($it in $script:Show) {
        if ($it.Kind -ne 'canned' -or (Test-Consumed $it.Id)) { continue }
        $p = Get-CannedPath $it.File $it.Fallback
        if (-not $p) {
            Write-DjLog ("Spot {0} has no audio file; skipping it." -f $it.Id)
            Set-Consumed $it.Id
            continue
        }
        $plan = New-Plan -Files @($p) -Label ("spot {0} ({1})" -f $it.Id, [IO.Path]::GetFileName($p)) -Action 'canned'
        $plan.CannedId = $it.Id
        $plan.SkipNext = $it.SkipNext
        $plan.Trigger = $it.Trigger
        $plan.Mode = $it.Mode
        return $plan
    }

    $spare = Get-NextSpare
    if ($spare) {
        $plan = New-Plan -Files @($spare) -Label ("spare {0}" -f [IO.Path]::GetFileName($spare)) -Action 'spare'
        # Get-NextSpare returns a path; look up mode from the matching spare entry if we can.
        foreach ($sp in $script:Spares) {
            $cand = Get-CannedPath $sp.File $sp.Fallback
            if ($cand -eq $spare -and $sp.Mode) { $plan.Mode = $sp.Mode; break }
        }
        return $plan
    }
    return $null
}

function Get-PlanPlayedId {
    param($Plan)
    switch ($Plan.Action) {
        'live'    { return [string]$Plan.LiveSlot }
        'finale'  { return 'finale' }
        'spare'   { return 'spare' }
        default   { return [string]$Plan.CannedId }
    }
}

function Apply-SpotPlan {
    param($Plan)
    $script:State.last_played = (Get-PlanPlayedId $Plan)
    switch ($Plan.Action) {
        'finale' {
            if ($Plan.LiveName) { $script:State.played_live = @($script:State.played_live) + $Plan.LiveName }
            $script:State.finale_done = $true
        }
        'gameover' {
            if ($Plan.LiveName) { $script:State.played_live = @($script:State.played_live) + $Plan.LiveName }
            $script:GameOverDone = $true
            $script:AwardsJumpPending = $true
            Start-PairCatchupIfNeeded
        }
        'closing' { $script:ClosingDone = $true }
        'live' {
            $script:State.played_live = @($script:State.played_live) + $Plan.LiveName
            if ($Plan.LiveSlot -eq 'next' -and (Test-BreakInEnabled)) {
                # Jeff t400u: a bingo call never takes the place of a spot: the next board keeps its own pinned break and its clip.
                $cur = Get-FirstUnconsumed
                if ($null -ne $cur -and $cur.Kind -eq 'live') { Write-DjLog ("  bingo call {0}: board {1} keeps its own pinned break (bingo calls never take a spot's place)." -f $Plan.LiveName, $cur.Id) }
                return
            }
            $script:State.last_live_created = $Plan.LiveCreated
            if ($Plan.LiveSlot -eq 'next') {
                $cur = Get-FirstUnconsumed
                if ($null -ne $cur -and $cur.Kind -eq 'live' -and $cur.Pair) {
                    Write-DjLog ("The 1st-bingo clip does not take spot {0}'s slot: it is half of the {1} pair and still plays at its own break." -f $cur.Id, $cur.Pair)
                } elseif ($null -ne $cur -and $cur.Kind -eq 'live') { Set-Consumed $cur.Id }
            } else {
                foreach ($it in $script:Show) {
                    if ($it.Kind -eq 'live' -and $it.Order -le $Plan.LiveOrder) { Set-Consumed $it.Id }
                }
            }
        }
        'canned' { Set-Consumed $Plan.CannedId }
        'standin' { Set-Consumed $Plan.CannedId }
        default { }
    }
}

# ---------------------------------------------------------------------------
# Playback
# ---------------------------------------------------------------------------

function Play-Mp3File {
    param([string]$Path, [double]$Volume)
    $clip = Open-ClipPlayer -Path $Path -Volume $Volume
    Play-ClipPlayer -Clip $clip -Volume $Volume
}

# ---------------------------------------------------------------------------
# Clip audibility diagnostics (dry run 3: spot 2 logged played=True but Jeff heard nothing).
# Every clip logs its resolved file, the output device, the player volume at the start and 1 s in, the helper's own
# audio-session meter, and the position reached at the end; a clip whose own session never showed any sound, or that
# stopped short of its length, is logged and reported as NOT played instead of played=True.
# ---------------------------------------------------------------------------

function Test-AudioDiagReady { return ([bool]$script:VolumeApiOk -and [bool]([System.Management.Automation.PSTypeName]'DjBrowserVolume').Type) }
function Invoke-OwnMeterOpen { try { return [string][DjBrowserVolume]::OwnMeterOpen() } catch { return '' } }
function Get-OwnMeterPeak { try { return [double][DjBrowserVolume]::OwnMeterPeak() } catch { return -1.0 } }
function Close-OwnMeter { try { [DjBrowserVolume]::OwnMeterClose() } catch { } }
function Invoke-OwnRepair { try { return [string][DjBrowserVolume]::OwnRepair() } catch { return ('repair failed: ' + $_.Exception.Message) } }
function Get-HeldNowText { try { return [string][DjBrowserVolume]::DescribeHeldNow() } catch { return '(unavailable)' } }
function Get-SessionsBriefText { try { return [string][DjBrowserVolume]::SessionsBrief(10) } catch { return ('(unavailable: ' + $_.Exception.Message + ')') } }
function Invoke-AdoptMusicSessions {
    # Core Audio edge for mid-spot adoption (stubbed in the sim). Returns a description of newly held sessions or ''.
    param([double]$Factor)
    try {
        return [string][DjBrowserVolume]::AdoptNewSessions(
            [string]$script:Config.BrowserAppIdMatch, (Get-BrowserAppIdHint), [string]$script:Config.AudioSessionMatch, [float]$Factor)
    } catch { return '' }
}
function Get-HeldFactor {
    try { return [double][DjBrowserVolume]::CurrentFactor() } catch { return 1.0 }
}
function Get-DefaultOutputName { try { return [string][DjBrowserVolume]::DefaultRenderName() } catch { return '(unavailable)' } }

function Get-ClipFileInfoText {
    param([string]$Path)
    try {
        $full = (Resolve-Path -LiteralPath $Path -ErrorAction Stop).ProviderPath
        $fi = Get-Item -LiteralPath $full -ErrorAction Stop
        $sha = ''
        try { $sha = (Get-FileHash -LiteralPath $full -Algorithm SHA256 -ErrorAction Stop).Hash.Substring(0, 12).ToLowerInvariant() } catch { }
        return ("clip file: {0} (exists, {1:n0} bytes, modified {2}, sha256 {3}...)" -f $full, $fi.Length, $fi.LastWriteTime.ToString('yyyy-MM-dd HH:mm:ss'), $sha)
    } catch {
        return ("clip file: {0} NOT FOUND or unreadable ({1})" -f $Path, $_.Exception.Message)
    }
}

function Get-PlayerStateText {
    param($Player)
    if ($null -eq $Player) { return 'player n/a' }
    try { return ("player volume {0:n2}, muted={1}, balance={2:n1}, hasAudio={3}" -f [double]$Player.Volume, [bool]$Player.IsMuted, [double]$Player.Balance, [bool]$Player.HasAudio) }
    catch { return ('player state unreadable: ' + $_.Exception.Message) }
}

function New-ClipAudioProbe {
    param($Clip, [double]$Volume)
    $dev = ''
    if (Test-AudioDiagReady) { $dev = Get-DefaultOutputName }
    $p = @{
        Name = [string]$Clip.Name; Path = [string]$Clip.Path; Dur = [double]$Clip.Duration.TotalSeconds; Player = $Clip.Player
        MeterOpen = $false; Tries = 0; LastTry = -9.0; PeakMax = 0.0; Samples = 0; Logged1 = $false; Repaired = $false
        Dev = $dev; OwnDesc = ''; LastPos = 0.0; Ready = [bool](Test-AudioDiagReady)
    }
    Write-DjLog ("  clip start: {0}; {1}; output device '{2}'; music held: {3}" -f $p.Name, (Get-PlayerStateText $Clip.Player), $(if ($dev) { $dev } else { 'unknown' }), $(if ($script:VolumeHeld -and (Test-AudioDiagReady)) { Get-HeldNowText } else { 'no' }))
    return $p
}

function Update-ClipAudioProbe {
    # Called every loop pass of Play-ClipPlayer with the clip position (s): meters the helper's own audio session,
    # logs the 1 s snapshot, and repairs a muted/lowered own session once if nothing audible has been measured by 2 s.
    param($Probe, [double]$Pos)
    $Probe.LastPos = $Pos
    $ready = [bool]$Probe.Ready
    if ($ready -and -not $Probe.MeterOpen -and $Pos -ge 0.4 -and $Probe.Tries -lt 5 -and ($Pos - $Probe.LastTry) -ge 0.4) {
        $Probe.Tries = [int]$Probe.Tries + 1
        $Probe.LastTry = $Pos
        $d = Invoke-OwnMeterOpen
        if ($d) { $Probe.MeterOpen = $true; $Probe.OwnDesc = $d }
    }
    if ($Probe.MeterOpen) {
        $pk = Get-OwnMeterPeak
        if ($pk -ge 0) {
            $Probe.Samples = [int]$Probe.Samples + 1
            if ($pk -gt $Probe.PeakMax) { $Probe.PeakMax = $pk }
        }
    }
    if (-not $Probe.Logged1 -and $Pos -ge 1.0) {
        $Probe.Logged1 = $true
        $held = 'no'
        $brief = ''
        if ($ready) {
            if ($script:VolumeHeld) { $held = Get-HeldNowText }
            $brief = Get-SessionsBriefText
        }
        $own = $Probe.OwnDesc
        if (-not $own) { $own = $(if ($ready) { 'own audio session not found yet' } else { 'own session meter n/a (no Core Audio)' }) }
        Write-DjLog ("  clip +{0:n1}s: {1}; peak so far {2:n3}; {3}; music held: {4}" -f $Pos, (Get-PlayerStateText $Probe.Player), $Probe.PeakMax, $own, $held)
        if ($brief) { Write-DjLog ("  audio sessions: {0}" -f $brief) }
        Write-Telemetry -Kind 'heartbeat' -Detail (Limit-Text ("clip audio {0} +{1:n1}s: {2}; peak {3:n3}; device '{4}'; {5}; held=[{6}]; sessions={7}" -f $Probe.Name, $Pos, (Get-PlayerStateText $Probe.Player), $Probe.PeakMax, $Probe.Dev, $own, $held, $brief) 990)
    }
    if ($Probe.MeterOpen -and -not $Probe.Repaired -and $Pos -ge 2.0 -and $Probe.PeakMax -lt 0.0005) {
        $Probe.Repaired = $true
        $fix = Invoke-OwnRepair
        Write-DjLog ("  WARNING: no sound measured from the helper's audio session {0:n1}s into {1} (peak {2:n4}). Repair: {3}" -f $Pos, $Probe.Name, $Probe.PeakMax, $(if ($fix) { $fix } else { 'nothing to change (check the output device and the Volume Mixer)' }))
        Write-Telemetry -Kind 'heartbeat' -Detail (Limit-Text ("clip audio SILENT? {0} +{1:n1}s peak {2:n4}; repair: {3}; device '{4}'" -f $Probe.Name, $Pos, $Probe.PeakMax, $fix, $Probe.Dev) 990)
    }
}

function Complete-ClipAudioProbe {
    param($Probe, [double]$Pos, [bool]$Quit = $false)
    $audible = $null
    if ($Probe.MeterOpen) { $audible = ([double]$Probe.PeakMax -ge 0.0005) }
    $ok = $true
    $why = ''
    if (-not $Quit -and $script:Running -and $Pos -lt ($Probe.Dur - 0.5)) { $ok = $false; $why = 'stopped short of its length' }
    if ($audible -eq $false) { $ok = $false; $why = $(if ($why) { $why + '; ' } else { '' }) + 'no sound on the helper audio session' }
    $res = [pscustomobject]@{
        Name = $Probe.Name; Path = $Probe.Path; Pos = $Pos; Dur = $Probe.Dur; PeakMax = [double]$Probe.PeakMax
        Samples = [int]$Probe.Samples; Audible = $audible; Ok = $ok; Why = $why; Dev = $Probe.Dev
    }
    $script:LastClipResult = $res
    $script:SpotClipLog = @($script:SpotClipLog) + $res
    $aud = $(if ($null -eq $audible) { 'unknown (no meter)' } elseif ($audible) { 'yes' } else { 'NO' })
    Write-DjLog ("  clip done: {0} played to position {1:n2} of {2:n2}s; own audio peak max {3:n3} ({4} sample(s)); audible={5}; {6}" -f $Probe.Name, $Pos, $Probe.Dur, $Probe.PeakMax, $Probe.Samples, $aud, $(if ($ok) { 'OK' } else { 'NOT COUNTED AS PLAYED: ' + $why }))
    if ($Probe.MeterOpen) { Close-OwnMeter }
}

function Get-ClipLogSummary {
    $parts = @()
    foreach ($r in @($script:SpotClipLog)) {
        $parts += ("{0} pos={1:n2}/{2:n2}s peak={3:n3} audible={4}{5}" -f $r.Name, $r.Pos, $r.Dur, $r.PeakMax, $(if ($null -eq $r.Audible) { '?' } else { [string]$r.Audible }), $(if ($r.Ok) { '' } else { ' FAIL(' + $r.Why + ')' }))
    }
    return ($parts -join ' | ')
}

# Open a clip without playing it (lets a split board open every file before the music pauses,
# so the lead-in -> live join is tight and an unreadable file never leaves Apple Music paused).
function Open-ClipPlayer {
    param([string]$Path, [double]$Volume = 1.0)
    $full = (Resolve-Path -LiteralPath $Path).ProviderPath
    Write-DjLog ("  " + (Get-ClipFileInfoText $full))
    $player = New-Object System.Windows.Media.MediaPlayer
    $player.Volume = $Volume
    $player.Open((New-Object System.Uri $full))
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while (-not $player.NaturalDuration.HasTimeSpan) {
        if ($sw.ElapsedMilliseconds -gt 8000) {
            try { $player.Close() } catch { }
            throw ("Timed out opening clip: {0}" -f $full)
        }
        Start-Sleep -Milliseconds 30
    }
    return New-Object psobject -Property @{
        Player = $player; Path = $full; Name = [IO.Path]::GetFileName($full)
        Duration = $player.NaturalDuration.TimeSpan
    }
}

function Close-ClipPlayer {
    param($Clip)
    if ($null -eq $Clip) { return }
    try { $Clip.Player.Stop() } catch { }
    try { $Clip.Player.Close() } catch { }
}

# Play an opened clip to the end. OnTick gets the clip position (seconds) about every 40 ms;
# it drives the update bed and the opener's mid-clip skip. -NoTail skips the 150 ms settle
# (used between the two halves of a split board).
function Play-ClipPlayer {
    param($Clip, [double]$Volume, [scriptblock]$OnTick, [switch]$NoTail)
    $player = $Clip.Player
    $probe = $null
    $lastPos = 0.0
    $quit = $false
    try {
        $duration = $Clip.Duration
        $player.Volume = $Volume
        Write-DjLog ("  playing {0} ({1:n2}s) at voice volume {2:n2}" -f $Clip.Name, $duration.TotalSeconds, $Volume)
        $player.Play()
        $player.Volume = $Volume
        try { $probe = New-ClipAudioProbe -Clip $Clip -Volume $Volume } catch { Write-DjLog ("  (clip audio probe unavailable: {0})" -f $_.Exception.Message) }
        $hardStop = $duration.TotalMilliseconds + 5000
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ($player.Position -lt $duration -and $sw.ElapsedMilliseconds -lt $hardStop -and -not $script:ClipAbort) {
            if ([Console]::KeyAvailable) {
                $k = [Console]::ReadKey($true)
                if ($k.Key -eq 'Q') {
                    $script:Running = $false
                    $quit = $true
                    Write-DjLog "Quit requested during a spot; stopping the clip."
                    break
                }
            }
            $lastPos = $player.Position.TotalSeconds
            if ($null -ne $probe) { try { Update-ClipAudioProbe -Probe $probe -Pos $lastPos } catch { Write-DjLog ("  probe error: {0}" -f $_.Exception.Message); $probe = $null } }
            if ($null -ne $OnTick) {
                try { & $OnTick $lastPos } catch { Write-DjLog ("  tick error: {0}" -f $_.Exception.Message) }
            }
            Start-Sleep -Milliseconds 40
        }
        if ($script:ClipAbort) { try { $player.Volume = 0; $player.Stop() } catch { } }
        try { $lastPos = [Math]::Max($lastPos, $player.Position.TotalSeconds) } catch { }
        if ($null -ne $probe) { try { Complete-ClipAudioProbe -Probe $probe -Pos $lastPos -Quit $quit } catch { Write-DjLog ("  probe error: {0}" -f $_.Exception.Message) } }
        if (-not $NoTail) { Start-Sleep -Milliseconds 150 }
    } finally {
        Close-ClipPlayer $Clip
    }
}

# ---------------------------------------------------------------------------
# Update bed (music under live boards while Apple Music is paused)
# Jeff's rule: never starts while Apple Music is playing; always stops before it resumes.
# ---------------------------------------------------------------------------

function New-BedPlayer {
    param([string]$Path)
    $p = New-Object System.Windows.Media.MediaPlayer
    $p.Volume = 0
    $p.Open((New-Object System.Uri $Path))
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    while (-not $p.NaturalDuration.HasTimeSpan) {
        if ($sw.ElapsedMilliseconds -gt 4000) { try { $p.Close() } catch { }; throw "Timed out opening the update bed." }
        Start-Sleep -Milliseconds 20
    }
    return $p
}

function Test-MusicConfirmedStopped {
    # True when the browser session is not Playing (re-checked briefly: Pause can take a moment to report).
    if (-not $script:SessionApiOk) { return $true }   # time-only mode: cannot ask; the media key already paused it
    for ($i = 0; $i -lt 4; $i++) {
        $info = Get-BrowserMediaSession
        if ($null -eq $info -or [string]$info.Status -ne 'Playing') { return $true }
        Start-Sleep -Milliseconds 150
    }
    return $false
}

function Start-UpdateBed {
    # -UnderMusic (dry run 5, Jeff t193u): split/live boards start the bed under the lead-in at the spot's early start,
    # while the outgoing song plays ducked; the bed then runs on through the pause and the live middle / stand-in.
    param([switch]$UnderMusic)
    if (-not [bool]$script:Config.UpdateBedEnabled) { return $false }
    if ($null -ne $script:Bed) { return $true }
    $path = Get-CannedPath ([string]$script:Config.UpdateBedFile) ''
    if (-not $path) { Write-DjLog ("  update bed file missing ({0}); this board plays without a bed." -f $script:Config.UpdateBedFile); return $false }
    if (-not $UnderMusic -and -not (Test-MusicConfirmedStopped)) {
        Write-DjLog "  Apple Music still reports Playing; NOT starting the update bed (the bed never overlaps music)."
        return $false
    }
    $full = (Resolve-Path -LiteralPath $path).ProviderPath
    try {
        $a = New-BedPlayer $full
        $b = $null
        try { $b = New-BedPlayer $full } catch { $b = $null }   # second player for the loop crossfade
    } catch {
        Write-DjLog ("  update bed could not open ({0}); this board plays without a bed." -f $_.Exception.Message)
        return $false
    }
    $target = [double]$script:Config.Volume * [Math]::Pow(10.0, [double]$script:Config.UpdateBedGainDb / 20.0)
    $script:Bed = New-Object psobject -Property @{
        Active = $a; Spare = $b; Next = $null; XStartMs = 0.0; Target = $target
        Loops = 0; StartedAt = (Get-Date); OutGain = 1.0; FadeInMs = [int]$script:Config.UpdateBedFadeInMs; FadeInSmooth = $false
    }
    $a.Volume = 0
    $a.Play()
    Write-DjLog ("  update bed ON: {0} at volume {1:n3} ({2:n0} dB re voice {3:n2}), fade-in {4} ms; voice in {5} ms" -f `
        [IO.Path]::GetFileName($full), $target, [double]$script:Config.UpdateBedGainDb, [double]$script:Config.Volume, [int]$script:Config.UpdateBedFadeInMs, [int]$script:Config.UpdateBedLeadMs)
    return $true
}

function Update-UpdateBed {
    $bed = $script:Bed
    if ($null -eq $bed) { return }
    $ms = ((Get-Date) - $bed.StartedAt).TotalMilliseconds
    $g = 1.0
    $fin = [int]$script:Config.UpdateBedFadeInMs
    if ($bed.PSObject.Properties.Name -contains 'FadeInMs') { $fin = [int]$bed.FadeInMs }
    if ($fin -gt 0 -and $ms -lt $fin) { $g = $ms / $fin; if ($bed.PSObject.Properties.Name -contains 'FadeInSmooth' -and [bool]$bed.FadeInSmooth) { $g = $g * $g * (3.0 - 2.0 * $g) } }
    $og = 1.0
    if ($bed.PSObject.Properties.Name -contains 'OutGain') { $og = [double]$bed.OutGain }
    $level = [double]$bed.Target * $g * $og
    $xf = [double][Math]::Max(50, [int]$script:Config.UpdateBedCrossfadeMs)
    # Loop: the source does not loop cleanly, so crossfade back to LoopStart before LoopEnd.
    if ($null -eq $bed.Next -and $null -ne $bed.Spare) {
        $pos = $bed.Active.Position.TotalSeconds
        if ($pos -ge ([double]$script:Config.UpdateBedLoopEndSec - $xf / 1000.0)) {
            $n = $bed.Spare
            $bed.Spare = $null
            $n.Volume = 0
            $n.Position = [TimeSpan]::FromSeconds([double]$script:Config.UpdateBedLoopStartSec)
            $n.Play()
            $bed.Next = $n
            $bed.XStartMs = $ms
            $bed.Loops = [int]$bed.Loops + 1
            Write-DjLog ("  update bed loop {0} (crossfade {1:n0} ms)" -f $bed.Loops, $xf)
        }
    }
    if ($null -ne $bed.Next) {
        $t = ($ms - [double]$bed.XStartMs) / $xf
        if ($t -ge 1.0) {
            $old = $bed.Active
            $bed.Active = $bed.Next
            $bed.Next = $null
            $bed.Active.Volume = $level
            try { $old.Stop() } catch { }
            $bed.Spare = $old   # reuse for the next loop
        } else {
            $bed.Active.Volume = $level * (1.0 - $t)
            $bed.Next.Volume = $level * $t
        }
    } else {
        $bed.Active.Volume = $level
    }
}

function Wait-WithBed {
    # Sleep while keeping the bed's fade/loop moving.
    param([int]$Ms)
    $until = (Get-Date).AddMilliseconds($Ms)
    while ($script:Running -and (Get-Date) -lt $until) {
        Update-UpdateBed
        Watch-TrackDuringSpot
        Start-Sleep -Milliseconds 20
    }
}

function Wait-UpdateBedLead {
    # The voice starts UpdateBedLeadMs after the bed (the fade-in begins about 0.5 s before the voice).
    if ($null -eq $script:Bed) { return }
    $left = [int]$script:Config.UpdateBedLeadMs - [int]((Get-Date) - $script:Bed.StartedAt).TotalMilliseconds
    if ($left -gt 0) { Wait-WithBed -Ms $left }
}

function Invoke-BedMusicCrossfade {
    # End of a split/live board (dry run 5, Jeff t193u): resume the music at 0 and fade it in over PauseFadeInMs while the
    # bed fades out over the same time (was: bed stopped, then music faded in). Bed level/gain unchanged.
    param($How)
    $bed = $script:Bed
    $ms = [int]$script:Config.PauseFadeInMs
    if ($script:VolumeHeld) {
        try { [DjBrowserVolume]::SetRelative([float]0.0) } catch { }
    }
    try { Resume-BrowserMusic -How $How } catch { Write-DjLog ("Resume failed: {0}" -f $_.Exception.Message); Send-MediaPlayPause }
    Write-DjLog ("  crossfade: music fades in and the update bed fades out together over {0} ms" -f $ms)
    $steps = [int][Math]::Max(1, [Math]::Ceiling($ms / 40.0))
    for ($i = 1; $i -le $steps; $i++) {
        $u = $i / $steps
        $e = $u * $u * (3.0 - 2.0 * $u)
        if ($script:VolumeHeld) { try { [DjBrowserVolume]::SetRelative([float]$e) } catch { } }
        if ($null -ne $bed) { $bed.OutGain = 1.0 - $e; Update-UpdateBed }
        if ($i -lt $steps) { Start-Sleep -Milliseconds 40 }
    }
    if ($script:VolumeHeld) { try { [DjBrowserVolume]::SetRelative([float]1.0) } catch { } }
    Stop-UpdateBed -Why 'crossfaded out as the music faded in'
}

function Stop-UpdateBed {
    param([string]$Why = 'done')
    $bed = $script:Bed
    if ($null -eq $bed) { return }
    $script:Bed = $null
    try {
        $fo = [int]$script:Config.UpdateBedFadeOutMs
        if ($Why -like 'encore*' -and (Test-FinaleCrossfade)) { $fo = [int]$script:FinaleX.EncoreBedFadeOutMs }   # Jeff t349u: slow fade-out after the encore
        $players = @(@($bed.Active, $bed.Next) | Where-Object { $null -ne $_ })
        if ($fo -gt 0) {
            $start = @($players | ForEach-Object { [double]$_.Volume })
            $steps = [int][Math]::Max(1, [Math]::Ceiling($fo / 20.0))
            for ($i = 1; $i -le $steps; $i++) {
                $k = 1.0 - ($i / $steps)
                for ($j = 0; $j -lt $players.Count; $j++) { $players[$j].Volume = $start[$j] * $k }
                Start-Sleep -Milliseconds 20
            }
        }
    } catch { }
    foreach ($p in @($bed.Active, $bed.Next, $bed.Spare)) {
        if ($null -eq $p) { continue }
        try { $p.Volume = 0 } catch { }
        try { $p.Stop() } catch { }
        try { $p.Close() } catch { }
    }
    Write-DjLog ("  update bed OFF ({0}); ran {1:n2}s" -f $Why, ((Get-Date) - $bed.StartedAt).TotalSeconds)
}

function Initialize-DryRunFinale {
    # Jeff t346u: make the finale testable in a dry run. Only when the helper runs the DRY-RUN list
    # (RunOfShowPath run-of-show.dryrun.json), so the night is never affected. Armed when "DryRunFinale": true,
    # or when the start song (DryRunStartTitle/Artist) is an awards song (Santa Tell Me, slot 36, through Santa Baby, slot 40).
    # The awards/closing stage is then armed from the start: no 3rd bingo needed, no awards jump, no spots; the Santa cue
    # waits for Santa Baby (1:09), then reaction, sign-off, advance to Garrels, encore after Hosanna, stop.
    $script:DryRunFinaleMode = $false
    $rosName = [IO.Path]::GetFileName([string]$script:Config.RunOfShowPath)
    if ($rosName -notlike 'run-of-show.dryrun*.json') {
        if ([bool]$script:Config.DryRunFinale) { Write-DjLog ("DryRunFinale is set but the run of show is {0} (not the dry-run list); ignored." -f $rosName) }
        return
    }
    $why = ''
    if ([bool]$script:Config.DryRunFinale) { $why = 'DryRunFinale = true' }
    elseif ($null -ne $script:StartJump) {
        $cueSlot = Get-TrackSlot -Title $script:Awards.CueTitle -Artist $script:Awards.CueArtist
        $jumpSlot = Get-TrackSlot -Title $script:Awards.JumpTitle -Artist $script:Awards.JumpArtist
        if ($jumpSlot -le 0) { $jumpSlot = 36 }
        if ($cueSlot -le 0) { $cueSlot = 40 }
        if ([int]$script:StartJump.Slot -ge $jumpSlot -and [int]$script:StartJump.Slot -le $cueSlot) { $why = ("start song {0} is an awards song" -f $script:StartJump.Label) }
    }
    if (-not $why) { return }
    if (-not $script:Awards.Enabled) { Write-DjLog "DRY-RUN FINALE: awards are disabled in the run of show; not armed."; return }
    $script:DryRunFinaleMode = $true
    $script:GameOverDone = $true
    $script:AwardsJumpPending = $false
    Write-DjLog ("DRY-RUN FINALE ({0}): awards/closing stage armed from the start. No spots; the Santa cue waits for {1} by {2} ({3:n0} s in), then the reaction, the sincere sign-off, the advance to {4}, the encore after {5}, then stop." -f `
        $why, $script:Awards.CueTitle, $script:Awards.CueArtist, [double]$script:Awards.CueAtSec, $script:Awards.CloseTitle, $script:Awards.LastTitle)
}

# ---------------------------------------------------------------------------
# Opener: title-and-artist marker, mid-clip Next, instant restore at the hit
# ---------------------------------------------------------------------------

function Test-TrackMatch {
    param($Snap, $Trigger)
    if ($null -eq $Trigger -or $null -eq $Snap) { return $false }
    $t = [string](Get-Prop $Trigger 'title' '')
    $a = [string](Get-Prop $Trigger 'artist' '')
    if (-not $t) { return $false }
    # Loose match: ignore case, quotes, punctuation and spacing, so 'Nat King Cole'
    # matches 'Nat "King" Cole' and 'The Christmas Song' matches '... (Merry Christmas to You)'.
    $norm = { param($s) ([regex]::Replace(([string]$s).ToLowerInvariant(), '[^a-z0-9]', '')) }
    $title = & $norm $Snap.Title
    $artist = & $norm $Snap.Artist
    $nt = & $norm $t
    $na = & $norm $a
    if (-not $nt -or $title.IndexOf($nt, [StringComparison]::Ordinal) -lt 0) { return $false }
    if ($na -and $artist.IndexOf($na, [StringComparison]::Ordinal) -lt 0) { return $false }
    return $true
}

function Get-PendingOpener {
    if ($script:OpenerGaveUp) { return $null }
    $cur = Get-FirstUnconsumed
    if ($null -ne $cur -and $null -ne $cur.Trigger) { return $cur }
    return $null
}

function Initialize-OpenerSkip {
    param($Clip, $Spec)
    $hit = [double](Get-Prop $Spec 'hit_seconds' 23.0)
    $margin = [double](Get-Prop $Spec 'margin_seconds' 0.4)
    $lat = [double]$script:Config.OpenerSkipLatencySeconds
    $d = [double]$Clip.Duration.TotalSeconds
    # run-of-show.md (Opener): skipAt = D - 23.0 + SkipLatency - margin, D = the real clip length.
    $skipAt = $d - $hit + $lat - $margin
    if ($skipAt -lt 1.0) { $skipAt = 1.0 }
    $from = ''
    try { $from = [string](Get-SessionSnapshot).Key } catch { }
    $script:Opener = New-Object psobject -Property @{
        SkipAt = $skipAt; Hit = $hit; Duration = $d; Skipped = $false; SkipWall = $null; SkipHow = ''
        FromKey = $from; NextAt = $null; NextTitle = ''; Restored = $false; LastPoll = $null; Assumed = $false
    }
    Write-DjLog ("  opener: clip D={0:n2}s, Next at clip {1:n2}s (D - {2:n1} + latency {3:n2} - margin {4:n2}); restore at next-song {2:n1}s or clip end" -f $d, $skipAt, $hit, $lat, $margin)
}

function Restore-OpenerVolume {
    param([string]$Why)
    $o = $script:Opener
    if ($null -eq $o -or $o.Restored) { return }
    $o.Restored = $true
    if ($script:VolumeHeld) {
        try { Invoke-VolumeFade -FromFactor ([double]$script:Config.DuckLevel) -TargetFactor 1.0 -Ms 0 -Label 'instant restore' } catch { }
    }
    $songT = ''
    if ($null -ne $o.NextAt) { $songT = (" next song at {0:n2}s" -f ((Get-Date) - $o.NextAt).TotalSeconds) }
    Write-DjLog ("  OPENER RESTORE: music back to 100% instantly ({0});{1}" -f $Why, $songT)
}

function Invoke-OpenerTick {
    param([double]$ClipPos)
    $o = $script:Opener
    if ($null -eq $o) { return }
    $now = Get-Date
    if (-not $o.Skipped) {
        if ($ClipPos -lt $o.SkipAt) { return }
        $o.Skipped = $true
        $o.SkipWall = $now
        if ($script:IsDryRun) {
            Write-DjLog ("  DRY RUN: would press Next now (clip {0:n2}s)." -f $ClipPos)
            $o.Restored = $true
            return
        }
        $o.SkipHow = Skip-BrowserTrack
        Write-DjLog ("  OPENER SKIP: pressed Next at clip {0:n2}s (planned {1:n2}s) via {2}" -f $ClipPos, $o.SkipAt, $o.SkipHow)
        return
    }
    if ($null -eq $o.NextAt -and -not $o.Restored) {
        if ($null -eq $o.LastPoll -or ($now - $o.LastPoll).TotalMilliseconds -ge 200) {
            $o.LastPoll = $now
            $snap = $null
            try { $snap = Get-SessionSnapshot } catch { }
            if ($null -ne $snap -and $snap.Key -and $snap.Key -ne $o.FromKey) {
                $o.NextAt = $now
                $o.NextTitle = ("{0} -- {1}" -f $snap.Title, $snap.Artist)
                Write-DjLog ("  next song seen {0:n2}s after Next (clip {1:n2}s): {2}  [measured skip latency; calibrate OpenerSkipLatencySeconds]" -f ($now - $o.SkipWall).TotalSeconds, $ClipPos, $o.NextTitle)
            } elseif (($now - $o.SkipWall).TotalSeconds -ge 3.0) {
                $o.NextAt = $o.SkipWall.AddSeconds([Math]::Max(0.0, [double]$script:Config.OpenerSkipLatencySeconds))
                $o.Assumed = $true
                Write-DjLog "  no title change seen 3 s after Next; timing the restore from the skip itself."
            }
        }
    }
    if (-not $o.Restored -and $null -ne $o.NextAt -and ($now - $o.NextAt).TotalSeconds -ge $o.Hit) {
        Restore-OpenerVolume -Why ("next song reached {0:n1}s" -f $o.Hit)
    }
}

function Step-SplitPause {
    # Split board, lead-in ducked under the outro. Called from the clip ticks and from the wait after the lead-in.
    # 'before' (default, dry run 5): the music fades to 0 so it is silent SplitSilenceLeadSeconds (0.8 s) BEFORE the
    #   predicted song end (duration table), and the player is paused at the predicted song end. The lead-in keeps playing.
    # 'songend': fade ends at the predicted song end and the pause follows there.
    # 'later' (old default, dry run 4 bug: the next song played ducked under the lead-in): fade/pause at the later of the
    #   song end and the lead-in end.
    # 'before': a detected song change (the song ended earlier than predicted) mutes and pauses at once.
    # 'songend' / 'later': unchanged from before dry run 5 (a detected change only moves the schedule up when the
    # planned pause is at the song end).
    # Returns $true once the pause is done.
    $sp = $script:SplitPending
    if ($null -eq $sp -or $sp.Done) { return $true }
    $now = Get-Date
    $changed = ($sp.UseChange -and $null -ne $script:SpotWatch -and $null -ne $script:SpotWatch.ChangedAt)
    if ($script:IsDryRun) {
        if ($now -ge $sp.PauseAt -or $changed) { $sp.Done = $true; Write-DjLog "  DRY RUN: would fade the outro to silence and pause here." }
        return $sp.Done
    }
    if (-not $sp.Faded -and ($now -ge $sp.FadeAt -or $changed)) {
        $sp.Faded = $true
        if ($script:VolumeHeld) {
            $ms = [int][Math]::Max(0.0, [Math]::Min([double]$script:Config.PauseFadeLeadMs, ($sp.SilenceAt - $now).TotalMilliseconds))
            if ($changed -or $ms -lt 60) { $ms = 0 }
            $endTxt = $(if ($sp.Mode -eq 'before') { " (silence {0:n1}s before the predicted song end {1})" -f [double]$script:Config.SplitSilenceLeadSeconds, $sp.SongEnd.ToString('HH:mm:ss.fff') } else { '' })
            Write-DjLog ("  split: fading the music to silence {0}{1}" -f $(if ($ms -gt 0) { "over $ms ms, ending at " + $sp.SilenceAt.ToString('HH:mm:ss.fff') } elseif ($changed) { 'now (song change detected)' } else { 'now (the end is here)' }), $endTxt)
            Invoke-VolumeFade -FromFactor ([double]$script:Config.DuckLevel) -TargetFactor 0.0 -Ms $ms -Label 'music to silence before the split pause'
        }
    }
    if ($sp.Faded -and ((Get-Date) -ge $sp.PauseAt -or $changed)) {
        $sp.Done = $true
        Write-DjLog ("  split: pausing the music now (already silent{0})." -f $(if ($changed) { '; song change detected' } else { '' }))
        $sp.How = Pause-BrowserMusic
        if (-not (Test-MusicConfirmedStopped)) {
            Write-DjLog ("  split: PAUSE CHECK: Apple Music still reports Playing after the pause (returned '{0}'); pausing again now." -f $sp.How)
            $again = Pause-BrowserMusic
            if ($again) { $sp.How = $again }
            if (-not (Test-MusicConfirmedStopped)) {
                Write-DjLog "  split: PAUSE CHECK: still Playing after the retry; trying the Play/Pause media key."
                Send-MediaPlayPause; Start-Sleep -Milliseconds 250
                if (-not $sp.How) { $sp.How = 'mediakey' }
            }
        }
        Write-DjLog ("  split: PAUSE decision done: how='{0}', music stopped={1}{2}" -f $sp.How, (Test-MusicConfirmedStopped), $(if ($changed) { ' (song change detected)' } else { '' }))
    }
    return $sp.Done
}

function Log-AudioAfterTrackChange {
    # A song change in the middle of a spot (early starts always have one): one snapshot of the music sessions 1 s after it,
    # to show whether the new song's audio is on a session we are still holding down (dry run 3 spot 2 diagnostic).
    $w = $script:SpotWatch
    if ($null -eq $w -or $null -eq $w.ChangedAt -or $w.ContainsKey('AudioLogged')) { return }
    if (((Get-Date) - $w.ChangedAt).TotalSeconds -lt 1.0) { return }
    $w['AudioLogged'] = $true
    if (-not (Test-AudioDiagReady)) { return }
    $held = $(if ($script:VolumeHeld) { Get-HeldNowText } else { 'no' })
    $brief = Get-SessionsBriefText
    Write-DjLog ("  audio 1 s after the track change ({0}): music held: {1}" -f $w.Title, $held)
    Write-DjLog ("  audio sessions: {0}" -f $brief)
    Write-Telemetry -Kind 'heartbeat' -Detail (Limit-Text ("audio 1s after track change {0}; held=[{1}]; sessions={2}" -f $w.Title, $held, $brief) 990)
}

function Update-MidSpotSessions {
    # Mid-spot audio session adoption (dry run 5): re-list the render sessions right after a detected track change and
    # about every 1 s while the spot runs; adopt newly active browser/music sessions (see DjBrowserVolume.AdoptNewSessions).
    $w = $script:SpotWatch
    if ($null -eq $w) { return }
    if (-not $script:VolumeHeld -or $script:VolumeBackend -eq 'svcl') { return }
    if (-not (Test-AudioDiagReady)) { return }
    $now = Get-Date
    $afterChange = ($null -ne $w.ChangedAt -and -not $w.ContainsKey('AdoptedAtChange'))
    $due = (-not $w.ContainsKey('LastAdopt') -or ($now - $w.LastAdopt).TotalSeconds -ge 1.0)
    if (-not $afterChange -and -not $due) { return }
    if ($afterChange) { $w['AdoptedAtChange'] = $true }
    $w['LastAdopt'] = $now
    $factor = Get-HeldFactor
    $sp = $script:SplitPending
    if ($null -ne $sp -and $sp.Faded) { $factor = 0.0 }   # paused / faded-to-silence phase: a new session must be silent too
    $got = Invoke-AdoptMusicSessions -Factor $factor
    if ($got) {
        $why = $(if ($afterChange) { 'after the track change' } else { 'periodic check' })
        Write-DjLog ("  new music session held mid-spot ({0}, level {1:n2}): {2}" -f $why, $factor, $got)
        Write-Telemetry -Kind 'heartbeat' -Detail (Limit-Text ("new music session held mid-spot ({0}, level {1:n2}): {2}; held=[{3}]" -f $why, $factor, $got, (Get-HeldNowText)) 990)
        try { Save-DuckStateFile } catch { }
    }
}

function Invoke-SpotTick {
    param([double]$Pos)
    Watch-TrackDuringSpot
    Update-MidSpotSessions
    Log-AudioAfterTrackChange
    if ($script:SpotTickBed) { Update-UpdateBed }
    if ($script:SpotTickOpener) { Invoke-OpenerTick -ClipPos $Pos }
    if ($script:SpotTickSn) { Invoke-SnTick -ClipPos $Pos }
    if ($null -ne $script:SplitPending -and -not $script:SplitPending.Done) { [void](Step-SplitPause) }
    if ($null -ne $script:FxReact) { Step-FinaleReactionOverlap -Pos $Pos }
}

function Test-EarlyStillValid {
    # Right before an early start fires: is the same song we timed still playing?
    # '' = yes; 'changed' = the next song already started; anything else = not playing / gone.
    $snap = $null
    try { $snap = Get-SessionSnapshot } catch { return '' }
    if ($null -eq $snap) { return '' }
    if (-not $snap.Present) { return 'no browser session' }
    if ($snap.Status -ne 'Playing') { return ("music is {0}" -f $snap.Status) }
    if ($null -ne $script:Track -and $snap.Key -and $snap.Key -ne $script:Track.Key) { return 'changed' }
    return ''
}

function Invoke-QuietPause {
    # Silence the music without an audible blip, then pause it. With a predicted song end the per-app volume
    # fades to 0 over PauseFadeLeadMs, ending at the predicted end, and the pause follows at that moment.
    # Without per-app volume the pause comes PauseNoVolumeLeadSeconds before the predicted end.
    # $PreMuted: the volume was already dropped to 0 before the clips were opened.
    param($SongEndAt, [bool]$PreMuted = $false)
    if ($null -ne $SongEndAt) {
        $endAt = ([DateTime]$SongEndAt).AddSeconds(-[double]$script:Config.PauseEndBiasSeconds)
        if ($script:VolumeHeld) {
            $fadeMs = [double]$script:Config.PauseFadeLeadMs
            $fadeStart = $endAt.AddMilliseconds(-$fadeMs)
            while ($script:Running -and (Get-Date) -lt $fadeStart) {
                Watch-TrackDuringSpot
                Update-MidSpotSessions
                if ($null -ne $script:SpotWatch -and $null -ne $script:SpotWatch.ChangedAt) { break }
                Start-Sleep -Milliseconds 20
            }
            $changed = ($null -ne $script:SpotWatch -and $null -ne $script:SpotWatch.ChangedAt)
            $ms = [int][Math]::Max(0.0, [Math]::Min($fadeMs, ($endAt - (Get-Date)).TotalMilliseconds))
            if ($changed -or $ms -lt 60) { $ms = 0 }
            Write-DjLog ("  quiet pause: music to silence {0}; pausing at the predicted end {1}" -f $(if ($ms -gt 0) { "over $ms ms" } else { 'now' }), $endAt.ToString('HH:mm:ss.fff'))
            Invoke-VolumeFade -FromFactor 1.0 -TargetFactor 0.0 -Ms $ms -Label 'music to silence before the pause'
            while ($script:Running -and (Get-Date) -lt $endAt) {
                Watch-TrackDuringSpot
                Update-MidSpotSessions
                if ($null -ne $script:SpotWatch -and $null -ne $script:SpotWatch.ChangedAt) { break }
                Start-Sleep -Milliseconds 20
            }
        } else {
            $pauseAt = $endAt.AddSeconds(-[double]$script:Config.PauseNoVolumeLeadSeconds)
            Write-DjLog ("  quiet pause: no per-app volume; pausing {0:n1}s before the predicted end ({1})" -f [double]$script:Config.PauseNoVolumeLeadSeconds, $endAt.ToString('HH:mm:ss.fff'))
            while ($script:Running -and (Get-Date) -lt $pauseAt) {
                Watch-TrackDuringSpot
                Update-MidSpotSessions
                if ($null -ne $script:SpotWatch -and $null -ne $script:SpotWatch.ChangedAt) { break }
                Start-Sleep -Milliseconds 20
            }
        }
    } elseif ($script:VolumeHeld -and -not $PreMuted) {
        # Boundary-detected: the next song is already playing; silence it instantly, then pause.
        Invoke-VolumeFade -FromFactor 1.0 -TargetFactor 0.0 -Ms 0 -Label 'instant mute before the pause'
    }
    return (Pause-BrowserMusic)
}

function Invoke-Spot {
    # $SongEndAt: estimated end of the current song when the spot starts early (track clock);
    # $Plan: a ready plan (stingers); otherwise the next spot is picked from the run of show.
    # -BreakIn: a bingo break-in (Jeff t399u/t401u): a bingo plan plays mid-song, ducked deeper than DuckLevel (never paused).
    param([string]$Reason, $SongEndAt = $null, $Plan = $null, [switch]$BreakIn)
    $plan = $Plan
    if ($null -eq $plan) {
        try { $plan = Get-SpotPlan } catch { Write-DjLog ("Could not pick a spot: {0}" -f $_.Exception.Message) }
    }
    if ($null -ne $plan -and $plan.Action -eq 'gameover' -and @($plan.Files).Count -eq 0) {
        Write-DjLog "GAME OVER (3rd bingo): no final live clip; going on to the awards jump."
        $script:GameOverDone = $true
        $script:AwardsJumpPending = $true
        Start-PairCatchupIfNeeded
        return
    }
    if ($null -eq $plan -or @($plan.Files).Count -eq 0) {
        Write-DjLog ("Spot due ({0}) but nothing is playable; letting the music run." -f $Reason)
        if ($null -eq $Plan) { Reset-Gap }
        return
    }
    $isStinger = ($plan.Action -eq 'stinger')
    $breakInBingo = $false
    if ($BreakIn -and (Test-BingoPlan $plan)) {
        # Jeff t399u/t401u: mid-song bingo: duck (the proven per-app volume duck; pause only if per-app volume fails), deeper
        # than the usual duck, no update bed, music back up afterwards. The song's own pinned break still fires at its end.
        $breakInBingo = $true
        $plan.Mode = 'duck'; $plan.Bed = $false; $plan.Split = $false
        $bd = [Math]::Max(0.05, [double]$script:Config.DuckLevel * [Math]::Pow(10.0, -[double]$script:BingoBreakIn.ExtraDuckDb / 20.0))
        $plan | Add-Member -NotePropertyName DuckLevel -NotePropertyValue $bd -Force
        $plan | Add-Member -NotePropertyName BreakIn -NotePropertyValue $true -Force
        $plan.Label = ([string]$plan.Label) + ' [BREAK-IN]'
        Write-DjLog ("  bingo break-in: music ducks {0:n0} dB below the usual {1:n0}% (to {2:n0}%), no bed; back up after the call." -f [double]$script:BingoBreakIn.ExtraDuckDb, (100.0 * [double]$script:Config.DuckLevel), (100.0 * $bd))
    }
    $mode = Normalize-PlayMode ([string]$plan.Mode) (Get-DefaultPlayMode $plan.Action)
    $plan.Mode = $mode
    $early = ($null -ne $SongEndAt)
    if ($early -and -not $script:IsDryRun) {
        # Re-verify right before firing: still the same song, still playing.
        $why = Test-EarlyStillValid
        if ($why -eq 'changed') {
            Write-DjLog "  early start: the next song already began; treating this as a song boundary."
            $early = $false; $SongEndAt = $null
        } elseif ($why) {
            Write-DjLog ("  early start cancelled: {0}; the spot stays due." -f $why)
            $script:EarlyCancelled = $true
            return
        }
    }
    $earlySplit = ($early -and [bool]$plan.Split -and [bool]$script:Config.SplitLeadInEarly -and $mode -eq 'pause' -and @($plan.Files).Count -ge 1)
    Write-DjLog ("SPOT ({0}): {1}  [mode={2}]" -f $Reason, $plan.Label, $mode)
    if ($early) { Write-DjLog ("  early start: song ends about {0}" -f ([DateTime]$SongEndAt).ToString('HH:mm:ss.fff')) }
    if ($earlySplit) {
        $spTxt = switch ([string]$script:Config.SplitPauseAt) {
            'songend' { 'at the song end' }
            'later'   { 'at the song end or the lead-in end, whichever is later' }
            default   { ("to silence {0:n1}s before the predicted song end, then pauses at the song end" -f [double]$script:Config.SplitSilenceLeadSeconds) }
        }
        Write-DjLog ("  split early: lead-in ducked under the outro; music fades {0}" -f $spTxt)
    }
    $spotKind = 'spot'
    if ($isStinger) { $spotKind = 'stinger' }
    Write-Telemetry -Kind 'spot_start' -Slot ([string]$(if ($plan.LiveSlot) { $plan.LiveSlot } elseif ($plan.CannedId -and -not $isStinger) { $plan.CannedId } else { '' })) -Detail ("{0}: {1}; mode={2}; reason={3}{4}" -f $spotKind, $plan.Label, $mode, $Reason, $(if ($early) { "; song_end_est=" + ([DateTime]$SongEndAt).ToString('HH:mm:ss.fff') } else { '' }))
    if ($plan.LiveName) {
        $seen = $null
        if ($script:LiveSeen.ContainsKey($plan.LiveName)) { $seen = $script:LiveSeen[$plan.LiveName] }
        if ($null -ne $seen) {
            Write-DjLog ("  LIVE CLIP PLAYING: {0} (first seen {1}, {2:n1} min ago)" -f $plan.LiveName, $seen.ToString('HH:mm:ss'), ((Get-Date) - $seen).TotalMinutes)
            Write-Telemetry -Kind 'clip_played' -Slot ([string]$plan.LiveSlot) -Detail ("{0}; first seen {1}" -f $plan.LiveName, $seen.ToString('HH:mm:ss.fff'))
        }
    }
    $how = ''
    $played = $false
    $duckLevel = [double]$script:Config.DuckLevel
    $planDuck = Get-Prop $plan 'DuckLevel' $null
    if ($null -ne $planDuck) {
        $duckLevel = [Math]::Min(1.0, [Math]::Max(0.05, [double]$planDuck))
        Write-DjLog ("  duck override for this clip: music to {0:n0}% (standard {1:n0}%)" -f (100.0 * $duckLevel), (100.0 * [double]$script:Config.DuckLevel))
    }
    $voiceVol = [double]$script:Config.Volume
    $opened = @()
    $bedOn = $false
    $openerRestored = $false
    $splitPaused = $false
    $script:Opener = $null
    $script:SpotTickBed = $false
    $script:SpotTickOpener = $false
    $script:SplitPending = $null
    $script:LastClipResult = $null
    $script:SpotClipLog = @()
    $clipFail = $false
    Start-SpotWatch
    try {
        # Pause boards at a detected boundary: mute the music instantly BEFORE opening files, so the new song's
        # first moments are never heard.
        $preMuted = $false
        if (-not $script:IsDryRun -and $mode -eq 'pause' -and -not $early) {
            if (Enter-BrowserVolume) {
                Invoke-VolumeFade -FromFactor 1.0 -TargetFactor 0.0 -Ms 0 -Label 'instant mute'
                $preMuted = $true
                Write-DjLog "  music muted instantly (per-app volume 0) until this board ends."
            }
        }
        # Open every file before touching the music (tight join; a bad file never strands a pause).
        foreach ($f in @($plan.Files)) {
            try { $opened += (Open-ClipPlayer -Path $f -Volume 0) }
            catch { Write-DjLog ("  could not open {0} ({1}); skipping that part." -f $f, $_.Exception.Message) }
        }
        if ($opened.Count -eq 0) { throw "no part of this spot could be opened" }
        if ($earlySplit -and $opened.Count -lt 2) { $earlySplit = $false; $mode = 'duck'; Write-DjLog "  only the lead-in is playable; it plays ducked and the music keeps going." }

        if ($script:IsDryRun) {
            if ($mode -eq 'duck' -or $earlySplit) {
                $voiceVol = [double]$script:Config.DuckVoiceVolume
                Write-DjLog ("  DRY RUN: would duck the browser to {0:n0}% (no volume change, music keeps playing)." -f (100.0 * $duckLevel))
            } else {
                Write-DjLog "  DRY RUN: would pause the browser, play this clip, then fade back in."
            }
        } elseif ($mode -eq 'duck' -or $earlySplit) {
            if (Enter-BrowserVolume) {
                $duck = $duckLevel
                Invoke-VolumeFade -FromFactor 1.0 -TargetFactor $duck -Ms ([int]$script:Config.FadeDownMs) -Label ("down to {0:n0}%" -f (100.0 * $duck))
                if ($script:Running -and [int]$script:Config.PreRollMs -gt 0) { Start-Sleep -Milliseconds ([int]$script:Config.PreRollMs) }
                $voiceVol = [double]$script:Config.DuckVoiceVolume
            } else {
                Write-DjLog "  falling back to a full pause for this spot."
                $earlySplit = $false
                $how = Invoke-QuietPause -SongEndAt $SongEndAt
            }
        } else {
            # Pause mode: fade the per-app volume to 0 ending at the predicted song end (or mute instantly when
            # the boundary was already detected), pause, play, resume, fade back in. Volume stays at 0 until resume.
            if ($early) { [void](Enter-BrowserVolume) }
            $how = Invoke-QuietPause -SongEndAt $SongEndAt -PreMuted $preMuted
        }

        if ($earlySplit -and [bool]$plan.Bed -and $script:Running) {
            # Dry run 5 (Jeff t193u): the bed starts under the lead-in at the early start, while the outgoing song is ducked.
            if ($script:IsDryRun) { Write-DjLog "  DRY RUN: would start the update bed under the lead-in at the early start." }
            else {
                $bedOn = Start-UpdateBed -UnderMusic
                if ($bedOn) { $script:SpotTickBed = $true; Write-DjLog "  update bed starts under the lead-in at the spot's early start (music ducked)." }
            }
        }
        if (-not $earlySplit -and [bool]$plan.Bed -and $mode -eq 'pause' -and $script:Running) {
            if ($script:IsDryRun) { Write-DjLog "  DRY RUN: would start the update bed under this board (music is not paused in dry-run mode)." }
            else {
                $bedOn = Start-UpdateBed
                if ($bedOn -and $plan.Action -eq 'encore' -and (Test-FinaleCrossfade) -and $null -ne $script:Bed) {
                    # Jeff t349u: softer encore hand-off: the update bed fades in slowly under the start of the encore.
                    $script:Bed.FadeInMs = [int]$script:FinaleX.EncoreBedFadeInMs
                    $script:Bed.FadeInSmooth = $true
                    Write-DjLog ("  encore: update bed fades in over {0} ms." -f [int]$script:FinaleX.EncoreBedFadeInMs)
                }
            }
        }

        $count = $opened.Count
        for ($i = 0; $i -lt $count; $i++) {
            $clip = $opened[$i]
            if (-not $script:Running) { break }
            if ($earlySplit -and $i -eq 1 -and $null -ne $script:SplitPending -and $script:SplitPending.Done) {
                $how = [string]$script:SplitPending.How
                $splitPaused = $true
                $voiceVol = [double]$script:Config.Volume
                if ([bool]$plan.Bed -and $script:Running -and -not $script:IsDryRun) { $bedOn = Start-UpdateBed }
                if ($bedOn) { Wait-UpdateBedLead }
            }
            if ([bool]$plan.Split -and $mode -eq 'pause' -and $i -ge 1 -and -not $script:IsDryRun) {
                $bs = $null; try { $bs = Get-BrowserMediaSession } catch { }
                $bsTxt = $(if ($null -ne $bs) { [string]$bs.Status } else { 'no session' })
                if ($null -ne $bs -and $bsTxt -eq 'Playing') {
                    Write-DjLog ("  board part {0}: Apple Music is still Playing before the live/stand-in part (pause missed or failed); pausing NOW." -f ($i + 1))
                    if (-not $script:VolumeHeld) { [void](Enter-BrowserVolume) }
                    if ($script:VolumeHeld) { try { Invoke-VolumeFade -FromFactor 1.0 -TargetFactor 0.0 -Ms 0 -Label 'instant mute before the late board pause' } catch { } }
                    $h2 = Pause-BrowserMusic
                    if (-not (Test-MusicConfirmedStopped)) { Write-DjLog "  board part: still Playing; Play/Pause media key."; Send-MediaPlayPause; Start-Sleep -Milliseconds 250; if (-not $h2) { $h2 = 'mediakey' } }
                    if (-not $how) { $how = $(if ($h2) { $h2 } else { 'session' }) }
                    $splitPaused = $true
                    Write-DjLog ("  board part {0}: paused now (how '{1}', music stopped={2}); the board resumes the music when it ends." -f ($i + 1), $how, (Test-MusicConfirmedStopped))
                } else {
                    Write-DjLog ("  board part {0}: music state '{1}', paused-by-board={2}, resume handle '{3}'." -f ($i + 1), $bsTxt, $splitPaused, $how)
                }
            }
            if ($earlySplit -and $i -eq 1 -and -not $splitPaused) {
                # Lead-in done, music still playing (ducked): fade it out and pause at the song end (or the lead-in end, if later).
                $t0 = Get-Date
                while ($script:Running -and -not (Step-SplitPause)) {
                    Watch-TrackDuringSpot
                    Update-MidSpotSessions
                    Start-Sleep -Milliseconds 20
                }
                Write-DjLog ("  split: music pause done (waited {0:n2}s after the lead-in; song end est {1})" -f ((Get-Date) - $t0).TotalSeconds, ([DateTime]$SongEndAt).ToString('HH:mm:ss.fff'))
                $how = [string]$script:SplitPending.How
                $splitPaused = $true
                $voiceVol = [double]$script:Config.Volume
                if ([bool]$plan.Bed -and $script:Running -and -not $script:IsDryRun) { $bedOn = Start-UpdateBed }
                if ($bedOn) { Wait-UpdateBedLead }
            }
            $script:SpotTickBed = $bedOn
            $script:SpotTickOpener = $false
            if ($i -eq 0 -and $null -ne $plan.SkipNext -and $mode -eq 'duck') {
                Initialize-OpenerSkip -Clip $clip -Spec $plan.SkipNext
                $script:SpotTickOpener = $true
            }
            # Early-start split board: no bed lead wait before the lead-in, so the pinned early start is not pushed late;
            # the bed fades in (450 ms) under the start of the lead-in.
            if ($i -eq 0 -and $bedOn -and -not $earlySplit) { Wait-UpdateBedLead }
            if ($i -gt 0 -and -not ($earlySplit -and $i -eq 1) -and [int]$script:Config.LiveJoinGapMs -gt 0) { Wait-WithBed -Ms ([int]$script:Config.LiveJoinGapMs) }
            $gapMs = Get-Prop $plan 'GapMs' $null
            if ($i -gt 0 -and $null -ne $gapMs -and [int]$gapMs -gt 0) {
                Write-DjLog ("  gap {0} ms before part {1}" -f [int]$gapMs, ($i + 1))
                Start-Sleep -Milliseconds ([int]$gapMs)
            }
            if ($i -gt 0 -and $i -eq [int]$plan.BingoTailAt -and [int]$script:BingoTails.JoinMs -gt 0) {
                Write-DjLog ("  bingo splice: {0} ms join before the tail" -f [int]$script:BingoTails.JoinMs)
                Start-Sleep -Milliseconds ([int]$script:BingoTails.JoinMs)   # plain sleep: sim clocks advance on Start-Sleep
            }
            if ($i -gt 0) { Write-DjLog ("  join -> part {0} of {1}" -f ($i + 1), $count) }
            $opened[$i] = $null
            if ($earlySplit -and $i -eq 0) {
                # Schedule the quiet pause (the clip tick fades and pauses under the lead-in when due):
                # 'before' (default): music reaches 0 SplitSilenceLeadSeconds before the predicted song end, pause at the song end;
                # 'songend': fade ends at the song end, pause there; 'later': at the later of the song end and the lead-in end.
                $songEnd = ([DateTime]$SongEndAt).AddSeconds(-[double]$script:Config.PauseEndBiasSeconds)
                $leadEnd = (Get-Date).AddSeconds($clip.Duration.TotalSeconds + 0.05)
                $spMode = [string]$script:Config.SplitPauseAt
                $pauseAt = $songEnd
                if ($spMode -eq 'later' -and $leadEnd -gt $songEnd) { $pauseAt = $leadEnd }
                $silenceAt = $pauseAt
                if ($spMode -eq 'before') { $silenceAt = $songEnd.AddSeconds(-[double]$script:Config.SplitSilenceLeadSeconds) }
                $fadeAt = $silenceAt.AddMilliseconds(-[double]$script:Config.PauseFadeLeadMs)
                if (-not $script:VolumeHeld) { $pauseAt = $pauseAt.AddSeconds(-[double]$script:Config.PauseNoVolumeLeadSeconds); $silenceAt = $pauseAt; $fadeAt = $pauseAt }
                $useChange = ($spMode -eq 'before') -or ($pauseAt -le $songEnd.AddSeconds(0.01))
                $script:SplitPending = @{ Mode = $spMode; SongEnd = $songEnd; FadeAt = $fadeAt; SilenceAt = $silenceAt; PauseAt = $pauseAt; Faded = $false; Done = $false; How = ''; UseChange = $useChange }
                Write-DjLog ("  split ({4}): music fades to silence {0}-{1}, pauses at {5} (song end est {2}, lead-in end est {3})" -f $fadeAt.ToString('HH:mm:ss.fff'), $silenceAt.ToString('HH:mm:ss.fff'), $songEnd.ToString('HH:mm:ss.fff'), $leadEnd.ToString('HH:mm:ss.fff'), $spMode, $pauseAt.ToString('HH:mm:ss.fff'))
            }
            $tick = { param($pos) Invoke-SpotTick -Pos $pos }
            $script:LastClipResult = $null
            if ($null -ne $script:FxReact) { $script:FxReact.IsReaction = ($i -eq ($count - 1) -and [bool](Get-Prop $plan 'FxReaction' $false)) }
            Play-ClipPlayer -Clip $clip -Volume $voiceVol -OnTick $tick -NoTail:($i -lt ($count - 1))
            $script:RecentFiles = @($script:RecentFiles + $clip.Path | Select-Object -Last 4)
            $cres = $script:LastClipResult
            if ($null -ne $cres -and -not $cres.Ok) {
                # The old code logged played=True here whatever happened; a silent or cut-short clip is not "played".
                $clipFail = $true
                Write-DjLog ("  WARNING: {0} is NOT counted as played ({1})." -f $clip.Name, $cres.Why)
            } else {
                $played = $true
            }
        }
        if ($clipFail) { $played = $false }
        $script:SpotTickOpener = $false
        if ($null -ne $script:Opener) {
            if (-not $script:Opener.Skipped) { Write-DjLog "  opener: the clip ended before the planned Next (check the clip length)." }
            if (-not $script:Opener.Restored) { Restore-OpenerVolume -Why 'clip ended first' }
            $openerRestored = [bool]$script:Opener.Restored
        }
        if ($bedOn -and -not $how) { Stop-UpdateBed -Why $(if ($null -ne $plan -and $plan.Action -eq 'encore') { 'encore done' } else { 'board finished' }); $bedOn = $false }
        $script:SpotTickBed = $false

        $holdDuck = [bool](Get-Prop $plan 'HoldDuck' $false)
        if ($holdDuck -and -not $how) {
            Write-DjLog ("  music stays ducked at {0:n0}% after this spot (the pause for the sign-off follows)." -f (100.0 * $duckLevel))
        }
        if (-not $holdDuck -and -not $script:IsDryRun -and $script:Running -and $script:VolumeHeld -and -not $how -and -not $openerRestored) {
            # Duck mode, still playing: short tail, then fade back up.
            if ([int]$script:Config.TailMs -gt 0) { Start-Sleep -Milliseconds ([int]$script:Config.TailMs) }
            if ($script:Running) {
                Invoke-VolumeFade -FromFactor $duckLevel -TargetFactor 1.0 -Ms ([int]$script:Config.FadeUpMs) -Label 'up to original'
            }
        }
    } catch {
        Write-DjLog ("Spot playback failed: {0}" -f $_.Exception.Message)
    } finally {
        $script:SpotTickBed = $false
        $script:SpotTickOpener = $false
        if ($null -ne $script:SplitPending -and $script:SplitPending.Done -and -not $how) { $how = [string]$script:SplitPending.How }
        $script:SplitPending = $null
        # Split/live boards (dry run 5, Jeff t193u): crossfade the bed out while the music fades back in.
        # Otherwise the bed is gone BEFORE Apple Music resumes (the bed never overlaps music at full level).
        $isSplitBoard = ($null -ne $plan -and [bool]$plan.Split)
        $bedCrossfade = ($null -ne $script:Bed -and [bool]$how -and $script:Running -and -not $script:IsDryRun -and $isSplitBoard)
        $fxKeepBed = ($null -ne $script:FxReact -and [bool]$script:FxReact.Started)   # Jeff t349u: the goodbye bed carries on under the sign-off
        if ($isSplitBoard -and -not $script:IsDryRun) {
            $rs = $null; try { $rs = Get-BrowserMediaSession } catch { }
            Write-DjLog ("  board end: RESUME decision: resume handle '{0}', music state '{1}', bed crossfade={2}" -f $how, $(if ($null -ne $rs) { [string]$rs.Status } else { 'no session' }), $bedCrossfade)
            if (-not $how -and $null -ne $rs -and [string]$rs.Status -eq 'Paused') {
                Write-DjLog "  board end: music is Paused but no resume handle was recorded; resuming it now."
                $how = 'session'
                $bedCrossfade = ($null -ne $script:Bed -and $script:Running)
            }
        }
        if (-not $bedCrossfade -and -not $fxKeepBed) { try { Stop-UpdateBed -Why $(if ($null -ne $plan -and $plan.Action -eq 'encore') { 'encore done' } else { 'before resume' }) } catch { } }
        foreach ($c in $opened) { Close-ClipPlayer $c }
        $script:Opener = $null
        # Always restore music and the original per-app volume, even on error or quit.
        if ($bedCrossfade) {
            try { Invoke-BedMusicCrossfade -How $how } catch { Write-DjLog ("  bed/music crossfade failed: {0}" -f $_.Exception.Message); try { Stop-UpdateBed -Why 'crossfade error' } catch { } }
        } elseif ($how) {
            if ($script:VolumeHeld) {
                try { [DjBrowserVolume]::SetRelative([float]0.0) } catch { }
            }
            try { Resume-BrowserMusic -How $how } catch { Write-DjLog ("Resume failed: {0}" -f $_.Exception.Message); Send-MediaPlayPause }
            if ($script:VolumeHeld -and $script:Running) {
                try {
                    Invoke-VolumeFade -FromFactor 0.0 -TargetFactor 1.0 -Ms ([int]$script:Config.PauseFadeInMs) -Label 'in after resume'
                } catch {
                    Write-DjLog ("  fade-in after resume failed: {0}" -f $_.Exception.Message)
                }
            }
        }
        if ($fxKeepBed) { }   # Jeff t349u: keep the held volume (Santa Baby faded to 0 / paused) for the sign-off crossfades
        elseif ($script:VolumeHeld -and -not ([bool](Get-Prop $plan 'HoldDuck' $false) -and -not $how)) { Restore-BrowserVolume }
        Stop-SpotWatch
    }
    Write-Telemetry -Kind 'spot_end' -Slot ([string]$(if ($plan.LiveSlot) { $plan.LiveSlot } elseif ($plan.CannedId -and -not $isStinger) { $plan.CannedId } else { '' })) -Detail (Limit-Text ("{0}: {1}; played={2}{3}" -f $spotKind, $plan.Label, $played, $(if (@($script:SpotClipLog).Count -gt 0) { '; clips=[' + (Get-ClipLogSummary) + ']' } else { '' })) 990)
    $script:LastSpotEndAt = Get-Date
    if ($isStinger) {
        # Stingers ride between songs: no cadence reset, not counted as a spot.
        Set-Consumed $plan.CannedId
        $script:State.last_played = [string]$plan.CannedId
        Save-State
        Test-StopAfterLast
        return
    }
    # Apply even on a playback error, so a broken file is not retried forever.
    $prevLastPlayed = [string]$script:State.last_played
    try { Apply-SpotPlan $plan } catch { Write-DjLog ("State update failed: {0}" -f $_.Exception.Message) }
    if ($breakInBingo) {
        # Jeff t400u: a mid-song bingo does not sit between a pair (spot 14 -> S-JB) and does not move the gap rule or the pinned breaks.
        $script:State.last_played = $prevLastPlayed
    }
    $script:State.spots_played = [int]$script:State.spots_played + 1
    Save-State
    if (-not $breakInBingo) { Reset-Gap }
    if (-not $played) { Write-DjLog "  (spot did not play cleanly; moving on)" }
    if ($plan.IsFinale) {
        Write-DjLog "Finale done. Autopilot stopping; the music keeps playing."
        $script:Running = $false
    } elseif ($plan.Action -eq 'gameover') {
        Write-DjLog "3rd bingo done (prefix + tail). Next: jump to the awards song; the Santa cue waits for 1:09 of Santa Baby."
    } elseif ($plan.Action -eq 'closing') {
        Write-DjLog "Sincere sign-off done. Next: advance to Silent Night (muted) and resume."
    } elseif ([bool]$plan.ChainNext -and $script:Running) {
        # Spot 10 guarantee (Jeff t279u): the 1st-bingo clip follows right away, then the normal 1st-bingo flow.
        Invoke-Spot -Reason '1st bingo, right after the guaranteed spot' -BreakIn:$BreakIn
    } else {
        Test-StopAfterLast
    }
}

function Test-StopAfterLast {
    # Dry run (stop_after_last_item): stop only when every list item (SN included) is done AND every stinger has
    # played or been passed (Jeff pt277u), so a pinned stinger after the last spot still fires.
    if (-not $script:StopAfterLastItem -or -not $script:Running) { return }
    # Jeff t346u: in the dry-run finale test every list item is skipped, so this would stop the autopilot right after the
    # Santa cue spot. The finale test ends only after the encore (Invoke-Encore).
    if ($script:DryRunFinaleMode) { return }
    # Jeff t357u: once the 3rd bingo has played, the run goes on through the pair catch-up (if owed), the awards jump and the finale;
    # the autopilot stops after the encore, as on the night.
    if ($script:Awards.Enabled -and $script:GameOverDone -and -not $script:EncoreDone) { return }
    if ($null -ne (Get-FirstUnconsumed)) { return }
    foreach ($it in @($script:Show)) { if ($it.Kind -eq 'sn' -and -not (Test-Consumed $it.Id)) { return } }
    $curSlot = 0
    try { if ($null -ne $script:Track -and $script:Track.Title) { $curSlot = Get-TrackSlot -Title ([string]$script:Track.Title) -Artist ([string]$script:Track.Artist) } } catch { }
    foreach ($st in @($script:Stingers)) {
        if (-not $st.Id -or (Test-Consumed ('stinger:' + $st.Id))) { continue }
        $from = Get-TrackSlot -Title ([string](Get-Prop $st.Track 'title' '')) -Artist ([string](Get-Prop $st.Track 'artist' ''))
        if ($from -gt 0 -and $curSlot -gt $from) { continue }   # its song is behind us: passed
        if ($from -le 0) { continue }                            # unknown song: cannot wait for it
        return                                                   # still ahead (or playing now): wait for it
    }
    Write-DjLog ("Run of show complete ({0} spot(s) played; every item and stinger played or passed). Autopilot stopping; the music keeps playing." -f $script:State.spots_played)
    $script:Running = $false
}

function Get-MissedStandIn {
    # Jeff t349u/t352u: next recorded missed-update stand-in in rotation order from missed_update_standins (1-3-2-1, Jeff t355u), skipping files that do not exist yet.
    # Never repeats the previous stand-in back to back when another recorded one exists. Returns $null when none exists.
    $list = @($script:MissedStandIns)
    $n = $list.Count
    if ($n -eq 0) { return $null }
    $avail = @()
    for ($i = 0; $i -lt $n; $i++) { if (Get-CannedPath $list[$i] '') { $avail += $i } }
    if ($avail.Count -eq 0) { return $null }
    $start = [int](Get-Prop $script:State 'missed_next' 0)
    if ($start -lt 0 -or $start -ge $n) { $start = 0 }
    $last = [string](Get-Prop $script:State 'missed_last' '')
    $pick = -1
    for ($k = 0; $k -lt $n; $k++) {
        $i = ($start + $k) % $n
        if ($avail -notcontains $i) { continue }
        if ($avail.Count -gt 1 -and $list[$i] -eq $last) { continue }
        $pick = $i; break
    }
    if ($pick -lt 0) { $pick = $avail[0] }
    return @{ Index = $pick; Rel = $list[$pick]; Path = (Get-CannedPath $list[$pick] ''); Count = $avail.Count; Next = (($pick + 1) % $n) }
}

function Use-MissedStandIn {
    param($Pick)
    $script:State.missed_next = [int]$Pick.Next
    $script:State.missed_last = [string]$Pick.Rel
    Save-State
}

function Test-MissedStandInPath {
    # Night list: always. Dry-run list: only with "DryRunSimulateMissed": true (otherwise the generic dry-run clip).
    $rosName = [IO.Path]::GetFileName([string]$script:Config.RunOfShowPath)
    if ($rosName -like 'run-of-show.dryrun*.json') { return [bool]$script:Config.DryRunSimulateMissed }
    return $true
}

function Get-GuaranteePlan {
    # Spot 10 guarantee (Jeff t279u, docs/run-of-show.md): when the 1st-bingo clip (first podium jump-in, slot 'next')
    # is about to play and an item marked before_first_bingo has not played, play that item (ducked) first and chain
    # the bingo clip right after it. Once per night (the item is consumed).
    param($Live)
    if ($null -eq $Live -or $Live.Slot -ne 'next') { return $null }
    foreach ($n in @($script:State.played_live)) { if (([string]$n).StartsWith('next-')) { return $null } }   # not the 1st bingo
    foreach ($it in @($script:Show)) {
        if (-not $it.BeforeFirstBingo -or (Test-Consumed $it.Id) -or $it.Kind -ne 'canned') { continue }
        $p = Get-CannedPath $it.File $it.Fallback
        if (-not $p) { continue }
        Write-DjLog ("1ST BINGO before spot {0}: playing spot {0} (ducked) first, then the 1st-bingo clip {1}." -f $it.Id, $Live.Name)
        $plan = New-Plan -Files @($p) -Label ("spot {0} ({1}), guaranteed before the 1st bingo" -f $it.Id, [IO.Path]::GetFileName($p)) -Action 'canned'
        $plan.CannedId = $it.Id
        $plan.Mode = 'duck'
        $plan.ChainNext = $true
        return $plan
    }
    return $null
}

function Get-ItemPinSlot {
    # Playlist slot an item is pinned to (the FROM song of its first-seen break, or its opener/SN song); 0 = unknown.
    param($It)
    $songs = @()
    if ($null -ne $It.Song) { $songs += $It.Song }
    if ($null -ne $It.Trigger) { $songs += $It.Trigger }
    foreach ($b in @($It.Breaks)) { $songs += $b.From }
    $best = 0
    foreach ($sg in $songs) {
        $sl = Get-TrackSlot -Title ([string](Get-Prop $sg 'title' '')) -Artist ([string](Get-Prop $sg 'artist' ''))
        if ($sl -gt 0 -and ($best -eq 0 -or $sl -lt $best)) { $best = $sl }
    }
    return $best
}

function Initialize-StartSong {
    # DryRunStartTitle / DryRunStartArtist (Jeff t282u): resolve the start song in the track table (case-insensitive
    # substring on title AND artist, exactly one match), then skip every item and stinger pinned before it (logged).
    # Returns $true when the run can go on (no start song, or a unique match); $false on no/ambiguous match.
    $t = ([string]$script:Config.DryRunStartTitle).Trim(); $a = ([string]$script:Config.DryRunStartArtist).Trim()
    if (-not $t -and -not $a) { return $true }
    $nt = $t.ToLowerInvariant(); $na = $a.ToLowerInvariant()
    $tracks = @()
    try { $tracks = @(((Get-Content -LiteralPath ([string]$script:Config.TrackDurationsPath) -Raw -Encoding UTF8) | ConvertFrom-Json).tracks) } catch { }
    $hits = @(); $near = @()
    foreach ($tr in $tracks) {
        $tt = @(@([string](Get-Prop $tr 'title' ''), [string](Get-Prop $tr 'catalog_title' '')) | Where-Object { $_ })
        $aa = @(@([string](Get-Prop $tr 'artist' ''), [string](Get-Prop $tr 'catalog_artist' '')) | Where-Object { $_ })
        if (-not $tt.Count) { $tt = @('?') }; if (-not $aa.Count) { $aa = @('?') }
        $tOk = (-not $nt) -or @($tt | Where-Object { $_.ToLowerInvariant().Contains($nt) }).Count -gt 0
        $aOk = (-not $na) -or @($aa | Where-Object { $_.ToLowerInvariant().Contains($na) }).Count -gt 0
        $label = ("slot {0}: {1} -- {2}" -f (Get-Prop $tr 'slot' 0), $tt[0], $aa[0])
        if ($tOk -and $aOk) { $hits += New-Object psobject -Property @{ Slot = [int](Get-Prop $tr 'slot' 0); Label = $label } }
        else {
            $words = @(($nt + ' ' + $na).Split(' ', [StringSplitOptions]::RemoveEmptyEntries) | Where-Object { $_.Length -ge 3 })
            $score = @($words | Where-Object { ($tt + $aa -join ' ').ToLowerInvariant().Contains($_) }).Count
            if ($score -gt 0) { $near += New-Object psobject -Property @{ Score = $score; Label = $label } }
        }
    }
    if ($hits.Count -ne 1) {
        $why = $(if ($hits.Count -eq 0) { 'NO track matches' } else { ("{0} tracks match (ambiguous)" -f $hits.Count) })
        Write-DjLog ("START SONG ERROR: DryRunStartTitle '{0}' / DryRunStartArtist '{1}': {2}. Not guessing; fix helper\config.dryrun.json. The autopilot will not start." -f $t, $a, $why)
        $list = @(if ($hits.Count -gt 1) { @($hits | ForEach-Object { $_.Label }) } else { @($near | Sort-Object Score -Descending | Select-Object -First 5 | ForEach-Object { $_.Label }) })
        if ($list.Count) { Write-DjLog '  closest matches:'; foreach ($l in $list) { Write-DjLog ('    ' + $l) } } else { Write-DjLog '  (no close matches in track-durations.json)' }
        return $false
    }
    $h = $hits[0]
    $script:StartJump = New-Object psobject -Property @{ Slot = $h.Slot; Label = $h.Label; Done = $false }
    Write-DjLog ("START SONG: {0}. Apple Music will be jumped there (Next presses) once it plays; items pinned before it are skipped." -f $h.Label)
    foreach ($it in @($script:Show)) {
        if (Test-Consumed $it.Id) { continue }
        $ps = Get-ItemPinSlot $it
        $skip = ($ps -gt 0 -and $ps -lt $h.Slot)
        if (-not $skip -and $null -ne $it.Trigger -and $ps -gt 0 -and $ps -lt $h.Slot) { $skip = $true }
        if ($skip) {
            $why = $(if ($it.BeforeFirstBingo) { ' (spot 10 guarantee: treated as already played)' } else { '' })
            Write-DjLog ("  skipped (pinned before the start song, slot {0}): {1}{2}" -f $ps, $it.Id, $why); Set-Consumed $it.Id
        }
    }
    foreach ($st in @($script:Stingers)) {
        if (-not $st.Id -or (Test-Consumed ('stinger:' + $st.Id))) { continue }
        $fs = Get-TrackSlot -Title ([string](Get-Prop $st.Track 'title' '')) -Artist ([string](Get-Prop $st.Track 'artist' ''))
        if ($fs -gt 0 -and $fs -lt $h.Slot) { Write-DjLog ("  skipped (pinned before the start song, slot {0}): stinger {1}" -f $fs, $st.Id); Set-Consumed ('stinger:' + $st.Id) }
    }
    Save-State
    return $true
}


# ---- Paced multi-track jumps (Jeff pt408u, Dec 16 rehearsal) --------------------------------------------------
# Browser Apple Music cannot always keep up with fast Next presses: a press sent too soon after the previous one is
# swallowed. The old jumps pressed again as soon as the title changed (about every 0.6-0.8 s), counted presses against
# a hard cap (jump_max_skips 40 / StartJumpMaxSkips 60) and gave up on the first press with no title change.
# Now every jump: (1) leaves at least skip_min_interval_seconds between Next presses; (2) after a press waits for the
# now-playing title to change (up to skip_change_timeout_seconds) before pressing again; (3) if the title did not
# change, presses again (retry) instead of giving up, up to skip_max_retries_per_track presses in a row with no change;
# (4) stops only on a ceiling of CONFIRMED track advances (titles that really changed) or an overall time budget
# (skip_budget_base_seconds + skip_budget_per_track_seconds x tracks still to go). Settings: run-of-show "skip_jumps".
function Get-SkipTune {
    if ($null -ne $script:SkipTune) { return $script:SkipTune }
    return @{ MinInterval = 1.5; ChangeTimeout = 6.0; MaxRetries = 3; MaxAdvances = 60; BudgetBase = 20.0; BudgetPerTrack = 8.0; ClosingBudgetMax = 30.0 }
}

function Get-SkipBudgetSeconds {
    param([int]$Tracks, [switch]$Closing)
    $t = Get-SkipTune
    $n = [Math]::Max(1, $Tracks)
    $b = [double]$t.BudgetBase + [double]$t.BudgetPerTrack * $n
    if ($Closing -and [double]$t.ClosingBudgetMax -gt 0) { $b = [Math]::Min($b, [double]$t.ClosingBudgetMax) }
    return $b
}

function Get-SkipTracksToGo {
    # Playlist distance from the snapshot to the target slot (0 when unknown).
    param($Snap, [int]$TargetSlot)
    if ($null -eq $Snap -or $TargetSlot -le 0) { return 0 }
    $cur = Get-TrackSlot -Title ([string]$Snap.Title) -Artist ([string]$Snap.Artist)
    if ($cur -le 0 -or $TargetSlot -le $cur) { return 0 }
    return ($TargetSlot - $cur)
}

function Wait-SkipInterval {
    # Do not press Next sooner than MinInterval after the previous press.
    param($LastPressAt)
    if ($null -eq $LastPressAt) { return }
    $min = [double](Get-SkipTune).MinInterval
    $guard = 0
    while ($script:Running -and $guard -lt 400) {
        $el = ((Get-Date) - [datetime]$LastPressAt).TotalSeconds
        if ($el -ge $min) { return }
        $guard++
        $ms = [int][Math]::Ceiling(($min - $el) * 1000.0)
        if ($ms -lt 20) { $ms = 20 }
        if ($ms -gt 250) { $ms = 250 }
        Start-Sleep -Milliseconds $ms
    }
}

function Wait-SkipTrackChange {
    # Wait up to the change timeout for the now-playing title|artist to differ from Key. Returns the new snapshot or $null.
    param([string]$Key)
    $timeout = [double](Get-SkipTune).ChangeTimeout
    $t0 = Get-Date
    $tries = 0
    $maxTries = [int]([Math]::Ceiling($timeout / 0.1) + 20)
    while ($script:Running -and $tries -lt $maxTries -and ((Get-Date) - $t0).TotalSeconds -lt $timeout) {
        $tries++
        Start-Sleep -Milliseconds 100
        $s2 = $null
        try { $s2 = Get-SessionSnapshot } catch { $s2 = $null }
        if ($null -ne $s2 -and $s2.Key -and [string]$s2.Key -ne $Key) { return $s2 }
    }
    return $null
}

function Test-SkipLimit {
    # $true when the jump must stop: confirmed advances at the ceiling, or the time budget is used up.
    param([string]$Tag, [int]$Advances, [int]$MaxAdvances, [datetime]$Deadline, [int]$Presses)
    if ($Advances -ge $MaxAdvances) { Write-DjLog ("{0}: confirmed-advance ceiling ({1}) reached after {2} Next press(es); stopping the jump." -f $Tag, $MaxAdvances, $Presses); return $true }
    if ((Get-Date) -ge $Deadline) { Write-DjLog ("{0}: time budget used up after {1} confirmed track change(s) and {2} Next press(es); stopping the jump." -f $Tag, $Advances, $Presses); return $true }
    return $false
}
# ---------------------------------------------------------------------------------------------------------------

function Invoke-StartJump {
    # Press Next until the start song plays (title change each time; capped). Runs once, when music first plays.
    param($Snap)
    $j = $script:StartJump
    $j.Done = $true
    $cur = Get-TrackSlot -Title $Snap.Title -Artist $Snap.Artist
    if ($cur -eq $j.Slot) { Write-DjLog ("START SONG: already on {0}." -f $j.Label); return }
    if ($cur -gt $j.Slot) { Write-DjLog ("START SONG: Apple Music is already past {0} (now slot {1}); not jumping back. Start the playlist earlier." -f $j.Label, $cur); return }
    Write-DjLog ("START SONG: jumping from slot {0} to {1} with Next presses." -f $cur, $j.Label)
    $key = [string]$Snap.Key
    $tune = Get-SkipTune
    $toGo = [Math]::Max(1, $j.Slot - [Math]::Max(0, $cur))
    $maxAdv = [Math]::Max([int]$tune.MaxAdvances, [int]$script:Config.StartJumpMaxSkips)
    $deadline = (Get-Date).AddSeconds((Get-SkipBudgetSeconds -Tracks $toGo))
    Write-DjLog ("START SONG: {0} track(s) to go; at least {1:n1} s between Next presses, confirmed-advance ceiling {2}, time budget {3:n0} s." -f $toGo, [double]$tune.MinInterval, $maxAdv, (Get-SkipBudgetSeconds -Tracks $toGo))
    $adv = 0; $presses = 0; $misses = 0; $lastPress = $null
    while ($script:Running) {
        if (Test-SkipLimit -Tag 'START SONG' -Advances $adv -MaxAdvances $maxAdv -Deadline $deadline -Presses $presses) { break }
        Wait-SkipInterval -LastPressAt $lastPress
        [void](Skip-BrowserTrack)
        $lastPress = Get-Date; $presses++
        $s2 = Wait-SkipTrackChange -Key $key
        if ($null -eq $s2) {
            $misses++
            if ($misses -gt [int]$tune.MaxRetries) { Write-DjLog ("START SONG: no title change after {0} Next press(es) in a row; giving up the jump (run continues from here)." -f $misses); return }
            Write-DjLog ("START SONG: no title change {0:n1} s after Next (press swallowed?); pressing again ({1}/{2})." -f [double]$tune.ChangeTimeout, $misses, [int]$tune.MaxRetries)
            continue
        }
        $misses = 0; $adv++
        $key = [string]$s2.Key
        $sl = Get-TrackSlot -Title $s2.Title -Artist $s2.Artist
        if ($sl -ge $j.Slot) { Write-DjLog ("START SONG: reached slot {0} ({1} -- {2}) after {3} Next press(es), {4} confirmed track change(s)." -f $sl, $s2.Title, $s2.Artist, $presses, $adv); return }
    }
    Write-DjLog "START SONG: jump stopped before the start song; run continues from here."
}
function Get-SnSkipLead { param($Item) if ($null -ne $Item -and $null -ne $Item.SkipLead) { return [double]$Item.SkipLead }; return [double]$script:Config.SkipLeadSeconds }

function Get-PendingSn {
    # The SN item when it can still fire: not played, no finale, and the playing song is in the build stage.
    if ((Test-FinalActive) -or [bool]$script:State.finale_done) { return $null }
    foreach ($it in @($script:Show)) { if ($it.Kind -eq 'sn' -and -not (Test-Consumed $it.Id)) { return $it } }
    return $null
}

function Test-SnSong {
    # Stage guard: Nat King Cole's Silent Night only (title AND artist), and only in the build stage (slot <= SnMaxSlot).
    # Josh Garrels' Silent Night (closing set, sign-off) never matches: wrong artist, and its slot is past the guard.
    param($Item, $Snap)
    if ($null -eq $Item -or $null -eq $Snap -or -not $Snap.Title) { return $false }
    if (-not (Test-TrackMatch -Snap $Snap -Trigger $Item.Song)) { return $false }
    if ((ConvertTo-MatchKey $Snap.Artist).Contains('garrels')) { return $false }
    $slot = Get-TrackSlot -Title $Snap.Title -Artist $Snap.Artist
    if ($slot -gt [int]$script:Config.SnMaxSlot) { return $false }
    return $true
}

function Write-SnBedLevel {
    # Jeff pt286u: log the bed's level so a desk run shows whether the bed is audible (throttled to ~0.5 s).
    param([string]$Where)
    $bed = $script:Bed
    if ($null -eq $bed) { if ($Where -notlike 'SN hold') { Write-DjLog ("  SN BED [{0}]: no bed running" -f $Where) }; return }
    $now = Get-Date
    if ($Where -eq 'SN hold' -and $null -ne $script:SnBedLogAt -and ($now - $script:SnBedLogAt).TotalMilliseconds -lt 500) { return }
    $script:SnBedLogAt = $now
    $tgt = [double]$bed.Target
    $lv = 0.0; try { $lv = [double]$bed.Active.Volume } catch { }
    Write-DjLog ("  SN BED [{0}]: level {1:n3} = {2:n0}% of the paused-board bed level {3:n3}" -f $Where, $lv, $(if ($tgt -gt 0) { 100.0 * $lv / $tgt } else { 0 }), $tgt)
}

function Wait-SnUntil {
    param([datetime]$At)
    while ($script:Running -and (Get-Date) -lt $At) { Update-UpdateBed; Start-Sleep -Milliseconds 20 }
}

function Invoke-SnCrossIn {
    # Silent Night comes back in (Jeff t284u): the music fades 0 -> duck while the bed fades out, together.
    $fadeMs = [int][Math]::Max(1, [Math]::Max([int]$script:Config.SnResumeFadeMs, [int]$script:Config.SnBedFadeOutMs))
    $duck = [double]$script:Config.DuckLevel
    $bed = $script:Bed
    Write-DjLog ("  SN back in: music 0 -> {0:n2} over {1} ms, bed out over {2} ms" -f $duck, [int]$script:Config.SnResumeFadeMs, [int]$script:Config.SnBedFadeOutMs)
    $t0 = Get-Date
    while ($script:Running) {
        $ms = ((Get-Date) - $t0).TotalMilliseconds
        if ($script:VolumeHeld) {
            $u = [Math]::Min(1.0, $ms / [Math]::Max(1.0, [double]$script:Config.SnResumeFadeMs)); $e = $u * $u * (3.0 - 2.0 * $u)
            try { [DjBrowserVolume]::SetRelative([float]($duck * $e)) } catch { }
        }
        if ($null -ne $bed) { $bed.OutGain = [Math]::Max(0.0, 1.0 - $ms / [Math]::Max(1.0, [double]$script:Config.SnBedFadeOutMs)) }
        Update-UpdateBed
        if ($ms -ge $fadeMs) { break }
        Start-Sleep -Milliseconds 40
    }
    if ($script:VolumeHeld) { Invoke-VolumeFade -FromFactor $duck -TargetFactor $duck -Ms 0 -Label 'SN level' }
    $fo = $script:Config.UpdateBedFadeOutMs; $script:Config.UpdateBedFadeOutMs = 0
    try { Stop-UpdateBed -Why 'faded out as Silent Night came back' } finally { $script:Config.UpdateBedFadeOutMs = $fo }
}

function Invoke-SnTick {
    # Phase machine, driven by the voice clips' ticks and the wall clock (never by the late song-change detection).
    param([double]$ClipPos)
    $p = $script:SnPlan
    if ($null -eq $p -or -not $script:Running) { return }
    $now = Get-Date
    $dry = $script:IsDryRun
    if ($p.Clip -eq 'A') {
        if ($p.Phase -eq 0 -and $now -ge $p.MuteAt) {
            $p.Phase = 1
            if ($dry) { Write-DjLog "  DRY RUN: would fade Grinch to silence and pause (hold Silent Night)." }
            else {
                if ($script:VolumeHeld) { Invoke-VolumeFade -FromFactor ([double]$script:Config.DuckLevel) -TargetFactor 0.0 -Ms ([int]$script:Config.SnMuteFadeMs) -Label 'SN hold: Grinch to silence' }
                $p.How = Pause-BrowserMusic
            }
            $p.PausedAt = Get-Date
            $tail = [Math]::Max(0.0, ($p.GrinchEnd - $p.PausedAt).TotalSeconds)
            $p.ResumeAt = $p.AStart.AddSeconds([double]$script:Config.SnASpeechEndSeconds - [double]$script:Config.SnAOutAtSongSeconds - $tail - [double]$script:Config.SnResumeLatencyMs / 1000.0)
            $p.HoldTail = $tail
            Write-SnBedLevel 'SN hold (music paused)'
            Write-DjLog ("  SN HOLD: paused at {0:n2}s before the Grinch end (SN-A at {1:n2}s); resume planned {2:n2}s after the Grinch end" -f $tail, $ClipPos, ($p.ResumeAt - $p.GrinchEnd).TotalSeconds)
        }
        if ($p.Phase -eq 1) { Write-SnBedLevel 'SN hold' }
        if ($p.Phase -eq 1 -and $now -ge $p.ResumeAt) {
            $p.Phase = 2
            if (-not $dry) { try { Resume-BrowserMusic -How $p.How } catch { Write-DjLog ("Resume failed: {0}" -f $_.Exception.Message); Send-MediaPlayPause } }
            $p.ResumedAt = Get-Date
            $p.SnStart = $p.ResumedAt.AddSeconds($p.HoldTail + [double]$script:Config.SnResumeLatencyMs / 1000.0)
            Write-DjLog ("  SN RESUME at {0:n2}s after the Grinch end (SN-A {1:n2}s); Silent Night starts audibly {2:n2}s after the Grinch end (hold {2:n2}s)" -f ($p.ResumedAt - $p.GrinchEnd).TotalSeconds, $ClipPos, ($p.SnStart - $p.GrinchEnd).TotalSeconds)
        }
        if ($p.Phase -eq 2 -and $now -ge $p.SnStart) {
            $p.Phase = 3
            if (-not $dry) { Invoke-SnCrossIn }
            Write-DjLog ("  SN-A speech will end at SN +{0:n2}s (target {1:n1}s)" -f ([double]$script:Config.SnASpeechEndSeconds - ($p.SnStart - $p.AStart).TotalSeconds), [double]$script:Config.SnAOutAtSongSeconds)
        }
        if ($p.Phase -eq 3 -and $now -ge $p.SnStart.AddSeconds([double]$script:Config.SnAOutAtSongSeconds)) {
            $p.Phase = 4
            if ($script:VolumeHeld -and -not $dry) { Invoke-VolumeFade -FromFactor ([double]$script:Config.DuckLevel) -TargetFactor 1.0 -Ms ([int]$script:Config.FadeUpMs) -Label 'SN-A out, Silent Night up' }
        }
        return
    }
    # SN-B
    if ($p.Phase -eq 0 -and $ClipPos -ge $p.ScratchOffset) {
        $p.Phase = 1
        $p.CutAt = $now
        if (-not $dry) {
            if ($script:VolumeHeld) { Invoke-VolumeFade -FromFactor ([double]$script:Config.DuckLevel) -TargetFactor 0.0 -Ms 0 -Label 'SN CUT at the scratch (no fade)' }
            $null = Start-UpdateBed -UnderMusic; $script:SpotTickBed = $true
        }
        Write-SnBedLevel 'SN-B bed start'
        Write-DjLog ("  SN CUT: Silent Night cut at the scratch onset, SN +{0:n2}s (target {1:n1}s); bed under SN-B" -f ($now - $p.SnStart).TotalSeconds, [double]$script:Config.SnScratchAtSeconds)
    }
    if ($p.Phase -eq 1 -and $ClipPos -ge $p.SkipAtClip) {
        $p.Phase = 2
        $p.SkipAt = $now
        if ($dry) { Write-DjLog "  DRY RUN: SN would press Next now." } else { $null = Skip-BrowserTrack }
        Write-DjLog ("  SN SKIP: Next pressed at SN-B {0:n2}s (last word {1:n2}s - lead {2:n1}s)" -f $ClipPos, $p.LastWord, $p.Lead)
    }
    if ($p.Phase -eq 2 -and -not $dry -and ($null -eq $p.LastPoll -or ($now - $p.LastPoll).TotalMilliseconds -ge 120)) {
        $p.LastPoll = $now
        $s2 = $null; try { $s2 = Get-SessionSnapshot } catch { }
        if ($null -ne $s2 -and $s2.Key -and $s2.Key -ne $p.FromKey -and $s2.Title) { Invoke-SnHardCut -Title $s2.Title -ClipPos $ClipPos }
    }
}

function Invoke-SnHardCut {
    # New song detected: SN-B and the bed stop at once, the music volume comes back at once.
    param([string]$Title, [double]$ClipPos)
    $p = $script:SnPlan
    if ($null -eq $p -or $p.Phase -ge 3) { return }
    $p.Phase = 3
    $p.HardCutAt = Get-Date
    $script:ClipAbort = $true
    $fo = $script:Config.UpdateBedFadeOutMs; $script:Config.UpdateBedFadeOutMs = 0
    try { Stop-UpdateBed -Why 'hard cut: next song detected' } catch { } finally { $script:Config.UpdateBedFadeOutMs = $fo }
    if ($script:VolumeHeld) { try { Invoke-VolumeFade -FromFactor 0.0 -TargetFactor 1.0 -Ms 0 -Label 'SN hard cut: music restored' } catch { } }
    Write-DjLog ("  SN HARD CUT: '{0}' detected {1:n2}s after Next; SN-B cut at {2:n2}s, bed off, music restored at once" -f $Title, ($p.HardCutAt - $p.SkipAt).TotalSeconds, $ClipPos)
}

function Invoke-SnSequence {
    # Jeff t284u: SN-A comes in SnAEarlySeconds before the Grinch ends over the update bed (the Grinch ducked); Silent Night is
    # held (muted+paused at its start) so SN-A's speech ends at SN +SnAOutAtSongSeconds; at SN +SnScratchAtSeconds the SN-B
    # scratch onset cuts the song (bed under SN-B); Next lands right after SN-B's last word; the new song's detection hard-cuts
    # SN-B and the bed. All times come from the wall clock / our own pause and resume, never from the late song-change detection.
    param($Item, [datetime]$GrinchEndAt)
    Set-Consumed $Item.Id; Save-State
    $cfg = $script:Config
    $lead = Get-SnSkipLead $Item
    $duck = [double]$cfg.DuckLevel
    $aPath = Get-CannedPath $Item.SnA ''; $bPath = Get-CannedPath $Item.SnB ''
    $aVoiceAt = $GrinchEndAt.AddSeconds(-[double]$cfg.SnAEarlySeconds)
    $bedAt = $aVoiceAt.AddMilliseconds(-[double]$cfg.UpdateBedLeadMs)
    $duckAt = $bedAt.AddMilliseconds(-([double]$cfg.FadeDownMs + [double]$cfg.PreRollMs))
    Write-DjLog ("SN SEQUENCE: {0} ends in {1:n1}s (lag-corrected); SN-A voice {2:n1}s before the end, SN-A out at SN +{3:n1}s, scratch at SN +{4:n1}s, Next {5:n1}s before SN-B's last word" -f $script:CurrentTitle, ($GrinchEndAt - (Get-Date)).TotalSeconds, [double]$cfg.SnAEarlySeconds, [double]$cfg.SnAOutAtSongSeconds, [double]$cfg.SnScratchAtSeconds, $lead)
    Write-Telemetry -Kind 'spot_start' -Slot ([string]$Item.Id) -Detail ("SN sequence on {0}" -f $script:CurrentTitle)
    $a = $null; $b = $null
    $script:SnPlan = $null; $script:SpotTickSn = $false; $script:ClipAbort = $false
    Start-SpotWatch
    try {
        if ($aPath) { try { $a = Open-ClipPlayer -Path $aPath -Volume 0 } catch { Write-DjLog ("  SN-A could not open ({0})" -f $_.Exception.Message) } }
        if ($bPath) { try { $b = Open-ClipPlayer -Path $bPath -Volume 0 } catch { Write-DjLog ("  SN-B could not open ({0})" -f $_.Exception.Message) } }
        if ($null -eq $a -or $null -eq $b) { Write-DjLog "  SN-A/SN-B not both playable; the bit is skipped."; return }
        Wait-SnUntil $duckAt
        $held = $false
        if (-not $script:IsDryRun) { $held = Enter-BrowserVolume }
        if ($held) {
            Invoke-VolumeFade -FromFactor 1.0 -TargetFactor $duck -Ms ([int]$cfg.FadeDownMs) -Label ("Grinch down to {0:n0}% for SN-A" -f (100.0 * $duck))
            if ([int]$cfg.PreRollMs -gt 0) { Start-Sleep -Milliseconds ([int]$cfg.PreRollMs) }
        } elseif ($script:IsDryRun) { Write-DjLog "  DRY RUN: would duck the Grinch for SN-A." }
        if ($script:IsDryRun) { Write-DjLog "  DRY RUN: would start the update bed under SN-A." }
        else { $null = Start-UpdateBed -UnderMusic; $script:SpotTickBed = $true; Write-DjLog ("  update bed ({0}) under SN-A at the Grinch's -{1:n1}s (fades in over {2} ms; level kept moving by the clip ticks)" -f $cfg.UpdateBedFile, ($GrinchEndAt - (Get-Date)).TotalSeconds, [int]$cfg.UpdateBedFadeInMs) }
        Wait-SnUntil $aVoiceAt
        $snap0 = $null; try { $snap0 = Get-SessionSnapshot } catch { }
        $plan = New-Object psobject -Property @{
            Clip = 'A'; Phase = 0; GrinchEnd = $GrinchEndAt; AStart = (Get-Date)
            MuteAt = $GrinchEndAt.AddSeconds(-[double]$cfg.SnHoldPauseLeadSeconds - [double]$cfg.SnMuteFadeMs / 1000.0)
            How = ''; PausedAt = $null; ResumeAt = $null; ResumedAt = $null; SnStart = $null; HoldTail = 0.0
            FromKey = $(if ($null -ne $snap0) { [string]$snap0.Key } else { '' })
            ScratchOffset = 0.0; SkipAtClip = 0.0; LastWord = 0.0; Lead = $lead; CutAt = $null; SkipAt = $null; HardCutAt = $null; LastPoll = $null
        }
        $script:SnPlan = $plan
        Write-DjLog ("  SN-A voice starts {0:n2}s before the Grinch end" -f ($GrinchEndAt - $plan.AStart).TotalSeconds)
        $script:SpotTickSn = $true
        $tick = { param($pos) Invoke-SpotTick -Pos $pos }
        Play-ClipPlayer -Clip $a -Volume ([double]$cfg.DuckVoiceVolume) -OnTick $tick
        $script:SpotTickSn = $false
        $script:RecentFiles = @($script:RecentFiles + $a.Path | Select-Object -Last 4)
        Write-DjLog ("  SN-A voice ended {0:n2}s after the Grinch end" -f ((Get-Date) - $GrinchEndAt).TotalSeconds)
        if ($plan.Phase -lt 2) {   # safety: SN-A ended before the hold finished; never leave Silent Night paused
            Write-DjLog "  SN-A ended before the planned resume; resuming Silent Night now."
            $plan.Phase = 1; $plan.ResumeAt = Get-Date; $script:SpotTickSn = $true; Invoke-SnTick -ClipPos 99.0; $script:SpotTickSn = $false
        }
        if ($plan.Phase -lt 4) { $plan.Phase = 3; $script:SpotTickSn = $true; Invoke-SnTick -ClipPos 99.0; $script:SpotTickSn = $false }
        if (-not $script:Running) { return }
        # SN-B: voice starts so its scratch onset lands on SN +SnScratchAtSeconds.
        $scr = [double]$cfg.SnBScratchOffsetSeconds
        $bStartAt = $plan.SnStart.AddSeconds([double]$cfg.SnScratchAtSeconds - $scr)
        $d = [double]$b.Duration.TotalSeconds
        $plan.Clip = 'B'; $plan.Phase = 0; $plan.ScratchOffset = $scr
        $plan.LastWord = [double]$cfg.SnBLastWordSeconds
        $plan.SkipAtClip = [Math]::Max(0.5, $plan.LastWord - $lead)
        Write-DjLog ("  SN-B: voice at SN +{0:n2}s so the scratch (file +{1:n2}s) lands at SN +{2:n1}s; D={3:n2}s from the file; Next at SN-B {4:n2}s" -f ($bStartAt - $plan.SnStart).TotalSeconds, $scr, [double]$cfg.SnScratchAtSeconds, $d, $plan.SkipAtClip)
        Wait-SnUntil $bStartAt.AddMilliseconds(-([double]$cfg.FadeDownMs + [double]$cfg.PreRollMs))
        if ($script:VolumeHeld -and -not $script:IsDryRun) {
            Invoke-VolumeFade -FromFactor 1.0 -TargetFactor $duck -Ms ([int]$cfg.FadeDownMs) -Label 'Silent Night down for SN-B'
        }
        Wait-SnUntil $bStartAt
        $snap1 = $null; try { $snap1 = Get-SessionSnapshot } catch { }
        if ($null -ne $snap1 -and $snap1.Key) { $plan.FromKey = [string]$snap1.Key }
        $script:SpotTickSn = $true
        Play-ClipPlayer -Clip $b -Volume ([double]$cfg.DuckVoiceVolume) -OnTick $tick
        $script:SpotTickSn = $false
        $script:RecentFiles = @($script:RecentFiles + $b.Path | Select-Object -Last 4)
        if ($plan.Phase -lt 2 -and -not $script:ClipAbort) { Write-DjLog "  SN-B ended before the planned Next; pressing Next now."; $script:SpotTickSn = $true; Invoke-SnTick -ClipPos 99.0; Invoke-SnTick -ClipPos 99.0; $script:SpotTickSn = $false }
        # Wait (bounded) for the new song to be detected, then hard-cut whatever is left.
        $until = (Get-Date).AddSeconds(4.0)
        while ($script:Running -and $plan.Phase -eq 2 -and (Get-Date) -lt $until) { $script:SpotTickSn = $true; Invoke-SnTick -ClipPos 99.0; $script:SpotTickSn = $false; Update-UpdateBed; Start-Sleep -Milliseconds 40 }
        if ($plan.Phase -lt 3) { Invoke-SnHardCut -Title '(no detection; timeout)' -ClipPos 99.0 }
    } catch {
        Write-DjLog ("SN sequence failed: {0}" -f $_.Exception.Message)
    } finally {
        $script:SpotTickSn = $false; $script:ClipAbort = $false
        $script:SpotTickBed = $false
        if ($null -ne $a) { Close-ClipPlayer $a }
        if ($null -ne $b) { Close-ClipPlayer $b }
        if ($null -ne $script:Bed) { $fo = $script:Config.UpdateBedFadeOutMs; $script:Config.UpdateBedFadeOutMs = 0; try { Stop-UpdateBed -Why 'SN sequence over' } catch { } finally { $script:Config.UpdateBedFadeOutMs = $fo } }
        # If Silent Night is still paused (something failed), bring it back rather than leave dead air.
        $pl = $script:SnPlan
        if ($null -ne $pl -and $pl.Clip -eq 'A' -and $pl.Phase -ge 1 -and $pl.Phase -lt 2 -and -not $script:IsDryRun) { try { Resume-BrowserMusic -How $pl.How } catch { } }
        if ($script:VolumeHeld) { Restore-BrowserVolume }   # never leave the volume down
        $script:SnPlan = $null
        Stop-SpotWatch
        Write-Telemetry -Kind 'spot_end' -Slot ([string]$Item.Id) -Detail 'SN sequence done'
    }
    Test-StopAfterLast
}

function Reset-Gap {
    $script:LastSpotAt = Get-Date
    $script:SongsSinceSpot = 0
    $script:DueSince = $null
    $script:PausedSince = $null
    $script:RecentBoundaryAt = $null
}

# ---------------------------------------------------------------------------
# Timing
# ---------------------------------------------------------------------------

function Get-GapMinutes {
    if ($null -eq $script:LastSpotAt) { return ((Get-Date) - $script:StartedAt).TotalMinutes }
    return ((Get-Date) - $script:LastSpotAt).TotalMinutes
}

function Test-SpotDue {
    # $AheadSeconds: evaluate the gap as it will be that many seconds from now (the song's end).
    param([double]$AheadSeconds = 0.0)
    $gap = (Get-GapMinutes) + ($AheadSeconds / 60.0)
    if (Test-FinalActive) { return ($gap -ge 0.5) }
    if ($null -eq $script:LastSpotAt) {
        # First spot (welcome): at the first boundary, or after FirstSpotMaxWaitMinutes.
        if (-not [bool]$script:Config.FirstSpotOnFirstBoundary) { return $true }
        return ($script:SongsSinceSpot -ge 1 -or $gap -ge [double]$script:Config.FirstSpotMaxWaitMinutes)
    }
    if ($gap -ge [double]$script:Config.MaxGapMinutes) { return $true }
    return ($script:SongsSinceSpot -ge [int]$script:Config.SongsBetweenSpots -and $gap -ge [double]$script:Config.MinGapMinutes)
}

# Would the boundary that is about to happen make a spot due? (for the pre-end trigger)
function Test-SpotDueAtNextBoundary {
    param([double]$AheadSeconds = 0.0)
    $saved = $script:SongsSinceSpot
    $script:SongsSinceSpot = $saved + 1
    try { return (Test-SpotDue -AheadSeconds $AheadSeconds) } finally { $script:SongsSinceSpot = $saved }
}

function Test-SnapSongIs {
    param($Snap, [string]$Title, [string]$Artist)
    if ($null -eq $Snap -or -not $Snap.Title) { return $false }
    # Test-TrackMatch reads the trigger with Get-Prop, which only sees PSCustomObject properties (not hashtable keys).
    return (Test-TrackMatch -Snap $Snap -Trigger ([pscustomobject]@{ title = $Title; artist = $Artist }))
}

function Get-PairItem14 {
    foreach ($it in @($script:Show)) { if ($it.Id -eq '14' -and $it.Pair) { return $it } }
    return $null
}

function Test-PairDone {
    $p14 = Get-PairItem14
    if ($null -eq $p14) { return $true }
    return ((Test-Consumed '14') -and (Test-Consumed ('stinger:' + [string]$p14.Pair)))
}

function Start-PairCatchupIfNeeded {
    # Jeff t357u: the 3rd bingo landed before the spot 14 + S-JB pair played: hold the awards jump until the pair has played.
    if (-not $script:Awards.Enabled -or -not $script:AwardsJumpPending) { return }
    if ($null -eq (Get-PairItem14)) { return }
    if (Test-PairDone) { return }
    $script:PairCatchup = $true
    $script:PairCatchupSince = Get-Date
    $script:AwardsJumpPending = $false
    $script:PairNet14Key = ''
    Write-DjLog ("3RD BINGO before the spot 14 + S-JB pair (spot 14 played: {0}, S-JB played: {1}): the pair plays first (spot 14 lead-in only, then S-JB, at their pinned breaks if still ahead in this pass; otherwise the safety net plays them at the next breaks), then the awards jump." -f (Test-Consumed '14'), (Test-Consumed 'stinger:S-JB'))
}

function Get-SongSlotOf {
    # Duration-table slot of a {title, artist} song object; 0 = unknown.
    param($Song)
    if ($null -eq $Song) { return 0 }
    return (Get-TrackSlot -Title ([string](Get-Prop $Song 'title' '')) -Artist ([string](Get-Prop $Song 'artist' '')))
}

function Write-PairNetNote {
    # Pair safety net decisions (Jeff t399u/t403u): logged once per key.
    param([string]$Key, [string]$Text)
    if ($script:RejectedLogged.ContainsKey($Key)) { return }
    $script:RejectedLogged[$Key] = $true
    Write-DjLog $Text
    Write-Telemetry -Kind 'heartbeat' -Detail (Limit-Text $Text 400)
}

function Complete-PairCatchup {
    param([string]$Why)
    if (-not $script:PairCatchup) { return }
    $script:PairCatchup = $false
    $script:AwardsJumpPending = $true
    Write-DjLog ("PAIR AFTER 3RD BINGO done ({0}). Next: jump to the awards song; the Santa cue waits for 1:09 of Santa Baby." -f $Why)
}

function Step-PairCatchup {
    # Jeff t357u: after an early 3rd bingo, fire only the pair, at its normal pinned breaks:
    # spot 14's pre-recorded lead-in alone (no live board, no stand-in: the game is over), then S-JB 5 s before the Sugar Plum Fairy ends.
    param($Snap, $Now)
    $p14 = Get-PairItem14
    if ($null -eq $p14 -or (Test-PairDone)) { Complete-PairCatchup -Why 'pair played'; return }
    if ($null -eq $Snap -or -not $Snap.Key) { return }
    # Safety: never hold the awards if the awards songs are already playing, or after 40 min.
    $slot = Get-TrackSlot -Title $Snap.Title -Artist $Snap.Artist
    if (($slot -ge 36) -or ($null -ne $script:PairCatchupSince -and ($Now - $script:PairCatchupSince).TotalMinutes -ge 40)) {
        Complete-PairCatchup -Why 'awards songs reached or 40 min passed before the pair'
        return
    }
    if ($Snap.Status -ne 'Playing') { return }
    $remaining = $null
    if ([bool]$script:Config.EarlyStartEnabled -and $null -ne $script:Track -and $script:Track.Valid -and $script:Track.Key -eq $Snap.Key -and $null -ne $script:Track.Duration) {
        $remaining = [double]$script:Track.Duration - [double]$script:Track.PlayedSec
    } elseif ([bool]$script:Config.UseTimelineForTrackEnd -and $Snap.HasTimeline) {
        $remaining = $Snap.EndSec - $Snap.PositionSec
    }
    if ($null -eq $remaining) { return }
    if (-not (Test-Consumed '14')) {
        $onBreak = $false
        foreach ($alt in @($p14.Breaks)) { if (Test-SongIs $Snap.Title $Snap.Artist $alt.From) { $onBreak = $true } }
        $net = $false
        if (-not $onBreak) {
            # Pair safety net (Jeff t399u/t403u): spot 14's pinned break is no longer ahead in this pass of the final segment
            # (the playing song is past its 'from' song, or unknown): spot 14's lead-in plays at the end of THIS song and S-JB at
            # the following break, instead of waiting a whole loop of the final segment (rehearsal Dec 16: the finale stalled).
            $from14 = 0
            foreach ($alt in @($p14.Breaks)) { $fs = Get-SongSlotOf $alt.From; if ($fs -gt 0 -and ($from14 -eq 0 -or $fs -lt $from14)) { $from14 = $fs } }
            if (-not ($slot -le 0 -or ($from14 -gt 0 -and $slot -gt $from14))) { return }   # its break is still ahead in this pass: wait for it
            $net = $true
            Write-PairNetNote -Key ('pairnet14:' + [string]$Snap.Key) -Text ("PAIR SAFETY NET: spot 14's pinned break (slot {0}) already passed in this pass (now slot {1}, '{2}'); spot 14's lead-in plays at the end of this song, S-JB at the following break, then the awards jump." -f $from14, $slot, $Snap.Title)
        }
        if ($script:UsedBreakKey -and $script:UsedBreakKey -eq [string]$Snap.Key) { return }
        $overhead = ([double]$script:Config.FadeDownMs + [double]$script:Config.PreRollMs) / 1000.0
        $lead = [double]$script:Config.EarlyStartSeconds + $overhead
        if ($remaining -le ($lead + [double]$script:Config.FineWindowSeconds)) { $script:FineWait = $true }
        if ($remaining -le $lead -and $remaining -ge -2.0) {
            $leadPath = $null
            if ($p14.LeadIn) { $leadPath = Get-CannedPath $p14.LeadIn '' }
            if (-not $leadPath) {
                Write-DjLog "PAIR AFTER 3RD BINGO: spot 14 lead-in missing; the pair is skipped."
                Set-Consumed '14'; Set-Consumed ('stinger:' + [string]$p14.Pair); Save-State
                Complete-PairCatchup -Why 'spot 14 lead-in missing'
                return
            }
            Write-DjLog ("PAIR AFTER 3RD BINGO: spot 14 lead-in only ({0:n1}s left in '{1}'), no live board or stand-in (the game is over)." -f $remaining, $Snap.Title)
            $plan = New-Plan -Files @($leadPath) -Label ("split board 14 (after the 3rd bingo): lead-in {0} alone" -f [IO.Path]::GetFileName($leadPath)) -Action 'standin'
            $plan.CannedId = '14'
            $plan.Mode = $p14.Mode
            $plan.Bed = [bool]$p14.Bed
            $plan.Split = $true
            Invoke-Spot -Reason ("pair after the 3rd bingo{0}, {1:n1}s left" -f $(if ($net) { ' (safety net)' } else { '' }), $remaining) -Plan $plan -SongEndAt $Now.AddSeconds([Math]::Max(0.0, $remaining))
            $script:SkipChangeUntil = (Get-Date).AddSeconds(45)
            $script:UsedBreakKey = [string]$Snap.Key
            if ($net) { $script:PairNet14Key = [string]$Snap.Key }
        }
        return
    }
    # Spot 14 played: S-JB at its break. If spot 14 played BEFORE the 3rd bingo, S-JB was owed right after it; it is still owed.
    foreach ($st in @($script:Stingers)) {
        if ($st.Id -ne [string]$p14.Pair -or (Test-Consumed ('stinger:' + $st.Id))) { continue }
        if (-not (Test-TrackMatch -Snap $Snap -Trigger $st.Track)) {
            # Pair safety net (Jeff t399u/t403u): S-JB's pinned break is no longer ahead in this pass, or spot 14 just played via
            # the safety net: S-JB plays at the end of this song (never at the break spot 14 itself used).
            if ($script:UsedBreakKey -and $script:UsedBreakKey -eq [string]$Snap.Key) { continue }
            if ($script:PairNet14Key -and $script:PairNet14Key -eq [string]$Snap.Key) { continue }
            $sjFrom = Get-SongSlotOf $st.Track
            $sjPassed = ($slot -le 0) -or ($sjFrom -gt 0 -and $slot -gt $sjFrom) -or [bool]$script:PairNet14Key
            if (-not $sjPassed) { continue }
            Write-PairNetNote -Key ('pairnetsj:' + [string]$Snap.Key) -Text ("PAIR SAFETY NET: {0} plays at the end of '{1}' (slot {2}; its pinned break, slot {3}, {4}); then the awards jump." -f $st.Id, $Snap.Title, $slot, $sjFrom, $(if ($script:PairNet14Key) { 'follows spot 14 played by the safety net' } else { 'already passed in this pass' }))
        }
        $slead = $st.BeforeEnd
        if ($st.Mode -eq 'duck') { $slead += ([double]$script:Config.FadeDownMs + [double]$script:Config.PreRollMs) / 1000.0 }
        if ($remaining -le ($slead + [double]$script:Config.FineWindowSeconds)) { $script:FineWait = $true }
        if ($remaining -gt $slead -or $remaining -lt 1.0) { continue }
        $path = Get-CannedPath $st.File ''
        if (-not $path) {
            Write-DjLog ("PAIR AFTER 3RD BINGO: S-JB not recorded ({0}); skipped." -f $st.File)
            Set-Consumed ('stinger:' + $st.Id); Save-State
            continue
        }
        $plan = New-Plan -Files @($path) -Label ("stinger {0}: {1} (after the 3rd bingo)" -f $st.Id, (Split-Path -Leaf $path)) -Action 'stinger'
        $plan.Mode = $st.Mode
        $plan.CannedId = 'stinger:' + $st.Id
        Invoke-Spot -Reason ("stinger (pair after the 3rd bingo), {0:n1}s left" -f $remaining) -Plan $plan -SongEndAt $Now.AddSeconds([Math]::Max(0.0, $remaining))
        return
    }
}


function Invoke-AwardsJump {
    # After the 3rd-bingo prefix + tail: mute, press Next until the awards song (Santa Tell Me, title AND artist),
    # then unmute. No hotkey (Jeff t330u).
    $a = $script:Awards
    $script:AwardsJumpPending = $false
    $snap = $null
    try { $snap = Get-SessionSnapshot } catch { $snap = $null }
    if ($null -eq $snap -or -not $snap.Present) { Write-DjLog "AWARDS JUMP: no browser session; not jumping."; return }
    if (Test-SnapSongIs $snap $a.JumpTitle $a.JumpArtist) { Write-DjLog ("AWARDS JUMP: already on {0} -- {1}." -f $snap.Title, $snap.Artist); return }
    $held = $false
    if (-not $script:IsDryRun) {
        try { $held = [bool](Enter-BrowserVolume) } catch { $held = $false }
        if ($held) { try { Invoke-VolumeFade -FromFactor 1.0 -TargetFactor 0.0 -Ms 0 -Label 'mute for the awards jump' } catch { } }
    }
    Write-DjLog ("AWARDS JUMP: from {0} -- {1} to {2} -- {3} with Next presses (muted)." -f $snap.Title, $snap.Artist, $a.JumpTitle, $a.JumpArtist)
    $key = [string]$snap.Key
    $reached = $false
    $tune = Get-SkipTune
    $jumpSlot = Get-TrackSlot -Title $a.JumpTitle -Artist $a.JumpArtist
    $toGo = Get-SkipTracksToGo -Snap $snap -TargetSlot $jumpSlot
    if ($toGo -le 0) { $toGo = 12 }
    $maxAdv = [int]$tune.MaxAdvances
    $budget = Get-SkipBudgetSeconds -Tracks $toGo
    $deadline = (Get-Date).AddSeconds($budget)
    Write-DjLog ("AWARDS JUMP: about {0} track(s) to go; at least {1:n1} s between Next presses, confirmed-advance ceiling {2}, time budget {3:n0} s." -f $toGo, [double]$tune.MinInterval, $maxAdv, $budget)
    $adv = 0; $presses = 0; $misses = 0; $lastPress = $null
    while ($script:Running) {
        if (Test-SkipLimit -Tag 'AWARDS JUMP' -Advances $adv -MaxAdvances $maxAdv -Deadline $deadline -Presses $presses) { break }
        Wait-SkipInterval -LastPressAt $lastPress
        [void](Skip-BrowserTrack)
        $lastPress = Get-Date; $presses++
        $s2 = Wait-SkipTrackChange -Key $key
        if ($null -eq $s2) {
            $misses++
            if ($misses -gt [int]$tune.MaxRetries) { Write-DjLog ("AWARDS JUMP: no title change after {0} Next press(es) in a row; giving up the jump." -f $misses); break }
            Write-DjLog ("AWARDS JUMP: no title change {0:n1} s after Next (press swallowed?); pressing again ({1}/{2})." -f [double]$tune.ChangeTimeout, $misses, [int]$tune.MaxRetries)
            continue
        }
        $misses = 0; $adv++
        $key = [string]$s2.Key
        # Detection lag: the session can still show the previous title for a moment; give it a few seconds.
        $tl = Get-Date
        $triesB = 0
        while (((Get-Date) - $tl).TotalSeconds -lt 4 -and $triesB -lt 16 -and -not (Test-SnapSongIs $s2 $a.JumpTitle $a.JumpArtist)) {
            $triesB++
            $slLag = Get-TrackSlot -Title $s2.Title -Artist $s2.Artist
            if ($slLag -gt 0 -and $slLag -le 36) { break }
            Start-Sleep -Milliseconds 250
            try { $s3l = Get-SessionSnapshot } catch { $s3l = $null }
            if ($null -ne $s3l -and $s3l.Key) { $s2 = $s3l }
        }
        $key = [string]$s2.Key
        if (Test-SnapSongIs $s2 $a.JumpTitle $a.JumpArtist) { Write-DjLog ("AWARDS JUMP: reached {0} -- {1} after {2} Next press(es), {3} confirmed track change(s)." -f $s2.Title, $s2.Artist, $presses, $adv); $reached = $true; break }
        $sl = Get-TrackSlot -Title $s2.Title -Artist $s2.Artist
        if ($sl -gt 0 -and $sl -gt 36 -and -not (Test-SnapSongIs $s2 $a.JumpTitle $a.JumpArtist)) {
            # passed the awards start (unknown target match): stop so we do not run into the closing set
            Write-DjLog ("AWARDS JUMP: now on slot {0} ({1} -- {2}) without matching the awards song; stopping the jump." -f $sl, $s2.Title, $s2.Artist); break
        }
    }
    if (-not $reached) { Write-DjLog "AWARDS JUMP: awards song not reached; the run continues from the current song." }
    try { $s3 = Get-SessionSnapshot } catch { $s3 = $null }
    if ($null -ne $s3 -and $s3.Present -and $s3.Status -ne 'Playing') {
        Write-DjLog "AWARDS JUMP: music is not playing after the jump; resuming."
        try { Resume-BrowserMusic -How 'session' } catch { }
    }
    if ($held) {
        try { Invoke-VolumeFade -FromFactor 0.0 -TargetFactor 1.0 -Ms ([int]$script:Config.PauseFadeInMs) -Label 'unmute after the awards jump' } catch { }
        try { Restore-BrowserVolume } catch { }
    }
    if ($null -ne $s3 -and $s3.Key) { $script:LastTrackKey = $s3.Key }
    $script:SkipChangeUntil = $null
    Write-DjLog "AWARDS: the five awards songs play straight through with no clips; the Santa cue waits for 1:09 of Santa Baby."
}

function Invoke-Encore {
    $script:EncoreDone = $true
    $f = $null
    if ($script:Finale.Encore) { $f = Get-CannedPath $script:Finale.Encore '' }
    if ($f) {
        Write-DjLog ("ENCORE: {0} ended; playing the encore {1}." -f $script:Awards.LastTitle, [IO.Path]::GetFileName($f))
        $plan = New-Plan -Files @($f) -Label ("ENCORE: {0}" -f [IO.Path]::GetFileName($f)) -Action 'encore'
        $plan.Mode = 'pause'
        # Jeff t341u: over the update bed only if that bed is built and Apple Music is stopped (never over playing music).
        if ([bool]$script:Config.UpdateBedEnabled -and (Test-MusicConfirmedStopped)) {
            $plan.Bed = $true
            Write-DjLog "  Apple Music is stopped; the encore plays over the update bed."
        } else {
            Write-DjLog "  encore without the update bed (bed disabled, or Apple Music not confirmed stopped)."
        }
        Invoke-Spot -Reason 'encore, after the last song' -Plan $plan
        # Leave Apple Music stopped: if the encore pause/resume left it playing, pause it again.
        if (-not $script:IsDryRun -and -not (Test-MusicConfirmedStopped)) {
            Write-DjLog "  Apple Music is playing after the encore; pausing it so it stays stopped."
            try { [void](Pause-BrowserMusic) } catch { }
        }
    } else {
        Write-DjLog ("ENCORE: {0} ended; no encore clip is configured/recorded ({1}); nothing played." -f $script:Awards.LastTitle, $(if ($script:Finale.Encore) { $script:Finale.Encore } else { 'none' }))
    }
    Write-DjLog "Encore done. Autopilot stopping; Apple Music is not resumed."
    $script:Running = $false
}

function Get-SongPlayedSec {
    # Seconds played of the current song: the media timeline position when the session reports one, else the track clock.
    param($Snap)
    if ($null -ne $Snap -and $Snap.HasTimeline -and [double]$Snap.PositionSec -ge 0) { return [double]$Snap.PositionSec }
    if ($null -ne $script:Track -and $null -ne $Snap -and $script:Track.Key -eq $Snap.Key) { return [double]$script:Track.PlayedSec }
    return -1.0
}

function Step-Awards {
    # Awards / closing / encore stage after the 3rd bingo (Jeff t330u, t336u). Returns $true when it handled this iteration.
    # No hotkeys. After the awards jump: Santa Baby 1:09 -> Santa + reaction (ducked) -> pause -> sincere sign-off ->
    # advance to Josh Garrels Silent Night -> resume; encore after Hosanna.
    param($Snap, [bool]$Boundary)
    if (-not $script:Awards.Enabled -or -not $script:GameOverDone) { return $false }
    Write-LateFinalNote
    $a = $script:Awards
    if ($script:AwardsJumpPending) { Invoke-AwardsJump; return $true }
    if ($null -eq $Snap -or -not $Snap.Key) { return $true }
    if (-not $script:ClosingDone) {
        $onCue = (Test-SnapSongIs $Snap $a.CueTitle $a.CueArtist)
        if ($onCue) {
            if (-not $script:SantaBabySeen) {
                $script:SantaBabySeen = $true
                Write-DjLog ("SANTA CUE armed: {0} -- {1}; Santa's chimney clip at {2:n0} s into the song." -f $Snap.Title, $Snap.Artist, [double]$a.CueAtSec)
            }
            $played = Get-SongPlayedSec -Snap $Snap
            if ($played -ge 0 -and $played -ge ([double]$a.CueAtSec - 8.0)) { $script:FineWait = $true }
            if ($Snap.Status -eq 'Playing' -and $played -ge [double]$a.CueAtSec) {
                Invoke-SantaCue -Why ("{0:n1} s into {1}" -f $played, $Snap.Title)
            }
            return $true
        }
        if ($script:SantaBabySeen -and $Boundary) {
            # Santa Baby ended before the cue fired (clock problem or a skip): run the sequence now, late.
            Invoke-SantaCue -Why ("{0} ended before the {1:n0} s cue; running it now" -f $a.CueTitle, [double]$a.CueAtSec)
            return $true
        }
        $sl = Get-TrackSlot -Title $Snap.Title -Artist $Snap.Artist
        if (-not $script:SantaBabySeen -and $sl -gt 40 -and $Boundary) {
            Invoke-SantaCue -Why ("now on slot {0} ({1}) without seeing {2}; running the Santa cue now" -f $sl, $Snap.Title, $a.CueTitle)
        }
        return $true
    }
    if (-not $script:EncoreDone) {
        if (Test-SnapSongIs $Snap $a.LastTitle $a.LastArtist) {
            if ($Snap.Status -eq 'Playing') { $script:LastSongSeen = $true }
            elseif ($script:LastSongSeen) { Invoke-Encore; return $true }
        } elseif ($script:LastSongSeen -and $Boundary) {
            Invoke-Encore; return $true
        }
    }
    return $true
}

function Get-SantaCuePlan {
    # Jeff t336u: Santa's chimney clip, then (about 0.4 s later) Elf King's chimney reaction, both over Santa Baby ducked slightly.
    $a = $script:Awards
    $files = @(); $label = 'SANTA CUE (Santa Baby): '
    $sc = Get-CannedPath $a.CueSantaFile ''
    if ($sc) { $files += $sc; $label += 'Santa chimney clip' } else { Write-DjLog ("  Santa chimney clip missing ({0}); skipped." -f $a.CueSantaFile) }
    $reaction = $null
    if ($script:Finale.Reaction) { $reaction = Get-CannedPath $script:Finale.Reaction '' }
    if ($reaction) { $files += $reaction; $label += $(if ($sc) { ' + ' } else { '' }) + 'chimney reaction' }
    $plan = New-Plan -Files $files -Label $label -Action 'santacue'
    $plan.Mode = 'duck'
    $plan | Add-Member -NotePropertyName DuckLevel -NotePropertyValue ([double]$a.CueDuck) -Force
    $plan | Add-Member -NotePropertyName HoldDuck -NotePropertyValue $true -Force
    $plan | Add-Member -NotePropertyName GapMs -NotePropertyValue ([int]$a.CueGapMs) -Force
    $plan | Add-Member -NotePropertyName FxReaction -NotePropertyValue ([bool]$reaction) -Force
    return $plan
}

function Test-FinaleCrossfade {
    # Jeff t349u crossfades run on the night and in the dry run that plays audio (-Live); the no-audio dry run keeps the old log path.
    return ([bool]$script:FinaleX.Enabled -and -not $script:IsDryRun)
}

function Step-FinaleReactionOverlap {
    # Jeff t349u: crossfade 1 starts ReactionOverlapMs before the chimney reaction ends: the goodbye bed fades in while the
    # ducked Santa Baby fades out (both over SantaToBedMs). Runs from the Santa cue spot's clip ticks.
    param([double]$Pos)
    $r = $script:FxReact
    if ($null -eq $r) { return }
    $now = Get-Date
    if (-not $r.Started) {
        if (-not $r.IsReaction -or [double]$r.Dur -le 0) { return }
        if ($Pos -lt ([double]$r.Dur - [double]$r.OverlapSec)) { return }
        $r.Started = $true
        $r.T0 = $now
        $r.Held = [bool]$script:VolumeHeld
        if (-not $r.Held) { try { $r.Held = [bool](Enter-BrowserVolume) } catch { $r.Held = $false } }
        $r.BedOn = $false
        if ($script:Finale.GoodbyeBed -and (Get-CannedPath $script:Finale.GoodbyeBed '')) {
            try { $r.BedOn = [bool](Start-GoodbyeBed -UnderMusic -FadeInMs ([int]$r.XMs) -Smooth) } catch { $r.BedOn = $false }
        } else { Write-DjLog "  no goodbye bed file; Santa Baby fades out to silence and the sign-off plays without a bed." }
        Write-DjLog ("CROSSFADE 1: starts {0:n1} s before the chimney reaction ends; goodbye bed fading in and ducked {1} ({2:n0}%) fading out together over {3} ms." -f ([double]$r.Dur - $Pos), $script:Awards.CueTitle, (100.0 * [double]$r.Duck), [int]$r.XMs)
    }
    $el = ($now - $r.T0).TotalMilliseconds
    $e = Get-SmoothStep ($el / [double]$r.XMs)
    if ($r.Held) { Set-HeldVolumeFactor ([double]$r.Duck * (1.0 - $e)) }
    if ($r.BedOn) { Update-UpdateBed }
    if (-not $r.Paused -and $el -ge [double]$r.XMs) {
        if ($r.Held) { Set-HeldVolumeFactor 0.0 }
        $h = ''; try { $h = [string](Pause-BrowserMusic) } catch { $h = '' }
        if ($h) { $r.How = $h }
        $r.Paused = $true
        $script:SignoffPaused = $true
        Write-DjLog ("CROSSFADE 1: {0} faded out and paused; the goodbye bed carries on." -f $script:Awards.CueTitle)
    }
}

function Start-GoodbyeBed {
    # Goodbye bed under the sincere sign-off (finale.goodbye_bed_gain_db). Only when finale.goodbye_bed names a file that exists.
    # -UnderMusic (Jeff t349u crossfade): may start while Santa Baby still plays, ducked and fading out.
    param([switch]$UnderMusic, [int]$FadeInMs = -1, [switch]$Smooth)
    $f = $script:Finale.GoodbyeBed
    if (-not $f) { Write-DjLog "  no goodbye bed configured; the sign-off plays over the paused music."; return $false }
    $path = Get-CannedPath $f ''
    if (-not $path) { Write-DjLog ("  goodbye bed file missing ({0}); the sign-off plays over the paused music." -f $f); return $false }
    if ($null -ne $script:Bed) { return $true }
    try {
        $a = New-BedPlayer ((Resolve-Path -LiteralPath $path).ProviderPath)
        $b = $null; try { $b = New-BedPlayer ((Resolve-Path -LiteralPath $path).ProviderPath) } catch { $b = $null }
    } catch { Write-DjLog ("  goodbye bed could not open ({0}); the sign-off plays without it." -f $_.Exception.Message); return $false }
    # Never start while Apple Music is playing (same guard as the update bed).
    if (-not $UnderMusic -and -not (Test-MusicConfirmedStopped)) { Write-DjLog "  Apple Music still reports Playing; NOT starting the goodbye bed."; return $false }
    $g = [double]$script:Finale.GoodbyeBedGainDb
    $target = [double]$script:Config.Volume * [Math]::Pow(10.0, $g / 20.0)
    $script:Bed = New-Object psobject -Property @{ Active = $a; Spare = $b; Next = $null; XStartMs = 0.0; Target = $target; Loops = 0; StartedAt = (Get-Date); OutGain = 1.0; FadeInMs = [int]$script:Config.UpdateBedFadeInMs; FadeInSmooth = $false }
    $a.Volume = 0
    $a.Play()
    if ($FadeInMs -ge 0) { $script:Bed.FadeInMs = $FadeInMs }
    $script:Bed.FadeInSmooth = [bool]$Smooth
    $script:GoodbyeBedOn = $true
    Write-DjLog ("  goodbye bed ON: {0} at volume {1:n3} ({2:n0} dB re voice {3:n2})" -f [IO.Path]::GetFileName($path), $target, $g, [double]$script:Config.Volume)
    return $true
}

function Set-HeldVolumeFactor {
    # Jeff t349u: set the held browser volume to a factor of its original (used by the finale crossfade ramps, driven from clip ticks).
    param([double]$Factor)
    if (-not $script:VolumeHeld) { return }
    if ($Factor -lt 0) { $Factor = 0.0 }
    if ($Factor -gt 1) { $Factor = 1.0 }
    if ($script:VolumeBackend -eq 'svcl') {
        # svcl spawns a process per change: update at most every 150 ms unless the target is 0 or 1.
        $now = Get-Date
        if ($Factor -gt 0.001 -and $Factor -lt 0.999 -and $null -ne $script:LastSvclSetAt -and ($now - $script:LastSvclSetAt).TotalMilliseconds -lt 150) { return }
        $script:LastSvclSetAt = $now
        foreach ($tgt in @($script:SvclTargets)) {
            try { Set-SvclPercent -Target $tgt -Percent ([double]$script:SvclOriginals[$tgt] * $Factor) } catch { }
        }
        return
    }
    try { [DjBrowserVolume]::SetRelative([float]$Factor) } catch { Invoke-VolumeFade -FromFactor $Factor -TargetFactor $Factor -Ms 0 -Label '' }
}

function Get-SmoothStep { param([double]$T) if ($T -le 0) { return 0.0 }; if ($T -ge 1) { return 1.0 }; return $T * $T * (3.0 - 2.0 * $T) }

function Get-MusicStatusText {
    try { $s = Get-BrowserMediaSession; if ($null -ne $s) { return [string]$s.Status } } catch { }
    return 'no session'
}

function Start-ClosingAdvanceAsync {
    # Jeff t349u: muted Next to the closing song (Silent Night, Josh Garrels) WITHOUT blocking, so it can run under the sign-off.
    # Each call to Step-ClosingAdvance does at most one small step; returns $true when finished.
    $a = $script:Awards
    $st = @{ Done = $false; N = 0; Key = ''; WaitFrom = $null; Tries = 0; Pressed = $false
             Adv = 0; Misses = 0; LastPress = $null; Deadline = $null; MaxAdv = 0 }
    $snap = $null
    try { $snap = Get-SessionSnapshot } catch { $snap = $null }
    if ($null -eq $snap -or -not $snap.Present) { Write-DjLog "ADVANCE: no browser session; not advancing."; $st.Done = $true; $script:CloseAdv = $st; return }
    if (Test-SnapSongIs $snap $a.CloseTitle $a.CloseArtist) { Write-DjLog ("ADVANCE: already on {0} -- {1}." -f $snap.Title, $snap.Artist); $st.Done = $true; $script:CloseAdv = $st; return }
    Write-DjLog ("ADVANCE: from {0} -- {1} to {2} -- {3} with muted Next presses (under the sign-off)." -f $snap.Title, $snap.Artist, $a.CloseTitle, $a.CloseArtist)
    $st.Key = [string]$snap.Key
    $toGo = Get-SkipTracksToGo -Snap $snap -TargetSlot (Get-TrackSlot -Title $a.CloseTitle -Artist $a.CloseArtist)
    if ($toGo -le 0) { $toGo = 3 }
    $st.MaxAdv = [int](Get-SkipTune).MaxAdvances
    $st.Deadline = (Get-Date).AddSeconds((Get-SkipBudgetSeconds -Tracks $toGo -Closing))
    $script:CloseAdv = $st
}

function Step-ClosingAdvance {
    # Jeff pt408u: paced. Presses are at least MinInterval apart; a press with no title change within the timeout is
    # retried (not given up) up to MaxRetries times in a row; stops on confirmed advances or the time budget.
    $st = $script:CloseAdv
    if ($null -eq $st -or $st.Done) { return $true }
    $a = $script:Awards
    $tune = Get-SkipTune
    if (-not $st.Pressed) {
        if (-not $script:Running) { $st.Done = $true; return $true }
        if ($null -eq $st.Deadline) { $st.Deadline = (Get-Date).AddSeconds((Get-SkipBudgetSeconds -Tracks 3 -Closing)); $st.MaxAdv = [int]$tune.MaxAdvances }
        if (Test-SkipLimit -Tag 'ADVANCE' -Advances ([int]$st.Adv) -MaxAdvances ([int]$st.MaxAdv) -Deadline ([datetime]$st.Deadline) -Presses ([int]$st.N)) { $st.Done = $true; return $true }
        if ($null -ne $st.LastPress -and ((Get-Date) - [datetime]$st.LastPress).TotalSeconds -lt [double]$tune.MinInterval) { return $false }
        $st.N = [int]$st.N + 1
        [void](Skip-BrowserTrack)
        $st.Pressed = $true
        $st.WaitFrom = Get-Date
        $st.LastPress = $st.WaitFrom
        return $false
    }
    $s2 = $null
    try { $s2 = Get-SessionSnapshot } catch { $s2 = $null }
    if ($null -ne $s2 -and $s2.Key -and $s2.Key -ne $st.Key) {
        $st.Key = [string]$s2.Key
        $st.Pressed = $false
        $st.Misses = 0
        $st.Adv = [int]$st.Adv + 1
        if (Test-SnapSongIs $s2 $a.CloseTitle $a.CloseArtist) {
            Write-DjLog ("ADVANCE: reached {0} -- {1} after {2} Next press(es), {3} confirmed track change(s)." -f $s2.Title, $s2.Artist, $st.N, $st.Adv)
            $st.Done = $true
        }
        return [bool]$st.Done
    }
    if (((Get-Date) - $st.WaitFrom).TotalSeconds -ge [double]$tune.ChangeTimeout) {
        $st.Misses = [int]$st.Misses + 1
        $st.Pressed = $false
        if ([int]$st.Misses -gt [int]$tune.MaxRetries) { Write-DjLog ("ADVANCE: no title change after {0} Next press(es) in a row; giving up." -f $st.Misses); $st.Done = $true; return $true }
        Write-DjLog ("ADVANCE: no title change {0:n1} s after Next (press swallowed?); pressing again ({1}/{2})." -f [double]$tune.ChangeTimeout, $st.Misses, [int]$tune.MaxRetries)
    }
    return $false
}

function Complete-ClosingAdvance {
    param([datetime]$Deadline)
    while ($script:Running -and -not (Step-ClosingAdvance) -and (Get-Date) -lt $Deadline) {
        if ($null -ne $script:Bed) { Update-UpdateBed }
        Start-Sleep -Milliseconds 40
    }
    # Out of time or stopped: fall back to the blocking advance.
    if ($null -eq $script:CloseAdv -or -not $script:CloseAdv.Done) { Invoke-ClosingAdvance }
    try { $s3 = Get-SessionSnapshot } catch { $s3 = $null }
    if ($null -ne $s3 -and $s3.Key) { $script:LastTrackKey = $s3.Key }
    $script:SkipChangeUntil = $null
}

function Invoke-SignoffCrossfade {
    # Jeff t349u: finish crossfade 1 if needed, play the sincere sign-off (started SignoffIntoXfadeMs into crossfade 1), skip muted to
    # Silent Night under the sign-off, and run crossfade 2 (Silent Night up, goodbye bed out) under the last lines of the sign-off.
    param($R)
    $x = $script:FinaleX
    $a = $script:Awards
    $xMs = [double][Math]::Max(500, [int]$x.SantaToBedMs)
    $yMs = [double][Math]::Max(500, [int]$x.BedToSilentNightMs)
    if ($null -eq $R) {
        $R = @{ Started = $false; Paused = $false; How = ''; Held = [bool]$script:VolumeHeld; BedOn = $false; Duck = [double]$a.CueDuck; XMs = $xMs; T0 = $null }
    }
    $held = [bool]$R.Held -or [bool]$script:VolumeHeld
    if (-not $held) { try { $held = [bool](Enter-BrowserVolume) } catch { $held = $false } }
    $R.Held = $held
    if (-not $R.Started) {
        # No reaction (or it never reached the overlap point): crossfade 1 starts now.
        $R.Started = $true
        $R.T0 = Get-Date
        if ($script:Finale.GoodbyeBed -and (Get-CannedPath $script:Finale.GoodbyeBed '')) {
            try { $R.BedOn = [bool](Start-GoodbyeBed -UnderMusic -FadeInMs ([int]$xMs) -Smooth) } catch { $R.BedOn = $false }
        }
        Write-DjLog ("CROSSFADE 1: goodbye bed fading in and ducked {0} ({1:n0}%) fading out together over {2} ms." -f $a.CueTitle, (100.0 * [double]$R.Duck), [int]$xMs)
    }
    if ($null -eq $R.T0) { $R.T0 = Get-Date }

    $clip = $null
    $sp = Get-ClosingPlan
    if (@($sp.Files).Count -gt 0) {
        try { $clip = Open-ClipPlayer -Path @($sp.Files)[0] -Volume 0 } catch { Write-DjLog ("  could not open the sign-off ({0})." -f $_.Exception.Message); $clip = $null }
    }
    $sigDur = $(if ($null -ne $clip) { [double]$clip.Duration.TotalSeconds } else { 0.0 })

    # Wait until SignoffIntoXfadeMs into crossfade 1, stepping crossfade 1 meanwhile.
    $sigAt = ([datetime]$R.T0).AddMilliseconds([int]$x.SignoffIntoXfadeMs)
    while ($script:Running -and (Get-Date) -lt $sigAt) {
        Step-FxCrossfade1 -R $R -XMs $xMs
        if ($R.BedOn -and $null -ne $script:Bed) { Update-UpdateBed }
        Start-Sleep -Milliseconds 40
    }

    $state = @{ R = $R; XMs = $xMs; YMs = $yMs; AdvStarted = $false; SnPhase = 'wait'; SnT0 = $null
                SnStartAt = $(if ($sigDur -gt 0) { $sigDur - ([double]$x.SilentNightLeadMs / 1000.0) } else { $null }) }
    $script:FxState = $state
    $script:CloseAdv = $null
    $tick = {
        param($pos)
        Invoke-SpotTick -Pos $pos
        $st = $script:FxState
        $r = $st.R
        $now = Get-Date
        if ($r.BedOn -and $null -ne $script:Bed) { Update-UpdateBed }
        if (-not $r.Paused) { Step-FxCrossfade1 -R $r -XMs ([double]$st.XMs); return }
        if (-not $st.AdvStarted) {
            if ($r.Held) { Set-HeldVolumeFactor 0.0 }
            Start-ClosingAdvanceAsync
            $st.AdvStarted = $true
            return
        }
        if ($st.SnPhase -eq 'wait') {
            if ($null -ne $script:CloseAdv -and -not $script:CloseAdv.Done) { [void](Step-ClosingAdvance) }
            $due = ($null -eq $st.SnStartAt) -or ($pos -ge [double]$st.SnStartAt)
            if ($due) {
                Complete-ClosingAdvance -Deadline $now.AddSeconds(8)
                $st.SnPhase = 'xfade'
                $st.SnT0 = Get-Date
                if ($r.Held) { Set-HeldVolumeFactor 0.0 }
                try { Resume-BrowserMusic -How $(if ($r.How) { [string]$r.How } else { 'session' }) } catch { Write-DjLog ("Resume failed: {0}" -f $_.Exception.Message) }
                $script:SignoffPaused = $false
                Write-DjLog ("CROSSFADE 2: {0} -- {1} resumed at volume 0 ({2:n1} s into the sign-off) and ramps up over {3:n0} ms while the goodbye bed fades out." -f $a.CloseTitle, $a.CloseArtist, $pos, [double]$st.YMs)
            }
            return
        }
        if ($st.SnPhase -eq 'xfade') {
            $u = ($now - $st.SnT0).TotalMilliseconds / [double]$st.YMs
            $e = Get-SmoothStep $u
            if ($r.Held) { Set-HeldVolumeFactor $e }
            if ($null -ne $script:Bed) { $script:Bed.OutGain = 1.0 - $e }
            if ($u -ge 1.0) {
                if ($r.Held) { Set-HeldVolumeFactor 1.0 }
                if ($null -ne $script:Bed) { try { Stop-UpdateBed -Why 'crossfaded out as Silent Night came up' } catch { } }
                $script:GoodbyeBedOn = $false
                $st.SnPhase = 'done'
                Write-DjLog "CROSSFADE 2 done: Silent Night at full volume, goodbye bed out; the sign-off finishes over Silent Night."
            }
        }
    }
    $prevTick = $script:SpotTickBed
    try {
        if ($null -ne $clip) {
            Write-DjLog ("SPOT (SINCERE SIGN-OFF, {0:n1} s into crossfade 1): {1}  [music {2}]" -f (((Get-Date) - [datetime]$R.T0).TotalMilliseconds / 1000.0), $sp.Label, (Get-MusicStatusText))
            Start-SpotWatch
            Play-ClipPlayer -Clip $clip -Volume ([double]$script:Config.Volume) -OnTick $tick
            Stop-SpotWatch
        } else { Write-DjLog "  sign-off not playable; going on to Silent Night." }
    } finally { $script:SpotTickBed = $prevTick }

    $st = $script:FxState
    $r = $st.R
    if (-not $r.Paused) {
        while ($script:Running -and -not $r.Paused) { Step-FxCrossfade1 -R $r -XMs $xMs; if ($r.BedOn) { Update-UpdateBed }; Start-Sleep -Milliseconds 40; if (((Get-Date) - [datetime]$r.T0).TotalSeconds -gt 30) { break } }
    }
    if ($st.SnPhase -eq 'wait') {
        if (-not $st.AdvStarted) { if ($held) { Set-HeldVolumeFactor 0.0 }; Start-ClosingAdvanceAsync; $st.AdvStarted = $true }
        Complete-ClosingAdvance -Deadline (Get-Date).AddSeconds(8)
        if ($held) { Set-HeldVolumeFactor 0.0 }
        try { Resume-BrowserMusic -How $(if ($r.How) { [string]$r.How } else { 'session' }) } catch { Write-DjLog ("Resume failed: {0}" -f $_.Exception.Message) }
        $script:SignoffPaused = $false
        Write-DjLog ("CROSSFADE 2 (after the sign-off): {0} ramps up over {1:n0} ms while the goodbye bed fades out." -f $a.CloseTitle, $yMs)
        $st.SnT0 = Get-Date
        $st.SnPhase = 'xfade'
    }
    if ($st.SnPhase -eq 'xfade') {
        while ($script:Running -and ((Get-Date) - $st.SnT0).TotalMilliseconds -lt $yMs) {
            $e = Get-SmoothStep (((Get-Date) - $st.SnT0).TotalMilliseconds / $yMs)
            if ($held) { Set-HeldVolumeFactor $e }
            if ($null -ne $script:Bed) { $script:Bed.OutGain = 1.0 - $e; Update-UpdateBed }
            Start-Sleep -Milliseconds 40
        }
        if ($held) { Set-HeldVolumeFactor 1.0 }
        $st.SnPhase = 'done'
    }
    $script:ClosingDone = $true
    if ($null -ne $script:Bed) { try { Stop-UpdateBed -Why 'closing done' } catch { } }
    $script:GoodbyeBedOn = $false
    if ($held -and $script:VolumeHeld) { try { Restore-BrowserVolume } catch { } }
    $script:FxState = $null
    Write-DjLog "CLOSING: sign-off done; Silent Night plays on to the encore after Hosanna."
}

function Step-FxCrossfade1 {
    # One step of crossfade 1 (outside the reaction clip): Santa Baby down, bed up; pause Santa Baby once silent.
    param($R, [double]$XMs, [switch]$Force)
    if ($R.Paused) { return }
    $el = ((Get-Date) - [datetime]$R.T0).TotalMilliseconds
    $e = Get-SmoothStep ($el / $XMs)
    if ($R.Held) { Set-HeldVolumeFactor ([double]$R.Duck * (1.0 - $e)) }
    if ($R.BedOn -and $null -ne $script:Bed) { Update-UpdateBed }
    if ($el -ge $XMs -or $Force) {
        if ($R.Held) { Set-HeldVolumeFactor 0.0 }
        $h = ''; try { $h = [string](Pause-BrowserMusic) } catch { $h = '' }
        if ($h) { $R.How = $h }
        $R.Paused = $true
        $script:SignoffPaused = $true
        Write-DjLog ("CROSSFADE 1 done: {0} faded out and paused; the goodbye bed carries on." -f $script:Awards.CueTitle)
    }
}

function Invoke-SantaCue {
    # Santa Baby 1:09: duck slightly, Santa, gap, reaction; music stays ducked. Then fade to silence, pause, sincere sign-off
    # (goodbye bed under it if available), then muted Next to Josh Garrels: Silent Night and resume.
    param([string]$Why)
    $a = $script:Awards
    $script:SantaCueDone = $true
    Write-DjLog ("SANTA CUE: {0}; ducking {1} slightly to {2:n0}% for Santa's chimney clip and the chimney reaction." -f $Why, $a.CueTitle, (100.0 * [double]$a.CueDuck))
    $plan = Get-SantaCuePlan
    $useX = Test-FinaleCrossfade
    if ($useX) {
        $script:FxReact = @{ Started = $false; IsReaction = $false; Paused = $false; How = ''; Held = $false; BedOn = $false; T0 = $null
                             Dur = 0.0; Duck = [double]$a.CueDuck; XMs = [int][Math]::Max(500, [int]$script:FinaleX.SantaToBedMs)
                             OverlapSec = [double]$script:FinaleX.ReactionOverlapMs / 1000.0 }
        $rp = $null
        if ([bool](Get-Prop $plan 'FxReaction' $false)) { try { $rp = Get-CannedPath $script:Finale.Reaction '' } catch { $rp = $null } }
        if ($rp) {
            try { $rc = Open-ClipPlayer -Path $rp -Volume 0; $script:FxReact.Dur = [double]$rc.Duration.TotalSeconds; Close-ClipPlayer $rc } catch { $script:FxReact.Dur = 0.0 }
        }
        if ([double]$script:FxReact.Dur -le 0) { $script:FxReact.NoReaction = $true }
    }
    if (@($plan.Files).Count -gt 0) { Invoke-Spot -Reason $Why -Plan $plan }
    else { Write-DjLog "  neither Santa clip nor reaction is playable; going on to the sign-off." }
    if ($useX) {
        $r = $script:FxReact
        $script:FxReact = $null
        if ($null -ne $r -and $r.Started -and [double]$r.Dur -le 0) { $r.Started = $false }
        Invoke-SignoffCrossfade -R $(if ($null -ne $r -and $r.Started) { $r } else { $null })
        return
    }

    # Fade the ducked music to silence and pause it.
    $held = [bool]$script:VolumeHeld
    if (-not $script:IsDryRun) {
        if (-not $held) { try { $held = [bool](Enter-BrowserVolume) } catch { $held = $false } }
        if ($held) { try { Invoke-VolumeFade -FromFactor ([double]$a.CueDuck) -TargetFactor 0.0 -Ms ([int]$script:Config.PauseFadeDownMs) -Label 'ducked music to silence before the sign-off pause' } catch { } }
    }
    $how = ''
    try { $how = [string](Pause-BrowserMusic) } catch { $how = '' }
    $script:SignoffPaused = $true
    Write-DjLog "SIGNOFF: Apple Music paused for the sincere sign-off."

    $bedOn = $false
    if (-not $script:IsDryRun) { try { $bedOn = [bool](Start-GoodbyeBed) } catch { $bedOn = $false } }
    elseif ($script:Finale.GoodbyeBed -and (Get-CannedPath $script:Finale.GoodbyeBed '')) { $bedOn = $true; Write-DjLog ("  DRY RUN: would start the goodbye bed {0} under the sign-off ({1:n0} dB, fade-in {2} ms, voice in {3} ms)." -f $script:Finale.GoodbyeBed, [double]$script:Finale.GoodbyeBedGainDb, [int]$script:Config.UpdateBedFadeInMs, [int]$script:Config.UpdateBedLeadMs) }
    else { Write-DjLog "  DRY RUN: no goodbye bed file; the sign-off would play over the paused music." }
    $sp = Get-ClosingPlan
    # The goodbye bed is already running (Start-GoodbyeBed); the spot must not start the update bed on top of it.
    # Only the dry run (which starts no bed) marks the spot as a bed spot, so it logs the bed voice lead.
    if ($bedOn -and $script:IsDryRun) { $sp.Bed = $true }
    # Jeff t342u bed spec: the goodbye bed fades in over 400 ms and the sign-off voice starts 700 ms after the bed.
    if ($bedOn -and -not $script:IsDryRun) { Wait-UpdateBedLead }
    $prevTick = $script:SpotTickBed
    if ($bedOn -and -not $script:IsDryRun) { $script:SpotTickBed = $true }   # keep the goodbye bed's fade-in/loop moving while the sign-off plays
    try { if (@($sp.Files).Count -gt 0) { Invoke-Spot -Reason 'after Santa and the reaction' -Plan $sp } }
    finally { $script:SpotTickBed = $prevTick }
    $script:ClosingDone = $true
    if ($bedOn -or $null -ne $script:Bed) { try { Stop-UpdateBed -Why 'sign-off finished' } catch { } ; $script:GoodbyeBedOn = $false }

    # Advance (still muted/paused) to Josh Garrels: Silent Night, then resume so it plays normally.
    Invoke-ClosingAdvance
    if ($how -or $script:SignoffPaused) {
        try { Resume-BrowserMusic -How $(if ($how) { $how } else { 'session' }) } catch { Write-DjLog ("Resume failed: {0}" -f $_.Exception.Message) }
    }
    $script:SignoffPaused = $false
    if ($held -and $script:VolumeHeld) {
        try { Invoke-VolumeFade -FromFactor 0.0 -TargetFactor 1.0 -Ms ([int]$script:Config.PauseFadeInMs) -Label 'in after resume' } catch { }
        try { Restore-BrowserVolume } catch { }
    } elseif ($script:VolumeHeld) { try { Restore-BrowserVolume } catch { } }
    Write-DjLog "CLOSING: sign-off done; Silent Night plays on to the encore after Hosanna."
}

function Invoke-ClosingAdvance {
    # Muted Next presses until the closing song (Josh Garrels: Silent Night, title AND artist).
    $a = $script:Awards
    $snap = $null
    try { $snap = Get-SessionSnapshot } catch { $snap = $null }
    if ($null -eq $snap -or -not $snap.Present) { Write-DjLog "ADVANCE: no browser session; not advancing."; return }
    if (Test-SnapSongIs $snap $a.CloseTitle $a.CloseArtist) { Write-DjLog ("ADVANCE: already on {0} -- {1}." -f $snap.Title, $snap.Artist); return }
    Write-DjLog ("ADVANCE: from {0} -- {1} to {2} -- {3} with muted Next presses." -f $snap.Title, $snap.Artist, $a.CloseTitle, $a.CloseArtist)
    $key = [string]$snap.Key
    $tune = Get-SkipTune
    $toGo = Get-SkipTracksToGo -Snap $snap -TargetSlot (Get-TrackSlot -Title $a.CloseTitle -Artist $a.CloseArtist)
    if ($toGo -le 0) { $toGo = 3 }
    $maxAdv = [int]$tune.MaxAdvances
    $deadline = (Get-Date).AddSeconds((Get-SkipBudgetSeconds -Tracks $toGo -Closing))
    $adv = 0; $presses = 0; $misses = 0; $lastPress = $null
    while ($script:Running) {
        if (Test-SkipLimit -Tag 'ADVANCE' -Advances $adv -MaxAdvances $maxAdv -Deadline $deadline -Presses $presses) { break }
        Wait-SkipInterval -LastPressAt $lastPress
        [void](Skip-BrowserTrack)
        $lastPress = Get-Date; $presses++
        $s2 = Wait-SkipTrackChange -Key $key
        if ($null -eq $s2) {
            $misses++
            if ($misses -gt [int]$tune.MaxRetries) { Write-DjLog ("ADVANCE: no title change after {0} Next press(es) in a row; giving up." -f $misses); break }
            Write-DjLog ("ADVANCE: no title change {0:n1} s after Next (press swallowed?); pressing again ({1}/{2})." -f [double]$tune.ChangeTimeout, $misses, [int]$tune.MaxRetries)
            continue
        }
        $misses = 0; $adv++
        $key = [string]$s2.Key
        if (Test-SnapSongIs $s2 $a.CloseTitle $a.CloseArtist) { Write-DjLog ("ADVANCE: reached {0} -- {1} after {2} Next press(es), {3} confirmed track change(s)." -f $s2.Title, $s2.Artist, $presses, $adv); break }
    }
    try { $s3 = Get-SessionSnapshot } catch { $s3 = $null }
    if ($null -ne $s3 -and $s3.Key) { $script:LastTrackKey = $s3.Key }
    $script:SkipChangeUntil = $null
}


function Step-Autopilot {
    $script:BingoHold = $false   # recomputed in the pre-end section (Step-BingoBreakIn) each iteration
    if (-not $script:SessionApiOk) {
        # TIME-ONLY: no track info at all. Space spots by the assumed song length.
        $script:Mode = 'timeonly'
        $target = [double]$script:Config.SongsBetweenSpots * [double]$script:Config.AssumedSongMinutes
        $target = [Math]::Max([double]$script:Config.MinGapMinutes, [Math]::Min([double]$script:Config.MaxGapMinutes, $target))
        if ($null -eq $script:LastSpotAt) { $target = 1.0 }
        if ($script:FinalFlag) { $target = 0.5 }
        if ((Get-GapMinutes) -ge $target) { Invoke-Spot -Reason 'time-only mode' }
        return
    }

    $snap = Get-SessionSnapshot
    $script:CurrentStatus = $snap.Status
    if ($snap.Title) { $script:CurrentTitle = ("{0} -- {1}" -f $snap.Title, $snap.Artist) }
    elseif (-not $snap.Present) { $script:CurrentTitle = '(no browser media session)' }
    $now = Get-Date
    $boundary = $false
    if ($null -ne $script:StartJump -and -not $script:StartJump.Done -and $snap.Status -eq 'Playing' -and $snap.Key) {
        Invoke-StartJump -Snap $snap
        return
    }

    if ($script:Awards.Enabled -and $script:GameOverDone -and $script:AwardsJumpPending) { [void](Step-Awards -Snap $snap -Boundary $false); return }

    # 1. Track change detection (title/artist change, or the same song restarting).
    if ($snap.Key) {
        if ($null -eq $script:LastTrackKey) {
            $script:LastTrackKey = $snap.Key
            $script:LastTrackChangeAt = $now
            Write-DjLog ("Now watching: {0} [{1}]" -f $script:CurrentTitle, $snap.Status)
        } elseif ($snap.Key -ne $script:LastTrackKey) {
            $script:LastTrackKey = $snap.Key
            $boundary = $true
        } elseif ($snap.HasTimeline -and $script:LastPositionSec -gt 30 -and $snap.PositionSec -lt 5 -and $snap.Status -eq 'Playing') {
            $boundary = $true   # same song again (repeat)
        }
    }
    if ($snap.HasTimeline) { $script:LastPositionSec = $snap.PositionSec } else { $script:LastPositionSec = -1.0 }

    # Welcome at playlist start: the first time we see music playing near the top of a song
    # (or, with no timeline, the first time it starts after the helper saw it stopped/absent).
    if (-not $script:SeenPlaying -and $snap.Status -ne 'Playing') { $script:SawNotPlaying = $true }
    if (-not $script:SeenPlaying -and $snap.Status -eq 'Playing' -and $snap.Key) {
        $script:SeenPlaying = $true
        $script:FirstPlayingAt = $now
        $atTop = ($snap.HasTimeline -and $snap.PositionSec -lt 15) -or (-not $snap.HasTimeline -and $script:SawNotPlaying)
        if ($null -eq $script:LastSpotAt -and [bool]$script:Config.WelcomeAtPlaylistStart -and $atTop) {
            if ($null -ne (Get-PendingOpener)) { Write-DjLog ("Playlist just started: {0}" -f $script:CurrentTitle) }
            else { Write-DjLog "Playlist just started; the welcome goes now." }
            $boundary = $true
        }
    }

    if ($boundary) {
        $script:LastTrackChangeAt = $now
        # Pinned breaks: remember which song we left, and count the break (first_pass_only items).
        $script:UsedBreakKey = ''
        $script:LastBreak = $null
        if ($null -ne $script:Track -and $snap.Key -and $script:Track.Key -ne $snap.Key) {
            $script:LastBreak = @{ FromTitle = [string]$script:Track.Title; FromArtist = [string]$script:Track.Artist; At = $now }
            Register-BreakSeen -PrevTitle ([string]$script:Track.Title) -PrevArtist ([string]$script:Track.Artist) -Snap $snap
        }
        if ($script:TitleStuck) { $script:TitleStuck = $false; Write-DjLog "Track changes are back; using song boundaries again." }
        if ($null -ne $script:SkipChangeUntil -and $now -lt $script:SkipChangeUntil) {
            Write-DjLog ("Track change (already counted): {0}" -f $script:CurrentTitle)
            $script:SkipChangeUntil = $null
            $boundary = $false
        } else {
            $script:SongsSinceSpot += 1
            $script:RecentBoundaryAt = $now
            Write-DjLog ("Track change ({0} since last spot): {1}" -f $script:SongsSinceSpot, $script:CurrentTitle)
        }
    }
    $boundarySeen = $boundary -or ($null -ne $script:Track -and $snap.Key -and $snap.Key -ne $script:Track.Key -and $null -ne $script:LastTrackChangeAt -and ($now - $script:LastTrackChangeAt).TotalSeconds -lt 2)
    Update-TrackClock -Snap $snap -Boundary $boundarySeen -Now $now
    if ($script:Awards.Enabled -and $script:GameOverDone -and $script:PairCatchup) {
        # Jeff t357u: 3rd bingo before the pair: keep running the pinned breaks for the pair only, then the awards jump.
        Step-PairCatchup -Snap $snap -Now $now
        if ($script:PairCatchup) { return }
    }
    if ($script:Awards.Enabled -and $script:GameOverDone) {
        [void](Step-Awards -Snap $snap -Boundary $boundary)
        return
    }

    # Opener marker: the first item waits for its song (title AND artist). Pre-show songs get nothing.
    $openerItem = Get-PendingOpener
    if ($null -ne $openerItem) {
        $after = [double](Get-Prop $openerItem.Trigger 'after_seconds' 0)
        if ($boundary) {
            if (Test-TrackMatch -Snap $snap -Trigger $openerItem.Trigger) {
                $script:OpenerSeenAt = $now
                if ($after -gt 0) { Write-DjLog ("OPENER MARKER matched: {0}; spot {1} fires {2:n0} s into the song" -f $script:CurrentTitle, $openerItem.Id, $after) }
                else { Write-DjLog ("OPENER MARKER matched: {0}" -f $script:CurrentTitle) }
            } else {
                Write-DjLog ("  not the opener (pre-show): {0}; spot {1} waits for '{2}' by '{3}'" -f $script:CurrentTitle, $openerItem.Id, (Get-Prop $openerItem.Trigger 'title' ''), (Get-Prop $openerItem.Trigger 'artist' ''))
            }
        }
        if ($null -ne $script:OpenerSeenAt) {
            $isMatch = Test-TrackMatch -Snap $snap -Trigger $openerItem.Trigger
            if ($snap.Status -eq 'Playing' -and $isMatch) {
                $intoSong = ($now - $script:OpenerSeenAt).TotalSeconds
                if ($null -ne $script:Track -and $script:Track.Key -eq $snap.Key) { $intoSong = [double]$script:Track.PlayedSec }
                if ($intoSong -ge $after) {
                    $script:OpenerSeenAt = $null
                    if ($after -gt 0) { Invoke-Spot -Reason ("opener marker, {0:n1}s into the song" -f $intoSong) }
                    else { Invoke-Spot -Reason 'opener marker' }
                    return
                }
            } elseif (-not $isMatch -and $snap.Key) {
                Write-DjLog "  opener song changed before the opener fired; waiting for it again."
                $script:OpenerSeenAt = $null
            } elseif ($after -le 0 -and ($now - $script:OpenerSeenAt).TotalSeconds -gt 8) { $script:OpenerSeenAt = $null }
        }
        $waitFrom = $script:StartedAt
        if ($null -ne $script:FirstPlayingAt) { $waitFrom = $script:FirstPlayingAt }
        if ($null -eq $script:FirstPlayingAt -or ($now - $waitFrom).TotalMinutes -lt [double]$script:Config.OpenerMaxWaitMinutes) {
            # Santa handoff (Jeff pt229u): while spot 1 waits for the opener marker, a stinger pinned to a
            # pre-show song (not the opener song itself) may fire. One-shot via consumed 'stinger:<id>'.
            # Nothing here touches the opener state (OpenerSeenAt, consumed items).
            if ($snap.Status -eq 'Playing' -and $snap.Key -and -not (Test-TrackMatch -Snap $snap -Trigger $openerItem.Trigger)) {
                $preRem = $null
                if ([bool]$script:Config.EarlyStartEnabled -and $null -ne $script:Track -and $script:Track.Valid -and $script:Track.Key -eq $snap.Key -and $null -ne $script:Track.Duration) {
                    $preRem = [double]$script:Track.Duration - [double]$script:Track.PlayedSec
                } elseif ([bool]$script:Config.UseTimelineForTrackEnd -and $snap.HasTimeline) {
                    $preRem = $snap.EndSec - $snap.PositionSec
                }
                if ($null -ne $preRem) {
                    if (Test-StingerNear -Snap $snap -Remaining $preRem -Window ([double]$script:Config.FineWindowSeconds)) { $script:FineWait = $true }
                    $preSt = Get-DueStinger -Snap $snap -Remaining $preRem
                    if ($null -ne $preSt) {
                        $script:EarlyCancelled = $false
                        Invoke-Spot -Reason ("stinger (pre-show, opener pending), {0:n1}s left" -f $preRem) -Plan $preSt -SongEndAt $now.AddSeconds([Math]::Max(0.0, $preRem))
                        return
                    }
                }
            }
            $script:DueSince = $null
            $script:PausedSince = $null
            return
        }
        $script:OpenerGaveUp = $true
        Write-DjLog ("Opener marker not seen within {0} min of the music starting; spot {1} falls back to the normal first-spot rule (next song boundary)." -f $script:Config.OpenerMaxWaitMinutes, $openerItem.Id)
    }

    # SN sequence (Jeff t284u): triggered by the END of the song before Silent Night (the Grinch), see the pre-end trigger below.
    # If Silent Night is already playing and the bit has not run (helper started on it, or the Grinch end was missed), skip it.
    $snItem = Get-PendingSn
    if ($null -ne $snItem -and $snap.Status -eq 'Playing' -and (Test-SnSong -Item $snItem -Snap $snap)) {
        Write-DjLog "SN sequence skipped: Silent Night is already playing (the bit starts 5 s before the Grinch ends)."
        Set-Consumed $snItem.Id; Save-State
        return
    }
    if ($boundary) { Test-StopAfterLast; if (-not $script:Running) { return } }

    # Pinned items whose break can no longer happen are dropped (logged).
    Step-PinRetire -Snap $snap

    # 2. Fallback when track changes stop arriving (title stuck, untitled, etc.):
    #    count elapsed time as songs and stop waiting for boundaries that never come.
    if ($snap.Status -eq 'Playing' -and -not $script:TitleStuck -and (($now - $script:LastTrackChangeAt).TotalMinutes -ge [double]$script:Config.TrackStuckMinutes)) {
        $script:TitleStuck = $true
        Write-DjLog ("No track change for {0:n1} min; switching to elapsed-time counting until a real track change shows up." -f ($now - $script:LastTrackChangeAt).TotalMinutes)
    }
    if ($script:TitleStuck -and $snap.Status -eq 'Playing') {
        $ref = $script:LastTrackChangeAt
        if ($null -ne $script:LastSpotAt -and $script:LastSpotAt -gt $ref) { $ref = $script:LastSpotAt }
        $virtual = [int][Math]::Floor(($now - $ref).TotalMinutes / [double]$script:Config.AssumedSongMinutes)
        if ($virtual -gt $script:SongsSinceSpot) {
            $script:SongsSinceSpot = $virtual
            Write-DjLog ("Elapsed-time count: {0} song(s) since last spot." -f $virtual)
        }
    }

    # 3. Pre-end trigger: start early (stingers, ducked spots and split lead-ins ~EarlyStartSeconds before
    #    the end; pause boards PauseFadeLeadMs + EndOfTrackLeadSeconds before it, to fade to silence and pause
    #    at the end). Remaining time comes from the duration table counted from the detected track start (primary);
    #    the player timeline is only a fallback for songs the table does not know (UseTimelineForTrackEnd).
    $remaining = $null
    $remSrc = ''
    $script:FineWait = $false
    $script:DeferSync = $false
    if ($snap.HasTimeline) { $script:LastTimelineText = ("{0:n1}/{1:n1}" -f $snap.PositionSec, $snap.EndSec) } else { $script:LastTimelineText = 'none' }
    if ($snap.Status -eq 'Playing') {
        if ([bool]$script:Config.EarlyStartEnabled -and $null -ne $script:Track -and $script:Track.Valid -and $script:Track.Key -eq $snap.Key -and $null -ne $script:Track.Duration) {
            $remaining = [double]$script:Track.Duration - [double]$script:Track.PlayedSec; $remSrc = 'duration table'
        } elseif ([bool]$script:Config.UseTimelineForTrackEnd -and $snap.HasTimeline) {
            $remaining = $snap.EndSec - $snap.PositionSec; $remSrc = 'timeline'
        }
    }
    if ($null -ne $remaining -and $null -eq $openerItem) {
        # Bingo break-in (Jeff t399u/t400u/t401u): mid-song call, or hold the bingo off a pinned break (sets BingoHold).
        if (Step-BingoBreakIn -Snap $snap -Remaining $remaining -Now $now) { return }
        $snPre = Get-PendingSn
        if ($null -ne $snPre -and $null -ne $snPre.From -and (Test-TrackMatch -Snap $snap -Trigger $snPre.From)) {
            $actual = $remaining - [double]$script:Config.SnDetectLagSeconds   # the clock starts at detection, which is late
            $snLead = [double]$script:Config.SnAEarlySeconds + (([double]$script:Config.FadeDownMs + [double]$script:Config.PreRollMs + [double]$script:Config.UpdateBedLeadMs) / 1000.0)
            if ($actual -le ($snLead + [double]$script:Config.FineWindowSeconds)) { $script:FineWait = $true; $script:DeferSync = ($actual -le ($snLead + 8.0)) }
            if ($actual -le $snLead -and $actual -ge 0.5) {
                Invoke-SnSequence -Item $snPre -GrinchEndAt $now.AddSeconds($actual)
                $script:SkipChangeUntil = (Get-Date).AddSeconds(45)
                return
            }
        }
        $st = Get-DueStinger -Snap $snap -Remaining $remaining
        if ($null -ne $st) {
            $script:EarlyCancelled = $false
            Invoke-Spot -Reason ("stinger, {0:n1}s left ({1})" -f $remaining, $remSrc) -Plan $st -SongEndAt $now.AddSeconds([Math]::Max(0.0, $remaining))
            return
        }
        $lead = ([double]$script:Config.PauseFadeLeadMs / 1000.0) + [double]$script:Config.EndOfTrackLeadSeconds
        if ($remSrc -eq 'duration table' -or [bool]$script:Config.EarlyStartEnabled) { $lead = Get-EarlyLeadSeconds }
        $script:PinNote = ''
        $dueAtEnd = ($remaining -ge -2.0) -and (Test-DueAtSongEnd -Snap $snap -Remaining $remaining)
        $pinNote = [string]$script:PinNote
        $window = [double]$script:Config.FineWindowSeconds
        $stingerNear = Test-StingerNear -Snap $snap -Remaining $remaining -Window $window
        if (($dueAtEnd -and $remaining -le ($lead + $window)) -or $stingerNear) {
            # Poll fast now; do not start a slow sync in the last seconds.
            $script:FineWait = $true
            $script:DeferSync = ($remaining -le ($lead + 8.0))
            $diagKey = [string]$script:Track.Key
            if ($script:EarlyDiagKey -ne $diagKey) {
                $script:EarlyDiagKey = $diagKey
                $script:LastEarlyDiagAt = $null
                Write-Telemetry -Kind 'heartbeat' -Title $script:Track.Title -Artist $script:Track.Artist -Detail ("early-window entered: {0:n1}s left ({1}); start at {2:n1}s left; due at song end={3}{5}; fine poll {4} ms" -f $remaining, $remSrc, $lead, $dueAtEnd, $script:Config.FinePollMilliseconds, $(if ($pinNote) { " [" + $pinNote + "]" } else { '' }))
            }
            if ($null -eq $script:LastEarlyDiagAt -or ($now - $script:LastEarlyDiagAt).TotalSeconds -ge 5) {
                $script:LastEarlyDiagAt = $now
                Write-DjLog ("  early-check: {0:n1}s left in '{1}' ({2}); a spot starts at {3:n1}s left; due at song end: {4}{6}; fine poll {5} ms" -f $remaining, $script:Track.Title, $remSrc, $lead, $dueAtEnd, $script:Config.FinePollMilliseconds, $(if ($pinNote) { " [" + $pinNote + "]" } else { '' }))
            }
        }
        if ($dueAtEnd -and $remaining -le $lead) {
            $script:SongsSinceSpot += 1
            $script:EarlyCancelled = $false
            Invoke-Spot -Reason ("early start, {0:n1}s left ({1}){2}" -f $remaining, $remSrc, $(if ($pinNote) { "; " + $pinNote } else { '' })) -SongEndAt $now.AddSeconds([Math]::Max(0.0, $remaining))
            if ($script:EarlyCancelled) {
                # Not playing any more: nothing fired and nothing counted; the spot stays due.
                $script:EarlyCancelled = $false
                $script:SongsSinceSpot -= 1
                return
            }
            # The boundary right after the spot belongs to the song we just counted; this song's end is used up.
            $script:SkipChangeUntil = (Get-Date).AddSeconds(45)
            $script:UsedBreakKey = [string]$snap.Key
            return
        }
    }

    $pinItem = Get-PinnedItem
    if ($null -ne $pinItem) {
        # Pinned plan: the gap rule does not place this spot. If the early start did not fire, a song that just
        # started and is the pin's landing song fires it now (late, at the boundary); nothing else does.
        $script:DueSince = $null
        $script:PausedSince = $null
        if ($snap.Present -and $snap.Status -eq 'Playing' -and $null -ne $script:RecentBoundaryAt -and ($now - $script:RecentBoundaryAt).TotalSeconds -le 8) {
            $note = Get-PinnedBoundaryNote -Item $pinItem -Snap $snap
            if ($note) {
                $script:RecentBoundaryAt = $null
                Invoke-Spot -Reason ("song boundary (late); {0}" -f $note)
            }
        }
        return
    }
    if (-not (Test-SpotDue)) { $script:DueSince = $null; $script:PausedSince = $null; return }
    if ($null -eq $script:DueSince) {
        $script:DueSince = $now
        Write-DjLog ("Spot is due ({0} song(s), {1:n1} min since last spot); waiting for a song boundary." -f $script:SongsSinceSpot, (Get-GapMinutes))
    }

    # 4. Decide when to fire.
    if (-not $snap.Present) {
        # API works but the browser session is gone: no music to pause. Avoid long silence.
        if ((Get-GapMinutes) -ge [double]$script:Config.MaxGapMinutes -or $null -eq $script:LastSpotAt -or (Test-FinalActive)) {
            Invoke-Spot -Reason 'no browser session'
        }
        return
    }
    if ($snap.Status -ne 'Playing') {
        if ($null -eq $script:PausedSince) { $script:PausedSince = $now; Write-DjLog ("Music is {0} while a spot is due." -f $snap.Status) }
        if (($now - $script:PausedSince).TotalSeconds -ge [int]$script:Config.PausedGraceSeconds) {
            Invoke-Spot -Reason ("music {0}, filling the silence" -f $snap.Status)
        }
        return
    }
    $script:PausedSince = $null
    if ($script:TitleStuck) { Invoke-Spot -Reason 'elapsed-time count (no track changes visible)'; return }
    if ($null -eq $script:LastSpotAt -and (Get-GapMinutes) -ge [double]$script:Config.FirstSpotMaxWaitMinutes) {
        Invoke-Spot -Reason 'welcome, no song boundary seen in time'
        return
    }
    # A boundary seen while the player was briefly 'Changing' still counts for a few seconds.
    if ($null -ne $script:RecentBoundaryAt -and ($now - $script:RecentBoundaryAt).TotalSeconds -le 8) {
        $script:RecentBoundaryAt = $null
        Invoke-Spot -Reason 'song boundary'
        return
    }
    if ((Get-GapMinutes) -ge [double]$script:Config.MaxGapMinutes -and ($now - $script:DueSince).TotalSeconds -ge [int]$script:Config.MaxBoundaryWaitSeconds) {
        Invoke-Spot -Reason 'max gap reached, no boundary in time'
        return
    }
    if ((Test-FinalActive) -and ($now - $script:DueSince).TotalSeconds -ge [int]$script:Config.MaxBoundaryWaitSeconds) {
        Invoke-Spot -Reason 'finale, no boundary in time'
    }
}

# ---------------------------------------------------------------------------
# Console
# ---------------------------------------------------------------------------

function Test-QuitKey {
    while ($script:Running -and [Console]::KeyAvailable) {
        $key = [Console]::ReadKey($true)
        if ($key.Key -eq 'Q') { $script:Running = $false; Write-DjLog 'Quit key pressed.' }
    }
}

function Get-LoopSleepMs {
    if ($script:FineWait) { return [int]$script:Config.FinePollMilliseconds }
    return [int]$script:Config.PollIntervalMilliseconds
}

function Invoke-LoopIteration {
    # One pass of the main loop. Sync is skipped in the last seconds before a possible early start
    # (FineWait + DeferSync) so a slow network call can never swallow the start window.
    try {
        $sinceSync = ((Get-Date) - $script:LoopLastSync).TotalSeconds
        if ($sinceSync -ge [int]$script:Config.SyncIntervalSeconds -and -not ($script:DeferSync -and $sinceSync -lt 120)) {
            Sync-LiveClips
            $script:LoopLastSync = Get-Date
        }
        Step-Autopilot
        Send-Heartbeat
        if (((Get-Date) - $script:LoopLastStatus).TotalSeconds -ge [int]$script:Config.StatusEverySeconds) {
            Write-Status
            $script:LoopLastStatus = Get-Date
        }
        Test-QuitKey
    } catch {
        Write-DjLog ("Loop error (continuing): {0}" -f $_.Exception.Message)
        Start-Sleep -Seconds 2
    }
    if ($script:Running) { Start-Sleep -Milliseconds (Get-LoopSleepMs) }
}

function Write-Banner {
    $mode = 'LIVE (canned spots duck over the intro; live boards pause, then fade in)'
    if ($script:IsDryRun) { $mode = 'DRY RUN (spots play; no duck, no pause)' }
    Write-Host ""
    Write-Host "============================================================"
    Write-Host " DJ ELF KING AUTOPILOT  |  Christmas Lights Bingo"
    Write-Host "============================================================"
    Write-Host (" MODE:      {0}" -f $mode)
    Write-Host (" EVENT KEY: {0}   live source: {1}" -f $script:Config.EventKey, $script:Config.LiveSource)
    if ([bool]$script:Config.PinnedBreaks) {
        Write-Host (" TIMING:    PINNED song breaks (each spot and stinger fires at its planned break; see run-of-show). Gap rule only for unpinned items: every {0} songs, min {1} / max {2} min" -f $script:Config.SongsBetweenSpots, $script:Config.MinGapMinutes, $script:Config.MaxGapMinutes)
    } else {
        Write-Host (" TIMING:    every {0} songs, min {1} / max {2} min between spots" -f $script:Config.SongsBetweenSpots, $script:Config.MinGapMinutes, $script:Config.MaxGapMinutes)
    }
    Write-Host (" DUCK:      music to {0:n0}% over {1} ms, fade up {2} ms  (fallback: pause)" -f (100.0 * [double]$script:Config.DuckLevel), $script:Config.FadeDownMs, $script:Config.FadeUpMs)
    if (-not [string]::IsNullOrWhiteSpace([string]$script:Config.AudioSessionMatch)) {
        Write-Host (" MATCH:     AudioSessionMatch = {0}" -f $script:Config.AudioSessionMatch)
    }
    if ($script:ShowName) { Write-Host (" SHOW:      {0}" -f $script:ShowName) }
    Write-Host (" BED:       {0} at {1} dB under live boards (paused only)" -f $script:Config.UpdateBedFile, $script:Config.UpdateBedGainDb)
    Write-Host (" CONFIG:    {0}" -f $script:ConfigFileUsed)
    Write-Host (" LOG:       {0}" -f $script:LogPath)
    Write-Host " Press Q in this window to quit. Nothing else needs touching."
    Write-Host "------------------------------------------------------------"
    Write-Host " Discord: share your ENTIRE SCREEN with sound, not just the"
    Write-Host " browser window, or the DJ will be silent in the channel."
    Write-Host "============================================================"
    Write-Host ""
}

function Write-Status {
    $cur = Get-FirstUnconsumed
    $next = '(timeline done: overtime extras / spares)'
    if ($null -ne $cur) { $next = ("{0} [{1}] pin {2}" -f $cur.Id, $cur.Kind, (Get-PinText)) }
    $liveReady = @($script:LiveClips | Where-Object { -not (@($script:State.played_live) -contains $_.Name) }).Count
    $syncWhen = 'never'
    if ($null -ne $script:LastSyncAt) { $syncWhen = $script:LastSyncAt.ToString('HH:mm:ss') }
    $final = ''
    if ($script:FinalFlag) { $final = '  |  FINAL SET' }
    Write-DjLog ("Status: {0} [{1}]  |  songs {2}/{3}, {4:n1} min since spot  |  next {5}  |  live ready {6}  |  sync {7} {8}{9}" -f `
        $script:CurrentTitle, $script:CurrentStatus, $script:SongsSinceSpot, $script:Config.SongsBetweenSpots, (Get-GapMinutes), $next, $liveReady, $script:LastSyncMessage, $syncWhen, $final)
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

Unblock-HelperFiles
Enable-Tls12
Add-Type -AssemblyName PresentationCore

$script:Config = Read-Config -Path $ConfigPath
if ($DryRun) { $script:IsDryRun = $true }
elseif ($Live) { $script:IsDryRun = $false }
else { $script:IsDryRun = [bool]$script:Config.DryRun }

Ensure-Directory $script:Config.CacheDir
Ensure-Directory $script:Config.LogDir
$script:LogPath = Join-Path $script:Config.LogDir ("autopilot-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))

Write-Banner
try {
    Read-RunOfShow
} catch {
    Write-DjLog ("FATAL: could not read the run of show at {0}: {1}" -f $script:Config.RunOfShowPath, $_.Exception.Message)
    exit 1
}
Read-State
Sync-MissingCanned
Read-TrackDurations
if (-not (Initialize-StartSong)) { Write-Host 'START SONG ERROR: see the log (DryRunStartTitle / DryRunStartArtist).'; exit 2 }
Initialize-DryRunFinale
Start-TelemetryWorker
Initialize-MediaSessionApi
Initialize-BrowserVolume
Initialize-SvclBackend
Restore-SavedDuckState
try {
    if (Test-AudioDiagReady) {
        Write-DjLog ("Audio sessions at startup (default output '{0}'): {1}" -f (Get-DefaultOutputName), (Get-SessionsBriefText))
    }
} catch { }
Sync-LiveClips
$pendingOpener = Get-PendingOpener
if ($null -ne $pendingOpener) {
    Write-DjLog ("Autopilot running. Spot {0} waits for '{1}' by '{2}'; earlier songs get nothing." -f $pendingOpener.Id, (Get-Prop $pendingOpener.Trigger 'title' ''), (Get-Prop $pendingOpener.Trigger 'artist' ''))
} else {
    Write-DjLog "Autopilot running. Start the Apple Music playlist; the welcome plays at the first song change (talking over the intro)."
}
if ([bool]$script:Config.EarlyStartEnabled) {
    Write-DjLog ("Early starts: on. Apple Music web reports no position, so the helper counts played time from each detected track start against the duration table; ducked spots, split lead-ins and stingers start about {0:n0} s before the song ends (fine polling every {1} ms near the end); pause boards fade the music to silence over {2} ms ending at the predicted end, then pause. Unknown or paused songs fall back to the song boundary (instant mute, then pause)." -f [double]$script:Config.EarlyStartSeconds, $script:Config.FinePollMilliseconds, $script:Config.PauseFadeLeadMs)
} else {
    Write-DjLog "Apple Music web typically does not report song position, so spots fire right after the next song starts ('song boundary')."
}
Write-Telemetry -Kind 'go_live' -Detail ("mode={0}; config={1}; run_of_show={2}; live_source={3}; early_start={4}; host={5}" -f $(if ($script:IsDryRun) { 'dry' } else { 'live' }), (Split-Path -Leaf $script:ConfigFileUsed), (Split-Path -Leaf ([string]$script:Config.RunOfShowPath)), $script:Config.LiveSource, [bool]$script:Config.EarlyStartEnabled, $env:COMPUTERNAME)

$script:LoopLastSync = Get-Date
$script:LoopLastStatus = Get-Date
try {
    while ($script:Running) { Invoke-LoopIteration }
} finally {
    try { Stop-UpdateBed -Why 'helper exiting' } catch { }
    if ($script:VolumeHeld) { Restore-BrowserVolume }
    Write-Telemetry -Kind 'heartbeat' -Detail 'helper exiting'
    Write-DjLog ("Telemetry: {0}" -f (Get-TelemetrySummary))
    Stop-TelemetryWorker
}
Write-DjLog "DJ Elf King is off the air. Stay festive."
