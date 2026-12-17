#requires -Version 5.1
<#
.SYNOPSIS
    Fake-clock simulation of the paced multi-track jumps (Jeff pt408u, Dec 16 rehearsal): browser Apple Music swallows a
    Next press that comes sooner than -SwallowSec after the previous ACCEPTED press.
    Run: pwsh -NoProfile -File tools/sim_skip_jumps.ps1 [-SwallowSec 1.2] [-HelperPath <old DJSanta.ps1>]

.DESCRIPTION
    Loads the helper's functions (same harness style as the other sims: fake media session, clock, Start-Sleep) and calls
    Invoke-AwardsJump, Invoke-StartJump and the closing advance (async stepper, then the blocking fallback) directly.
    Player model: an accepted Next moves to the next song after 0.6 s; the title is visible at once. A press sooner than
    SwallowSec after the last accepted press is swallowed. Case "slow" also delays the title change by 3 s.
    Checks: the jump lands exactly on the target song, and no two presses are closer than skip_min_interval_seconds.
#>
param(
    [double]$SwallowSec = 1.2,
    [string]$HelperPath = ''
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repoSrc = Split-Path -Parent $PSScriptRoot
$src = Join-Path $repoSrc 'helper/DJSanta.ps1'; if ($HelperPath) { $src = $HelperPath }
$work = Join-Path ([IO.Path]::GetTempPath()) ("djskip-" + [guid]::NewGuid().ToString('N').Substring(0, 6))
New-Item -ItemType Directory -Force -Path "$work/repo/helper", "$work/logs" | Out-Null
Copy-Item (Join-Path $repoSrc 'helper/run-of-show.json') "$work/repo/helper/"
Copy-Item (Join-Path $repoSrc 'helper/track-durations.json') "$work/repo/helper/"
Copy-Item (Join-Path $repoSrc 'helper/config.json') "$work/repo/helper/"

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

# ---------------- fake world ----------------
$td = (Get-Content "$work/repo/helper/track-durations.json" -Raw | ConvertFrom-Json).tracks
$script:Playlist = @($td | ForEach-Object { @{ T = [string]$(if ($_.PSObject.Properties.Name -contains 'catalog_title' -and $_.catalog_title) { $_.catalog_title } else { $_.title }); A = [string]$(if ($_.PSObject.Properties.Name -contains 'catalog_artist' -and $_.catalog_artist) { $_.catalog_artist } else { $_.artist }); Slot = [int]$_.slot } })
$script:Now = [datetime]'2026-12-18T21:00:00'
$script:SongIx = 0
$script:Pending = $null          # @{ At; Ix } accepted skip not yet applied
$script:LastAccepted = $null
$script:VisibleIx = 0
$script:VisibleAt = $null
$script:PressTimes = New-Object System.Collections.Generic.List[datetime]
$script:Swallowed = 0
$script:SlowTitleSec = 0.0

function Get-Date { param([string]$Format) if ($Format) { return $script:Now.ToString($Format) } return $script:Now }
function Sim-Advance([double]$sec) {
    $steps = [Math]::Max(1, [int][Math]::Ceiling($sec / 0.02))
    $dt = $sec / $steps
    for ($i = 0; $i -lt $steps; $i++) {
        $script:Now = $script:Now.AddSeconds($dt)
        if ($null -ne $script:Pending -and $script:Now -ge $script:Pending.At) {
            $script:SongIx = [int]$script:Pending.Ix; $script:Pending = $null
            $script:VisibleAt = $script:Now.AddSeconds($script:SlowTitleSec)
        }
        if ($script:VisibleIx -ne $script:SongIx -and $null -ne $script:VisibleAt -and $script:Now -ge $script:VisibleAt) { $script:VisibleIx = $script:SongIx }
        if ($script:VisibleIx -ne $script:SongIx -and $null -eq $script:Pending -and $script:SlowTitleSec -le 0) { $script:VisibleIx = $script:SongIx }
    }
}
function Start-Sleep { param([int]$Milliseconds = 0, [int]$Seconds = 0) Sim-Advance ($Milliseconds / 1000.0 + $Seconds) }
function Get-SessionSnapshot {
    Sim-Advance 0.06
    $s = $script:Playlist[$script:VisibleIx]
    return @{ Present = $true; Status = 'Playing'; Title = $s.T; Artist = $s.A; Key = ("{0}|{1}" -f $s.T, $s.A); HasTimeline = $false; PositionSec = -1.0; EndSec = -1.0; Info = $null }
}
function Skip-BrowserTrack {
    $script:PressTimes.Add($script:Now)
    $busy = ($null -ne $script:Pending)
    $tooSoon = ($null -ne $script:LastAccepted -and ($script:Now - [datetime]$script:LastAccepted).TotalSeconds -lt $SwallowSec)
    if ($busy -or $tooSoon) { $script:Swallowed++; return 'session' }
    $script:LastAccepted = $script:Now
    $from = $script:SongIx
    $script:Pending = @{ At = $script:Now.AddSeconds(0.6); Ix = [Math]::Min($from + 1, $script:Playlist.Count - 1) }
    return 'session'
}
function Enter-BrowserVolume { return $false }
function Invoke-VolumeFade { param([double]$FromFactor, [double]$TargetFactor, [int]$Ms, [string]$Label) }
function Restore-BrowserVolume { }
function Resume-BrowserMusic { param($How) }

$script:Config = Read-Config -Path "$work/repo/helper/config.json"
$script:Config.RunOfShowPath = "$work/repo/helper/run-of-show.json"
$script:IsDryRun = $false
$script:LogPath = "$work/logs/sim.log"
function Write-DjLog { param([string]$Message, [string]$Level = 'INFO') Add-Content -LiteralPath $script:LogPath -Value $Message }
$script:Running = $true
Read-RunOfShow; Read-TrackDurations
$tune = @{ MinInterval = 1.5 }   # the configured default; the old helper has no pacing

function SlotIx([int]$slot) { for ($i = 0; $i -lt $script:Playlist.Count; $i++) { if ($script:Playlist[$i].Slot -eq $slot) { return $i } }; throw "slot $slot" }
function Reset-World([int]$slot, [double]$slow) {
    $script:SongIx = SlotIx $slot; $script:VisibleIx = $script:SongIx; $script:Pending = $null; $script:LastAccepted = $null; $script:VisibleAt = $null
    $script:PressTimes.Clear(); $script:Swallowed = 0; $script:SlowTitleSec = $slow
    if (Test-Path $script:LogPath) { Remove-Item $script:LogPath }
}
function Min-Gap {
    $m = 999.0
    for ($i = 1; $i -lt $script:PressTimes.Count; $i++) { $g = ($script:PressTimes[$i] - $script:PressTimes[$i - 1]).TotalSeconds; if ($g -lt $m) { $m = $g } }
    return $m
}
function Log-Lines { if (Test-Path $script:LogPath) { return @(Get-Content $script:LogPath) }; return @() }

$fail = @()
$results = @()
function Report([string]$case, [int]$wantSlot, [datetime]$t0) {
    $cur = $script:Playlist[$script:SongIx]
    $gap = Min-Gap
    $el = ($script:Now - $t0).TotalSeconds
    $ok = ($cur.Slot -eq $wantSlot)
    $paced = ($script:PressTimes.Count -lt 2) -or ($gap -ge [double]$tune.MinInterval - 0.05)
    if ($HelperPath -eq '' -and $ok -and $script:Swallowed -gt 0 -and -not ((Log-Lines) -match 'pressing again')) { $script:fail += "$case swallowed presses but logged no retry" }
    $line = "{0,-34} end slot {1} ({2}) want {3}: {4}; presses {5}, swallowed {6}, min gap {7}, {8:n1} s" -f $case, $cur.Slot, $cur.T, $wantSlot, $(if ($ok) { 'OK' } else { 'WRONG' }), $script:PressTimes.Count, $script:Swallowed, $(if ($gap -gt 900) { 'n/a' } else { '{0:n2} s' -f $gap }), $el
    $script:results += $line
    if (-not $ok) { $script:fail += "$case ended on slot $($cur.Slot), want $wantSlot" }
    if ($HelperPath -eq '' -and -not $paced) { $script:fail += "$case pressed Next {0:n2} s apart (< {1} s)" -f $gap, $tune.MinInterval }
}

# 1. Awards jump from slot 23 (Thomas Rhett) to Santa Tell Me (slot 36): 13 tracks.
foreach ($slow in 0.0, 3.0) {
    Reset-World 23 $slow
    $t0 = $script:Now
    Invoke-AwardsJump
    Report ("awards jump 23->36" + $(if ($slow) { ' (slow titles)' } else { '' })) 36 $t0
}
# 2. Dry-run start song: from slot 2 to slot 23.
foreach ($slow in 0.0, 3.0) {
    Reset-World 2 $slow
    $s = $script:Playlist[$script:SongIx]
    $script:StartJump = @{ Slot = 23; Label = 'slot 23'; Done = $false }
    $t0 = $script:Now
    Invoke-StartJump -Snap (Get-SessionSnapshot)
    Report ("start jump 2->23" + $(if ($slow) { ' (slow titles)' } else { '' })) 23 $t0
}
# 3. Closing advance, async stepper (under the sign-off) from Santa Baby (40) - and from slot 38 to be a multi-track advance.
foreach ($from in 40, 38) {
    Reset-World $from 0.0
    $t0 = $script:Now
    Start-ClosingAdvanceAsync
    $guard = 0
    while (-not (Step-ClosingAdvance) -and $guard -lt 5000) { $guard++; Start-Sleep -Milliseconds 40 }
    Report ("closing advance async $from->41") 41 $t0
}
# 4. Closing advance, blocking.
Reset-World 38 0.0
$t0 = $script:Now
Invoke-ClosingAdvance
Report "closing advance blocking 38->41" 41 $t0

$results | ForEach-Object { "  $_" }
if ($fail.Count) { "SKIP JUMPS: FAIL - " + ($fail -join '; '); exit 1 } else { "SKIP JUMPS: PASS"; exit 0 }
