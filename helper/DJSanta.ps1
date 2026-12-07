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
$script:FirstPlayingAt = $null    # first time the helper saw music playing (opener wait clock)            # live clip name -> first time it was verified from the manifest

# Live clips
$script:LiveClips = @()           # verified, event-matching clips on disk
$script:FinalFlag = $false
$script:LastSyncMessage = 'not yet'
$script:LastSyncAt = $null
$script:RejectedLogged = @{}
$script:ManifestETag = ''
$script:ManifestVia = 'local'
$script:ApiBackoffUntil = $null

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
        MinGapMinutes             = 5
        MaxGapMinutes             = 10
        MaxBoundaryWaitSeconds    = 240
        UseTimelineForTrackEnd    = $true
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
        UpdateBedFile             = 'helper/assets/update-bed.mp3'
        UpdateBedEnabled          = $true
        UpdateBedGainDb           = -22.0
        UpdateBedFadeInMs         = 450
        UpdateBedLeadMs           = 500
        UpdateBedFadeOutMs        = 120
        UpdateBedLoopStartSec     = 0.15
        UpdateBedLoopEndSec       = 87.5
        UpdateBedCrossfadeMs      = 250
        LiveJoinGapMs             = 0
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
    $config.UpdateBedGainDb = [double]$config.UpdateBedGainDb
    $config.UpdateBedFadeInMs = [int]$config.UpdateBedFadeInMs
    $config.UpdateBedLeadMs = [int]$config.UpdateBedLeadMs
    $config.UpdateBedFadeOutMs = [int]$config.UpdateBedFadeOutMs
    $config.UpdateBedLoopStartSec = [double]$config.UpdateBedLoopStartSec
    $config.UpdateBedLoopEndSec = [double]$config.UpdateBedLoopEndSec
    $config.UpdateBedCrossfadeMs = [int]$config.UpdateBedCrossfadeMs
    $config.LiveJoinGapMs = [int]$config.LiveJoinGapMs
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
        Mode            = (Normalize-PlayMode ([string](Get-Prop (Get-Prop $ros 'finale' $null) 'mode' '')) (Get-DefaultPlayMode 'finale'))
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
    Write-DjLog ("Run of show: {0} items ({1} canned, {2} live), {3} spares." -f $items.Count, @($items | Where-Object { $_.Kind -eq 'canned' }).Count, @($items | Where-Object { $_.Kind -eq 'live' }).Count, $spares.Count)
    if ($script:ShowName) { Write-DjLog ("Run of show name: {0} ({1})" -f $script:ShowName, $path) }
    foreach ($it in $items) {
        if ($null -ne $it.Trigger) { Write-DjLog ("  spot {0} waits for the opener marker: '{1}' by '{2}'" -f $it.Id, (Get-Prop $it.Trigger 'title' ''), (Get-Prop $it.Trigger 'artist' '')) }
        if ($it.LeadIn) { Write-DjLog ("  spot {0} is a split live board: lead-in {1}, stand-in {2}, bed {3}" -f $it.Id, $it.LeadIn, $(if ($it.StandIn) { $it.StandIn } else { '(none)' }), $it.Bed) }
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
        if ($it.LeadIn) { $files += $it.LeadIn }
        if ($it.StandIn) { $files += $it.StandIn }
    }
    if ([bool]$script:Config.UpdateBedEnabled -and [string]$script:Config.UpdateBedFile) { $files += [string]$script:Config.UpdateBedFile }
    if ($script:Finale.SignoffFile) { $files += $script:Finale.SignoffFile }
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
    param([string]$Url, [string]$Accept = '*/*', [string]$ETag = '', [string]$OutFile = '')
    $req = [System.Net.WebRequest]::Create($Url)
    $req.Method = 'GET'
    $req.UserAgent = 'DJElfKingAutopilot/2.0'
    $req.Accept = $Accept
    $req.Timeout = 20000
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
    if ($script:Config.LiveSource -ne 'github' -or -not [bool]$script:Config.UseGitHubApi) { return $false }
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
        $m = Read-LiveManifest
        $liveDir = Join-Path (Join-Path $script:Config.CacheDir 'live') (([string]$script:Config.EventKey) -replace '[^A-Za-z0-9_.-]', '_')
        Ensure-Directory $liveDir
        $verified = @()
        $newCount = 0
        $finalEntry = $false
        foreach ($e in @(Get-Prop $m 'live' @())) {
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
                Write-DjLog ("LIVE CLIP FIRST SEEN in manifest (via {0}): slot {1} -> {2}{3}" -f $script:ManifestVia, $e.slot, $name, $lag)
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
                Write-DjLog ("Keeping verified live clip {0}: this manifest copy (via {1}) does not list it (stale raw copy?)." -f $old.Name, $script:ManifestVia)
            }
        }
        $script:LiveClips = $verified
        $topFinal = $false
        $topFinal = [bool](Get-Prop $m 'final' $false)
        $mEvent = [string](Get-Prop $m 'event_key' '')
        if ($topFinal -and $mEvent -and $mEvent -ne [string]$script:Config.EventKey) { $topFinal = $false }
        if (($topFinal -or $finalEntry) -and -not $script:FinalFlag) {
            $script:FinalFlag = $true
            Write-DjLog "FINAL flag is set in the manifest: finale at the next song boundary."
        }
        $script:LastSyncAt = Get-Date
        $script:LastSyncMessage = ("OK via {0}, {1} live clip(s) verified" -f $script:ManifestVia, $verified.Count)
        if ($newCount -gt 0) { $script:LastSyncMessage += (", {0} new" -f $newCount) }
    } catch {
        $script:LastSyncAt = Get-Date
        $script:LastSyncMessage = ("FAILED ({0})" -f $_.Exception.Message)
        Write-DjLog ("Sync failed, keeping what we have: {0}" -f $_.Exception.Message)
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
        if ($Kind -and $it.Kind -ne $Kind) { continue }
        return $it
    }
    return $null
}

