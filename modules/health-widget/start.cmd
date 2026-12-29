@echo off
rem Starts the Dodd health widget (a small always-on-top window). One copy at a time.
rem Usage: start.cmd [workspace folder]   (the workspace defaults to DODD_HOME)
rem The dashboard starts it itself when it boots (docs/widget.md); this is for by hand.
if "%~1"=="" (
  start "" "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0dodd-health.ps1"
) else (
  start "" "%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -STA -WindowStyle Hidden -ExecutionPolicy Bypass -File "%~dp0dodd-health.ps1" -Workspace "%~1"
)
