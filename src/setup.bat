@echo off
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS%" set "PS=powershell.exe"
set "PS1=%~dp0setup.ps1"
if not exist "%PS1%" (
  echo [ERROR] setup.ps1 not found. Keep all files together.
  pause
  exit /b 1
)
if defined SETUP_SILENT (
  "%PS%" -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%PS1%"
  exit /b %ERRORLEVEL%
)
start "" "%PS%" -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%PS1%"
exit /b 0
