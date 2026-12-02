@echo off
setlocal EnableDelayedExpansion
cd /d "%~dp0"
REM Desk test: DryRun, 1 song between spots, live clips from helper\desktest-live (no GitHub).
REM Always starts from spot 1 (-ResetState is already passed). A second -ResetState is ignored
REM so "Start-DeskTest.bat -ResetState" does not error. Add fake live clips from a second
REM window with:  Add-TestLiveClip.bat 03
set "ARGS="
:loop
if "%~1"=="" goto run
set "A=%~1"
if /I not "!A!"=="-ResetState" if /I not "!A!"=="/ResetState" set "ARGS=!ARGS! %1"
shift
goto loop
:run
powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0DJSanta.ps1" -ConfigPath "%~dp0config.desktest.json" -ResetState!ARGS!
if errorlevel 1 pause
