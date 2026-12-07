@echo off
setlocal
set "PS1=%~dp0setup.ps1"
if not exist "%PS1%" (
  echo [ERROR] setup.ps1 not found. Keep all files together.
  pause
  exit /b 1
)
start "" powershell.exe -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%PS1%"
exit
