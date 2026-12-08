@echo off
rem ---------------------------------------------------------------------------
rem  Launcher for the setup wizard.
rem  IMPORTANT: powershell MUST run in the foreground here.
rem  The installer (launcher.exe + appended zip payload) extracts into
rem  %LOCALAPPDATA%\Temp\FetchrSetup_xxxx and waits for this batch to exit
rem  before deleting that folder. If we detach powershell with "start", the
rem  extracted files vanish first and the wizard dies instantly
rem  (looks like a crash / flash-exit). So we block until setup.ps1 finishes.
rem  The console window is hidden by setup.ps1 itself, so no black box is shown.
rem ---------------------------------------------------------------------------
setlocal
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if not exist "%PS%" set "PS=powershell.exe"
set "PS1=%~dp0setup.ps1"
if not exist "%PS1%" (
  echo [ERROR] setup.ps1 was not found next to setup.bat.
  echo Please extract the whole package / re-download the installer.
  pause
  exit /b 1
)

"%PS%" -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%PS1%"
set "RC=%ERRORLEVEL%"

if not "%RC%"=="0" if not defined SETUP_SILENT (
  echo.
  echo Setup exited with code %RC%.
  echo Log: %TEMP%\ytdlp-toolkit-install.log
  pause
)
exit /b %RC%
