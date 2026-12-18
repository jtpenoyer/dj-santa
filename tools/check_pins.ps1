#requires -Version 5.1
<#
.SYNOPSIS
    Static check of the pinned song breaks in a run-of-show file (no player, no network, no credits).

.DESCRIPTION
    Uses DJSanta.ps1's own title/artist matching and helper/track-durations.json to verify, for every
    spot and stinger with a pinned break, that:
      - the 'from' and 'to' songs each match exactly ONE table slot (no ambiguous Deck the Halls / Carol of the Bells),
      - 'to' is the very next table slot after 'from' (a real song break),
      - no two items (spots and stingers) share the same break, and no stinger shares a break with a spot,
      - a stinger with 'after' (S-JB after spot 14) is a real pair: the spot's break comes before the break the stinger
        leaves (loosened Dec 17, 2026: any time after, not back to back), the spot is not first_pass_only, and the spot
        names the stinger in 'pair'.
    Prints the break map (item -> from-song -> to-song, with the nominal fire time offset into the 'from' song).
    Exit code 1 on any problem.

.EXAMPLE
    pwsh -NoProfile -File tools/check_pins.ps1
    pwsh -NoProfile -File tools/check_pins.ps1 -RunOfShow helper/run-of-show.dryrun.json
#>
param(
    [string]$RunOfShow = 'helper/run-of-show.json',
    [double]$EarlyStartSeconds = 5.9
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
$src = Join-Path $repo 'helper/DJSanta.ps1'
if (-not [IO.Path]::IsPathRooted($RunOfShow)) { $RunOfShow = Join-Path $repo $RunOfShow }

$ast = [System.Management.Automation.Language.Parser]::ParseFile($src, [ref]$null, [ref]$null)
foreach ($st in $ast.EndBlock.Statements) {
    if ($st -is [System.Management.Automation.Language.FunctionDefinitionAst]) { . ([scriptblock]::Create($st.Extent.Text)) }
}
function Write-DjLog { param($m) }
$script:Config = [pscustomobject]@{
    RunOfShowPath = $RunOfShow
    TrackDurationsPath = (Join-Path $repo 'helper/track-durations.json')
    RepoRoot = $repo
}
$script:Durations = @()
Read-TrackDurations
$script:Durations = @($script:Durations)
$raw = Get-Content -LiteralPath $RunOfShow -Raw -Encoding UTF8 | ConvertFrom-Json
$problems = 0

function Find-Slots {
    param($Song)
    $hits = @()
    foreach ($d in $script:Durations) {
        $ok = $false
        foreach ($t in $d.Titles) { foreach ($a in $d.Artists) {
            $snap = @{ Title = $t; Artist = $a }
            if (Test-TrackMatch -Snap $snap -Trigger $Song) { $ok = $true }
        } }
        if ($ok) { $hits += $d }
    }
    return $hits
}
function Bad { param($m) $script:problems++; Write-Host ("  PROBLEM: " + $m) -ForegroundColor Red }

$rows = @()
function Check-Break {
    param([string]$Who, $Br, [string]$Kind)
    $f = Find-Slots $Br.from
    $t = Find-Slots $Br.to
    $fl = Get-SongLabel $Br.from; $tl = Get-SongLabel $Br.to
    if (@($f).Count -ne 1) { Bad ("{0}: 'from' {1} matches {2} table tracks (need exactly 1)" -f $Who, $fl, @($f).Count); return }
    if (@($t).Count -ne 1) { Bad ("{0}: 'to' {1} matches {2} table tracks (need exactly 1)" -f $Who, $tl, @($t).Count); return }
    $fs = [int]$f[0].Slot; $ts = [int]$t[0].Slot
    if ($ts -ne $fs + 1) { Bad ("{0}: {1} is slot {2} but {3} is slot {4} (not consecutive)" -f $Who, $fl, $fs, $tl, $ts) }
    $script:rows += [pscustomobject]@{ Who = $Who; Kind = $Kind; FromSlot = $fs; ToSlot = $ts; From = $f[0].Label; To = $t[0].Label; FromSec = $f[0].Seconds }
}

foreach ($it in @($raw.items)) {
    $id = [string]$it.id
    $br = @(Get-Prop $it 'breaks' @())
    foreach ($b in $br) { Check-Break -Who ("spot " + $id) -Br $b -Kind 'spot' }
    $hasAny = [bool](Get-Prop $it 'any_break' $false)
    if ($br.Count -eq 0 -and -not $hasAny -and $id -ne '01' -and $null -eq (Get-Prop $it 'trigger' $null)) { Write-Host ("  note: spot {0} has no pinned break (gap rule applies)" -f $id) -ForegroundColor Yellow }
}
foreach ($s in @(Get-Prop $raw 'stingers' @())) {
    $b = Get-Prop $s 'break' $null
    if ($null -eq $b) { Write-Host ("  note: stinger {0} has no break (track + before_end only)" -f $s.id) -ForegroundColor Yellow; continue }
    Check-Break -Who ("stinger " + $s.id) -Br $b -Kind 'stinger'
}

$seen = @{}
foreach ($r in $rows) {
    $k = "{0}>{1}" -f $r.FromSlot, $r.ToSlot
    if ($seen.ContainsKey($k)) {
        $o = $seen[$k]
        if ($o.Kind -eq $r.Kind -and $r.Kind -eq 'spot') { Write-Host ("  note: {0} and {1} share the break {2} (alternatives; the first to arrive wins, one per break)" -f $o.Who, $r.Who, $k) -ForegroundColor Yellow }
        else { Bad ("{0} and {1} share the break slot {2}" -f $o.Who, $r.Who, $k) }
    } else { $seen[$k] = $r }
}

# Pair guarantee (Jeff t296u; loosened Dec 17, 2026): a stinger with 'after' plays only after that spot has played (S-JB after spot 14).
foreach ($s in @(Get-Prop $raw 'stingers' @())) {
    $after = [string](Get-Prop $s 'after' '')
    if (-not $after) { continue }
    $sb = Get-Prop $s 'break' $null
    $host14 = $null
    foreach ($it in @($raw.items)) { if ([string]$it.id -eq $after) { $host14 = $it } }
    if ($null -eq $host14) { Bad ("stinger {0}: 'after' item {1} is not in the list" -f $s.id, $after); continue }
    if ([string](Get-Prop $host14 'pair' '') -ne [string]$s.id) { Bad ("spot {0}: needs pair = {1} (the stinger that follows it)" -f $after, $s.id) }
    if ([bool](Get-Prop $host14 'first_pass_only' $false)) { Bad ("spot {0}: first_pass_only would drop the spot (and with it the pair) after one pass; the pair must stay pending" -f $after) }
    $sf = Find-Slots $sb.from
    if (@($sf).Count -ne 1) { continue }
    foreach ($b in @(Get-Prop $host14 'breaks' @())) {
        $bt = Find-Slots $b.to
        # Loosened Dec 17, 2026 (story map confirmed, Jeff t420u): S-JB plays any time after spot 14, so the spot's break
        # only has to come BEFORE the break the stinger leaves (no longer back to back).
        if (@($bt).Count -eq 1 -and [int]$bt[0].Slot -gt [int]$sf[0].Slot) { Bad ("pair {0}/{1}: spot break lands on slot {2}, after the stinger leaves slot {3} (the stinger must come after the spot)" -f $after, $s.id, $bt[0].Slot, $sf[0].Slot) }
    }
    Write-Host ("  pair OK: spot {0} then, any time after it, stinger {2} (leaves slot {1})" -f $after, $sf[0].Slot, $s.id) -ForegroundColor Green
}

Write-Host ""
Write-Host ("Break map for {0} (fire = {1:n1} s before the end of the FROM song)" -f (Split-Path -Leaf $RunOfShow), $EarlyStartSeconds)
$rows | Sort-Object FromSlot, Who | ForEach-Object {
    Write-Host ("  {0,-12} slot {1,2} -> {2,2}   {3}  ->  {4}   (fires {5} into the FROM song)" -f $_.Who, $_.FromSlot, $_.ToSlot, $_.From, $_.To, ([TimeSpan]::FromSeconds([Math]::Max(0, $_.FromSec - $EarlyStartSeconds)).ToString('m\:ss')))
}
Write-Host ""
if ($problems -gt 0) { Write-Host ("{0} problem(s)." -f $problems) -ForegroundColor Red; exit 1 }
Write-Host "Pins OK." -ForegroundColor Green
