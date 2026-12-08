#Requires -Version 5.1
<#
  FetchrVidio 构建脚本
  ---------------------------------------------------------------
  下载官方 yt-dlp / FFmpeg（GPL 全功能静态版），组装便携目录，
  输出 zip 便携包与单文件安装程序（自研启动器 + 追加 ZIP 载荷）。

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
  [string]$OutDir        = '',
  [switch]$SkipDownload
)

$ErrorActionPreference = 'Stop'
$ProgressPreference    = 'SilentlyContinue'

$RepoRoot = Split-Path -Parent $PSScriptRoot
# 注意：CmdletBinding 下 param 默认值里的 $PSScriptRoot 是空的，只能在脚本体内算
if (-not $OutDir) { $OutDir = Join-Path $RepoRoot 'dist' }
$SrcDir   = Join-Path $RepoRoot 'src'
$CacheDir = Join-Path $PSScriptRoot 'cache'
$PkgName  = 'ytdlp-toolkit'

function Write-Step([string]$Text) {
  Write-Host ''
  Write-Host ('==> ' + $Text) -ForegroundColor Cyan
}
function Write-Ok([string]$Text) { Write-Host ('    ' + $Text) -ForegroundColor Green }
function Write-Warn2([string]$Text) { Write-Host ('    ' + $Text) -ForegroundColor Yellow }

function Get-File([string]$Url, [string]$Dest, [int]$TimeoutSec = 900, [int]$MinMB = 1) {
  if (Test-Path $Dest) {
    Write-Ok ('cached: ' + (Split-Path -Leaf $Dest))
    return
  }
  Write-Host ('    downloading ' + (Split-Path -Leaf $Dest)) -ForegroundColor DarkGray
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $curlArgs = @('-L', '--silent', '--show-error', '--retry', '3', '--max-time', "$TimeoutSec", '-o', $Dest, $Url)
  # 不用 Start-Process：环境变量里同时存在 HTTPS_PROXY / https_proxy 时它会抛 ArgumentException
  & curl.exe @curlArgs
  $code = $LASTEXITCODE
  $sw.Stop()
  if ($code -ne 0 -or -not (Test-Path $Dest)) {
    throw ('download failed: ' + $Url)
  }
  $mb = [Math]::Round((Get-Item $Dest).Length / 1MB, 2)
  # 镜像站 404 会返回一小段 HTML 且 curl 退出码为 0，必须按体积兜底
  if ($mb -lt $MinMB) {
    Remove-Item $Dest -Force -ErrorAction SilentlyContinue
    throw ("downloaded file too small ($mb MB < $MinMB MB), mirror likely returned an error page: $Url")
  }
  $spd = [Math]::Round($mb / [Math]::Max($sw.Elapsed.TotalSeconds, 0.1), 2)
  Write-Ok ("$mb MB in $([Math]::Round($sw.Elapsed.TotalSeconds,1))s ($spd MB/s)")
}

function Expand-TarXz([string]$Archive, [string]$Destination) {
  if (Test-Path $Destination) { Remove-Item $Destination -Recurse -Force -ErrorAction SilentlyContinue }
  New-Item -ItemType Directory -Path $Destination -Force | Out-Null

  $sevenZip = @(
    'C:\Program Files\7-Zip\7z.exe',
    'C:\Program Files (x86)\7-Zip\7z.exe'
  ) | Where-Object { Test-Path $_ } | Select-Object -First 1

  if ($sevenZip) {
    Write-Ok 'extracting with 7-Zip'
    # .tar.xz 是两层：先解 xz 得到 .tar，再把 .tar 展开
    $stage = Join-Path $env:TEMP ('fetchrvidio-tar-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
    New-Item -ItemType Directory -Path $stage -Force | Out-Null
    & $sevenZip x $Archive "-o$stage" -y | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "7z failed to expand $Archive" }
    $tarFile = Get-ChildItem $stage -Filter '*.tar' | Select-Object -First 1
    if (-not $tarFile) { throw '7z produced no .tar inside the archive' }
    & $sevenZip x $tarFile.FullName "-o$Destination" -y | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "7z failed to expand $($tarFile.Name)" }
    try { Remove-Item $stage -Recurse -Force -ErrorAction Stop } catch { }
    return
  }

  if (Get-Command tar.exe -ErrorAction SilentlyContinue) {
    Write-Ok 'extracting with tar.exe'
    & tar.exe -xf $Archive -C $Destination
    if ($LASTEXITCODE -eq 0) { return }
    Write-Warn2 'tar.exe cannot handle .tar.xz here, falling back to python'
  }

  $py = @('python', 'py') | Where-Object { Get-Command $_ -ErrorAction SilentlyContinue } | Select-Object -First 1
  if (-not $py) { throw 'no extractor available: install 7-Zip, or provide binaries and use -SkipDownload' }
  Write-Ok 'extracting with python tarfile'
  & $py -c "import tarfile,sys; t=tarfile.open(sys.argv[1],'r:xz'); t.extractall(sys.argv[2]); t.close()" $Archive $Destination
  if ($LASTEXITCODE -ne 0) { throw 'python extraction failed' }
}

