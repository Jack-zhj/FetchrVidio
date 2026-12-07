Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()
[System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

# 从自解压包启动时，外层 cmd 会一直停在后台等我们结束（不能提前退出，否则
# wextract 会把临时目录删掉）。为了避免用户看到一个黑框，这里把它藏起来。
$script:ConHidden = $false
try {
  Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class FetchrCon {
    [DllImport("kernel32.dll")] public static extern IntPtr GetConsoleWindow();
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);
    public static void Hide() { try { IntPtr h = GetConsoleWindow(); if (h != IntPtr.Zero) ShowWindow(h, 0); } catch { } }
    public static void Show() { try { IntPtr h = GetConsoleWindow(); if (h != IntPtr.Zero) ShowWindow(h, 5); } catch { } }
}
'@ -ErrorAction Stop
} catch { }

function Hide-Con {
  if ($script:ConHidden) { return }
  try { [FetchrCon]::Hide(); $script:ConHidden = $true } catch { }
}

function Show-Con {
  if (-not $script:ConHidden) { return }
  try { [FetchrCon]::Show(); $script:ConHidden = $false } catch { }
}

$Root = $PSScriptRoot
if (Test-Path (Join-Path $Root 'bin\yt-dlp.exe')) {
  $SrcDir = Join-Path $Root 'bin'
} else {
  $SrcDir = $Root
}

$TargetDir = Join-Path $env:LOCALAPPDATA 'Programs\yt-dlp-toolkit'
$Silent    = ($env:SETUP_SILENT -eq '1')
$LogPath   = Join-Path $env:TEMP 'ytdlp-toolkit-install.log'

$AllIds   = @('ytdlp', 'ffmpeg', 'ffprobe', 'path', 'shortcut')
$FileMap  = @{ ytdlp = 'yt-dlp.exe'; ffmpeg = 'ffmpeg.exe'; ffprobe = 'ffprobe.exe' }
$LabelMap = @{ ytdlp = 'yt-dlp 下载核心'; ffmpeg = 'FFmpeg 音视频合并'; ffprobe = 'ffprobe 媒体信息探测' }

$C_BG      = [Drawing.Color]::FromArgb(255,255,255)
$C_PANEL   = [Drawing.Color]::FromArgb(247,249,251)
$C_CARD    = [Drawing.Color]::FromArgb(250,251,252)
$C_TEXT    = [Drawing.Color]::FromArgb(23,26,31)
$C_SUB     = [Drawing.Color]::FromArgb(108,117,128)
$C_ACCENT  = [Drawing.Color]::FromArgb(31,111,235)
$C_TAGREQ  = [Drawing.Color]::FromArgb(31,111,235)
$C_TAGREC  = [Drawing.Color]::FromArgb(16,124,65)
$C_TAGOPT  = [Drawing.Color]::FromArgb(108,117,128)

$Components = @(
  [pscustomobject]@{ Id='ytdlp';    Name='yt-dlp 下载核心';      Tag='必装';     TagColor=$C_TAGREQ; Size='22.5 MB';   Lock=$true
                      Desc='视频解析与下载引擎，支持上千个站点，自带运行时，不需要安装 Python' },
  [pscustomobject]@{ Id='ffmpeg';   Name='FFmpeg 音视频合并';    Tag='强烈建议'; TagColor=$C_TAGREC; Size='157.8 MB';  Lock=$false
                      Desc='高清视频的画面和音轨是分开的，靠它合并成完整文件；转 mp3 也必须有它' },
  [pscustomobject]@{ Id='ffprobe';  Name='ffprobe 媒体信息探测'; Tag='可选';     TagColor=$C_TAGOPT; Size='157.6 MB';  Lock=$false
                      Desc='读取视频编码、时长、码率等元信息，日常下载用不到，要分析素材时才需要' },
  [pscustomobject]@{ Id='path';     Name='加入系统 PATH';        Tag='建议';     TagColor=$C_TAGREC; Size='无额外占用'; Lock=$false
                      Desc='安装后可在任意终端窗口直接使用 yt-dlp 命令，不必进入安装目录' },
  [pscustomobject]@{ Id='shortcut'; Name='创建桌面快捷方式';      Tag='推荐';     TagColor=$C_TAGREC; Size='无额外占用'; Lock=$false
                      Desc='在桌面生成「FetchrVidio 下载器」图标，双击打开图形界面，粘贴链接就能下' }
)

