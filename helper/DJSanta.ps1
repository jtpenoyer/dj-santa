#requires -Version 5.1
<#
.SYNOPSIS
    DJ Santa helper for Christmas Lights Bingo.

.DESCRIPTION
    Watches the browser's Apple Music playback via the Windows media session API,
    pauses at a track change when a clip is due, plays a pre-recorded Santa MP3
    with no extra player window, then resumes the music.

    Hotkeys work only while this console window is focused (no global hooks):
      N  Play the next clip now
      S  Play the sign-off clip now
      K  Kill switch (toggle automatic and manual interjections)
      Q  Quit

    Run via Start-DJSanta.bat so the process starts in STA mode with
    -ExecutionPolicy Bypass. Windows PowerShell 5.1, no installs required.

.PARAMETER DryRun
    Force dry-run: play clips without pausing Apple Music.

.PARAMETER Live
    Force live mode even if config.json has DryRun set to true.

.PARAMETER ConfigPath
    Optional path to a config JSON file. Defaults to config.json beside this script.
#>
param(
    [switch]$DryRun,
    [switch]$Live,
    [string]$ConfigPath
)

# MediaPlayer needs STA. The .bat already passes -STA; this is a safety net.
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $arg = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', $MyInvocation.MyCommand.Path)
    if ($DryRun) { $arg += '-DryRun' }
    if ($Live) { $arg += '-Live' }
    if ($ConfigPath) { $arg += @('-ConfigPath', $ConfigPath) }
    & powershell.exe $arg
    exit $LASTEXITCODE
}

Set-StrictMode -Version Latest

$script:HelperDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:RepoRoot = Split-Path -Parent $script:HelperDir
$script:Running = $true
$script:Killed = $false
$script:SessionApiOk = $false
$script:SessionManager = $null
$script:AsTaskMethod = $null
$script:UsedMediaKeyFallback = $false
$script:Manifest = $null
$script:LastSyncOk = $false
$script:LastSyncMessage = 'not yet'
$script:LastSyncAt = $null
$script:PlayedIds = @()
$script:LastTrackKey = $null
$script:HaveSeenTrack = $false
$script:SongCount = 0
$script:SongsSinceClip = 0
$script:CurrentTitle = '(none)'
$script:CurrentArtist = ''
$script:CurrentStatus = 'unknown'
$script:LastClipId = ''
$script:LastError = ''
$script:IsDryRun = $true

# ---------------------------------------------------------------------------
# Startup housekeeping
# ---------------------------------------------------------------------------

function Unblock-HelperFiles {
    $targets = @($script:HelperDir)
    if (Test-Path -LiteralPath $script:RepoRoot) { $targets += $script:RepoRoot }
    foreach ($dir in $targets) {
        Get-ChildItem -Path $dir -Recurse -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -match '\.(ps1|bat|psm1|psd1|json)$' } |
            ForEach-Object {
                try { Unblock-File -Path $_.FullName -ErrorAction SilentlyContinue } catch { }
            }
    }
}

function Get-DefaultConfig {
    return @{
        SongsBetweenClips            = 3
        BrowserAppIdMatch            = 'chrome|msedge|firefox|microsoftedge'
        CacheDir                     = ''
        Volume                       = 0.85
        DryRun                       = $true
        SyncIntervalSeconds          = 60
        ManifestUrl                  = 'https://raw.githubusercontent.com/jtpenoyer/dj-santa/main/manifest.json'
        LeaderboardMaxAgeMinutes     = 10
        AllowExampleLeaderboard      = $true
        PlayIntroOnFirstTrackChange  = $true
        PollIntervalMilliseconds     = 400
    }
}