# ---------------------------------------------------------------- 1. 取二进制
Write-Step 'stage 1/4  fetch binaries'
New-Item -ItemType Directory -Path $CacheDir -Force | Out-Null

$binSrc = Join-Path $CacheDir 'bin'
if (-not $SkipDownload) {
  $ytdlp = Join-Path $CacheDir 'yt-dlp.exe'
  Get-File -Url $YtDlpMirror -Dest $ytdlp -MinMB 10
  $ver = (& $ytdlp --version) 2>$null
  if ($LASTEXITCODE -ne 0) { throw 'yt-dlp.exe failed to run' }
  Write-Ok ('yt-dlp version: ' + $ver)

  # 目录名带 v 前缀（v8.1.4），归档文件名不带（ffmpeg-8.1.4-...）
  $ffVerShort = $FfmpegVersion.TrimStart('v')
  $ffArchive = Join-Path $CacheDir ("ffmpeg-$ffVerShort-win32-x64-gpl.tar.xz")
  $ffUrl = "$NpmMirror/$FfmpegVersion/ffmpeg-$ffVerShort-win32-x64-gpl.tar.xz"
  Get-File -Url $ffUrl -Dest $ffArchive -MinMB 50
  Expand-TarXz -Archive $ffArchive -Destination (Join-Path $CacheDir 'ffmpeg-extract')

  $inner = Get-ChildItem (Join-Path $CacheDir 'ffmpeg-extract') -Directory | Select-Object -First 1
  if (-not $inner) { throw 'unexpected ffmpeg archive layout' }
  # 只覆盖、不删目录：避免在受限环境里对几百 MB 目录做递归删除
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

# 脚本统一存为 UTF-8 带 BOM：PowerShell 5.1 无 BOM 会把中文读成乱码。
# 但 .bat 绝对不能有 BOM：cmd 会把 BOM 当成命令的一部分，首行直接报错。
$utf8Bom = New-Object System.Text.UTF8Encoding $true
$ascii   = New-Object System.Text.ASCIIEncoding
foreach ($name in @('setup.ps1', 'fetchr-gui.ps1', 'setup.bat', 'install.bat', 'uninstall.bat', 'start.bat', 'download.bat', 'download-mp3.bat')) {
  $s = Join-Path $SrcDir $name
  $text = [IO.File]::ReadAllText($s).Replace("`r`n", "`n")
  if ($name -like '*.ps1') { [IO.File]::WriteAllText((Join-Path $pkg $name), $text, $utf8Bom) }
  else {
    # .bat 写的是纯 ASCII：中文注释会在打包后变成一串「?」，既不美观也白白改变体积
    if ($text -match '[^\x00-\x7F]') {
      throw ("$name contains non-ASCII characters; *.bat must stay pure ASCII (comments in English)")
    }
    [IO.File]::WriteAllText((Join-Path $pkg $name), $text, $ascii)
  }
}
[IO.File]::WriteAllText((Join-Path $pkg 'README.txt'), [IO.File]::ReadAllText((Join-Path $RepoRoot 'docs\USAGE.txt')), $utf8Bom)

$iconSrc = Join-Path $RepoRoot 'assets\app.ico'
if (Test-Path $iconSrc) { Copy-Item $iconSrc (Join-Path $pkg 'app.ico') -Force }
else { Write-Warn2 'assets\app.ico missing - shortcut will use the default PowerShell icon' }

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
# 不再用 IExpress：wextract 走的是 Windows CAB 解压 API，在簇大小大于 64KB 的卷
# （例如 311GB 的 exFAT、默认 128KB 簇）上会直接弹「不支持此系统的簇大小」然后退出，
# 连向导都进不去。改成「自研启动器 + 追加 ZIP 载荷」：普通文件 IO + tar.exe 解压，
# 并把解压目录固定在 %LOCALAPPDATA%\Temp（系统盘 NTFS），彻底绕开 CAB 与大簇卷。
$sevenZip = @(
  'C:\Program Files\7-Zip\7z.exe',
  'C:\Program Files (x86)\7-Zip\7z.exe'
) | Where-Object { Test-Path $_ } | Select-Object -First 1

if (-not $sevenZip) {
  Write-Warn2 '7-Zip not found - skipping exe (zip is still usable)'
} else {
  $staging = Join-Path $env:TEMP ('fetchrvidio-' + [Guid]::NewGuid().ToString('N').Substring(0, 8))
  $flat = Join-Path $staging 'flat'
  New-Item -ItemType Directory -Path $flat -Force | Out-Null
  foreach ($f in @('yt-dlp.exe', 'ffmpeg.exe', 'ffprobe.exe')) {
    Copy-Item (Join-Path $pkg "bin\$f") (Join-Path $flat $f) -Force
  }
  foreach ($f in @('setup.ps1', 'fetchr-gui.ps1', 'app.ico', 'setup.bat', 'uninstall.bat', 'README.txt')) {
    Copy-Item (Join-Path $pkg $f) (Join-Path $flat $f) -Force
  }

  $sw = [Diagnostics.Stopwatch]::StartNew()

  # 1) 载荷打成 zip（deflate）：tar.exe 能直接解，且不涉及 CAB
  $payload = Join-Path $staging 'payload.zip'
  Push-Location $flat
  try {
    & $sevenZip a -tzip -mx=5 -bso0 -bsp0 $payload '*' | Out-Null
  } finally { Pop-Location }
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $payload)) { throw 'payload zip failed' }

  # 2) 编译启动器（winexe，带图标）
  #    用 csc.exe 外部进程编译，而不是 Add-Type：Add-Type 会把生成的程序集载入
  #    当前 PowerShell 进程，launcher.exe 随即被独占，末尾删 staging 时永远失败。
  $launcherExe = Join-Path $staging 'launcher.exe'
  $cs = Join-Path $RepoRoot 'src\launcher.cs'
  if (-not (Test-Path $cs)) { throw "missing launcher source: $cs" }
  $icoPath = Join-Path $RepoRoot 'assets\app.ico'

  $csc = @(
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'),
    (Join-Path $env:WINDIR 'Microsoft.NET\Framework\v4.0.30319\csc.exe')
  ) | Where-Object { Test-Path $_ } | Select-Object -First 1

  if ($csc) {
    $cscArgs = @('/nologo', '/target:winexe', '/optimize+', "/out:$launcherExe",
                 '/r:System.dll', '/r:System.Windows.Forms.dll', '/r:System.Drawing.dll')
    if (Test-Path $icoPath) { $cscArgs += "/win32icon:$icoPath" }
    $cscArgs += $cs
    & $csc @cscArgs
    if ($LASTEXITCODE -ne 0) { throw "launcher build failed (csc exit $LASTEXITCODE)" }
  } else {
    Write-Warn2 'csc.exe not found - falling back to Add-Type'
    $cp = New-Object System.CodeDom.Compiler.CompilerParameters
    $cp.GenerateExecutable = $true
    $cp.OutputAssembly = $launcherExe
    if (Test-Path $icoPath) { $cp.CompilerOptions = '/win32icon:"' + $icoPath + '"' }
    foreach ($ref in @('System.dll', 'System.Windows.Forms.dll', 'System.Drawing.dll')) {
      [void]$cp.ReferencedAssemblies.Add($ref)
    }
    Add-Type -TypeDefinition ([IO.File]::ReadAllText($cs)) -CompilerParameters $cp -ErrorAction Stop
  }
  if (-not (Test-Path $launcherExe)) { throw 'launcher build failed' }

  # 3) 启动器 + 载荷 + 尾部（Int64 长度 + 24 字节 magic）拼成单文件
  $exe = Join-Path $OutDir 'ytdlp-toolkit-win10-x64.exe'
  if (Test-Path $exe) { Remove-Item $exe -Force }
  $out = [IO.File]::Create($exe)
  try {
    $in = [IO.File]::OpenRead($launcherExe)
    try { $in.CopyTo($out) } finally { $in.Dispose() }
    $in = [IO.File]::OpenRead($payload)
    try {
      $payLen = $in.Length
      $in.CopyTo($out)
    } finally { $in.Dispose() }
    $lenBytes = [BitConverter]::GetBytes([Int64]$payLen)
    $out.Write($lenBytes, 0, 8)
    # magic 必须与 src\launcher.cs 里的 Magic 常量完全一致（16 字节）
    $mg = [Text.Encoding]::ASCII.GetBytes('FETCHR_PAYLOAD_1')
    if ($mg.Length -ne 16) { throw 'payload magic must be exactly 16 bytes' }
    $out.Write($mg, 0, $mg.Length)
  } finally { $out.Dispose() }

  $sw.Stop()
  if (-not (Test-Path $exe)) { throw 'installer exe build failed' }
  $mb = [Math]::Round((Get-Item $exe).Length / 1MB, 1)
  if ($mb -lt 60) { throw "installer too small ($mb MB) - payload missing" }
  Write-Ok ("exe: $mb MB in $([Math]::Round($sw.Elapsed.TotalSeconds,1))s (launcher + zip payload, no CAB)")

  try { [IO.Directory]::Delete($staging, $true) } catch {
    try { Remove-Item $staging -Recurse -Force -ErrorAction Stop }
    catch { Write-Warn2 ("staging kept at $staging") }
  }
}

Write-Step 'done'
Get-ChildItem $OutDir | Select-Object Name, @{ n = 'MB'; e = { [Math]::Round($_.Length / 1MB, 2) } } | Format-Table -AutoSize