$StartBat = @'
@echo off
setlocal
set "PATH=%~dp0;%PATH%"
cd /d "%~dp0output"
cmd /k
'@

$UnBat = @'
@echo off
setlocal
set "TARGET=%~dp0"
if "%TARGET:~-1%"=="\" set "TARGET=%TARGET:~0,-1%"
echo Removing from user PATH: %TARGET%
powershell -NoProfile -ExecutionPolicy Bypass -Command "$p=$env:TARGET; $c=[Environment]::GetEnvironmentVariable('Path','User'); if($null -eq $c){exit 0}; $parts=$c -split ';' | Where-Object { $_ -ne '' }; $new=$parts | Where-Object { $_ -ne $p }; [Environment]::SetEnvironmentVariable('Path',($new -join ';'),'User')"
echo.
echo Done. You can now delete this folder.
pause
'@

$GuiBat = @'
@echo off
rem FetchrVidio 图形界面入口（建议用桌面快捷方式，不会闪黑框）
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0fetchr-gui.ps1"
'@

function Write-Log {
  param([string]$Message)
  if ($Silent) {
    Add-Content -Path $LogPath -Value ('[' + (Get-Date -Format 'HH:mm:ss') + '] ' + $Message) -Encoding utf8
  }
}

function Install-Components {
  param([string[]]$Selected, [scriptblock]$Progress)

  $fire = {
    param($m, $p)
    Write-Log $m
    if ($Progress) { & $Progress $m $p }
  }

  $steps = @()
  foreach ($id in @('ytdlp', 'ffmpeg', 'ffprobe')) {
    if ($Selected -contains $id) {
      $steps += [pscustomobject]@{ Id = $id; File = $FileMap[$id]; Label = $LabelMap[$id] }
    }
  }
  $totalTasks = $steps.Count + 3
  $done = 0

  & $fire "创建安装目录：$TargetDir" 3
  if (-not (Test-Path $TargetDir)) { New-Item -ItemType Directory -Path $TargetDir -Force | Out-Null }

  foreach ($s in $steps) {
    $srcf = Join-Path $SrcDir $s.File
    if (-not (Test-Path $srcf)) { throw "缺少组件文件：$($s.File)，安装包可能不完整" }
    & $fire "正在安装 $($s.Label)  ->  $($s.File)" ([int](5 + ($done / $totalTasks) * 75))
    Copy-Item $srcf (Join-Path $TargetDir $s.File) -Force
    $done++
  }

  & $fire '正在生成启动脚本与卸载入口' ([int](5 + ($done / $totalTasks) * 75))
  $outDir = Join-Path $TargetDir 'output'
  if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir -Force | Out-Null }
  Set-Content -Path (Join-Path $TargetDir 'start.bat') -Value $StartBat -Encoding ascii
  Set-Content -Path (Join-Path $TargetDir 'uninstall.bat') -Value $UnBat -Encoding ascii
  $readme = Join-Path $SrcDir 'README.txt'
  if (Test-Path $readme) { Copy-Item $readme (Join-Path $TargetDir 'README.txt') -Force }

  # 图形界面：主脚本 + 图标 + 无黑框启动入口
  foreach ($n in @('fetchr-gui.ps1', 'app.ico')) {
    $f = Join-Path $SrcDir $n
    if (Test-Path $f) { Copy-Item $f (Join-Path $TargetDir $n) -Force }
  }
  Set-Content -Path (Join-Path $TargetDir '下载器.bat') -Value $GuiBat -Encoding ascii
  $done++

  if ($Selected -contains 'path') {
    & $fire '正在写入用户 PATH（HKCU 环境变量）' ([int](5 + ($done / $totalTasks) * 75))
    $cur = [Environment]::GetEnvironmentVariable('Path', 'User')
    $parts = @($cur -split ';' | Where-Object { $_ -ne '' })
    if ($parts -notcontains $TargetDir) {
      [Environment]::SetEnvironmentVariable('Path', ((@($parts) + $TargetDir) -join ';'), 'User')
    }
    $done++
  }

  if ($Selected -contains 'shortcut') {
    & $fire '正在创建桌面快捷方式' ([int](5 + ($done / $totalTasks) * 75))
    $ws = New-Object -ComObject WScript.Shell
    $lnkPath = Join-Path ([Environment]::GetFolderPath('Desktop')) 'FetchrVidio 下载器.lnk'
    $gui = Join-Path $TargetDir 'fetchr-gui.ps1'
    if (Test-Path $gui) {
      $lnk = $ws.CreateShortcut($lnkPath)
      $lnk.TargetPath = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
      $lnk.Arguments = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "' + $gui + '"'
      $lnk.WorkingDirectory = $TargetDir
      $ico = Join-Path $TargetDir 'app.ico'
      if (Test-Path $ico) { $lnk.IconLocation = $ico }
      $lnk.Description = 'FetchrVidio 视频下载器 - 粘贴链接即可下载'
      $lnk.Save()
    } else {
      $lnk = $ws.CreateShortcut($lnkPath)
      $lnk.TargetPath = (Join-Path $TargetDir 'start.bat')
      $lnk.WorkingDirectory = $TargetDir
      $lnk.Description = 'yt-dlp + FFmpeg 命令行'
      $lnk.Save()
    }
    $done++
  }

  & $fire '完成' 100
  return $steps
}

