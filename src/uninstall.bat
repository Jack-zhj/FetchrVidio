@echo off
setlocal
title Remove yt-dlp + FFmpeg from PATH

rem Install root (%~dp0) without the trailing backslash.
rem The portable layout keeps the binaries in bin\, the installed layout keeps
rem them here, so both forms are removed.
set "PKG_ROOT=%~dp0"
if "%PKG_ROOT:~-1%"=="\" set "PKG_ROOT=%PKG_ROOT:~0,-1%"

echo Removing from user PATH: %PKG_ROOT%
echo.

rem Why so fussy: %~dp0 may hand us the 8.3 short form (C:\Users\ADMINI~1\...)
rem while PATH stores the long form, and the same folder can also be written
rem as D:\x, D:/x or with a trailing slash. Resolve every path to its real
rem on-disk spelling before comparing, otherwise "uninstall" silently does
rem nothing and the dead PATH entry stays forever.
powershell -NoProfile -ExecutionPolicy Bypass -Command "$canon = { param($p) $f = [IO.Path]::GetFullPath($p).TrimEnd('\'); $parts = $f.Split('\'); $cur = $parts[0] + '\'; for ($i = 1; $i -lt $parts.Length; $i++) { $leaf = $parts[$i]; if (-not $leaf) { continue }; $hit = $null; try { $hit = @([IO.Directory]::GetDirectories($cur, $leaf))[0] } catch { }; if (-not $hit) { try { $hit = @([IO.Directory]::GetFiles($cur, $leaf))[0] } catch { } }; if ($hit) { $cur = $hit } else { $cur = [IO.Path]::Combine($cur, $leaf) } }; $cur.ToLowerInvariant() }; $cur = [Environment]::GetEnvironmentVariable('Path','User'); if ([string]::IsNullOrWhiteSpace($cur)) { Write-Host '  PATH is empty.'; exit 0 }; $root = $env:PKG_ROOT; $want = @((& $canon $root), (& $canon ($root + '\bin'))); $parts = @($cur -split ';' | Where-Object { $_ -ne '' }); $new = @($parts | Where-Object { $want -notcontains (& $canon $_) }); if ($parts.Count -eq $new.Count) { Write-Host '  Not found in PATH - nothing changed.' } else { [Environment]::SetEnvironmentVariable('Path', ($new -join ';'), 'User'); Write-Host ('  Removed ' + ($parts.Count - $new.Count) + ' entr(y/ies).') }"

echo.
echo Done. Open a NEW terminal to see the change.
echo You can now delete this folder.
echo.
pause
