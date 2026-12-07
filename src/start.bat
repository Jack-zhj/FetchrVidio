@echo off
setlocal
title yt-dlp shell
set "PATH=%~dp0bin;%PATH%"
set "OUTDIR=%~dp0output"

echo ============================================================
echo   yt-dlp + FFmpeg ready in this window
echo   Output folder: %OUTDIR%
echo ============================================================
echo.
echo   yt-dlp --version
echo   yt-dlp -f "bv*+ba/b" -o "%%(title)s.%%(ext)s" "URL"
echo   yt-dlp -x --audio-format mp3 "URL"
echo   yt-dlp --cookies-from-browser chrome "URL"
echo.
echo   Type  exit  to close.
echo.
cd /d "%OUTDIR%"
cmd /k