if ($Silent) {
  Hide-Con
  if ($env:SETUP_DIR) { $TargetDir = $env:SETUP_DIR.Trim().TrimEnd('\') }
  Set-Content -Path $LogPath -Value ('yt-dlp toolkit installer  ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) -Encoding utf8
  Write-Log "source = $SrcDir"
  Write-Log "target = $TargetDir"
  try {
    [void](Install-Components -Selected $AllIds -Progress { param($m, $p) })
    Write-Log 'RESULT: OK'
    exit 0
  } catch {
    Write-Log ('RESULT: FAILED - ' + $_.Exception.Message)
    Show-Con
    exit 1
  }
}

$script:Checks = @{}
$script:Installing = $false

$form = New-Object Windows.Forms.Form
$form.Text = 'yt-dlp + FFmpeg 安装向导'
$form.ClientSize = New-Object Drawing.Size(740, 500)
$form.StartPosition = 'CenterScreen'
$form.FormBorderStyle = 'FixedSingle'
$form.MaximizeBox = $false
$form.BackColor = $C_BG
$form.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9)

$hdr = New-Object Windows.Forms.Panel
$hdr.Location = New-Object Drawing.Point(0, 0)
$hdr.Size = New-Object Drawing.Size(740, 76)
$hdr.BackColor = $C_PANEL
$form.Controls.Add($hdr)

$lblTitle = New-Object Windows.Forms.Label
$lblTitle.Text = 'yt-dlp + FFmpeg 安装向导'
$lblTitle.Font = New-Object Drawing.Font('Microsoft YaHei UI', 15, [Drawing.FontStyle]::Bold)
$lblTitle.ForeColor = $C_TEXT
$lblTitle.BackColor = [Drawing.Color]::Transparent
$lblTitle.AutoSize = $true
$lblTitle.Location = New-Object Drawing.Point(24, 14)
$hdr.Controls.Add($lblTitle)

$lblSub = New-Object Windows.Forms.Label
$lblSub.Text = '勾选需要的组件，点「下一步」即可。装完打开「FetchrVidio 下载器」，粘贴链接就能下载。'
$lblSub.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9)
$lblSub.ForeColor = $C_SUB
$lblSub.BackColor = [Drawing.Color]::Transparent
$lblSub.AutoSize = $true
$lblSub.Location = New-Object Drawing.Point(26, 44)
$hdr.Controls.Add($lblSub)

$panelSelect = New-Object Windows.Forms.Panel
$panelSelect.Location = New-Object Drawing.Point(0, 76)
$panelSelect.Size = New-Object Drawing.Size(740, 316)
$panelSelect.BackColor = $C_BG
$form.Controls.Add($panelSelect)

$y = 8
foreach ($c in $Components) {
  $card = New-Object Windows.Forms.Panel
  $card.Location = New-Object Drawing.Point(24, $y)
  $card.Size = New-Object Drawing.Size(692, 54)
  $card.BackColor = $C_CARD
  $card.Tag = $c.Id

  $chk = New-Object Windows.Forms.CheckBox
  $chk.Location = New-Object Drawing.Point(16, 17)
  $chk.Size = New-Object Drawing.Size(18, 18)
  $chk.Checked = $true
  $chk.AutoCheck = -not $c.Lock
  $chk.BackColor = $C_CARD
  $card.Controls.Add($chk)
  $script:Checks[$c.Id] = $chk

  $lblName = New-Object Windows.Forms.Label
  $lblName.Text = $c.Name
  $lblName.Font = New-Object Drawing.Font('Microsoft YaHei UI', 10, [Drawing.FontStyle]::Bold)
  $lblName.ForeColor = $C_TEXT
  $lblName.BackColor = [Drawing.Color]::Transparent
  $lblName.AutoSize = $true
  $lblName.Location = New-Object Drawing.Point(46, 4)
  $card.Controls.Add($lblName)

  $lblTag = New-Object Windows.Forms.Label
  $lblTag.Text = $c.Tag
  $lblTag.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8)
  $lblTag.ForeColor = $c.TagColor
  $lblTag.BackColor = [Drawing.Color]::Transparent
  $lblTag.AutoSize = $true
  $lblTag.Location = New-Object Drawing.Point(268, 7)
  $card.Controls.Add($lblTag)

  $lblSize = New-Object Windows.Forms.Label
  $lblSize.Text = $c.Size
  $lblSize.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9)
  $lblSize.ForeColor = $C_SUB
  $lblSize.BackColor = [Drawing.Color]::Transparent
  $lblSize.AutoSize = $false
  $lblSize.TextAlign = 'MiddleRight'
  $lblSize.Size = New-Object Drawing.Size(140, 20)
  $lblSize.Location = New-Object Drawing.Point(536, 2)
  $card.Controls.Add($lblSize)

  $lblDesc = New-Object Windows.Forms.Label
  $lblDesc.Text = $c.Desc
  $lblDesc.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
  $lblDesc.ForeColor = $C_SUB
  $lblDesc.BackColor = [Drawing.Color]::Transparent
  $lblDesc.AutoSize = $false
  $lblDesc.Size = New-Object Drawing.Size(624, 17)
  $lblDesc.Location = New-Object Drawing.Point(46, 25)
  $card.Controls.Add($lblDesc)

  $panelSelect.Controls.Add($card)
  $y = $y + 60
}

