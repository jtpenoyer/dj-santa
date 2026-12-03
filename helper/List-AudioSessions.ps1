#requires -Version 5.1
<#
.SYNOPSIS
    List every Windows Core Audio session on every active render device.

.DESCRIPTION
    Desk-test diagnostic for DJ Elf King ducking. Run this while Apple Music is
    playing in Chrome. It prints process id and name, parent process, display
    name, session identifier, instance identifier, AUMID, state, peak meter,
    volume, and the device (including whether it is the default console or
    multimedia endpoint).

    The dump starts with a Core Audio enumeration trace: every HRESULT and the
    device / session count at each step (CoCreateInstance, EnumAudioEndpoints,
    Activate, GetSessionEnumerator, GetSession, QueryInterface). Then it lists
    each session (process, parent, display name, session id, peak, volume).

    A copy is written to helper\logs\audio-sessions-<time>.txt so you can send
    that file or a screenshot of this window.

    No music is paused or ducked. No network, no ElevenLabs.
#>
param(
    [string]$OutPath
)

Set-StrictMode -Version Latest
$helperDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$cs = Join-Path $helperDir 'DjBrowserVolume.cs'
if (-not (Test-Path -LiteralPath $cs)) {
    Write-Host "DjBrowserVolume.cs not found next to this script: $cs"
    exit 1
}

if (-not ([System.Management.Automation.PSTypeName]'DjBrowserVolume').Type) {
    try {
        Add-Type -Path $cs -ErrorAction Stop
    } catch {
        Write-Host ("Could not compile DjBrowserVolume.cs: {0}" -f $_.Exception.Message)
        if ($_.Exception.InnerException) { Write-Host $_.Exception.InnerException.Message }
        exit 1
    }
}

try {
    $text = [DjBrowserVolume]::ListSessionsText()
    $rows = [DjBrowserVolume]::ListSessions()
} catch {
    $trace = ''
    try { $trace = [DjBrowserVolume]::LastTrace } catch { }
    Write-Host "ListSessions failed: $($_.Exception.Message)"
    if ($trace) {
        Write-Host "=== Core Audio enumeration trace (HRESULT + device/session counts) ==="
        Write-Host $trace
    }
    exit 1
}

Write-Host $text

if (-not $OutPath) {
    $logDir = Join-Path $helperDir 'logs'
    if (-not (Test-Path -LiteralPath $logDir)) { New-Item -ItemType Directory -Path $logDir -Force | Out-Null }
    $OutPath = Join-Path $logDir ("audio-sessions-{0}.txt" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
}
try {
    $header = "DJ Elf King audio session dump  {0}  (America/Denver local if the box clock is set)`r`n" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    ($header + $text) | Set-Content -LiteralPath $OutPath -Encoding UTF8
    Write-Host ("Wrote {0}" -f $OutPath)
} catch {
    Write-Host ("Could not write {0}: {1}" -f $OutPath, $_.Exception.Message)
}

if ($rows.Count -eq 0) {
    Write-Host "No sessions found. Is anything playing, and is this Windows?"
    exit 2
}

$chromeish = @($rows | Where-Object {
    $blob = "{0} {1} {2} {3} {4}" -f $_.Process, $_.Parent, $_.DisplayName, $_.SessionId, $_.InstanceId
    $blob -match 'chrome|Google Chrome'
})
if ($chromeish.Count -gt 0) {
    Write-Host ("This dump includes {0} Chrome-looking session(s). The helper should be able to duck those." -f $chromeish.Count)
} else {
    Write-Host "No session in this dump obviously says Chrome. Leave music playing, send this window or the log file, and we will add a match rule (or set AudioSessionMatch in config.json)."
}

Write-Host "Press Enter to close."
try { [void][Console]::ReadLine() } catch { }
