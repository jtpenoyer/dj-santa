@echo off
setlocal
cd /d "%~dp0"
REM Plays the welcome clip through the default Windows output, with no pause/resume of Apple Music.
REM Use this first to confirm Discord can hear DJ Elf King. Share your entire screen with sound
REM (not just the browser window). If listeners only hear the browser, they will not hear this clip.
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0Play-TestClip.ps1" %*
if errorlevel 1 (
  echo.
  echo If Windows blocked the script, right-click this .bat, choose Properties, and check Unblock.
  pause
)