$script:Checks['ffprobe'].Add_CheckedChanged({
  if ($script:Checks['ffprobe'].Checked -and -not $script:Checks['ffmpeg'].Checked) {
    $script:Checks['ffmpeg'].Checked = $true
  }
})

$panelInstall = New-Object Windows.Forms.Panel
$panelInstall.Location = New-Object Drawing.Point(0, 76)
$panelInstall.Size = New-Object Drawing.Size(740, 316)
$panelInstall.BackColor = $C_BG
$panelInstall.Visible = $false
$form.Controls.Add($panelInstall)

$lblInstTitle = New-Object Windows.Forms.Label
$lblInstTitle.Text = '正在安装，请稍候...'
$lblInstTitle.Font = New-Object Drawing.Font('Microsoft YaHei UI', 13, [Drawing.FontStyle]::Bold)
$lblInstTitle.ForeColor = $C_TEXT
$lblInstTitle.BackColor = [Drawing.Color]::Transparent
$lblInstTitle.AutoSize = $true
$lblInstTitle.Location = New-Object Drawing.Point(28, 36)
$panelInstall.Controls.Add($lblInstTitle)

$lblStatus = New-Object Windows.Forms.Label
$lblStatus.Text = '准备中...'
$lblStatus.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9)
$lblStatus.ForeColor = $C_SUB
$lblStatus.BackColor = [Drawing.Color]::Transparent
$lblStatus.AutoSize = $false
$lblStatus.Size = New-Object Drawing.Size(684, 22)
$lblStatus.Location = New-Object Drawing.Point(28, 78)
$panelInstall.Controls.Add($lblStatus)