function Read-Config {
    param([string]$Path)
    $config = Get-DefaultConfig
    if (-not $Path) {
        $Path = Join-Path $script:HelperDir 'config.json'
    }
    if (Test-Path -LiteralPath $Path) {
        try {
            $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
            $json = $raw | ConvertFrom-Json
            foreach ($key in @($config.Keys)) {
                if ($json.PSObject.Properties.Name -contains $key) {
                    $config[$key] = $json.$key
                }
            }
        } catch {
            Write-Host ("WARNING: Could not read config at {0}: {1}. Using defaults." -f $Path, $_.Exception.Message)
        }
    } else {
        Write-Host ("Config not found at {0}. Using defaults." -f $Path)
    }

    if ([string]::IsNullOrWhiteSpace([string]$config.CacheDir)) {
        $config.CacheDir = Join-Path $script:HelperDir 'cache'
    }
    $config.SongsBetweenClips = [int]$config.SongsBetweenClips
    $config.SyncIntervalSeconds = [int]$config.SyncIntervalSeconds
    $config.LeaderboardMaxAgeMinutes = [int]$config.LeaderboardMaxAgeMinutes
    $config.PollIntervalMilliseconds = [int]$config.PollIntervalMilliseconds
    $config.Volume = [double]$config.Volume
    if ($config.Volume -lt 0) { $config.Volume = 0 }
    if ($config.Volume -gt 1) { $config.Volume = 1 }
    if ($config.SongsBetweenClips -lt 1) { $config.SongsBetweenClips = 1 }
    if ($config.PollIntervalMilliseconds -lt 200) { $config.PollIntervalMilliseconds = 200 }
    return $config
}

function Enable-Tls12 {
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    } catch { }
}

function Write-Info {
    param([string]$Message)
    Write-Host ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $Message)
}

function ConvertFrom-Iso8601 {
    param([string]$Value)
    if ([string]::IsNullOrWhiteSpace($Value)) { return $null }
    try {
        return [DateTimeOffset]::Parse($Value, [System.Globalization.CultureInfo]::InvariantCulture)
    } catch {
        try { return [DateTimeOffset]::Parse($Value) } catch { return $null }
    }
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
            } else {
                continue
            }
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
            } |
            Select-Object -First 1
    }
}

function Wait-WinRtAsync {
    param(
        [Parameter(Mandatory = $true)]$Operation,
        [Type]$ResultType
    )

    if ($null -ne $script:AsTaskMethod -and $null -ne $ResultType) {
        $asTask = $script:AsTaskMethod.MakeGenericMethod($ResultType)
        $netTask = $asTask.Invoke($null, @($Operation))
        if (-not $netTask.Wait(10000)) {
            throw "Timed out waiting for a WinRT operation."
        }
        if ($netTask.IsFaulted) {
            if ($netTask.Exception.InnerException) { throw $netTask.Exception.InnerException }
            throw $netTask.Exception
        }
        return $netTask.Result
    }

    # Fallback if AsTask could not be bound: poll IAsyncOperation.Status.
    $deadline = (Get-Date).AddSeconds(10)
    while ($Operation.Status.ToString() -eq 'Started') {
        if ((Get-Date) -gt $deadline) { throw "Timed out waiting for a WinRT operation." }
        Start-Sleep -Milliseconds 20
    }
    if ($Operation.Status.ToString() -ne 'Completed') {
        throw ("WinRT operation did not complete: {0}" -f $Operation.Status)
    }
    return $Operation.GetResults()
}

function Initialize-MediaSessionApi {
    try {
        Initialize-WinRtAwaiter
        $null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager, Windows.Media.Control, ContentType = WindowsRuntime]
        $null = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties, Windows.Media.Control, ContentType = WindowsRuntime]
        $op = [Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager]::RequestAsync()
        $script:SessionManager = Wait-WinRtAsync -Operation $op -ResultType ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionManager])
        $script:SessionApiOk = $true
        Write-Info "Media session API ready."
    } catch {
        $script:SessionApiOk = $false
        $script:LastError = $_.Exception.Message
        Write-Host "WARNING: Could not initialize the Windows media session API."
        Write-Host ("  {0}" -f $_.Exception.Message)
        Write-Host "  Automatic track-change detection is disabled. Press N to play a clip, which will use the Play/Pause media key as a fallback."
    }
}

