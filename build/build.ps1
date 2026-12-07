#Requires -Version 5.1
<#
  FetchrVidio 构建脚本
  ---------------------------------------------------------------
  下载官方 yt-dlp / FFmpeg（GPL 全功能静态版），组装便携目录，
  输出 zip 便携包与单文件自解压安装程序（IExpress 封装）。

  用法:
    powershell -NoProfile -ExecutionPolicy Bypass -File .\build\build.ps1
    .\build\build.ps1 -SkipDownload            # 复用 build\cache 下已有二进制
    .\build\build.ps1 -FfmpegVersion v8.1.4    # 指定 FFmpeg 版本
#>
[CmdletBinding()]
param(
  [string]$FfmpegVersion = 'v8.1.4',
  [string]$YtDlpMirror   = 'https://ghfast.top/https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp.exe',
  [string]$NpmMirror     = 'https://registry.npmmirror.com/-/binary/ffmpeg-builds',
  [string]$OutDir        = (Join-Path (Split-Path -Parent $PSScriptRoot) 'dist'),
  [switch]$SkipDownload
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

$RepoRoot = Split-Path -Parent $PSScriptRoot
$SrcDir   = Join-Path $RepoRoot 'src'
$CacheDir = Join-Path $PSScriptRoot 'cache'
$PkgName  = 'ytdlp-toolkit'

function Write-Step([string]$Text) {
  Write-Host ''
  Write-Host ('==> ' + $Text) -ForegroundColor Cyan
}
function Write-Ok([string]$Text) { Write-Host ('    ' + $Text) -ForegroundColor Green }
function Write-Warn2([string]$Text) { Write-Host ('    ' + $Text) -ForegroundColor Yellow }

function Get-File([string]$Url, [string]$Dest, [int]$TimeoutSec = 900) {
  if (Test-Path $Dest) {
    Write-Ok ('cached: ' + (Split-Path -Leaf $Dest))
    return
  }
  Write-Host ('    downloading ' + (Split-Path -Leaf $Dest)) -ForegroundColor DarkGray
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $curlArgs = @('-L', '--silent', '--show-error', '--retry', '3', '--max-time', "$TimeoutSec", '-o', $Dest, $Url)
  $p = Start-Process -FilePath 'curl.exe' -ArgumentList $curlArgs -Wait -PassThru -NoNewWindow
  $sw.Stop()
  if ($p.ExitCode -ne 0 -or -not (Test-Path $Dest)) {
    throw ('download failed: ' + $Url)
  }
  $mb = [Math]::Round((Get-Item $Dest).Length / 1MB, 2)
  $spd = [Math]::Round($mb / [Math]::Max($sw.Elapsed.TotalSeconds, 0.1), 2)
  Write-Ok ("$mb MB in $([Math]::Round($sw.Elapsed.TotalSeconds,1))s ($spd MB/s)")
}

function Expand-TarXz([string]$Archive, [string]$Destination) {
  if (Test-Path $Destination) { Remove-Item $Destination -Recurse -Force }
  New-Item -ItemType Directory -Path $Destination -Force | Out-Null

  $sevenZip = @(
    'C:\Program Files\7-Zip\7z.exe',
    'C:\Program Files (x86)\7-Zip\7z.exe'
  ) | Where-Object { Test-Path $_ } | Select-Object -First 1

  if ($sevenZip) {
    Write-Ok ('extracting with 7-Zip')
    & $sevenZip x $Archive "-o$Destination" -y | Out-Null
  }
  elseif (Get-Command tar.exe -ErrorAction SilentlyContinue) {
    Write-Ok ('extracting with tar.exe')
    & tar.exe -xf $Archive -C $Destination
    if ($LASTEXITCODE -ne 0) { throw 'tar extraction failed (tar.exe may lack xz support)' }
  }
  else {
    $py = @('python', 'py') | Where-Object { Get-Command $_ -ErrorAction SilentlyContinue } | Select-Object -First 1
    if (-not $py) { throw 'no extractor available: install 7-Zip, or provide binaries and use -SkipDownload' }
    Write-Ok ('extracting with python tarfile')
    & $py -c "import tarfile,sys; t=tarfile.open(sys.argv[1],'r:xz'); t.extractall(sys.argv[2]); t.close()" $Archive $Destination
    if ($LASTEXITCODE -ne 0) { throw 'python extraction failed' }
  }
}

# ---------------------------------------------------------------- 1. 取二进制
Write-Step 'stage 1/4  fetch binaries'
New-Item -ItemType Directory -Path $CacheDir -Force | Out-Null

$binSrc = Join-Path $CacheDir 'bin'
if (-not $SkipDownload) {
  $ytdlp = Join-Path $CacheDir 'yt-dlp.exe'
  Get-File -Url $YtDlpMirror -Dest $ytdlp
  $ver = (& $ytdlp --version) 2>$null
  if ($LASTEXITCODE -ne 0) { throw 'yt-dlp.exe failed to run' }
  Write-Ok ('yt-dlp version: ' + $ver)

  $ffArchive = Join-Path $CacheDir ("ffmpeg-$FfmpegVersion-win32-x64-gpl.tar.xz")
  $ffUrl = "$NpmMirror/$FfmpegVersion/ffmpeg-$FfmpegVersion-win32-x64-gpl.tar.xz"
  Get-File -Url $ffUrl -Dest $ffArchive
  Expand-TarXz -Archive $ffArchive -Destination (Join-Path $CacheDir 'ffmpeg-extract')

  $inner = Get-ChildItem (Join-Path $CacheDir 'ffmpeg-extract') -Directory | Select-Object -First 1
  if (-not $inner) { throw 'unexpected ffmpeg archive layout' }
  if (Test-Path $binSrc) { Remove-Item $binSrc -Recurse -Force }
  New-Item -ItemType Directory -Path $binSrc -Force | Out-Null
  Copy-Item (Join-Path $ytdlp) (Join-Path $binSrc 'yt-dlp.exe') -Force
  Copy-Item (Join-Path $inner.FullName 'bin\ffmpeg.exe')  (Join-Path $binSrc 'ffmpeg.exe')  -Force
  Copy-Item (Join-Path $inner.FullName 'bin\ffprobe.exe') (Join-Path $binSrc 'ffprobe.exe') -Force
}

foreach ($f in @('yt-dlp.exe', 'ffmpeg.exe', 'ffprobe.exe')) {
  $p = Join-Path $binSrc $f
  if (-not (Test-Path $p)) { throw "missing binary: $p (run without -SkipDownload, or fill build\cache\bin)" }
}
$ffVer = (& (Join-Path $binSrc 'ffmpeg.exe') -hide_banner -version 2>$null | Select-Object -First 1)
Write-Ok $ffVer

# 关键校验：libx264 必须存在，否则只是 LGPL 构建，转码 H.264 会失败
$encoders = (& (Join-Path $binSrc 'ffmpeg.exe') -hide_banner -encoders 2>$null) -join "`n"
if ($encoders -notmatch 'libx264') {
  throw 'this FFmpeg build lacks libx264 (LGPL build). Fetch the GPL variant.'
}
Write-Ok 'libx264 / libmp3lame present'

# ---------------------------------------------------------------- 2. 组装目录
Write-Step 'stage 2/4  assemble package'
$pkg = Join-Path $OutDir $PkgName
if (Test-Path $pkg) { Remove-Item $pkg -Recurse -Force }
New-Item -ItemType Directory -Path (Join-Path $pkg 'bin')   -Force | Out-Null
New-Item -ItemType Directory -Path (Join-Path $pkg 'output') -Force | Out-Null

Copy-Item (Join-Path $binSrc 'yt-dlp.exe')  (Join-Path $pkg 'bin\yt-dlp.exe')  -Force
Copy-Item (Join-Path $binSrc 'ffmpeg.exe')  (Join-Path $pkg 'bin\ffmpeg.exe')  -Force
Copy-Item (Join-Path $binSrc 'ffprobe.exe') (Join-Path $pkg 'bin\ffprobe.exe') -Force

# 脚本统一存为 UTF-8 带 BOM：PowerShell 5.1 无 BOM 会把中文读成乱码
$utf8Bom = New-Object System.Text.UTF8Encoding $true
foreach ($name in @('setup.ps1', 'setup.bat', 'install.bat', 'uninstall.bat', 'start.bat', 'download.bat', 'download-mp3.bat')) {
  $s = Join-Path $SrcDir $name
  $text = [IO.File]::ReadAllText($s)
  [IO.File]::WriteAllText((Join-Path $pkg $name), $text, $utf8Bom)
}
[IO.File]::WriteAllText((Join-Path $pkg 'README.txt'), [IO.File]::ReadAllText((Join-Path $RepoRoot 'docs\USAGE.txt')), $utf8Bom)

$total = [Math]::Round((Get-ChildItem (Join-Path $pkg 'bin') | Measure-Object Length -Sum).Sum / 1MB, 1)
Write-Ok ("assembled: $pkg  ($total MB of binaries)")

# ---------------------------------------------------------------- 3. zip 便携包
Write-Step 'stage 3/4  build portable zip'
$zip = Join-Path $OutDir 'ytdlp-toolkit-win10-x64.zip'
if (Test-Path $zip) { Remove-Item $zip -Force }
$sw = [Diagnostics.Stopwatch]::StartNew()
& tar.exe -a -cf $zip -C $OutDir $PkgName
$sw.Stop()
if (-not (Test-Path $zip)) { throw 'zip build failed' }
Write-Ok ("zip: $([Math]::Round((Get-Item $zip).Length/1MB,1)) MB in $([Math]::Round($sw.Elapsed.TotalSeconds,1))s")

# ---------------------------------------------------------------- 4. exe 安装包
Write-Step 'stage 4/4  build installer exe'
$iexpress = Join-Path $env:WINDIR 'System32\iexpress.exe'
if (-not (Test-Path $iexpress)) {
  Write-Warn2 'iexpress.exe not found on this system - skipping exe (zip is still usable)'
} else {
  # IExpress 会压平子目录：载荷必须放在同一层，setup.ps1 已兼容扁平布局
  $flat = Join-Path $OutDir '_flat'
  if (Test-Path $flat) { Remove-Item $flat -Recurse -Force }
  New-Item -ItemType Directory -Path $flat -Force | Out-Null
  foreach ($f in @('yt-dlp.exe', 'ffmpeg.exe', 'ffprobe.exe', 'setup.ps1', 'setup.bat', 'README.txt')) {
    Copy-Item (Join-Path $pkg $f) (Join-Path $flat $f) -Force
  }

  $exe = Join-Path $OutDir 'ytdlp-toolkit-win10-x64.exe'
  if (Test-Path $exe) { Remove-Item $exe -Force }
  $staging = Join-Path $OutDir '_iexpress'
  if (Test-Path $staging) { Remove-Item $staging -Recurse -Force }
  New-Item -ItemType Directory -Path $staging -Force | Out-Null

  $sedTemplate = Join-Path $PSScriptRoot 'iexpress.sed'
  $sed = [IO.File]::ReadAllText($sedTemplate)
  $sed = $sed.Replace('@TARGET@', $exe).Replace('@SOURCEDIR@', $flat).Replace('@STAGING@', $staging)
  $sedPath = Join-Path $staging 'build.sed'
  Set-Content -Path $sedPath -Value $sed -Encoding ascii

  $sw = [Diagnostics.Stopwatch]::StartNew()
  # IExpress 是 GUI 子系统程序，必须 -Wait，否则进程立刻返回、产物还没生成
  $p = Start-Process -FilePath $iexpress -ArgumentList '/N', '/Q', $sedPath -Wait -PassThru
  $sw.Stop()
  if ($p.ExitCode -ne 0 -or -not (Test-Path $exe)) { throw 'iexpress build failed' }
  Write-Ok ("exe: $([Math]::Round((Get-Item $exe).Length/1MB,1)) MB in $([Math]::Round($sw.Elapsed.TotalSeconds,1))s")
}

if (Test-Path (Join-Path $OutDir '_flat'))    { Remove-Item (Join-Path $OutDir '_flat') -Recurse -Force }
if (Test-Path (Join-Path $OutDir '_iexpress')) { Remove-Item (Join-Path $OutDir '_iexpress') -Recurse -Force }

Write-Step 'done'
Get-ChildItem $OutDir | Select-Object Name, @{ n = 'MB'; e = { [Math]::Round($_.Length / 1MB, 2) } } | Format-Table -AutoSize
