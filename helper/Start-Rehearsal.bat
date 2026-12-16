@echo off
setlocal
cd /d "%~dp0"
REM DRESS REHEARSAL (Jeff t367u): config.rehearsal.json = the night settings, EventKey clb-rehearsal-1, night run of show.
REM Real pause/duck/skip (-Live). Always starts fresh (-ResetState). Start this FIRST, then play the Apple Music
REM playlist from track 2 (Somewhere in My Memory), exactly as on the night. Press Q in this window to quit.
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0DJSanta.ps1" -ConfigPath "%~dp0config.rehearsal.json" -Live -ResetState
if errorlevel 1 (
  echo.
  echo DJ Elf King exited with an error. See helper\logs for the log.
  echo If Windows blocked the script, right-click this .bat, choose Properties, and check Unblock.
  pause
)
