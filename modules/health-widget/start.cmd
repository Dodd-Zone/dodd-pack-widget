@echo off
rem Starts the Dodd health widget (a small always-on-top window). One copy at a time.
rem Usage: start.cmd [workspace folder]   (the workspace defaults to DODD_HOME)
rem The dashboard starts it itself when it boots (docs/widget.md); this is for by hand.
setlocal
set "WS=%~1"
rem Named on the command line, DODD_HOME too: stop.ps1 and restart.cmd find their widget by it.
rem Its own quotes, if it was set with them, would break the lines below.
if not defined WS if defined DODD_HOME set "WS=%DODD_HOME:"=%"
if not defined WS goto run
rem A trailing backslash would escape the closing quote below (the widget reads C: as C:\).
if "%WS:~-1%"=="\" set "WS=%WS:~0,-1%"
:run
if not defined WS (
  start "" "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0dodd-health.ps1"
) else (
  start "" "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0dodd-health.ps1" -Workspace "%WS%"
)
