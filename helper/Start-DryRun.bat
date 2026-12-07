@echo off
setlocal
cd /d "%~dp0"
REM DRY RUN 3: rehearsal of spots 1-3 with the real helper behavior (early starts, quiet pause, mid-clip skip,
REM update bed, live clip from Supabase). EventKey clb-dryrun-3, so nothing here can play on the 18th.
REM Always starts fresh (-ResetState). Start this FIRST, then play Apple Music from track 2
REM (John Williams: Somewhere in My Memory). Press Q in this window to quit.
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0DJSanta.ps1" -ConfigPath "%~dp0config.dryrun.json" -Live -ResetState
if errorlevel 1 (
  echo.
  echo DJ Elf King exited with an error. See helper\logs for the log.
  echo If Windows blocked the script, run:  powershell -ExecutionPolicy Bypass -Command "Unblock-File -Path %~dp0*"
  pause
)
