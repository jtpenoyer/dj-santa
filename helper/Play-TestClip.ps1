#requires -Version 5.1
param(
    [string]$Path
)

if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne 'STA') {
    $arg = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-File', $MyInvocation.MyCommand.Path)
    if ($Path) { $arg += @('-Path', $Path) }
    & powershell.exe $arg
    exit $LASTEXITCODE
}

$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Get-ChildItem -Path $here -File -ErrorAction SilentlyContinue | ForEach-Object {
    try { Unblock-File -Path $_.FullName -ErrorAction SilentlyContinue } catch { }
}

if (-not $Path) {
    $repo = Split-Path -Parent $here
    $candidates = @(
        (Join-Path (Join-Path $repo 'clips') 'demo-welcome.mp3'),
        (Join-Path (Join-Path $repo 'clips') 'welcome.mp3')
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { $Path = $c; break }
    }
}

if (-not $Path -or -not (Test-Path -LiteralPath $Path)) {
    Write-Host "Could not find a test clip. Pass -Path to an MP3."
    exit 1
}

Add-Type -AssemblyName PresentationCore
$full = (Resolve-Path -LiteralPath $Path).ProviderPath
Write-Host "Playing: $full"
Write-Host "Share your ENTIRE SCREEN with sound in Discord, then listen for DJ Elf King."
Write-Host "If you share only the Apple Music browser window, this clip will be silent for others."

$player = New-Object System.Windows.Media.MediaPlayer
$player.Volume = 0.85
$player.Open((New-Object System.Uri $full))
$sw = [System.Diagnostics.Stopwatch]::StartNew()
while (-not $player.NaturalDuration.HasTimeSpan) {
    if ($sw.ElapsedMilliseconds -gt 8000) {
        Write-Host "Timed out opening the MP3."
        exit 1
    }
    Start-Sleep -Milliseconds 50
}
$duration = $player.NaturalDuration.TimeSpan
$player.Play()
Write-Host ("Duration: {0:n1} seconds" -f $duration.TotalSeconds)
while ($player.Position -lt $duration) {
    Start-Sleep -Milliseconds 80
}
Start-Sleep -Milliseconds 200
$player.Stop()
$player.Close()
Write-Host "Done."
