@echo off
setlocal
title yt-dlp - video download

set "PATH=%~dp0bin;%PATH%"
set "OUTDIR=%~dp0output"
if not exist "%OUTDIR%" mkdir "%OUTDIR%" >nul 2>nul

echo ============================================================
echo   yt-dlp video downloader  (best quality, auto merge)
echo   Output folder: %OUTDIR%
echo ============================================================
echo.

if "%~1"=="" goto :ask
set "URL=%~1"
goto :run

:ask
set /p URL=Paste video URL then press Enter: 

:run
if not defined URL goto :nourl
echo.
echo Target: "%URL%"
echo.
yt-dlp -f "bv*+ba/b" -o "%OUTDIR%\%%(title)s.%%(ext)s" --no-mtime "%URL%"
echo.
echo ------------------------------------------------------------
echo Finished. Press any key to open the output folder.
pause >nul
start "" "%OUTDIR%"
exit /b 0

:nourl
echo No URL given. Nothing to do.
pause
exit /b 1
