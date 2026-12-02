@echo off
setlocal
cd /d "%~dp0"
REM Desk test: DryRun, 1 song between spots, live clips from helper\desktest-live (no GitHub).
REM Add fake live clips from a second window with:  powershell -ExecutionPolicy Bypass -File Add-TestLiveClip.ps1 -Slot 03
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0DJSanta.ps1" -ConfigPath "%~dp0config.desktest.json" -ResetState %*
if errorlevel 1 pause
