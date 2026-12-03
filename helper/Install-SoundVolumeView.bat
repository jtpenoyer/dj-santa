@echo off
setlocal
cd /d "%~dp0"
REM Download official NirSoft svcl.exe (SHA256-checked) into helper\vendor.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Install-SoundVolumeView.ps1" %*
if errorlevel 1 (
  echo Install failed.
  pause
  exit /b 1
)
echo.
pause