function Get-BrowserMediaSession {
    if (-not $script:SessionApiOk -or $null -eq $script:SessionManager) { return $null }
    try {
        $sessions = $script:SessionManager.GetSessions()
        $match = [string]$script:Config.BrowserAppIdMatch
        $candidates = @()
        foreach ($session in $sessions) {
            $appId = ''
            try { $appId = [string]$session.SourceAppUserModelId } catch { $appId = '' }
            if ([string]::IsNullOrWhiteSpace($appId)) { continue }
            if ($appId -notmatch $match) { continue }
            $status = 'Unknown'
            try { $status = $session.GetPlaybackInfo().PlaybackStatus.ToString() } catch { }
            $candidates += New-Object psobject -Property @{
                Session = $session
                AppId   = $appId
                Status  = $status
            }
        }
        if ($candidates.Count -eq 0) { return $null }
        $playing = @($candidates | Where-Object { $_.Status -eq 'Playing' })
        if ($playing.Count -gt 0) { return $playing[0] }
        $paused = @($candidates | Where-Object { $_.Status -eq 'Paused' })
        if ($paused.Count -gt 0) { return $paused[0] }
        return $candidates[0]
    } catch {
        $script:LastError = $_.Exception.Message
        return $null
    }
}

function Get-SessionTrackInfo {
    param($SessionInfo)
    $result = @{
        Title  = ''
        Artist = ''
        Status = 'Unknown'
        AppId  = ''
    }
    if ($null -eq $SessionInfo) { return $result }
    $result.AppId = [string]$SessionInfo.AppId
    $result.Status = [string]$SessionInfo.Status
    try {
        $op = $SessionInfo.Session.TryGetMediaPropertiesAsync()
        $props = Wait-WinRtAsync -Operation $op -ResultType ([Windows.Media.Control.GlobalSystemMediaTransportControlsSessionMediaProperties])
        if ($null -ne $props) {
            $result.Title = [string]$props.Title
            $result.Artist = [string]$props.Artist
        }
    } catch {
        $script:LastError = $_.Exception.Message
    }
    return $result
}

function Initialize-MediaKeys {
    if (([System.Management.Automation.PSTypeName]'MediaKeys').Type) { return }
    Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class MediaKeys {
    public const byte VK_MEDIA_PLAY_PAUSE = 0xB3;
    public const uint KEYEVENTF_EXTENDEDKEY = 0x0001;
    public const uint KEYEVENTF_KEYUP = 0x0002;
    [DllImport("user32.dll")]
    public static extern void keybd_event(byte bVk, byte bScan, uint dwFlags, UIntPtr dwExtraInfo);
    public static void PlayPause() {
        keybd_event(VK_MEDIA_PLAY_PAUSE, 0, KEYEVENTF_EXTENDEDKEY, UIntPtr.Zero);
        keybd_event(VK_MEDIA_PLAY_PAUSE, 0, KEYEVENTF_EXTENDEDKEY | KEYEVENTF_KEYUP, UIntPtr.Zero);
    }
}
"@
}

function Send-MediaPlayPause {
    Initialize-MediaKeys
    [MediaKeys]::PlayPause()
    $script:UsedMediaKeyFallback = $true
}

function Pause-BrowserMusic {
    $info = Get-BrowserMediaSession
    if ($null -ne $info) {
        $status = [string]$info.Status
        if ($status -ne 'Playing') {
            Write-Info ("Browser session is {0}; not sending pause." -f $status)
            return $false
        }
        try {
            $ok = Wait-WinRtAsync -Operation $info.Session.TryPauseAsync() -ResultType ([bool])
            if ($ok) {
                Start-Sleep -Milliseconds 250
                return $true
            }
            Write-Info "TryPauseAsync returned false; falling back to the media key."
        } catch {
            Write-Info ("TryPauseAsync failed ({0}); falling back to the media key." -f $_.Exception.Message)
        }
    } else {
        Write-Info "No browser media session found; falling back to the media key."
    }
    Send-MediaPlayPause
    Start-Sleep -Milliseconds 250
    return $true
}

function Resume-BrowserMusic {
    $info = Get-BrowserMediaSession
    if ($null -ne $info) {
        try {
            $ok = Wait-WinRtAsync -Operation $info.Session.TryPlayAsync() -ResultType ([bool])
            if ($ok) { return }
            Write-Info "TryPlayAsync returned false; falling back to the media key."
        } catch {
            Write-Info ("TryPlayAsync failed ({0}); falling back to the media key." -f $_.Exception.Message)
        }
    }
    Send-MediaPlayPause
}