$pb = New-Object Windows.Forms.ProgressBar
$pb.Location = New-Object Drawing.Point(28, 108)
$pb.Size = New-Object Drawing.Size(684, 10)
$pb.Minimum = 0
$pb.Maximum = 100
$pb.Value = 0
$panelInstall.Controls.Add($pb)

$panelDone = New-Object Windows.Forms.Panel
$panelDone.Location = New-Object Drawing.Point(0, 76)
$panelDone.Size = New-Object Drawing.Size(740, 316)
$panelDone.BackColor = $C_BG
$panelDone.Visible = $false
$form.Controls.Add($panelDone)

$lblDoneTitle = New-Object Windows.Forms.Label
$lblDoneTitle.Text = '安装完成'
$lblDoneTitle.Font = New-Object Drawing.Font('Microsoft YaHei UI', 14, [Drawing.FontStyle]::Bold)
$lblDoneTitle.ForeColor = $C_TAGREC
$lblDoneTitle.BackColor = [Drawing.Color]::Transparent
$lblDoneTitle.AutoSize = $true
$lblDoneTitle.Location = New-Object Drawing.Point(28, 30)
$panelDone.Controls.Add($lblDoneTitle)

$lblDoneInfo = New-Object Windows.Forms.Label
$lblDoneInfo.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9)
$lblDoneInfo.ForeColor = $C_SUB
$lblDoneInfo.BackColor = [Drawing.Color]::Transparent
$lblDoneInfo.AutoSize = $false
$lblDoneInfo.Size = New-Object Drawing.Size(684, 204)
$lblDoneInfo.Location = New-Object Drawing.Point(28, 62)
$panelDone.Controls.Add($lblDoneInfo)

$btnOpen = New-Object Windows.Forms.Button
$btnOpen.Text = '打开安装目录'
$btnOpen.Size = New-Object Drawing.Size(120, 32)
$btnOpen.Location = New-Object Drawing.Point(28, 272)
$btnOpen.FlatStyle = 'System'
$btnOpen.Add_Click({ Start-Process explorer.exe $TargetDir })
$panelDone.Controls.Add($btnOpen)

$btnLaunch = New-Object Windows.Forms.Button
$btnLaunch.Text = '启动下载器'
$btnLaunch.Size = New-Object Drawing.Size(132, 32)
$btnLaunch.Location = New-Object Drawing.Point(160, 272)
$btnLaunch.FlatStyle = 'Flat'
$btnLaunch.FlatAppearance.BorderSize = 0
$btnLaunch.BackColor = $C_ACCENT
$btnLaunch.ForeColor = [Drawing.Color]::White
$btnLaunch.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9, [Drawing.FontStyle]::Bold)
$btnLaunch.Add_Click({
  $gui = Join-Path $TargetDir 'fetchr-gui.ps1'
  if (Test-Path $gui) {
    Start-Process powershell.exe -ArgumentList @('-NoProfile', '-WindowStyle', 'Hidden', '-ExecutionPolicy', 'Bypass', '-File', ('"' + $gui + '"'))
  } else {
    Start-Process explorer.exe $TargetDir
  }
})
$panelDone.Controls.Add($btnLaunch)

