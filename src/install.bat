@echo off
setlocal
title yt-dlp + FFmpeg Installer

set "PKG_BIN=%~dp0bin"
if "%PKG_BIN:~-1%"=="\" set "PKG_BIN=%PKG_BIN:~0,-1%"

if not exist "%PKG_BIN%\yt-dlp.exe" (
  echo [ERROR] bin\yt-dlp.exe not found. Keep all files together.
  pause
  exit /b 1
)
if not exist "%PKG_BIN%\ffmpeg.exe" (
  echo [ERROR] bin\ffmpeg.exe not found. Keep all files together.
  pause
  exit /b 1
)

echo.
echo   Package folder : %~dp0
echo   Target folder  : %PKG_BIN%
echo.
echo Installing to current user PATH (no admin rights needed)...
echo.

powershell -NoProfile -ExecutionPolicy Bypass -Command "$p = $env:PKG_BIN; $cur = [Environment]::GetEnvironmentVariable('Path','User'); if ($null -eq $cur) { $cur = '' }; $parts = $cur -split ';' | Where-Object { $_ -ne '' }; if ($parts -contains $p) { Write-Host '  Already in PATH - nothing changed.' } else { $new = (@($parts) + $p) -join ';'; [Environment]::SetEnvironmentVariable('Path', $new, 'User'); Write-Host '  Added to user PATH.' }"

if errorlevel 1 (
  echo [ERROR] Failed to update PATH.
  pause
  exit /b 1
)

echo.
echo   Checking binaries...
"%PKG_BIN%\yt-dlp.exe" --version
"%PKG_BIN%\ffmpeg.exe" -version 2>nul | findstr /i "ffmpeg version"

echo.
echo ============================================================
echo   Install finished.
echo   IMPORTANT: close this window and open a NEW terminal,
echo   then run:   yt-dlp --version
echo ============================================================
echo.
pause