# ---------------------------------------------------------------------------
# Clip cache, sync, selection
# ---------------------------------------------------------------------------

function Get-CacheClipsDir {
    return (Join-Path $script:Config.CacheDir 'clips')
}

function Get-PlayedPath {
    return (Join-Path $script:Config.CacheDir 'played.json')
}

function Get-CachedManifestPath {
    return (Join-Path $script:Config.CacheDir 'manifest.json')
}

function Ensure-Directory {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path -Force | Out-Null
    }
}

function Read-PlayedLog {
    $path = Get-PlayedPath
    $script:PlayedIds = @()
    if (Test-Path -LiteralPath $path) {
        try {
            $json = (Get-Content -LiteralPath $path -Raw -Encoding UTF8) | ConvertFrom-Json
            if ($json.PSObject.Properties.Name -contains 'played') {
                foreach ($item in @($json.played)) {
                    if ($item.PSObject.Properties.Name -contains 'id') {
                        $script:PlayedIds += [string]$item.id
                    } elseif ($item -is [string]) {
                        $script:PlayedIds += $item
                    }
                }
            }
        } catch {
            Write-Info ("Could not read played log: {0}" -f $_.Exception.Message)
        }
    }
}

function Save-PlayedLog {
    param([string]$ClipId)
    $script:PlayedIds += $ClipId
    $entries = @()
    $path = Get-PlayedPath
    if (Test-Path -LiteralPath $path) {
        try {
            $existing = (Get-Content -LiteralPath $path -Raw -Encoding UTF8) | ConvertFrom-Json
            if ($existing.PSObject.Properties.Name -contains 'played') {
                foreach ($item in @($existing.played)) { $entries += $item }
            }
        } catch { }
    }
    $entries += New-Object psobject -Property @{
        id       = $ClipId
        playedAt = [DateTimeOffset]::Now.ToString('o')
    }
    Ensure-Directory (Split-Path -Parent $path)
    $payload = New-Object psobject -Property @{ played = @($entries) }
    ($payload | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $path -Encoding UTF8
}

function Copy-BundledClipsToCache {
    $bundled = Join-Path $script:RepoRoot 'manifest.json'
    if (-not (Test-Path -LiteralPath $bundled)) { return }
    try {
        $manifest = (Get-Content -LiteralPath $bundled -Raw -Encoding UTF8) | ConvertFrom-Json
    } catch { return }

    Ensure-Directory $script:Config.CacheDir
    Ensure-Directory (Get-CacheClipsDir)
    $cachedManifest = Get-CachedManifestPath
    if (-not (Test-Path -LiteralPath $cachedManifest)) {
        Copy-Item -LiteralPath $bundled -Destination $cachedManifest -Force
    }
    foreach ($clip in @($manifest.clips)) {
        $rel = [string]$clip.file
        if ([string]::IsNullOrWhiteSpace($rel)) { continue }
        $src = Join-Path $script:RepoRoot ($rel.Replace('/', '\'))
        $dest = Join-Path $script:Config.CacheDir ($rel.Replace('/', '\'))
        $destDir = Split-Path -Parent $dest
        Ensure-Directory $destDir
        if ((Test-Path -LiteralPath $src) -and -not (Test-Path -LiteralPath $dest)) {
            Copy-Item -LiteralPath $src -Destination $dest -Force
        }
    }
    if ($null -eq $script:Manifest) {
        try { $script:Manifest = (Get-Content -LiteralPath $cachedManifest -Raw -Encoding UTF8) | ConvertFrom-Json } catch { }
    }
}

function Get-ManifestBaseUrl {
    $url = [string]$script:Config.ManifestUrl
    $trim = $url.TrimEnd('/')
    $slash = $trim.LastIndexOf('/')
    if ($slash -gt 0) { return $trim.Substring(0, $slash) }
    return $trim
}

function Invoke-Download {
    param([string]$Url, [string]$OutFile)
    $tmp = $OutFile + '.download'
    $dir = Split-Path -Parent $OutFile
    Ensure-Directory $dir
    Invoke-WebRequest -Uri $Url -OutFile $tmp -UseBasicParsing -UserAgent 'DJSantaHelper/1.0' -TimeoutSec 30
    if (Test-Path -LiteralPath $OutFile) { Remove-Item -LiteralPath $OutFile -Force }
    Move-Item -LiteralPath $tmp -Destination $OutFile -Force
}

function Sync-ClipsFromGitHub {
    $url = [string]$script:Config.ManifestUrl
    try {
        $tmpManifest = Join-Path $script:Config.CacheDir 'manifest.json.download'
        Invoke-Download -Url $url -OutFile $tmpManifest
        $fresh = (Get-Content -LiteralPath $tmpManifest -Raw -Encoding UTF8) | ConvertFrom-Json
        $base = Get-ManifestBaseUrl
        $downloaded = 0
        foreach ($clip in @($fresh.clips)) {
            $rel = [string]$clip.file
            if ([string]::IsNullOrWhiteSpace($rel)) { continue }
            $clipUrl = $null
            if ($clip.PSObject.Properties.Name -contains 'url' -and -not [string]::IsNullOrWhiteSpace([string]$clip.url)) {
                $clipUrl = [string]$clip.url
            } else {
                $clipUrl = ($base.TrimEnd('/') + '/' + ($rel.TrimStart('/')))
            }
            $dest = Join-Path $script:Config.CacheDir ($rel.Replace('/', '\'))
            $needs = $true
            if (Test-Path -LiteralPath $dest) {
                $needs = $false
                # Re-download if the manifest created stamp is newer than the cached file.
                if ($clip.PSObject.Properties.Name -contains 'created') {
                    $created = ConvertFrom-Iso8601 ([string]$clip.created)
                    if ($null -ne $created) {
                        $localWrite = (Get-Item -LiteralPath $dest).LastWriteTimeUtc
                        if ($created.UtcDateTime -gt $localWrite.AddSeconds(2)) { $needs = $true }
                    }
                }
            }
            if ($needs) {
                Invoke-Download -Url $clipUrl -OutFile $dest
                $downloaded += 1
            }
        }
        $finalPath = Get-CachedManifestPath
        if (Test-Path -LiteralPath $finalPath) { Remove-Item -LiteralPath $finalPath -Force }
        Move-Item -LiteralPath $tmpManifest -Destination $finalPath -Force
        $script:Manifest = $fresh
        $script:LastSyncOk = $true
        $script:LastSyncAt = Get-Date
        if ($downloaded -gt 0) {
            $script:LastSyncMessage = ("OK, {0} new clip(s)" -f $downloaded)
        } else {
            $script:LastSyncMessage = 'OK, cache up to date'
        }
        Write-Info ("Sync {0}." -f $script:LastSyncMessage)
        return $true
    } catch {
        $script:LastSyncOk = $false
        $script:LastSyncAt = Get-Date
        $script:LastSyncMessage = ("FAILED: {0}" -f $_.Exception.Message)
        $script:LastError = $_.Exception.Message
        Write-Info ("Sync failed; using cached / bundled clips. ({0})" -f $_.Exception.Message)
        $cached = Get-CachedManifestPath
        if ($null -eq $script:Manifest -and (Test-Path -LiteralPath $cached)) {
            try { $script:Manifest = (Get-Content -LiteralPath $cached -Raw -Encoding UTF8) | ConvertFrom-Json } catch { }
        }
        return $false
    }
}

function Get-ClipLocalPath {
    param($Clip)
    $rel = [string]$Clip.file
    if ([string]::IsNullOrWhiteSpace($rel)) { return $null }
    $inCache = Join-Path $script:Config.CacheDir ($rel.Replace('/', '\'))
    if (Test-Path -LiteralPath $inCache) { return $inCache }
    $inRepo = Join-Path $script:RepoRoot ($rel.Replace('/', '\'))
    if (Test-Path -LiteralPath $inRepo) { return $inRepo }
    return $null
}

function Test-ClipExpired {
    param($Clip)
    $type = [string]$Clip.type
    if ($type -ne 'leaderboard') { return $false }
    $example = $false
    if ($Clip.PSObject.Properties.Name -contains 'example') { $example = [bool]$Clip.example }
    # Example standings clips stay available for desk tests and do not expire.
    if ($example) { return $false }
    if (-not ($Clip.PSObject.Properties.Name -contains 'created')) { return $true }
    $created = ConvertFrom-Iso8601 ([string]$Clip.created)
    if ($null -eq $created) { return $true }
    $age = ([DateTimeOffset]::Now - $created).TotalMinutes
    return ($age -gt [int]$script:Config.LeaderboardMaxAgeMinutes)
}

function Test-ClipPlayableLeaderboard {
    param($Clip)
    $example = $false
    if ($Clip.PSObject.Properties.Name -contains 'example') { $example = [bool]$Clip.example }
    if ($example -and -not [bool]$script:Config.AllowExampleLeaderboard) { return $false }
    if (Test-ClipExpired $Clip) { return $false }
    return $true
}

function Get-AvailableClips {
    param([string]$Type)
    if ($null -eq $script:Manifest) { return @() }
    $list = @()
    foreach ($clip in @($script:Manifest.clips)) {
        if ($Type -and [string]$clip.type -ne $Type) { continue }
        $path = Get-ClipLocalPath $clip
        if ([string]::IsNullOrWhiteSpace($path)) { continue }
        $list += $clip
    }
    return $list
}

function Select-NextClip {
    param(
        [string]$PreferredType,
        [switch]$Quiet
    )

    $pools = @()
    if ($PreferredType) {
        $pools = @($PreferredType)
    } else {
        $pools = @('leaderboard', 'intro', 'evergreen')
    }

    foreach ($type in $pools) {
        $candidates = @(Get-AvailableClips -Type $type)
        foreach ($clip in $candidates) {
            if ($type -eq 'leaderboard' -and -not (Test-ClipPlayableLeaderboard $clip)) { continue }
            if ($script:PlayedIds -contains [string]$clip.id) { continue }
            return $clip
        }
    }

    # Offline / exhausted fallback: replay a cached evergreen clip.
    if (-not $PreferredType -or $PreferredType -eq 'evergreen') {
        $evergreen = @(Get-AvailableClips -Type 'evergreen')
        if ($evergreen.Count -gt 0) {
            if (-not $Quiet) {
                Write-Info "All unplayed clips are used up; replaying an evergreen clip."
            }
            return $evergreen[0]
        }
    }
    return $null
}

function Get-NextClipPreview {
    $clip = Select-NextClip -Quiet
    if ($null -eq $clip) { return '(none ready)' }
    $label = [string]$clip.id
    if ($clip.PSObject.Properties.Name -contains 'example' -and [bool]$clip.example) {
        $label = $label + ' (example)'
    }
    if (Test-ClipExpired $clip) { $label = $label + ' (expired)' }
    return $label
}

# ---------------------------------------------------------------------------
# Playback
# ---------------------------------------------------------------------------

function Initialize-MediaPlayerAssembly {
    Add-Type -AssemblyName PresentationCore
}

function Play-Mp3File {
    param([string]$Path, [double]$Volume)
    $full = (Resolve-Path -LiteralPath $Path).ProviderPath
    $player = New-Object System.Windows.Media.MediaPlayer
    try {
        $player.Volume = $Volume
        $player.Open((New-Object System.Uri $full))
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        while (-not $player.NaturalDuration.HasTimeSpan) {
            if ($sw.ElapsedMilliseconds -gt 8000) {
                throw ("Timed out opening clip: {0}" -f $full)
            }
            Start-Sleep -Milliseconds 50
        }
        $duration = $player.NaturalDuration.TimeSpan
        Write-Info ("Playing {0} ({1:n1}s)" -f ([IO.Path]::GetFileName($full)), $duration.TotalSeconds)
        $player.Play()
        while ($player.Position -lt $duration) {
            if ([Console]::KeyAvailable) {
                $k = [Console]::ReadKey($true)
                if ($k.Key -eq 'Q') {
                    $script:Running = $false
                    Write-Info "Quit requested during clip."
                    break
                } elseif ($k.Key -eq 'K') {
                    Toggle-KillSwitch
                }
            }
            Start-Sleep -Milliseconds 80
        }
        Start-Sleep -Milliseconds 150
    } finally {
        try { $player.Stop() } catch { }
        try { $player.Close() } catch { }
    }
}

function Invoke-DjClip {
    param(
        [string]$Reason,
        [string]$PreferredType
    )
    if ($script:Killed) {
        Write-Info "Kill switch is ON; interjections are stopped. Press K to re-enable."
        return
    }

    $clip = Select-NextClip -PreferredType $PreferredType
    if ($null -eq $clip) {
        Write-Info ("No playable clip available ({0})." -f $Reason)
        return
    }
    $path = Get-ClipLocalPath $clip
    if (-not $path) {
        Write-Info ("Clip {0} is in the manifest but the file is missing." -f $clip.id)
        return
    }

    $script:LastClipId = [string]$clip.id
    Write-Info ("Clip due ({0}): {1} [{2}]" -f $Reason, $clip.id, $clip.type)

    if ($script:IsDryRun) {
        Write-Info "DRY RUN: would pause the browser, play this clip, then resume. Playing the clip only."
        Play-Mp3File -Path $path -Volume ([double]$script:Config.Volume)
        Save-PlayedLog -ClipId ([string]$clip.id)
        $script:SongsSinceClip = 0
        return
    }

    $didPause = $false
    try {
        $didPause = Pause-BrowserMusic
        Play-Mp3File -Path $path -Volume ([double]$script:Config.Volume)
    } catch {
        $script:LastError = $_.Exception.Message
        Write-Info ("Clip playback failed: {0}" -f $_.Exception.Message)
    } finally {
        if ($didPause) {
            Resume-BrowserMusic
        }
    }
    Save-PlayedLog -ClipId ([string]$clip.id)
    $script:SongsSinceClip = 0
}

function Toggle-KillSwitch {
    $script:Killed = -not $script:Killed
    if ($script:Killed) {
        Write-Info "Kill switch ON. Automatic and manual interjections are stopped. Press K again to resume."
    } else {
        Write-Info "Kill switch OFF. Interjections are enabled again."
    }
}

# ---------------------------------------------------------------------------
# Track polling and status
# ---------------------------------------------------------------------------

function Update-TrackWatch {
    if (-not $script:SessionApiOk) { return }
    $session = Get-BrowserMediaSession
    if ($null -eq $session) {
        $script:CurrentTitle = '(no browser session)'
        $script:CurrentArtist = ''
        $script:CurrentStatus = 'none'
        return
    }
    $info = Get-SessionTrackInfo $session
    $script:CurrentStatus = $info.Status
    if (-not [string]::IsNullOrWhiteSpace($info.Title)) {
        $script:CurrentTitle = $info.Title
        $script:CurrentArtist = $info.Artist
    } else {
        $script:CurrentTitle = '(untitled)'
        $script:CurrentArtist = $info.Artist
    }

    $key = "{0}|{1}" -f $info.Title, $info.Artist
    if ([string]::IsNullOrWhiteSpace($info.Title)) {
        return
    }

    if (-not $script:HaveSeenTrack) {
        $script:HaveSeenTrack = $true
        $script:LastTrackKey = $key
        $script:SongCount = 1
        Write-Info ("Now watching: {0} — {1} [{2}]" -f $info.Title, $info.Artist, $info.Status)
        Write-Info "Press N to play the welcome clip now, or wait for the next track change."
        return
    }

    if ($key -eq $script:LastTrackKey) { return }

    $script:LastTrackKey = $key
    $script:SongCount += 1
    $script:SongsSinceClip += 1
    Write-Info ("Track change ({0}): {1} — {2}" -f $script:SongCount, $info.Title, $info.Artist)

    if ($script:Killed) { return }

    $due = $false
    $reason = ''
    if ([bool]$script:Config.PlayIntroOnFirstTrackChange -and $script:SongCount -eq 2 -and $script:SongsSinceClip -ge 1) {
        # First change after the already-playing snapshot.
        $due = $true
        $reason = 'first track change'
    }
    if ($script:SongsSinceClip -ge [int]$script:Config.SongsBetweenClips) {
        $due = $true
        $reason = ('every {0} songs' -f $script:Config.SongsBetweenClips)
    }
    if ($due) {
        Invoke-DjClip -Reason $reason
    }
}

function Write-Banner {
    Write-Host ""
    Write-Host "============================================================"
    Write-Host " DJ SANTA  |  Christmas Lights Bingo"
    Write-Host "============================================================"
    if ($script:IsDryRun) {
        Write-Host " MODE: DRY RUN  (clips play, Apple Music is not paused)"
    } else {
        Write-Host " MODE: LIVE  (pause, play clip, resume)"
    }
    Write-Host " A clip is due at most once every $($script:Config.SongsBetweenClips) songs, and on the first track change if an intro is waiting."
    Write-Host ""
    Write-Host " Hotkeys (this window must be focused):"
    Write-Host "   N  Play next clip now"
    Write-Host "   S  Play sign-off now"
    Write-Host "   K  Kill switch (stop / resume all interjections)"
    Write-Host "   Q  Quit"
    Write-Host "============================================================"
    Write-Host " Discord check: share your ENTIRE SCREEN with sound."
    Write-Host " Sharing only the browser window (Go Live on that app) will"
    Write-Host " not send Santa's clips to the voice channel."
    Write-Host "============================================================"
    Write-Host ""
}

function Write-Status {
    $until = [int]$script:Config.SongsBetweenClips - [int]$script:SongsSinceClip
    if ($until -lt 0) { $until = 0 }
    $dj = 'ON'
    if ($script:Killed) { $dj = 'KILLED' }
    $syncWhen = 'never'
    if ($null -ne $script:LastSyncAt) { $syncWhen = $script:LastSyncAt.ToString('HH:mm:ss') }
    $track = $script:CurrentTitle
    if (-not [string]::IsNullOrWhiteSpace($script:CurrentArtist)) {
        $track = $script:CurrentTitle + ' -- ' + $script:CurrentArtist
    }
    $line = "Track: {0}  |  {1}  |  Songs until clip: {2}  |  Next: {3}  |  Sync: {4} ({5})  |  DJ: {6}" -f `
        $track, $script:CurrentStatus, $until, (Get-NextClipPreview), $script:LastSyncMessage, $syncWhen, $dj
    Write-Host $line
}

function Handle-Key {
    param($Key)
    switch ($Key.Key) {
        'N' { Invoke-DjClip -Reason 'manual N' }
        'S' { Invoke-DjClip -Reason 'manual sign-off' -PreferredType 'signoff' }
        'K' { Toggle-KillSwitch }
        'Q' { $script:Running = $false; Write-Info 'Quitting.' }
        default { }
    }
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

Unblock-HelperFiles
Enable-Tls12
Initialize-MediaPlayerAssembly

$script:Config = Read-Config -Path $ConfigPath
if ($DryRun) {
    $script:IsDryRun = $true
} elseif ($Live) {
    $script:IsDryRun = $false
} else {
    $script:IsDryRun = [bool]$script:Config.DryRun
}

Ensure-Directory $script:Config.CacheDir
Ensure-Directory (Get-CacheClipsDir)
Copy-BundledClipsToCache
Read-PlayedLog
Write-Banner
Initialize-MediaSessionApi
[void](Sync-ClipsFromGitHub)
Write-Status

$lastSync = Get-Date
$lastStatus = Get-Date

Write-Info "Ready. Start (or skip) a song in Apple Music in the browser, then watch this window."

while ($script:Running) {
    try {
        if (((Get-Date) - $lastSync).TotalSeconds -ge [int]$script:Config.SyncIntervalSeconds) {
            [void](Sync-ClipsFromGitHub)
            $lastSync = Get-Date
        }
        Update-TrackWatch
        if (((Get-Date) - $lastStatus).TotalSeconds -ge 5) {
            Write-Status
            $lastStatus = Get-Date
        }
        if ([Console]::KeyAvailable) {
            $key = [Console]::ReadKey($true)
            Handle-Key $key
        }
    } catch {
        $script:LastError = $_.Exception.Message
        Write-Info ("Loop error: {0}" -f $_.Exception.Message)
    }
    Start-Sleep -Milliseconds ([int]$script:Config.PollIntervalMilliseconds)
}

Write-Info "DJ Santa is off the air. Stay festive."