$footer = New-Object Windows.Forms.Panel
$footer.Location = New-Object Drawing.Point(0, 392)
$footer.Size = New-Object Drawing.Size(740, 108)
$footer.BackColor = $C_PANEL
$form.Controls.Add($footer)

$lblPathCap = New-Object Windows.Forms.Label
$lblPathCap.Text = '安装位置（可自定义，支持任意盘符）'
$lblPathCap.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8)
$lblPathCap.ForeColor = $C_SUB
$lblPathCap.BackColor = [Drawing.Color]::Transparent
$lblPathCap.AutoSize = $true
$lblPathCap.Location = New-Object Drawing.Point(26, 10)
$footer.Controls.Add($lblPathCap)

$txtPath = New-Object Windows.Forms.TextBox
$txtPath.Text = $TargetDir
$txtPath.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9)
$txtPath.ForeColor = $C_TEXT
$txtPath.BackColor = [Drawing.Color]::White
$txtPath.BorderStyle = 'FixedSingle'
$txtPath.Size = New-Object Drawing.Size(466, 23)
$txtPath.Location = New-Object Drawing.Point(26, 28)
$footer.Controls.Add($txtPath)

$btnBrowse = New-Object Windows.Forms.Button
$btnBrowse.Text = '浏览...'
$btnBrowse.Size = New-Object Drawing.Size(78, 25)
$btnBrowse.Location = New-Object Drawing.Point(500, 27)
$btnBrowse.FlatStyle = 'System'
$btnBrowse.BackColor = $C_BG
$btnBrowse.Add_Click({
  $dlg = New-Object Windows.Forms.FolderBrowserDialog
  $dlg.Description = '选择 yt-dlp 工具的安装目录'
  $dlg.ShowNewFolderButton = $true
  $cur = $txtPath.Text.Trim()
  if (Test-Path $cur) { $dlg.SelectedPath = $cur }
  if ($dlg.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) { $txtPath.Text = $dlg.SelectedPath }
})
$footer.Controls.Add($btnBrowse)

$lblPathTip = New-Object Windows.Forms.Label
$lblPathTip.Text = '可为任意盘符下的文件夹；若目录不存在会自动创建，需要写入权限'
$lblPathTip.Font = New-Object Drawing.Font('Microsoft YaHei UI', 7.5)
$lblPathTip.ForeColor = [Drawing.Color]::FromArgb(150,158,168)
$lblPathTip.BackColor = [Drawing.Color]::Transparent
$lblPathTip.AutoSize = $false
$lblPathTip.Size = New-Object Drawing.Size(466, 14)
$lblPathTip.Location = New-Object Drawing.Point(26, 52)
$footer.Controls.Add($lblPathTip)

$btnNext = New-Object Windows.Forms.Button
$btnNext.Text = '下一步'
$btnNext.Size = New-Object Drawing.Size(104, 32)
$btnNext.Location = New-Object Drawing.Point(610, 62)
$btnNext.FlatStyle = 'Flat'
$btnNext.FlatAppearance.BorderSize = 0
$btnNext.BackColor = $C_ACCENT
$btnNext.ForeColor = [Drawing.Color]::White
$btnNext.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9, [Drawing.FontStyle]::Bold)
$footer.Controls.Add($btnNext)

$btnCancel = New-Object Windows.Forms.Button
$btnCancel.Text = '取消'
$btnCancel.Size = New-Object Drawing.Size(80, 32)
$btnCancel.Location = New-Object Drawing.Point(518, 62)
$btnCancel.FlatStyle = 'System'
$btnCancel.BackColor = $C_BG
$footer.Controls.Add($btnCancel)

$btnCancel.Add_Click({ $form.Close() })

