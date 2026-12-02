@echo off
setlocal
cd /d "%~dp0"
REM -STA is required so System.Windows.Media.MediaPlayer can play MP3s with no window.
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0DJSanta.ps1" %*
if errorlevel 1 (
  echo.
  echo DJ Elf King exited with an error.
  echo If Windows blocked the script, right-click this .bat, choose Properties, and check Unblock.
  echo You can also run:  powershell -ExecutionPolicy Bypass -Command "Unblock-File -Path '%~dp0*'"
  pause
)
