@echo off
rem Stops this workspace's Dodd health widget if it is running, then starts a fresh one.
rem Usage: restart.cmd [workspace folder]   (the workspace defaults to DODD_HOME)
setlocal
set "WS=%~1"
if not defined WS goto run
rem A trailing backslash would escape the closing quote below (stop.ps1 reads C: as C:\).
if "%WS:~-1%"=="\" set "WS=%WS:~0,-1%"
:run
if not defined WS (
  "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0stop.ps1"
  rem Without any workspace stop.ps1 stops nothing and says why: a second start would change nothing.
  if errorlevel 1 exit /b 1
  call "%~dp0start.cmd"
) else (
  "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0stop.ps1" -Workspace "%WS%"
  call "%~dp0start.cmd" "%WS%"
)
