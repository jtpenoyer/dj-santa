@echo off
setlocal
cd /d "%~dp0"
REM List every Core Audio session on every active render device.
REM Run this WHILE Apple Music is playing in Chrome, then send a screenshot
REM or the newest helper\logs\audio-sessions-*.txt file.
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0List-AudioSessions.ps1" %*
if errorlevel 1 pause
