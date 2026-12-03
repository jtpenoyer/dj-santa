#requires -Version 5.1
<#
.SYNOPSIS
    Compile-check DjBrowserVolume.cs and audit COM IIDs / vtable order vs the
    Windows SDK (and NAudio's well-known interface layout). Safe on Linux.
#>
Set-StrictMode -Version Latest
$root = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)
if (-not (Test-Path -LiteralPath (Join-Path $root 'helper/DjBrowserVolume.cs'))) {
    $root = Join-Path $PSScriptRoot '..'
}
$cs = Join-Path $root 'helper/DjBrowserVolume.cs'
if (-not (Test-Path -LiteralPath $cs)) { Write-Error "missing $cs"; exit 1 }

$src = Get-Content -LiteralPath $cs -Raw

$expected = [ordered]@{
    'DjIMMDeviceEnumerator'     = 'A95664D2-9614-4F35-A746-DE8DB63617E6'
    'DjIMMDeviceCollection'     = '0BD7A1BE-7A1A-44DB-8397-CC5392387C4E'
    'DjIMMDevice'               = 'D666063F-1587-4E43-81F1-B948E807363F'
    'DjIAudioSessionManager'    = 'BFA971F1-4D5E-40BB-935E-967039BFBEE4'
    'DjIAudioSessionManager2'   = '77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F'
    'DjIAudioSessionEnumerator' = 'E2F5BB11-0570-40CA-ACDD-3AA01277DEE8'
    'DjIAudioSessionControl'    = 'F4B1A599-7266-4319-A8CA-E70ACB11E8CD'
    'DjIAudioSessionControl2'   = 'bfb7ff88-7239-4fc9-8fa2-07c950be9c6d'
    'DjISimpleAudioVolume'      = '87CE5498-68D6-44E5-9215-6DA47EF883D8'
    'DjIAudioMeterInformation'  = 'C02216F6-8C67-4B5B-9D00-D008E73E0064'
}

$fail = 0
foreach ($name in $expected.Keys) {
    $guid = $expected[$name]
    if ($src -notmatch ('\[Guid\("' + [regex]::Escape($guid) + '"\)\][\s\S]{0,200}interface ' + $name)) {
        Write-Host "FAIL: $name is missing official IID $guid"
        $fail++
    } else {
        Write-Host "OK   $name  $guid"
    }
}

$typos = @(
    'F4B1A599-7266-4319-A8B9-C2543D26F917',
    'bfb7ff88-7239-4fc9-8fa9-ca6e82d7e834'
)
foreach ($t in $typos) {
    if ($src -match ('\[Guid\("' + $t + '"\)\]')) {
        Write-Host "FAIL: typo IID $t is still on a [Guid] attribute"
        $fail++
    }
}

# Flattened IAudioSessionManager2 / IAudioSessionControl2 vtable (NAudio + SDK order).
function Test-MethodOrder([string]$interfaceName, [string[]]$methods) {
    $m = [regex]::Match($src, "interface $interfaceName\s*\{(?<body>[\s\S]*?)\n\}")
    if (-not $m.Success) { Write-Host "FAIL: no body for $interfaceName"; return 1 }
    $found = [regex]::Matches($m.Groups['body'].Value, '(?m)^\s*(?:\[[^\]]+\]\s*)*(?:int|void)\s+(\w+)\s*\(') |
        ForEach-Object { $_.Groups[1].Value }
    $want = $methods -join ', '
    $got = $found -join ', '
    if ($got -ne $want) {
        Write-Host "FAIL: $interfaceName vtable"
        Write-Host "  expected: $want"
        Write-Host "  got:      $got"
        return 1
    }
    Write-Host "OK   $interfaceName vtable: $got"
    return 0
}

$fail += Test-MethodOrder 'DjIAudioSessionManager2' @(
    'GetAudioSessionControl','GetSimpleAudioVolume','GetSessionEnumerator',
    'RegisterSessionNotification','UnregisterSessionNotification',
    'RegisterDuckNotification','UnregisterDuckNotification'
)
$fail += Test-MethodOrder 'DjIAudioSessionControl2' @(
    'GetState','GetDisplayName','SetDisplayName','GetIconPath','SetIconPath',
    'GetGroupingParam','SetGroupingParam','RegisterAudioSessionNotification',
    'UnregisterAudioSessionNotification','GetSessionIdentifier',
    'GetSessionInstanceIdentifier','GetProcessId','IsSystemSoundsSession',
    'SetDuckingPreference'
)
$fail += Test-MethodOrder 'DjIMMDevice' @('Activate','OpenPropertyStore','GetId','GetState')

if ($src -notmatch '\[PreserveSig\]') {
    Write-Host 'FAIL: no [PreserveSig] attributes'
    $fail++
}

try {
    if (-not ([System.Management.Automation.PSTypeName]'DjBrowserVolume').Type) {
        Add-Type -Path $cs -ErrorAction Stop
    }
    Write-Host 'OK   Add-Type compile'
} catch {
    Write-Host ("FAIL: Add-Type: {0}" -f $_.Exception.Message)
    if ($_.Exception.InnerException) { Write-Host $_.Exception.InnerException.Message }
    $fail++
}

if ($fail -gt 0) { Write-Host "FAILED $fail check(s)"; exit 1 }
Write-Host 'All interop checks passed (GUIDs + vtable + compile).'
exit 0