function Get-LiveCandidate {
    # Newest verified live clip that is not played, not stale and not superseded.
    $lastCreated = ConvertFrom-Iso8601 ($script:State.last_live_created)
    $firstLive = Get-FirstUnconsumed -Kind 'live'
    $minOrder = 999999
    if ($null -ne $firstLive) { $minOrder = [int]$firstLive.Order }
    else { $minOrder = 0 }   # no live slots left on the timeline: overtime extras (OT5, OT6...)
    $best = $null
    foreach ($c in $script:LiveClips) {
        if ($c.Final) { continue }                                  # finals wait for the finale
        if ($c.Slot -eq $script:Finale.LiveSlot) { continue }
        if (@($script:State.played_live) -contains $c.Name) { continue }
        if ($null -ne $lastCreated -and $c.Created -le $lastCreated) { continue }   # superseded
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

# Decide what to play at this gap. Returns a plain plan object (Files, Label,
# Action + data); Apply-SpotPlan updates the saved progress afterwards.
function New-Plan {
    param([string[]]$Files, [string]$Label, [string]$Action)
    return New-Object psobject -Property @{
        Files = @($Files); Label = $Label; Action = $Action; IsFinale = ($Action -eq 'finale')
        LiveName = ''; LiveCreated = ''; LiveSlot = ''; LiveOrder = 0; CannedId = ''
        Mode = (Get-DefaultPlayMode $Action)
        Bed = $false; Split = $false; SkipNext = $null; Trigger = $null
    }
}

function Get-SpotPlan {
    if ($script:FinalFlag) {
        $files = @()
        $finalClip = $null
        foreach ($c in $script:LiveClips) {
            if (-not ($c.Final -or $c.Slot -eq $script:Finale.LiveSlot)) { continue }
            if ($null -eq $finalClip -or $c.Created -gt $finalClip.Created) { $finalClip = $c }
        }
        $label = 'FINALE: '
        if ($null -ne $finalClip) { $files += $finalClip.Path; $label += ("final live {0} + " -f $finalClip.Name) }
        else { $label += '(no final live clip, sign-off only) ' }
        $signoff = Get-CannedPath $script:Finale.SignoffFile $script:Finale.SignoffFallback
        if ($signoff) { $files += $signoff; $label += 'sign-off' }
        $plan = New-Plan -Files $files -Label $label -Action 'finale'
        $plan.Mode = [string]$script:Finale.Mode
        if ($null -ne $finalClip) {
            $plan.LiveName = $finalClip.Name
            if ($finalClip.Mode) { $plan.Mode = $finalClip.Mode }
        }
        return $plan
    }

    $live = Get-LiveCandidate
    $current = Get-FirstUnconsumed
    if ($null -ne $live -and ($live.Slot -eq 'next' -or $null -eq $current -or $current.Kind -eq 'live' -or $live.Order -le $current.Order)) {
        $plan = New-Plan -Files @($live.Path) -Label ("live {0} (slot {1})" -f $live.Name, $live.Slot) -Action 'live'
        $plan.LiveName = $live.Name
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

    # Split live board with no live clip ready: lead-in + stand-in (or the lead-in alone). Never dead air.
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

function Apply-SpotPlan {
    param($Plan)
    switch ($Plan.Action) {
        'finale' {
            if ($Plan.LiveName) { $script:State.played_live = @($script:State.played_live) + $Plan.LiveName }
            $script:State.finale_done = $true
        }
        'live' {
            $script:State.played_live = @($script:State.played_live) + $Plan.LiveName
            $script:State.last_live_created = $Plan.LiveCreated
            if ($Plan.LiveSlot -eq 'next') {
                $cur = Get-FirstUnconsumed
                if ($null -ne $cur -and $cur.Kind -eq 'live') { Set-Consumed $cur.Id }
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

# Open a clip without playing it (lets a split board open every file before the music pauses,
# so the lead-in -> live join is tight and an unreadable file never leaves Apple Music paused).
function Open-ClipPlayer {
    param([string]$Path, [double]$Volume = 1.0)
    $full = (Resolve-Path -LiteralPath $Path).ProviderPath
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
    try {
        $duration = $Clip.Duration
        $player.Volume = $Volume
        Write-DjLog ("  playing {0} ({1:n2}s) at voice volume {2:n2}" -f $Clip.Name, $duration.TotalSeconds, $Volume)
        $player.Play()
        $player.Volume = $Volume
        $hardStop = $duration.TotalMilliseconds + 5000
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while ($player.Position -lt $duration -and $sw.ElapsedMilliseconds -lt $hardStop) {
            if ([Console]::KeyAvailable) {
                $k = [Console]::ReadKey($true)
                if ($k.Key -eq 'Q') {
                    $script:Running = $false
                    Write-DjLog "Quit requested during a spot; stopping the clip."
                    break
                }
            }
            if ($null -ne $OnTick) {
                try { & $OnTick $player.Position.TotalSeconds } catch { Write-DjLog ("  tick error: {0}" -f $_.Exception.Message) }
            }
            Start-Sleep -Milliseconds 40
        }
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
    if (-not [bool]$script:Config.UpdateBedEnabled) { return $false }
    if ($null -ne $script:Bed) { return $true }
    $path = Get-CannedPath ([string]$script:Config.UpdateBedFile) ''
    if (-not $path) { Write-DjLog ("  update bed file missing ({0}); this board plays without a bed." -f $script:Config.UpdateBedFile); return $false }
    if (-not (Test-MusicConfirmedStopped)) {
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
        Loops = 0; StartedAt = (Get-Date)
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
    if ($fin -gt 0 -and $ms -lt $fin) { $g = $ms / $fin }
    $level = [double]$bed.Target * $g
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
        Start-Sleep -Milliseconds 20
    }
}

function Wait-UpdateBedLead {
    # The voice starts UpdateBedLeadMs after the bed (the fade-in begins about 0.5 s before the voice).
    if ($null -eq $script:Bed) { return }
    $left = [int]$script:Config.UpdateBedLeadMs - [int]((Get-Date) - $script:Bed.StartedAt).TotalMilliseconds
    if ($left -gt 0) { Wait-WithBed -Ms $left }
}

function Stop-UpdateBed {
    param([string]$Why = 'done')
    $bed = $script:Bed
    if ($null -eq $bed) { return }
    $script:Bed = $null
    try {
        $fo = [int]$script:Config.UpdateBedFadeOutMs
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

function Invoke-Spot {
    param([string]$Reason)
    $plan = $null
    try { $plan = Get-SpotPlan } catch { Write-DjLog ("Could not pick a spot: {0}" -f $_.Exception.Message) }
    if ($null -eq $plan -or @($plan.Files).Count -eq 0) {
        Write-DjLog ("Spot due ({0}) but nothing is playable; letting the music run." -f $Reason)
        Reset-Gap
        return
    }
    $mode = Normalize-PlayMode ([string]$plan.Mode) (Get-DefaultPlayMode $plan.Action)
    $plan.Mode = $mode
    Write-DjLog ("SPOT ({0}): {1}  [mode={2}]" -f $Reason, $plan.Label, $mode)
    if ($plan.LiveName) {
        $seen = $null
        if ($script:LiveSeen.ContainsKey($plan.LiveName)) { $seen = $script:LiveSeen[$plan.LiveName] }
        if ($null -ne $seen) { Write-DjLog ("  LIVE CLIP PLAYING: {0} (first seen {1}, {2:n1} min ago)" -f $plan.LiveName, $seen.ToString('HH:mm:ss'), ((Get-Date) - $seen).TotalMinutes) }
    }
    $how = ''
    $played = $false
    $voiceVol = [double]$script:Config.Volume
    $special = ([bool]$plan.Split -or [bool]$plan.Bed -or $null -ne $plan.SkipNext)
    $opened = @()
    $bedOn = $false
    $openerRestored = $false
    $script:Opener = $null
    try {
        if ($special) {
            # Open every file before touching the music (tight join; a bad file never strands a pause).
            foreach ($f in @($plan.Files)) {
                try { $opened += (Open-ClipPlayer -Path $f -Volume 0) }
                catch { Write-DjLog ("  could not open {0} ({1}); skipping that part." -f $f, $_.Exception.Message) }
            }
            if ($opened.Count -eq 0) { throw "no part of this spot could be opened" }
        }
        if ($script:IsDryRun) {
            if ($mode -eq 'duck') {
                $voiceVol = [double]$script:Config.DuckVoiceVolume
                Write-DjLog ("  DRY RUN: would duck the browser to {0:n0}% (no volume change, music keeps playing)." -f (100.0 * [double]$script:Config.DuckLevel))
            } else {
                Write-DjLog "  DRY RUN: would pause the browser, play this clip, then fade back in."
            }
        } elseif ($mode -eq 'duck') {
            if (Enter-BrowserVolume) {
                $duck = [double]$script:Config.DuckLevel
                Invoke-VolumeFade -FromFactor 1.0 -TargetFactor $duck -Ms ([int]$script:Config.FadeDownMs) -Label ("down to {0:n0}%" -f (100.0 * $duck))
                if ($script:Running -and [int]$script:Config.PreRollMs -gt 0) { Start-Sleep -Milliseconds ([int]$script:Config.PreRollMs) }
                $voiceVol = [double]$script:Config.DuckVoiceVolume
            } else {
                Write-DjLog "  falling back to a full pause for this spot."
                $how = Pause-BrowserMusic
            }
        } else {
            # Pause mode: optional quick fade to silence, pause, play, resume, fade back in.
            if (Enter-BrowserVolume) {
                Invoke-VolumeFade -FromFactor 1.0 -TargetFactor 0.0 -Ms ([int]$script:Config.PauseFadeDownMs) -Label 'down to silence before pause'
            }
            $how = Pause-BrowserMusic
        }

        if ([bool]$plan.Bed -and $mode -eq 'pause' -and $script:Running) {
            if ($script:IsDryRun) { Write-DjLog "  DRY RUN: would start the update bed under this board (music is not paused in dry-run mode)." }
            else { $bedOn = Start-UpdateBed }
        }

        if ($special) {
            $count = $opened.Count
            for ($i = 0; $i -lt $count; $i++) {
                $clip = $opened[$i]
                if (-not $script:Running) { break }
                $tick = $null
                if ($bedOn) { $tick = { param($pos) Update-UpdateBed } }
                if ($i -eq 0 -and $null -ne $plan.SkipNext -and $mode -eq 'duck') {
                    Initialize-OpenerSkip -Clip $clip -Spec $plan.SkipNext
                    $tick = { param($pos) Invoke-OpenerTick -ClipPos $pos }
                }
                if ($i -eq 0 -and $bedOn) { Wait-UpdateBedLead }
                if ($i -gt 0 -and [int]$script:Config.LiveJoinGapMs -gt 0) { Wait-WithBed -Ms ([int]$script:Config.LiveJoinGapMs) }
                if ($i -gt 0) { Write-DjLog ("  join -> part {0} of {1}" -f ($i + 1), $count) }
                $opened[$i] = $null
                Play-ClipPlayer -Clip $clip -Volume $voiceVol -OnTick $tick -NoTail:($i -lt ($count - 1))
                $script:RecentFiles = @($script:RecentFiles + $clip.Path | Select-Object -Last 4)
                $played = $true
            }
            if ($null -ne $script:Opener) {
                if (-not $script:Opener.Skipped) { Write-DjLog "  opener: the clip ended before the planned Next (check the clip length)." }
                if (-not $script:Opener.Restored) { Restore-OpenerVolume -Why 'clip ended first' }
                $openerRestored = [bool]$script:Opener.Restored
            }
        } else {
            foreach ($f in @($plan.Files)) {
                if (-not $script:Running) { break }
                Play-Mp3File -Path $f -Volume $voiceVol
                $script:RecentFiles = @($script:RecentFiles + $f | Select-Object -Last 4)
                $played = $true
            }
        }
        if ($bedOn) { Stop-UpdateBed -Why 'board finished'; $bedOn = $false }

        if (-not $script:IsDryRun -and $script:Running -and $script:VolumeHeld -and -not $how -and -not $openerRestored) {
            # Duck mode, still playing: short tail, then fade back up.
            if ([int]$script:Config.TailMs -gt 0) { Start-Sleep -Milliseconds ([int]$script:Config.TailMs) }
            if ($script:Running) {
                Invoke-VolumeFade -FromFactor ([double]$script:Config.DuckLevel) -TargetFactor 1.0 -Ms ([int]$script:Config.FadeUpMs) -Label 'up to original'
            }
        }
    } catch {
        Write-DjLog ("Spot playback failed: {0}" -f $_.Exception.Message)
    } finally {
        # The bed is always gone BEFORE Apple Music resumes (Jeff's rule: the bed never overlaps music).
        try { Stop-UpdateBed -Why 'before resume' } catch { }
        foreach ($c in $opened) { Close-ClipPlayer $c }
        $script:Opener = $null
        # Always restore music and the original per-app volume, even on error or quit.
        if ($how) {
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
        if ($script:VolumeHeld) { Restore-BrowserVolume }
    }
    # Apply even on a playback error, so a broken file is not retried forever.
    try { Apply-SpotPlan $plan } catch { Write-DjLog ("State update failed: {0}" -f $_.Exception.Message) }
    $script:State.spots_played = [int]$script:State.spots_played + 1
    Save-State
    Reset-Gap
    if (-not $played) { Write-DjLog "  (spot did not play cleanly; moving on)" }
    if ($plan.IsFinale) {
        Write-DjLog "Finale done. Autopilot stopping; the music keeps playing."
        $script:Running = $false
    } elseif ($script:StopAfterLastItem -and $null -eq (Get-FirstUnconsumed)) {
        Write-DjLog ("Run of show complete ({0} spot(s) played). Autopilot stopping; the music keeps playing." -f $script:State.spots_played)
        $script:Running = $false
    }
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
    $gap = Get-GapMinutes
    if ($script:FinalFlag) { return ($gap -ge 0.5) }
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
    $saved = $script:SongsSinceSpot
    $script:SongsSinceSpot = $saved + 1
    try { return (Test-SpotDue) } finally { $script:SongsSinceSpot = $saved }
}

function Step-Autopilot {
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

    # Opener marker: the first item waits for its song (title AND artist). Pre-show songs get nothing.
    $openerItem = Get-PendingOpener
    if ($null -ne $openerItem) {
        if ($boundary) {
            if (Test-TrackMatch -Snap $snap -Trigger $openerItem.Trigger) {
                $script:OpenerSeenAt = $now
                Write-DjLog ("OPENER MARKER matched: {0}" -f $script:CurrentTitle)
            } else {
                Write-DjLog ("  not the opener (pre-show): {0}; spot {1} waits for '{2}' by '{3}'" -f $script:CurrentTitle, $openerItem.Id, (Get-Prop $openerItem.Trigger 'title' ''), (Get-Prop $openerItem.Trigger 'artist' ''))
            }
        }
        if ($null -ne $script:OpenerSeenAt) {
            if ($snap.Status -eq 'Playing' -and (Test-TrackMatch -Snap $snap -Trigger $openerItem.Trigger)) {
                $script:OpenerSeenAt = $null
                Invoke-Spot -Reason 'opener marker'
                return
            }
            if (($now - $script:OpenerSeenAt).TotalSeconds -gt 8) { $script:OpenerSeenAt = $null }
        }
        $waitFrom = $script:StartedAt
        if ($null -ne $script:FirstPlayingAt) { $waitFrom = $script:FirstPlayingAt }
        if ($null -eq $script:FirstPlayingAt -or ($now - $waitFrom).TotalMinutes -lt [double]$script:Config.OpenerMaxWaitMinutes) {
            $script:DueSince = $null
            $script:PausedSince = $null
            return
        }
        $script:OpenerGaveUp = $true
        Write-DjLog ("Opener marker not seen within {0} min of the music starting; spot {1} falls back to the normal first-spot rule (next song boundary)." -f $script:Config.OpenerMaxWaitMinutes, $openerItem.Id)
    }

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

    # 3. Pre-end trigger: pause in the last second of the song, so the next song does not bleed in.
    if ([bool]$script:Config.UseTimelineForTrackEnd -and $snap.HasTimeline -and $snap.Status -eq 'Playing') {
        $remaining = $snap.EndSec - $snap.PositionSec
        if ($remaining -le [double]$script:Config.EndOfTrackLeadSeconds -and $remaining -ge -2 -and (Test-SpotDueAtNextBoundary)) {
            $script:SongsSinceSpot += 1
            Invoke-Spot -Reason ("end of track, {0:n1}s left" -f $remaining)
            # The boundary right after resume belongs to the song we just counted.
            $script:SkipChangeUntil = (Get-Date).AddSeconds(45)
            return
        }
    }

    if (-not (Test-SpotDue)) { $script:DueSince = $null; $script:PausedSince = $null; return }
    if ($null -eq $script:DueSince) {
        $script:DueSince = $now
        Write-DjLog ("Spot is due ({0} song(s), {1:n1} min since last spot); waiting for a song boundary." -f $script:SongsSinceSpot, (Get-GapMinutes))
    }

    # 4. Decide when to fire.
    if (-not $snap.Present) {
        # API works but the browser session is gone: no music to pause. Avoid long silence.
        if ((Get-GapMinutes) -ge [double]$script:Config.MaxGapMinutes -or $null -eq $script:LastSpotAt -or $script:FinalFlag) {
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
    if ($script:FinalFlag -and ($now - $script:DueSince).TotalSeconds -ge [int]$script:Config.MaxBoundaryWaitSeconds) {
        Invoke-Spot -Reason 'finale, no boundary in time'
    }
}

# ---------------------------------------------------------------------------
# Console
# ---------------------------------------------------------------------------

function Write-Banner {
    $mode = 'LIVE (canned spots duck over the intro; live boards pause, then fade in)'
    if ($script:IsDryRun) { $mode = 'DRY RUN (spots play; no duck, no pause)' }
    Write-Host ""
    Write-Host "============================================================"
    Write-Host " DJ ELF KING AUTOPILOT  |  Christmas Lights Bingo"
    Write-Host "============================================================"
    Write-Host (" MODE:      {0}" -f $mode)
    Write-Host (" EVENT KEY: {0}   live source: {1}" -f $script:Config.EventKey, $script:Config.LiveSource)
    Write-Host (" TIMING:    every {0} songs, min {1} / max {2} min between spots" -f $script:Config.SongsBetweenSpots, $script:Config.MinGapMinutes, $script:Config.MaxGapMinutes)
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
    if ($null -ne $cur) { $next = ("{0} [{1}]" -f $cur.Id, $cur.Kind) }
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
Initialize-MediaSessionApi
Initialize-BrowserVolume
Initialize-SvclBackend
Restore-SavedDuckState
Sync-LiveClips
$pendingOpener = Get-PendingOpener
if ($null -ne $pendingOpener) {
    Write-DjLog ("Autopilot running. Spot {0} waits for '{1}' by '{2}'; earlier songs get nothing." -f $pendingOpener.Id, (Get-Prop $pendingOpener.Trigger 'title' ''), (Get-Prop $pendingOpener.Trigger 'artist' ''))
} else {
    Write-DjLog "Autopilot running. Start the Apple Music playlist; the welcome plays at the first song change (talking over the intro)."
}
Write-DjLog "Apple Music web typically does not report song position, so spots fire right after the next song starts ('song boundary')."

$lastSync = Get-Date
$lastStatus = Get-Date
try {
    while ($script:Running) {
        try {
            if (((Get-Date) - $lastSync).TotalSeconds -ge [int]$script:Config.SyncIntervalSeconds) {
                Sync-LiveClips
                $lastSync = Get-Date
            }
            Step-Autopilot
            if (((Get-Date) - $lastStatus).TotalSeconds -ge [int]$script:Config.StatusEverySeconds) {
                Write-Status
                $lastStatus = Get-Date
            }
            while ($script:Running -and [Console]::KeyAvailable) {
                $key = [Console]::ReadKey($true)
                if ($key.Key -eq 'Q') { $script:Running = $false; Write-DjLog 'Quit key pressed.' }
            }
        } catch {
            Write-DjLog ("Loop error (continuing): {0}" -f $_.Exception.Message)
            Start-Sleep -Seconds 2
        }
        if ($script:Running) { Start-Sleep -Milliseconds ([int]$script:Config.PollIntervalMilliseconds) }
    }
} finally {
    try { Stop-UpdateBed -Why 'helper exiting' } catch { }
    if ($script:VolumeHeld) { Restore-BrowserVolume }
}
Write-DjLog "DJ Elf King is off the air. Stay festive."
