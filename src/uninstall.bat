@echo off
setlocal
title Remove yt-dlp + FFmpeg from PATH

set "PKG_BIN=%~dp0bin"
if "%PKG_BIN:~-1%"=="\" set "PKG_BIN=%PKG_BIN:~0,-1%"

echo Removing from user PATH: %PKG_BIN%
echo.

powershell -NoProfile -ExecutionPolicy Bypass -Command "$p = $env:PKG_BIN; $cur = [Environment]::GetEnvironmentVariable('Path','User'); if ($null -eq $cur) { Write-Host '  PATH is empty.'; exit 0 }; $parts = $cur -split ';' | Where-Object { $_ -ne '' }; $new = $parts | Where-Object { $_ -ne $p }; if (($parts | Measure-Object).Count -eq ($new | Measure-Object).Count) { Write-Host '  Not found in PATH - nothing changed.' } else { [Environment]::SetEnvironmentVariable('Path', ($new -join ';'), 'User'); Write-Host '  Removed.' }"

echo.
echo Done. Open a NEW terminal to see the change.
echo You can now delete this folder.
echo.
pause
