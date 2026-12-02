@echo off
REM Usage: Add-TestLiveClip.bat 03        (fake live clip for slot 03)
REM        Add-TestLiveClip.bat 15 -Final (game over)
REM        Add-TestLiveClip.bat -Reset    (clear desk-test clips)
cd /d "%~dp0"
if "%~1"=="-Reset" (
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Add-TestLiveClip.ps1" -Reset
) else (
  powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0Add-TestLiveClip.ps1" -Slot %*
)