function Start-Install {
  $script:Installing = $true
  $btnCancel.Enabled = $false
  $btnNext.Enabled = $false

  $panelSelect.Visible = $false
  $panelDone.Visible = $false
  $panelInstall.Visible = $true

  $sel = @()
  foreach ($id in $AllIds) {
    if ($script:Checks[$id].Checked) { $sel += $id }
  }

  try {
    $installProgress = {
      param($m, $p)
      $lblStatus.Text = $m
      if ($p -ge 0 -and $p -le 100) { $pb.Value = $p }
      [Windows.Forms.Application]::DoEvents()
    }
    [void](Install-Components -Selected $sel -Progress $installProgress)

    $lines = @()
    $lines += '已安装到：'
    $lines += $TargetDir
    $lines += ''
    $lines += '安装的组件：'
    foreach ($id in @('ytdlp', 'ffmpeg', 'ffprobe')) {
      if ($sel -contains $id) { $lines += '  - ' + $LabelMap[$id] }
    }
    if ($sel -contains 'path')     { $lines += '  - 已加入系统 PATH' }
    if ($sel -contains 'shortcut') { $lines += '  - 已创建桌面快捷方式' }
    $lines += ''
    $lines += '点「启动下载器」或桌面图标即可开始：粘贴视频链接，选好画质，点「开始下载」。'
    $lines += '想用命令行时，重新打开终端后即可使用 yt-dlp；卸载运行 uninstall.bat。'
    $lblDoneInfo.Text = ($lines -join "`r`n")

    $panelInstall.Visible = $false
    $panelDone.Visible = $true
    $btnNext.Text = '完成'
    $btnNext.Enabled = $true
    $script:Installing = $false
  }
  catch {
    $script:Installing = $false
    $errMsg = $_.Exception.Message
    $panelInstall.Visible = $false
    $panelDone.Visible = $true
    $lblDoneTitle.Text = '安装失败'
    $lblDoneTitle.ForeColor = [Drawing.Color]::FromArgb(190,40,40)
    $lblDoneInfo.Text = "错误信息：`r`n$errMsg`r`n`r`n请检查磁盘空间与杀毒软件拦截，或把安装包解压到普通用户目录后重试。"
    $btnNext.Text = '关闭'
    $btnNext.Enabled = $true
  }
}

$btnNext.Add_Click({
  if ($panelSelect.Visible) {
    $raw = ''
    try { $raw = [IO.Path]::GetFullPath($txtPath.Text.Trim()) } catch { $raw = '' }
    $raw = $raw.TrimEnd('\')
    if ($raw -match '^[A-Za-z]:$') { $raw = $raw + '\' }

    if ($raw -eq '' -or $raw -notmatch '^[A-Za-z]:') {
      [Windows.Forms.MessageBox]::Show("请填写完整的目录路径，例如 D:\Tools\yt-dlp", '安装目录无效', 'OK', 'Warning') | Out-Null
      $txtPath.Focus()
      return
    }
    try {
      if (-not (Test-Path $raw)) { New-Item -ItemType Directory -Path $raw -Force -ErrorAction Stop | Out-Null }
      $probe = Join-Path $raw '.write_probe.tmp'
      Set-Content -Path $probe -Value 'x' -ErrorAction Stop
      Remove-Item $probe -Force -ErrorAction SilentlyContinue
    } catch {
      [Windows.Forms.MessageBox]::Show("无法写入该目录：`r`n$raw`r`n`r`n请换一个你有写权限的文件夹，例如 D:\Tools\yt-dlp。", '安装目录不可用', 'OK', 'Warning') | Out-Null
      $txtPath.Focus()
      return
    }
    $script:TargetDir = $raw
    Start-Install
  }
  else { $form.Close() }
})

$form.Add_FormClosing({
  param($sender, $e)
  if ($script:Installing) { $e.Cancel = $true }
})

$form.TopMost = $true
Hide-Con
try {
  [void]$form.ShowDialog()
} catch {
  Show-Con
  [void][Windows.Forms.MessageBox]::Show("安装向导无法启动：`r`n" + $_.Exception.Message, 'yt-dlp + FFmpeg 安装向导', 'OK', 'Error')
  exit 1
}
$form.TopMost = $false
Show-Con
