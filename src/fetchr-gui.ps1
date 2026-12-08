#Requires -Version 5.1
<#
  FetchrVidio 图形界面下载器
  ---------------------------------------------------------------
  粘贴链接 -> 选好参数 -> 点「开始下载」，不需要输入任何命令。
  只依赖同目录下的 yt-dlp.exe / ffmpeg.exe，无需安装 Python。

  启动方式：
    fetchr-gui.bat（安装时创建的桌面快捷方式指向它）
    或 powershell -ExecutionPolicy Bypass -File fetchr-gui.ps1

  自检（不弹窗，打印各档参数，供构建/排错使用）：
    powershell -ExecutionPolicy Bypass -File fetchr-gui.ps1 -SelfTest
#>
[CmdletBinding()]
param(
  [switch]$SelfTest,
  [string]$StartUrl = '',
  [string]$TestUrl = 'https://www.bilibili.com/video/BV1xx411c7mD'
)


$ErrorActionPreference = 'Stop'

# ---------------------------------------------------------------- 参数构建

function Get-BinDir([string]$root) {
  if (Test-Path (Join-Path $root 'bin\yt-dlp.exe')) { return (Join-Path $root 'bin') }
  return $root
}

function Quote-Arg([string]$s) {
  if ($s -eq '') { return '""' }
  if ($s -match '[\s"]') { return ('"' + ($s -replace '"', '\"') + '"') }
  return $s
}

# 画质档位：兼容模式先挑 H.264（avc1）画面，挑不到再退回任意编码
function Add-VideoFormat($list, [bool]$Compat, [int]$MaxHeight) {
  $list.Add('-f')
  if ($Compat) {
    $list.Add("bv*[height<=$MaxHeight][vcodec^=avc1]+ba/b[height<=$MaxHeight][vcodec^=avc1]/bv*[height<=$MaxHeight]+ba/b[height<=$MaxHeight]/b")
  } else {
    $list.Add("bv*[height<=$MaxHeight]+ba/b[height<=$MaxHeight]/b")
  }
  $list.Add('--merge-output-format')
  $list.Add('mp4')
}

# 把界面选项翻译成 yt-dlp 参数数组；不依赖任何界面控件，便于自检
function New-DownloadArgs {
  param(
    [string[]]$Urls = @(),
    [string]$BinDir = '',
    [int]$Quality = 1,
    [switch]$Compat,
    [switch]$Playlist,
    [switch]$Subs,
    [switch]$EmbedSubs,
    [switch]$Meta,
    [string]$CookieBrowser = '',
    [int]$Fragments = 0,
    [string]$Template = '%(title)s.%(ext)s',
    [string]$OutDir = ''
  )

  $a = New-Object 'System.Collections.Generic.List[string]'
  $a.Add('--newline')
  $a.Add('--no-color')
  $a.Add('--progress')

  if ($BinDir) { $a.Add('--ffmpeg-location'); $a.Add($BinDir) }
  if ($OutDir) { $a.Add('--paths'); $a.Add($OutDir) }

  switch ($Quality) {
    0 {
      $a.Add('-f')
      if ($Compat) { $a.Add('bv*[vcodec^=avc1]+ba/bv*+ba/b/b') }
      else          { $a.Add('bv*+ba/b') }
      $a.Add('--merge-output-format'); $a.Add('mp4')
    }
    1 { Add-VideoFormat $a $Compat 1080 }
    2 { Add-VideoFormat $a $Compat 720 }
    3 { Add-VideoFormat $a $Compat 480 }
    4 { $a.Add('-f'); $a.Add('ba/b'); $a.Add('-x'); $a.Add('--audio-format'); $a.Add('mp3'); $a.Add('--audio-quality'); $a.Add('0') }
    5 { $a.Add('-f'); $a.Add('ba/b'); $a.Add('-x') }
  }

  if ($Playlist) { $a.Add('--yes-playlist') } else { $a.Add('--no-playlist') }

  if ($Subs) {
    $a.Add('--write-subs')
    $a.Add('--write-auto-subs')
    $a.Add('--sub-langs'); $a.Add('zh.*,en.*')
    $a.Add('--convert-subs'); $a.Add('srt')
    if ($EmbedSubs) { $a.Add('--embed-subs') }
  }

  if ($Meta) {
    $a.Add('--embed-metadata')
    $a.Add('--embed-thumbnail')
  }

  if ($CookieBrowser) { $a.Add('--cookies-from-browser'); $a.Add($CookieBrowser) }
  if ($Fragments -gt 1) { $a.Add('-N'); $a.Add([string]$Fragments) }

  $tpl = $Template
  if (-not $tpl) { $tpl = '%(title)s.%(ext)s' }
  if ($Playlist -and $tpl -notmatch 'playlist') {
    $tpl = '%(playlist_title)s\%(playlist_index)s - %(title)s.%(ext)s'
  }
  $a.Add('-o'); $a.Add($tpl)

  foreach ($u in $Urls) { $a.Add($u) }
  return ,$a.ToArray()
}

# ---------------------------------------------------------------- 自检模式

if ($SelfTest) {
  $bd = Get-BinDir -root $PSScriptRoot
  Write-Host ('bin dir  : ' + $bd)
  Write-Host ('yt-dlp   : ' + (Test-Path (Join-Path $bd 'yt-dlp.exe')))
  Write-Host ('ffmpeg   : ' + (Test-Path (Join-Path $bd 'ffmpeg.exe')))
  Write-Host ''
  foreach ($q in 0..5) {
    $argv = New-DownloadArgs -Urls @($TestUrl) -BinDir $bd -Quality $q -Compat -OutDir 'C:\Temp\out'
    Write-Host ('[Q' + $q + ' 兼容] ' + (($argv | ForEach-Object { Quote-Arg $_ }) -join ' '))
    $argv = New-DownloadArgs -Urls @($TestUrl) -BinDir $bd -Quality $q -OutDir 'C:\Temp\out'
    Write-Host ('[Q' + $q + ' 原画] ' + (($argv | ForEach-Object { Quote-Arg $_ }) -join ' '))
    Write-Host ''
  }
  $argv = New-DownloadArgs -Urls @($TestUrl) -BinDir $bd -Quality 1 -Compat -Playlist -Subs -EmbedSubs -Meta -CookieBrowser 'chrome' -Fragments 8 -OutDir 'C:\Temp\out'
  Write-Host ('[ALL] ' + (($argv | ForEach-Object { Quote-Arg $_ }) -join ' '))
  exit 0
}

# ---------------------------------------------------------------- 环境与配置

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# 后台采集器：WinForms 的模态循环里 PowerShell 的事件订阅不会触发，
# 所以用一小段 C# 直接挂到进程的输出事件上，把每行文本放进线程安全队列，
# 由界面定时器取走显示。顺带声明 DPI 感知（125% / 150% 下不模糊）。
$bridgeSource = @'
using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Text;
using System.Collections.Concurrent;

public class FetchrBridge
{
    [DllImport("user32.dll")]
    public static extern bool SetProcessDPIAware();

    public ConcurrentQueue<string> Lines = new ConcurrentQueue<string>();
    private Process _p;

    public void Start(string exe, string args, string workDir)
    {
        ProcessStartInfo psi = new ProcessStartInfo(exe, args);
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.WorkingDirectory = workDir;
        psi.RedirectStandardOutput = true;
        psi.RedirectStandardError = true;
        psi.StandardOutputEncoding = Encoding.Default;
        psi.StandardErrorEncoding = Encoding.Default;

        _p = new Process();
        _p.StartInfo = psi;
        _p.OutputDataReceived += new DataReceivedEventHandler(OnLine);
        _p.ErrorDataReceived += new DataReceivedEventHandler(OnLine);
        _p.Start();
        _p.BeginOutputReadLine();
        _p.BeginErrorReadLine();
    }

    private void OnLine(object sender, DataReceivedEventArgs e)
    {
        if (e.Data != null && e.Data.Trim().Length > 0) Lines.Enqueue(e.Data);
    }

    public Process Process { get { return _p; } }
    public bool HasExited { get { return _p != null && _p.HasExited; } }
    public int ExitCode { get { try { return _p.ExitCode; } catch { return -1; } } }
    public int Id { get { return _p == null ? 0 : _p.Id; } }
    public void Kill() { try { if (_p != null && !_p.HasExited) _p.Kill(); } catch { } }
}
'@

$script:BridgeOk = $false
try {
  Add-Type -TypeDefinition $bridgeSource -ErrorAction Stop
  $script:BridgeOk = $true
  try { [void][FetchrBridge]::SetProcessDPIAware() } catch { }
} catch { }

[Windows.Forms.Application]::EnableVisualStyles()
[Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false)

$Root     = $PSScriptRoot
$BinDir   = Get-BinDir -root $Root
$YtDlp    = Join-Path $BinDir 'yt-dlp.exe'
$Ffmpeg   = Join-Path $BinDir 'ffmpeg.exe'
$OutHome  = Join-Path $Root 'output'
$CfgDir   = Join-Path $env:APPDATA 'FetchrVidio'
$CfgFile  = Join-Path $CfgDir 'config.ini'
$HelpFile = Join-Path $Root 'README.txt'

if (-not (Test-Path $YtDlp)) {
  [Windows.Forms.MessageBox]::Show(
    ("没有找到下载核心 yt-dlp.exe。`r`n`r`n请确认这个程序与 yt-dlp.exe、ffmpeg.exe 放在同一个文件夹里，" +
     "或重新运行安装程序。`r`n`r`n当前查找位置：`r`n" + $BinDir),
    '缺少组件', 'OK', 'Error') | Out-Null
  exit 1
}

$cfg = @{}
if (Test-Path $CfgFile) {
  try {
    # 按 "键=" 出现的位置切分，兼容「每行一组」和旧版本「整行空格分隔」两种写法，
    # 值里带空格（如保存路径）也不会被截断。
    $raw = [IO.File]::ReadAllText($CfgFile)
    $hits = [regex]::Matches($raw, '([A-Za-z][A-Za-z0-9_]*)\s*=')
    for ($i = 0; $i -lt $hits.Count; $i++) {
      $k = $hits[$i].Groups[1].Value
      $start = $hits[$i].Index + $hits[$i].Length
      if ($i + 1 -lt $hits.Count) { $end = $hits[$i + 1].Index } else { $end = $raw.Length }
      $v = $raw.Substring($start, $end - $start).Trim()
      if ($k -and $v) { $cfg[$k] = $v }
    }
  } catch { }
}

$C_BG     = [Drawing.Color]::FromArgb(244, 246, 251)
$C_CARD   = [Drawing.Color]::FromArgb(255, 255, 255)
$C_PANEL  = [Drawing.Color]::FromArgb(240, 243, 249)
$C_TEXT   = [Drawing.Color]::FromArgb(15, 23, 42)
$C_TITLE  = [Drawing.Color]::FromArgb(17, 24, 39)
$C_BODY   = [Drawing.Color]::FromArgb(51, 65, 85)
$C_SUB    = [Drawing.Color]::FromArgb(100, 116, 139)
$C_HINT   = [Drawing.Color]::FromArgb(148, 163, 184)
$C_LINE   = [Drawing.Color]::FromArgb(232, 237, 245)
$C_BORDER = [Drawing.Color]::FromArgb(225, 231, 240)
$C_TRACK  = [Drawing.Color]::FromArgb(233, 238, 247)
$C_ACCENT = [Drawing.Color]::FromArgb(47, 107, 255)
$C_ACC_H  = [Drawing.Color]::FromArgb(31, 88, 230)
$C_HEAD1  = [Drawing.Color]::FromArgb(14, 26, 47)
$C_HEAD2  = [Drawing.Color]::FromArgb(27, 58, 102)
$C_GHOST  = [Drawing.Color]::FromArgb(27, 44, 77)
$C_GHOSTH = [Drawing.Color]::FromArgb(38, 61, 102)
$C_OK     = [Drawing.Color]::FromArgb(21, 128, 61)
$C_ERR    = [Drawing.Color]::FromArgb(220, 38, 38)

$script:running   = $false
$script:proc      = $null
$script:bridge    = $null
$script:userStop  = $false

# ---------------------------------------------------------------- 窗体

$form = New-Object Windows.Forms.Form
$form.Text = 'FetchrVidio · 视频下载器  v1.3.2'
$form.AutoScaleDimensions = New-Object Drawing.SizeF(96, 96)
$form.AutoScaleMode = [Windows.Forms.AutoScaleMode]::Dpi
$form.ClientSize = New-Object Drawing.Size(980, 800)
$form.StartPosition = 'Manual'          # 位置由缩放引擎按当前屏幕工作区计算
$form.FormBorderStyle = 'Sizable'       # 可拖拽改大小、可最大化，内容随客户区等比重排
$form.MaximizeBox = $true
$form.MinimumSize = New-Object Drawing.Size(566, 494)   # 约 55% 内容 + 边框，再小就挤成一团
$form.AutoScroll = $false               # 内容永远按客户区等比缩放，不需要滚动条
$form.BackColor = $C_BG
$form.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9)
$form.AllowDrop = $true
$icoPath = Join-Path $Root 'app.ico'
if (Test-Path $icoPath) { try { $form.Icon = New-Object Drawing.Icon($icoPath) } catch { } }

# ---- 绘制小工具 -------------------------------------------------------------
function New-RoundPath([int]$w, [int]$h, [int]$r, [int]$ox = 0, [int]$oy = 0) {
  if ($r -lt 1) { $r = 1 }
  $d = $r * 2
  if ($d -gt $w) { $d = $w }
  if ($d -gt $h) { $d = $h }
  $p = New-Object Drawing.Drawing2D.GraphicsPath
  $p.AddArc($ox, $oy, $d, $d, 180, 90)
  $p.AddArc($ox + $w - $d, $oy, $d, $d, 270, 90)
  $p.AddArc($ox + $w - $d, $oy + $h - $d, $d, $d, 0, 90)
  $p.AddArc($ox, $oy + $h - $d, $d, $d, 90, 90)
  $p.CloseFigure()
  return $p
}

function Set-RoundRegion($ctrl, [int]$r) {
  try {
    if ($r -lt 1) { $r = 1 }
    $w = [int]$ctrl.Width; $h = [int]$ctrl.Height
    if ($w -lt 2) { $w = 2 }
    if ($h -lt 2) { $h = 2 }
    $ctrl.Region = New-Object Drawing.Region (New-RoundPath $w $h $r)
  } catch { }
}

function Set-Round($ctrl, [int]$r) {
  Set-RoundRegion $ctrl $r
  try { [void]$script:UiRound.Add(@{ Ctl = $ctrl; R = $r }) } catch { }
}

# ---------------------------------------------------------------- 缩放引擎
# 思路：先记下「100% 时每个控件的坐标/尺寸/字号」作为基准，之后整体乘系数重算。
# 只缩放控件，不改布局代码，所以任何档位下比例关系都不会错位。
$script:UiItems   = New-Object System.Collections.ArrayList
$script:UiRound   = New-Object System.Collections.ArrayList
$script:UiInputs  = New-Object System.Collections.ArrayList
$script:UiFonts   = New-Object System.Collections.ArrayList
$script:BASE_W    = 980
$script:BASE_H    = 800
$script:zoom      = 1.0
$script:zoomLock  = $false
$script:ZoomSteps = @(60, 70, 80, 90, 100, 110, 125, 150, 175, 200)

# 排查用：设置 FETCHR_DEBUG=<日志路径> 才会写文件，平时完全静默
function Write-UiDbg([string]$m) {
  try {
    if ($env:FETCHR_DEBUG) {
      [IO.File]::AppendAllText($env:FETCHR_DEBUG, (Get-Date).ToString('HH:mm:ss') + '  ' + $m + "`r`n")
    }
  } catch { }
}

# 记基准：遍历整棵控件树一次（DPI 自动缩放已完成，100% 就是系统 DPI 下的真实像素）
function Save-UiBaseline {
  $script:UiItems.Clear()
  $stack = New-Object System.Collections.Stack
  foreach ($c in $form.Controls) { if ($c) { $stack.Push($c) } }
  while ($stack.Count -gt 0) {
    $c = $stack.Pop()
    if (-not $c) { continue }
    $f = $c.Font
    $par = $c.Parent
    $pw = [int]$form.ClientSize.Width
    $ph = [int]$form.ClientSize.Height
    if ($par -and -not [object]::ReferenceEquals($par, $form)) {
      $pw = [int]$par.ClientSize.Width
      $ph = [int]$par.ClientSize.Height
    }
    [void]$script:UiItems.Add(@{
      Ctl = $c; X = $c.Left; Y = $c.Top; W = $c.Width; H = $c.Height
      PW = $pw; PH = $ph
      FSize = $f.Size; FName = $f.FontFamily.Name; FStyle = $f.Style
      Dock = [string]$c.Dock; AutoSize = $c.AutoSize
    })
    foreach ($ch in $c.Controls) { if ($ch) { $stack.Push($ch) } }
  }
  $script:BASE_W = [int]$form.ClientSize.Width
  $script:BASE_H = [int]$form.ClientSize.Height
}

# 按系数重排全部控件
function Invoke-UiScale([double]$s) {
  if ($s -lt 0.55) { $s = 0.55 }
  if ($s -gt 2.2) { $s = 2.2 }

  # 旧字体先留着，等新字体全部挂上之后再释放，避免重绘瞬间用到已销毁的句柄
  $oldFonts = $script:UiFonts
  $script:UiFonts = New-Object System.Collections.ArrayList

  # 布局可用区域：窗口比内容大时内容居中（两侧留白），只有内容更大时才靠滚动条
  $boxW = [math]::Max([int]$form.ClientSize.Width,  [int][math]::Round($script:BASE_W * $s))
  $boxH = [math]::Max([int]$form.ClientSize.Height, [int][math]::Round($script:BASE_H * $s))

  foreach ($b in $script:UiItems) {
    $c = $b.Ctl
    if (-not $c) { continue }
    try {
      $fs = [single]([math]::Round([double]$b.FSize * $s, 2))
      if ($fs -lt 5.5) { $fs = 5.5 }
      $nf = New-Object Drawing.Font($b.FName, $fs, $b.FStyle)
      [void]$script:UiFonts.Add($nf)
      $c.Font = $nf

      $y = [int][math]::Round($b.Y * $s)
      $w = [int][math]::Round($b.W * $s); if ($w -lt 1) { $w = 1 }
      $h = [int][math]::Round($b.H * $s); if ($h -lt 1) { $h = 1 }

      $par = $c.Parent
      $isForm = ($par -and [object]::ReferenceEquals($par, $form))
      if ($isForm) { $pNewW = $boxW; $pNewH = $boxH }
      elseif ($par) { $pNewW = [int]$par.ClientSize.Width; $pNewH = [int]$par.ClientSize.Height }
      else { $pNewW = $w; $pNewH = $h }

      # 父容器比内容块宽出来的部分：用来把内容居中，两侧留白对称
      $innerDx = [int][math]::Round(($pNewW - $b.PW * $s) / 2)
      if ($innerDx -lt 0) { $innerDx = 0 }

      # 通栏容器（顶部品牌区 980 / 底栏 980）：宽度跟着窗口走，里面的内容仍居中在内容块上
      $full = ($b.W -ge $script:BASE_W - 1)
      if ($full -and $isForm) {
        $x = 0
        $w = $pNewW
        # 贴底的通栏（底栏）钉在窗口最下方，窗口拉高时不会悬在半空
        if (($b.Y + $b.H) -ge ($script:BASE_H - 1)) { $y = $pNewH - $h }
      } else {
        $x = $innerDx + [int][math]::Round($b.X * $s)
      }
      if ($x -lt 0) { $x = 0 }
      if ($y -lt 0) { $y = 0 }

      if ($b.Dock -eq 'Top' -or $b.Dock -eq 'Bottom') {
        $c.Height = $h
        $c.Left = $x
      } elseif ($b.Dock -eq 'Left' -or $b.Dock -eq 'Right') {
        $c.Width = $w
        $c.Top = $y
      } elseif ($b.Dock -eq 'Fill') {
        # 尺寸由容器决定，只跟随父级
      } else {
        if ($full -or -not $b.AutoSize) { $c.Size = New-Object Drawing.Size($w, $h) }
        $c.Location = New-Object Drawing.Point($x, $y)
      }

      # 自绘选择器：让内边距和箭头一起放大
      if ($c.GetType().Name -eq 'FlatPicker') { $c.UiScale = [single]$s }
    } catch { }
  }

  # 圆角 Region 不会随 Size 变化，必须按新尺寸重裁
  foreach ($r in $script:UiRound) {
    $rad = [int][math]::Round([double]$r.R * $s)
    if ($rad -lt 1) { $rad = 1 }
    Set-RoundRegion $r.Ctl $rad
  }

  # 输入框内部的 TextBox 重新居中对齐
  foreach ($it in $script:UiInputs) {
    try {
      $fr = $it.Frame; $tb = $it.Txt
      $pad = [int][math]::Round(9 * $s); if ($pad -lt 2) { $pad = 2 }
      $tb.Left = $pad
      $tb.Width = [math]::Max(12, $fr.Width - [int][math]::Round(20 * $s))
      if ($it.Multi) {
        $tb.Top = [int][math]::Round(7 * $s)
        $tb.Height = [math]::Max(10, $fr.Height - [int][math]::Round(16 * $s))
      } else {
        $tb.Top = [math]::Max(0, [int](($fr.Height - $tb.Height) / 2))
      }
    } catch { }
  }

  foreach ($b in $script:UiItems) { try { if ($b.Ctl) { $b.Ctl.Invalidate() } } catch { } }

  foreach ($f in $oldFonts) { try { $f.Dispose() } catch { } }
}

# 当前鼠标所在屏幕的可用区域（多显示器时窗口开在用户操作的那块屏上）
function Get-UiWorkArea {
  try {
    $sc = [Windows.Forms.Screen]::FromPoint([Windows.Forms.Cursor]::Position)
    if (-not $sc) { $sc = [Windows.Forms.Screen]::PrimaryScreen }
    return $sc.WorkingArea
  } catch {
    return [Windows.Forms.Screen]::PrimaryScreen.WorkingArea
  }
}

# 刚好放满当前屏幕的缩放系数
function Get-FitZoom {
  $wa = Get-UiWorkArea
  $aw = [math]::Max(560, $wa.Width - 20)
  $ah = [math]::Max(420, $wa.Height - 56)   # 留标题栏和边框
  $s = [math]::Min($aw / [double]$script:BASE_W, $ah / [double]$script:BASE_H)
  if ($s -lt 0.55) { $s = 0.55 }
  if ($s -gt 2.2) { $s = 2.2 }
  return [math]::Round($s, 2)
}

# 应用缩放到指定系数，并把窗口按内容大小摆到屏幕中央
function Set-Zoom {
  param([double]$s, [switch]$NoSize)
  if ($s -lt 0.55) { $s = 0.55 }
  if ($s -gt 2.2) { $s = 2.2 }
  $script:zoom = $s
  $script:zoomLock = $true
  try {
    if ($form.WindowState -ne [Windows.Forms.FormWindowState]::Normal) {
      # 从最大化 / 全屏状态点缩放按钮：先退回普通窗口，否则尺寸改了也看不出来
      $form.WindowState = [Windows.Forms.FormWindowState]::Normal
    }
    if (-not $NoSize) {
      $wa = Get-UiWorkArea
      $maxW = [math]::Max(560, $wa.Width - 20)
      $maxH = [math]::Max(420, $wa.Height - 56)
      # 窗口不能比屏幕还大（没有滚动条兜底），比例到「刚好铺满」就封顶
      if ($script:BASE_W * $s -gt $maxW) { $s = [math]::Round($maxW / [double]$script:BASE_W, 3) }
      if ($script:BASE_H * $s -gt $maxH) { $s = [math]::Round($maxH / [double]$script:BASE_H, 3) }
      $script:zoom = $s
      $cw = [int][math]::Round($script:BASE_W * $s)
      $ch = [int][math]::Round($script:BASE_H * $s)
      $form.ClientSize = New-Object Drawing.Size($cw, $ch)
      # 居中；窗口比屏幕还大（放大到超过分辨率）时贴住屏幕左上角，别跑出可视区
      $nx = $wa.Left + [int](($wa.Width - $form.Width) / 2)
      $ny = $wa.Top + [int](($wa.Height - $form.Height) / 2)
      if ($nx -lt $wa.Left) { $nx = $wa.Left }
      if ($ny -lt $wa.Top) { $ny = $wa.Top }
      $form.Location = New-Object Drawing.Point($nx, $ny)
    }
    Invoke-UiScale $s
  } finally { $script:zoomLock = $false }
  try { $lblZoom.Text = [string]([int][math]::Round($s * 100)) + '%' } catch { }
  Write-UiDbg ("zoom=" + $s + " client=" + $form.ClientSize.Width + "x" + $form.ClientSize.Height)
}

# 用户拖拽窗口边缘 / 最大化时：按新的客户区反推缩放，界面始终完整铺满窗口
function Sync-UiToWindow {
  if ($script:zoomLock) { return }
  if ($form.WindowState -eq [Windows.Forms.FormWindowState]::Minimized) { return }
  $cw = [int]$form.ClientSize.Width
  $ch = [int]$form.ClientSize.Height
  if ($cw -lt 200 -or $ch -lt 200) { return }
  $s = [math]::Min($cw / [double]$script:BASE_W, $ch / [double]$script:BASE_H)
  if ($s -lt 0.5) { $s = 0.5 }
  if ($s -gt 2.4) { $s = 2.4 }
  $script:zoom = $s
  $script:zoomLock = $true
  try {
    Invoke-UiScale $s
  } finally { $script:zoomLock = $false }
  try { $lblZoom.Text = [string]([int][math]::Round($s * 100)) + '%' } catch { }
  Write-UiDbg ("sync=" + $cw + "x" + $ch + " -> zoom=" + $s)
}

# 按档位放大 / 缩小（+1 放大，-1 缩小）
function Step-Zoom([int]$dir) {
  if ($form.WindowState -ne [Windows.Forms.FormWindowState]::Normal) {
    # 最大化状态点快捷键：先回到「刚好铺满」，再继续按档位调
    Set-Zoom (Get-FitZoom)
    return
  }
  $cur = [int][math]::Round([double]$script:zoom * 100)
  if ($dir -gt 0) {
    foreach ($v in $script:ZoomSteps) { if ($v -gt $cur + 0.5) { Set-Zoom (($v) / 100.0); return } }
    Set-Zoom 2.2
  } else {
    $rev = @($script:ZoomSteps); [array]::Reverse($rev)
    foreach ($v in $rev) { if ($v -lt $cur - 0.5) { Set-Zoom (($v) / 100.0); return } }
    Set-Zoom 0.55
  }
}

# 白色圆角卡片：自带 1px 描边，靠层次而非阴影区分区块
function New-Card([int]$x, [int]$y, [int]$w, [int]$h) {
  $c = New-Object Windows.Forms.Panel
  $c.Location = New-Object Drawing.Point($x, $y)
  $c.Size = New-Object Drawing.Size($w, $h)
  $c.BackColor = $script:C_CARD
  $c.Add_Paint({
    param($s, $e)
    try {
      $g = $e.Graphics
      $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
      $rad = [int][math]::Max(4, (10 * $script:zoom))
      $path = New-RoundPath ([int]$s.Width - 1) ([int]$s.Height - 1) $rad
      $pen = New-Object Drawing.Pen($script:C_BORDER, 1)
      $g.DrawPath($pen, $path)
      $pen.Dispose()
      $path.Dispose()
    } catch { }
  })
  return $c
}

function New-Cap($parent, [string]$text, [int]$x, [int]$y) {
  $l = New-Object Windows.Forms.Label
  $l.Text = $text
  $l.Font = New-Object Drawing.Font('Microsoft YaHei UI', 10, [Drawing.FontStyle]::Bold)
  $l.ForeColor = $script:C_TITLE
  $l.BackColor = [Drawing.Color]::Transparent
  $l.AutoSize = $true
  $l.Location = New-Object Drawing.Point($x, $y)
  $parent.Controls.Add($l)
  return $l
}

function New-FieldLabel($parent, [string]$text, [int]$x, [int]$y) {
  $l = New-Object Windows.Forms.Label
  $l.Text = $text
  $l.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
  $l.ForeColor = $script:C_SUB
  $l.BackColor = [Drawing.Color]::Transparent
  $l.AutoSize = $true
  $l.Location = New-Object Drawing.Point($x, $y)
  $parent.Controls.Add($l)
  return $l
}

function New-Line($parent, [int]$x, [int]$y, [int]$w) {
  $l = New-Object Windows.Forms.Panel
  $l.Location = New-Object Drawing.Point($x, $y)
  $l.Size = New-Object Drawing.Size($w, 1)
  $l.BackColor = $script:C_LINE
  $parent.Controls.Add($l)
  return $l
}

# 输入框：外框自己画（圆角 + 细描边），内部 TextBox 去掉系统边框
function New-Input($parent, [int]$x, [int]$y, [int]$w, [int]$h, [bool]$multi) {
  $frame = New-Object Windows.Forms.Panel
  $frame.Location = New-Object Drawing.Point($x, $y)
  $frame.Size = New-Object Drawing.Size($w, $h)
  $frame.BackColor = [Drawing.Color]::White
  $frame.Add_Paint({
    param($s, $e)
    try {
      $g = $e.Graphics
      $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
      $rad = [int][math]::Max(4, (7 * $script:zoom))
      $path = New-RoundPath ([int]$s.Width - 1) ([int]$s.Height - 1) $rad
      $pen = New-Object Drawing.Pen($script:C_BORDER, 1)
      $g.DrawPath($pen, $path)
      $pen.Dispose()
      $path.Dispose()
    } catch { }
  })
  Set-Round $frame 7
  $parent.Controls.Add($frame)

  $t = New-Object Windows.Forms.TextBox
  $t.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9.5)
  $t.ForeColor = $script:C_TEXT
  $t.BackColor = [Drawing.Color]::White
  $t.BorderStyle = 'None'
  if ($multi) {
    $t.Multiline = $true
    $t.ScrollBars = 'Vertical'
    $t.WordWrap = $true
    $t.AcceptsReturn = $true
    $t.Location = New-Object Drawing.Point(9, 7)
    $tw = $w - 24
    $th = $h - 16
    $t.Size = New-Object Drawing.Size($tw, $th)
  } else {
    $ty = [int](($h - 21) / 2)
    $t.Location = New-Object Drawing.Point(9, $ty)
    $tw2 = $w - 20
    $t.Size = New-Object Drawing.Size($tw2, 20)
  }
  $frame.Controls.Add($t)
  [void]$script:UiInputs.Add(@{ Frame = $frame; Txt = $t; Multi = $multi })
  return $t
}

function New-Chk($parent, [string]$text, [int]$x, [int]$y) {
  $k = New-Object Windows.Forms.CheckBox
  $k.Text = $text
  $k.AutoSize = $true
  $k.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9)
  $k.ForeColor = $script:C_BODY
  $k.BackColor = [Drawing.Color]::Transparent
  $k.Cursor = 'Hand'
  $k.Location = New-Object Drawing.Point($x, $y)
  $parent.Controls.Add($k)
  return $k
}

# 圆角按钮：主按钮实心蓝、次按钮白底描边、幽灵按钮用于深色头部
function New-Btn($parent, [string]$text, [int]$x, [int]$y, [int]$w, [int]$h, [string]$kind) {
  $b = New-Object Windows.Forms.Button
  $b.Text = $text
  $b.Location = New-Object Drawing.Point($x, $y)
  $b.Size = New-Object Drawing.Size($w, $h)
  $b.FlatStyle = 'Flat'
  $b.FlatAppearance.BorderSize = 0
  $b.Cursor = 'Hand'
  $b.UseVisualStyleBackColor = $false

  switch ($kind) {
    'primary' {
      $b.BackColor = $script:C_ACCENT
      $b.ForeColor = [Drawing.Color]::White
      $b.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9.5, [Drawing.FontStyle]::Bold)
      $b.Add_MouseEnter({ $this.BackColor = $script:C_ACC_H })
      $b.Add_MouseLeave({ $this.BackColor = $script:C_ACCENT })
    }
    'ghost' {
      $b.BackColor = $script:C_GHOST
      $b.ForeColor = [Drawing.Color]::FromArgb(220, 232, 248)
      $b.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9)
      $b.FlatAppearance.BorderSize = 1
      $b.FlatAppearance.BorderColor = [Drawing.Color]::FromArgb(52, 74, 112)
      $b.Add_MouseEnter({ $this.BackColor = $script:C_GHOSTH })
      $b.Add_MouseLeave({ $this.BackColor = $script:C_GHOST })
    }
    default {
      $b.BackColor = [Drawing.Color]::White
      $b.ForeColor = $script:C_BODY
      $b.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9)
      $b.FlatAppearance.BorderSize = 1
      $b.FlatAppearance.BorderColor = [Drawing.Color]::FromArgb(205, 214, 228)
      $b.Add_MouseEnter({ $this.BackColor = [Drawing.Color]::FromArgb(240, 244, 252) })
      $b.Add_MouseLeave({ $this.BackColor = [Drawing.Color]::White })
    }
  }
  $b.Tag = @{ Kind = $kind; Bg = $b.BackColor; Fg = $b.ForeColor }
  $b.Add_EnabledChanged({
    try {
      if ($this.Enabled) {
        $this.BackColor = $this.Tag.Bg
        $this.ForeColor = $this.Tag.Fg
      } elseif ($this.Tag.Kind -eq 'primary') {
        $this.BackColor = [Drawing.Color]::FromArgb(190, 205, 232)
        $this.ForeColor = [Drawing.Color]::FromArgb(246, 248, 252)
      } else {
        $this.BackColor = [Drawing.Color]::FromArgb(240, 243, 248)
        $this.ForeColor = [Drawing.Color]::FromArgb(176, 186, 200)
      }
    } catch { }
  })
  $parent.Controls.Add($b)
  Set-Round $b 8
  return $b
}

$pickerSource = @'
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

public class FlatPicker : Control
{
    public System.Collections.Generic.List<string> Items = new System.Collections.Generic.List<string>();
    public float UiScale = 1f;   // 界面缩放引擎写入，保证内边距/箭头跟着一起放大
    private int _sel = -1;
    private bool _hover = false;
    private ContextMenuStrip _menu;

    public event EventHandler SelectedIndexChanged;

    public FlatPicker()
    {
        SetStyle(ControlStyles.AllPaintingInWmPaint | ControlStyles.OptimizedDoubleBuffer |
                 ControlStyles.UserPaint | ControlStyles.ResizeRedraw, true);
        Height = 30;
        BackColor = Color.White;
        Font = new Font("Microsoft YaHei UI", 9.5f);
        Cursor = Cursors.Hand;
    }

    public int SelectedIndex
    {
        get { return _sel; }
        set
        {
            if (value == _sel) return;
            _sel = value;
            Invalidate();
            EventHandler h = SelectedIndexChanged;
            if (h != null) h(this, EventArgs.Empty);
        }
    }

    public string SelectedItem
    {
        get { return (_sel >= 0 && _sel < Items.Count) ? Items[_sel] : ""; }
    }

    private static GraphicsPath Round(Rectangle r, int rad)
    {
        int d = rad * 2;
        GraphicsPath p = new GraphicsPath();
        p.AddArc(r.X, r.Y, d, d, 180, 90);
        p.AddArc(r.Right - d, r.Y, d, d, 270, 90);
        p.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        p.AddArc(r.X, r.Bottom - d, d, d, 90, 90);
        p.CloseFigure();
        return p;
    }

    protected override void OnPaint(PaintEventArgs e)
    {
        Graphics g = e.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        g.Clear(Color.White);

        float k = UiScale <= 0f ? 1f : UiScale;
        int pad   = (int)Math.Round(11 * k);
        int arrow = (int)Math.Round(34 * k);
        int ah    = (int)Math.Round(4 * k);

        Rectangle rect = new Rectangle(0, 0, Width - 1, Height - 1);
        using (GraphicsPath path = Round(rect, Math.Max(3, (int)Math.Round(7 * k))))
        using (Pen pen = new Pen(_hover ? Color.FromArgb(47, 107, 255) : Color.FromArgb(214, 222, 235), 1f))
        {
            g.DrawPath(pen, path);
        }

        Color txtColor = Enabled ? Color.FromArgb(15, 23, 42) : Color.FromArgb(172, 180, 192);
        TextRenderer.DrawText(g, SelectedItem, Font, new Rectangle(pad, 0, Width - arrow, Height), txtColor,
            TextFormatFlags.VerticalCenter | TextFormatFlags.Left | TextFormatFlags.EndEllipsis);

        using (Pen pen2 = new Pen(Color.FromArgb(132, 148, 172), 1.6f * k))
        {
            pen2.StartCap = LineCap.Round;
            pen2.EndCap = LineCap.Round;
            int cx = Width - (int)Math.Round(17 * k);
            int cy = Height / 2 - 1;
            g.DrawLines(pen2, new Point[] {
                new Point(cx - ah, cy - ah / 2), new Point(cx, cy + ah / 2), new Point(cx + ah, cy - ah / 2)
            });
        }
    }

    protected override void OnMouseEnter(EventArgs e) { _hover = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { _hover = false; Invalidate(); base.OnMouseLeave(e); }

    protected override void OnMouseDown(MouseEventArgs e)
    {
        if (!Enabled) return;
        ShowMenu();
        base.OnMouseDown(e);
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing && _menu != null) { _menu.Dispose(); _menu = null; }
        base.Dispose(disposing);
    }

    private void ShowMenu()
    {
        if (_menu != null) { _menu.Dispose(); _menu = null; }
        _menu = new ContextMenuStrip();
        _menu.Font = Font;
        _menu.ShowImageMargin = false;
        _menu.Padding = new Padding(4, 6, 4, 6);
        _menu.BackColor = Color.White;
        _menu.Renderer = new FlatMenuRenderer();

        for (int i = 0; i < Items.Count; i++)
        {
            ToolStripMenuItem it = new ToolStripMenuItem(Items[i]);
            it.Tag = i;
            it.AutoSize = false;
            it.Height = 30;
            it.Width = Width - 12;
            it.Padding = new Padding(6, 4, 6, 4);
            if (i == _sel) it.Font = new Font(Font, FontStyle.Bold);
            it.Click += delegate(object s, EventArgs a)
            {
                SelectedIndex = (int)((ToolStripMenuItem)s).Tag;
            };
            _menu.Items.Add(it);
        }
        _menu.Show(this, new Point(0, Height + 2));
    }
}

public class FlatMenuColors : ProfessionalColorTable
{
    public override Color MenuItemSelected { get { return Color.FromArgb(235, 242, 255); } }
    public override Color MenuItemBorder { get { return Color.FromArgb(235, 242, 255); } }
    public override Color ToolStripDropDownBackground { get { return Color.White; } }
    public override Color ImageMarginGradientBegin { get { return Color.White; } }
    public override Color ImageMarginGradientMiddle { get { return Color.White; } }
    public override Color ImageMarginGradientEnd { get { return Color.White; } }
}

public class FlatMenuRenderer : ToolStripProfessionalRenderer
{
    public FlatMenuRenderer() : base(new FlatMenuColors()) { }

    protected override void OnRenderItemText(ToolStripItemTextRenderEventArgs e)
    {
        e.TextColor = Color.FromArgb(51, 65, 85);
        base.OnRenderItemText(e);
    }

    protected override void OnRenderMenuItemBackground(ToolStripItemRenderEventArgs e)
    {
        if (e.Item.Selected)
        {
            using (SolidBrush b = new SolidBrush(Color.FromArgb(235, 242, 255)))
                e.Graphics.FillRectangle(b, new Rectangle(0, 0, e.Item.Width, e.Item.Height));
        }
    }

    protected override void OnRenderToolStripBackground(ToolStripRenderEventArgs e)
    {
        using (SolidBrush b = new SolidBrush(Color.White))
            e.Graphics.FillRectangle(b, e.AffectedBounds);
    }
}
'@

$script:PickerOk = $false
try {
  Add-Type -TypeDefinition $pickerSource -ReferencedAssemblies @('System.Windows.Forms', 'System.Drawing') -ErrorAction Stop
  $script:PickerOk = $true
} catch {
  Write-UiDbg ("PICKER-FALLBACK " + $_.Exception.Message)
}

# 统一下拉框：编译成功用自绘控件，失败退回系统控件保证能跑
function New-Picker($parent, [int]$x, [int]$y, [int]$w, [int]$h, [string[]]$items, [int]$sel) {
  if ($script:PickerOk) {
    $c = New-Object FlatPicker
  } else {
    $c = New-Object Windows.Forms.ComboBox
    $c.DropDownStyle = 'DropDownList'
    $c.FlatStyle = 'Flat'
    $c.BackColor = [Drawing.Color]::White
    $c.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9.5)
  }
  $c.Location = New-Object Drawing.Point($x, $y)
  $c.Size = New-Object Drawing.Size($w, $h)
  foreach ($i in $items) { [void]$c.Items.Add($i) }
  if ($sel -ge 0 -and $sel -lt $items.Count) { $c.SelectedIndex = $sel }
  $parent.Controls.Add($c)
  return $c
}

# ---- 顶部品牌区 -------------------------------------------------------------
$hdr = New-Object Windows.Forms.Panel
$hdr.Location = New-Object Drawing.Point(0, 0)
$hdr.Size = New-Object Drawing.Size(980, 96)
$hdr.BackColor = $C_HEAD1
$hdr.Add_Paint({
  param($s, $e)
  try {
    $g = $e.Graphics
    $rect = New-Object Drawing.Rectangle(0, 0, [int]$s.Width, [int]$s.Height)
    $br = New-Object Drawing.Drawing2D.LinearGradientBrush($rect, $script:C_HEAD1, $script:C_HEAD2, 0)
    $g.FillRectangle($br, $rect)
    $br.Dispose()
    $bar = New-Object Drawing.SolidBrush($script:C_ACCENT)
    $bh = [int][math]::Max(2, (3 * $script:zoom))
    $g.FillRectangle($bar, 0, [int]$s.Height - $bh, [int]$s.Width, $bh)
    $bar.Dispose()
  } catch { }
})
$form.Controls.Add($hdr)

$logoBox = New-Object Windows.Forms.Panel
$logoBox.Location = New-Object Drawing.Point(24, 26)
$logoBox.Size = New-Object Drawing.Size(46, 46)
$logoBox.BackColor = $C_ACCENT
$hdr.Controls.Add($logoBox)
Set-Round $logoBox 12

$logo = New-Object Windows.Forms.Label
$logo.Text = '↓'
$logo.Font = New-Object Drawing.Font('Microsoft YaHei UI', 18, [Drawing.FontStyle]::Bold)
$logo.ForeColor = [Drawing.Color]::White
$logo.BackColor = [Drawing.Color]::Transparent
$logo.TextAlign = 'MiddleCenter'
$logo.Dock = 'Fill'
$logoBox.Controls.Add($logo)

$lblTitle = New-Object Windows.Forms.Label
$lblTitle.Text = 'FetchrVidio  视频下载器'
$lblTitle.Font = New-Object Drawing.Font('Microsoft YaHei UI', 15, [Drawing.FontStyle]::Bold)
$lblTitle.ForeColor = [Drawing.Color]::White
$lblTitle.BackColor = [Drawing.Color]::Transparent
$lblTitle.AutoSize = $true
$lblTitle.Location = New-Object Drawing.Point(86, 24)
$hdr.Controls.Add($lblTitle)

$lblSub = New-Object Windows.Forms.Label
$lblSub.Text = '粘贴链接 → 选参数 → 开始下载，全程不用敲命令'
$lblSub.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9)
$lblSub.ForeColor = [Drawing.Color]::FromArgb(166, 186, 216)
$lblSub.BackColor = [Drawing.Color]::Transparent
$lblSub.AutoSize = $true
$lblSub.Location = New-Object Drawing.Point(88, 57)
$hdr.Controls.Add($lblSub)

$btnHelp = New-Btn $hdr '使用说明' 856 30 100 32 'ghost'

# ---- 界面缩放控件（− / 百分比 / +，点数字＝按当前屏幕自动适配）----------------
$btnZoomOut = New-Btn $hdr '−' 688 30 30 32 'ghost'
$btnZoomOut.Font = New-Object Drawing.Font('Microsoft YaHei UI', 12, [Drawing.FontStyle]::Bold)

$lblZoom = New-Object Windows.Forms.Label
$lblZoom.Text = '100%'
$lblZoom.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9, [Drawing.FontStyle]::Bold)
$lblZoom.ForeColor = [Drawing.Color]::FromArgb(203, 220, 244)
$lblZoom.BackColor = [Drawing.Color]::Transparent
$lblZoom.TextAlign = 'MiddleCenter'
$lblZoom.AutoSize = $false
$lblZoom.Size = New-Object Drawing.Size(54, 32)
$lblZoom.Location = New-Object Drawing.Point(722, 30)
$lblZoom.Cursor = 'Hand'
$hdr.Controls.Add($lblZoom)

$btnZoomIn = New-Btn $hdr '+' 780 30 30 32 'ghost'
$btnZoomIn.Font = New-Object Drawing.Font('Microsoft YaHei UI', 12, [Drawing.FontStyle]::Bold)

$btnZoomOut.Add_Click({ Step-Zoom -1 })
$btnZoomIn.Add_Click({ Step-Zoom 1 })
$lblZoom.Add_Click({ Set-Zoom (Get-FitZoom) })
$lblZoom.Add_MouseEnter({ $this.ForeColor = [Drawing.Color]::White })
$lblZoom.Add_MouseLeave({ $this.ForeColor = [Drawing.Color]::FromArgb(203, 220, 244) })

$script:tipZoom = New-Object Windows.Forms.ToolTip
$script:tipZoom.AutoPopDelay = 8000
$script:tipZoom.SetToolTip($btnZoomOut, '缩小界面（Ctrl + 减号）')
$script:tipZoom.SetToolTip($btnZoomIn, '放大界面（Ctrl + 加号）')
$script:tipZoom.SetToolTip($lblZoom, '点击数字：按当前屏幕自动适配（Ctrl + 0）')

# ---- 卡片一：粘贴链接 -------------------------------------------------------
$card1 = New-Card 20 110 940 128
$form.Controls.Add($card1)

$t1 = New-Cap $card1 '① 粘贴视频链接' 18 14
$lblUrlCap = New-Object Windows.Forms.Label
$lblUrlCap.Text = '支持 YouTube、B 站、抖音等上千个站点 · 可一次粘贴多条 · 也可把链接直接拖进窗口'
$lblUrlCap.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8)
$lblUrlCap.ForeColor = $C_HINT
$lblUrlCap.BackColor = [Drawing.Color]::Transparent
$lblUrlCap.AutoSize = $false
$lblUrlCap.TextAlign = 'MiddleRight'
$lblUrlCap.Size = New-Object Drawing.Size(560, 18)
$lblUrlCap.Location = New-Object Drawing.Point(362, 16)
$card1.Controls.Add($lblUrlCap)

$txtUrl = New-Input $card1 18 42 720 58 $true

$btnPaste = New-Btn $card1 '粘贴剪贴板' 752 42 172 27 'default'
$btnPaste.BackColor = [Drawing.Color]::FromArgb(238, 244, 255)
$btnPaste.ForeColor = $C_ACCENT
$btnPaste.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9, [Drawing.FontStyle]::Bold)
$btnPaste.FlatAppearance.BorderColor = [Drawing.Color]::FromArgb(196, 214, 250)
$btnPaste.Tag.Bg = $btnPaste.BackColor
$btnPaste.Add_MouseEnter({ $this.BackColor = [Drawing.Color]::FromArgb(226, 236, 255) })
$btnPaste.Add_MouseLeave({ $this.BackColor = [Drawing.Color]::FromArgb(238, 244, 255) })
$btnClear = New-Btn $card1 '清空' 752 76 172 27 'default'

$lblUrlTip = New-Object Windows.Forms.Label
$lblUrlTip.Text = '尚未识别到链接'
$lblUrlTip.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8)
$lblUrlTip.ForeColor = $C_SUB
$lblUrlTip.BackColor = [Drawing.Color]::Transparent
$lblUrlTip.AutoSize = $true
$lblUrlTip.Location = New-Object Drawing.Point(18, 104)
$card1.Controls.Add($lblUrlTip)

# ---- 卡片二：下载设置 -------------------------------------------------------
$grp = New-Card 20 250 940 366
$form.Controls.Add($grp)
$t2 = New-Cap $grp '② 下载设置' 18 14

# 左列
$lblQ = New-FieldLabel $grp '画质 / 格式' 20 44
$cboQ = New-Picker $grp 20 64 300 30 @(
  '最佳画质（自动取最高，合并为 MP4）',
  '1080P 及以下（推荐）',
  '720P 及以下（体积更小）',
  '480P 及以下（极小体积）',
  '仅音频 → MP3（体积最小）',
  '仅音频 → 原格式（不转码，音质无损）'
) 1

$lblQDesc = New-Object Windows.Forms.Label
$lblQDesc.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.2)
$lblQDesc.ForeColor = $C_SUB
$lblQDesc.BackColor = [Drawing.Color]::Transparent
$lblQDesc.AutoSize = $false
$lblQDesc.Size = New-Object Drawing.Size(436, 34)
$lblQDesc.Location = New-Object Drawing.Point(20, 98)
$grp.Controls.Add($lblQDesc)

[void](New-Line $grp 20 140 436)

$chkList = New-Chk $grp '下载整个播放列表（合集 / 多 P）' 20 148
$chkSubs = New-Chk $grp '同时下载字幕（中文优先，保存为 srt）' 20 174
$chkEmbed = New-Chk $grp '把字幕压进视频文件' 38 200
$chkEmbed.Enabled = $false
$chkMeta = New-Chk $grp '嵌入封面与作者信息' 20 226

[void](New-Line $grp 20 256 436)

$lblCookie = New-FieldLabel $grp '浏览器 Cookie（登录态 / 会员清晰度才需要）' 20 264
$cboCookie = New-Picker $grp 20 284 200 30 @('不使用（公开视频）', 'Chrome', 'Edge', 'Firefox') 0

$chkCompat = New-Chk $grp '优先 H.264 画面（推荐，自带播放器也能播；关掉则取最高编码）' 20 320

# 右列
$lblOut = New-FieldLabel $grp '保存位置' 484 44
$txtOut = New-Input $grp 484 64 332 30 $false
$txtOut.Text = $OutHome
$btnOut = New-Btn $grp '浏览...' 822 63 94 30 'default'

$lblOutTip = New-Object Windows.Forms.Label
$lblOutTip.Text = '默认为程序目录下的 output 文件夹，可改成任意盘符'
$lblOutTip.Font = New-Object Drawing.Font('Microsoft YaHei UI', 7.8)
$lblOutTip.ForeColor = $C_HINT
$lblOutTip.BackColor = [Drawing.Color]::Transparent
$lblOutTip.AutoSize = $true
$lblOutTip.Location = New-Object Drawing.Point(484, 96)
$grp.Controls.Add($lblOutTip)

[void](New-Line $grp 484 118 432)

$lblTpl = New-FieldLabel $grp '文件名模板' 484 126
$txtTpl = New-Input $grp 484 146 436 30 $false
$txtTpl.Text = '%(title)s.%(ext)s' 

$lblTplTip = New-Object Windows.Forms.Label
$lblTplTip.Text = '可用：%(title)s 标题　%(id)s 编号　%(uploader)s 作者　%(ext)s 扩展名'
$lblTplTip.Font = New-Object Drawing.Font('Microsoft YaHei UI', 7.8)
$lblTplTip.ForeColor = $C_HINT
$lblTplTip.BackColor = [Drawing.Color]::Transparent
$lblTplTip.AutoSize = $true
$lblTplTip.Location = New-Object Drawing.Point(484, 178)
$grp.Controls.Add($lblTplTip)

[void](New-Line $grp 484 200 432)

$lblJobs = New-FieldLabel $grp '分片并发（提速，受站点限制）' 484 208
$cboJobs = New-Picker $grp 484 228 170 30 @('自动（推荐）', '1 线程（最稳）', '4 线程', '8 线程', '16 线程（最快）') 0

$chkOpen = New-Chk $grp '下载完成后打开所在文件夹' 484 270
$chkOpen.Checked = $true

$lblNote = New-Object Windows.Forms.Label
$lblNote.Text = '仅下载你拥有版权或已获授权的内容，并遵守平台服务条款。'
$lblNote.Font = New-Object Drawing.Font('Microsoft YaHei UI', 7.8)
$lblNote.ForeColor = $C_HINT
$lblNote.BackColor = [Drawing.Color]::Transparent
$lblNote.AutoSize = $false
$lblNote.Size = New-Object Drawing.Size(436, 34)
$lblNote.Location = New-Object Drawing.Point(484, 302)
$grp.Controls.Add($lblNote)

# ---- 卡片三：运行日志 -------------------------------------------------------
$card3 = New-Card 20 628 940 112
$form.Controls.Add($card3)
$t3 = New-Cap $card3 '③ 运行日志' 18 12

$logBox = New-Object Windows.Forms.RichTextBox
$logBox.ReadOnly = $true
$logBox.BorderStyle = 'None'
$logBox.BackColor = [Drawing.Color]::FromArgb(251, 252, 254)
$logBox.ForeColor = [Drawing.Color]::FromArgb(71, 85, 105)
$logBox.Font = New-Object Drawing.Font('Consolas', 8.6)
$logBox.Size = New-Object Drawing.Size(904, 66)
$logBox.Location = New-Object Drawing.Point(18, 36)
$logBox.Text = '就绪。粘贴链接后点右下角「开始下载」；高清视频会先分别取画面与音轨再合并，稍等即可。'
$card3.Controls.Add($logBox)
Set-Round $logBox 6

# ---- 底栏 -------------------------------------------------------------------
$footer = New-Object Windows.Forms.Panel
$footer.Location = New-Object Drawing.Point(0, 752)
$footer.Size = New-Object Drawing.Size(980, 48)
$footer.BackColor = $C_PANEL
$footer.Add_Paint({
  param($s, $e)
  try {
    $pen = New-Object Drawing.Pen($script:C_LINE, 1)
    $e.Graphics.DrawLine($pen, 0, 0, [int]$s.Width, 0)
    $pen.Dispose()
  } catch { }
})
$form.Controls.Add($footer)

# 进度条自己画（系统进度条是绿色方块，和整体配色不搭）
$pb = New-Object Windows.Forms.ProgressBar
$pb.Minimum = 0
$pb.Maximum = 100
$pb.Value = 0
$pb.Size = New-Object Drawing.Size(560, 8)
$pb.Visible = $false
$footer.Controls.Add($pb)

$script:lastPct = 0
$script:marqOff = 0

$pbHost = New-Object Windows.Forms.Panel
$pbHost.Location = New-Object Drawing.Point(20, 12)
$pbHost.Size = New-Object Drawing.Size(560, 8)
$pbHost.BackColor = [Drawing.Color]::Transparent
$pbHost.Add_Paint({
  param($s, $e)
  try {
    $g = $e.Graphics
    $g.SmoothingMode = [Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $w = [int]$s.Width
    $h = [int]$s.Height
    $track = New-RoundPath $w $h 4
    $br = New-Object Drawing.SolidBrush($script:C_TRACK)
    $g.FillPath($br, $track)
    $br.Dispose()
    $track.Dispose()

    if ($script:pb.Style -eq 'Marquee') {
      $segW = [int]($w * 0.26)
      $x = ([int]$script:marqOff % ($w + $segW)) - $segW
      if ($x -lt 0) { $x = 0 }
      if (($x + $segW) -gt $w) { $segW = $w - $x }
      if ($segW -gt 2) {
        $seg = New-RoundPath $segW $h 4 $x 0
        $b2 = New-Object Drawing.SolidBrush($script:C_ACCENT)
        $g.FillPath($b2, $seg)
        $b2.Dispose()
        $seg.Dispose()
      }
    } elseif ([int]$script:pb.Value -gt 0) {
      $pct = [int]$script:pb.Value
      if ($pct -gt 100) { $pct = 100 }
      $fw = [int]($w * $pct / 100)
      if ($fw -lt 6) { $fw = 6 }
      $fill = New-RoundPath $fw $h 4
      $b3 = New-Object Drawing.SolidBrush($script:C_ACCENT)
      $g.FillPath($b3, $fill)
      $b3.Dispose()
      $fill.Dispose()
    }
  } catch { }
})
$footer.Controls.Add($pbHost)

$lblStatus = New-Object Windows.Forms.Label
$lblStatus.Text = '就绪'
$lblStatus.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.6)
$lblStatus.ForeColor = $C_SUB
$lblStatus.BackColor = [Drawing.Color]::Transparent
$lblStatus.AutoSize = $false
$lblStatus.Size = New-Object Drawing.Size(580, 18)
$lblStatus.Location = New-Object Drawing.Point(20, 24)
$footer.Controls.Add($lblStatus)

$btnStart = New-Btn $footer '开始下载' 620 6 132 36 'primary'
$btnStop = New-Btn $footer '停止' 760 6 64 36 'default'
$btnStop.Enabled = $false
$btnOpenOut = New-Btn $footer '打开输出目录' 832 6 128 36 'default'

# 进度条重绘：下载时 120ms 刷新一次百分比 / 走马灯
$paintTimer = New-Object Windows.Forms.Timer
$paintTimer.Interval = 120
$paintTimer.Add_Tick({
  try {
    if ($script:pb.Style -eq 'Marquee') {
      $script:marqOff = $script:marqOff + 10
      $script:pbHost.Invalidate()
    } elseif ($script:lastPct -ne [int]$script:pb.Value) {
      $script:lastPct = [int]$script:pb.Value
      $script:pbHost.Invalidate()
    }
  } catch { }
})
$script:pbHost = $pbHost
$paintTimer.Start()

# ---------------------------------------------------------------- 逻辑

$script:QDesc = @(
  '视频流与音频流都取最高质量，下载后自动合并成 MP4，画质最好。',
  '常见高清规格，兼容性好、体积适中，绝大多数站点都支持。',
  '720P：文件更小，适合手机、平板观看与弱网传输。',
  '480P：体积很小，适合长期存档或节省空间。',
  '提取音轨并转成 MP3：任何播放器都能放，适合听歌与播客。',
  '只提取原始音轨（m4a / opus），不重新编码，音质无损。'
)

function Get-Urls {
  $t = $txtUrl.Text
  if (-not $t) { return @() }
  $list = @()
  foreach ($m in [regex]::Matches($t, 'https?://[^\s<>"'']+')) {
    $u = $m.Value.TrimEnd('.', ',', ';', ')', ']', '，', '。')
    if ($u -and ($list -notcontains $u)) { $list += $u }
  }
  return ,$list
}

function Update-UrlInfo {
  $n = @(Get-Urls).Count
  if ($n -eq 0) {
    $lblUrlTip.Text = '尚未识别到链接 · 可直接粘贴网址（Ctrl+V），也支持把链接拖进窗口'
    $lblUrlTip.ForeColor = $C_SUB
  } else {
    $lblUrlTip.Text = "已识别 $n 条链接，点「开始下载」即可"
    $lblUrlTip.ForeColor = $C_OK
  }
}

function Save-Cfg {
  try {
    if (-not (Test-Path $CfgDir)) { New-Item -ItemType Directory -Path $CfgDir -Force | Out-Null }
    # 注意：每个元素都要单独加括号。PowerShell 里逗号优先级高于 +，
    # 直接写 'a=' + $x, 'b=' + $y 会被拼成一个字符串，配置就成一行了。
    $lines = @(
      ('quality='    + [string]$cboQ.SelectedIndex),
      ('cookie='     + [string]$cboCookie.SelectedIndex),
      ('jobs='       + [string]$cboJobs.SelectedIndex),
      ('out='        + $txtOut.Text.Trim()),
      ('template='   + $txtTpl.Text.Trim()),
      ('playlist='   + [string]([int]$chkList.Checked)),
      ('subs='       + [string]([int]$chkSubs.Checked)),
      ('embedsubs='  + [string]([int]$chkEmbed.Checked)),
      ('meta='       + [string]([int]$chkMeta.Checked)),
      ('compat='     + [string]([int]$chkCompat.Checked)),
      ('openfolder=' + [string]([int]$chkOpen.Checked)),
      ('uiscale='    + [string]([int][math]::Round($script:zoom * 100)))
    )
    Set-Content -LiteralPath $CfgFile -Value ($lines -join "`r`n") -Encoding UTF8
  } catch { }
}

function Apply-Cfg {
  try {
    if ($cfg['quality'])    { $i = [int]$cfg['quality'];    if ($i -ge 0 -and $i -le 5) { $cboQ.SelectedIndex = $i } }
    if ($cfg['cookie'])     { $i = [int]$cfg['cookie'];     if ($i -ge 0 -and $i -le 3) { $cboCookie.SelectedIndex = $i } }
    if ($cfg['jobs'])       { $i = [int]$cfg['jobs'];       if ($i -ge 0 -and $i -le 4) { $cboJobs.SelectedIndex = $i } }
    if ($cfg['out'])        { $txtOut.Text = $cfg['out'] }
    if ($cfg['template'])   { $txtTpl.Text = $cfg['template'] }
    if ($cfg['playlist'])   { $chkList.Checked  = ($cfg['playlist'] -eq '1') }
    if ($cfg['subs'])       { $chkSubs.Checked  = ($cfg['subs'] -eq '1') }
    if ($cfg['embedsubs'])  { $chkEmbed.Checked = ($cfg['embedsubs'] -eq '1') }
    if ($cfg['meta'])       { $chkMeta.Checked  = ($cfg['meta'] -eq '1') }
    if ($cfg['compat'])     { $chkCompat.Checked = ($cfg['compat'] -eq '1') }
    if ($cfg['openfolder']) { $chkOpen.Checked  = ($cfg['openfolder'] -eq '1') }
  } catch { }
}

function Set-Busy([bool]$busy) {
  $btnStart.Enabled = -not $busy
  $btnStop.Enabled  = $busy
  $txtUrl.ReadOnly  = $busy
  $cboQ.Enabled     = -not $busy
}

function Clear-Events {
  $script:bridge = $null
}

# ---- 下载后的编码体检 -------------------------------------------------------
# 部分站点最高画质是 AV1 / VP9，Windows 自带播放器没有这两种解码器，
# 打开就变成「只有声音没画面」。这里检测出来并支持一键转成 H.264。

function Get-NewestMedia([string]$dir) {
  $exts = @('.mp4', '.mkv', '.webm', '.mov', '.flv', '.avi', '.ts')
  return (Get-ChildItem $dir -File -ErrorAction SilentlyContinue |
          Where-Object { $exts -contains $_.Extension.ToLower() } |
          Sort-Object LastWriteTime -Descending | Select-Object -First 1)
}

function Get-VideoCodec([string]$path) {
  $probe = Join-Path $BinDir 'ffprobe.exe'
  if (-not (Test-Path $probe)) { return '' }
  try {
    $r = & $probe -v error -select_streams 'v:0' -show_entries 'stream=codec_name' -of 'default=nw=1:nk=1' $path 2>$null
    return ([string]($r | Select-Object -First 1)).Trim()
  } catch { return '' }
}

function Convert-ToH264($file) {
  if (-not (Test-Path $Ffmpeg)) { return }
  $dst = [IO.Path]::Combine($file.DirectoryName,
           ([IO.Path]::GetFileNameWithoutExtension($file.Name) + '_h264.mp4'))
  $psi = New-Object Diagnostics.ProcessStartInfo
  $psi.FileName = $Ffmpeg
  $psi.Arguments = '-y -v error -i ' + (Quote-Arg $file.FullName) +
    ' -c:v libx264 -preset veryfast -crf 20 -pix_fmt yuv420p -c:a copy -movflags +faststart ' +
    (Quote-Arg $dst)
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $proc = New-Object Diagnostics.Process
  $proc.StartInfo = $psi

  $lblStatus.ForeColor = $C_SUB
  $lblStatus.Text = '正在转换为 H.264，画面可播（大文件需要等一会儿）...'
  $pb.Style = 'Marquee'
  $pb.MarqueeAnimationSpeed = 30
  $logBox.AppendText('正在转换：' + $file.Name + ' -> ' + [IO.Path]::GetFileName($dst) + "`r`n")

  $ok = $false
  try {
    if ($proc.Start()) {
      while (-not $proc.HasExited) {
        [Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 150
      }
      $ok = ($proc.ExitCode -eq 0 -and (Test-Path $dst))
    }
  } catch { }

  $pb.Style = 'Blocks'
  $pb.MarqueeAnimationSpeed = 0
  $pb.Value = 100
  if ($ok) {
    $mb = [Math]::Round((Get-Item $dst).Length / 1MB, 1)
    $lblStatus.Text = '已转换完成 · ' + [IO.Path]::GetFileName($dst) + "（$mb MB）"
    $lblStatus.ForeColor = $C_OK
    $logBox.AppendText('转换完成：' + [IO.Path]::GetFileName($dst) + "`r`n")
  } else {
    $lblStatus.Text = '转换失败 · 可改用 VLC / PotPlayer 播放原文件'
    $lblStatus.ForeColor = $C_ERR
    $logBox.AppendText('转换失败，原文件保持不动。' + "`r`n")
  }
}

function Test-CodecCompat([string]$dir) {
  if (-not (Test-Path $dir)) { return }
  $f = Get-NewestMedia $dir
  if (-not $f) { return }
  $codec = Get-VideoCodec $f.FullName
  if (-not $codec) { return }
  # ffprobe 对 AV1 报 av1，对 VP9 报 vp9；兼容新旧写法
  if ($codec -notmatch '^(av1|av01|vp9|vp09)$') { return }

  $label = if ($codec -match '^av') { 'AV1' } else { 'VP9' }
  $lblStatus.Text = "完成，但画面是 $label 编码 · Windows 播放器可能只出声音"
  $lblStatus.ForeColor = $C_ERR
  $logBox.AppendText("提示：$($f.Name) 的画面编码是 $label，Windows 自带播放器没有该解码器，" +
    "会表现为只有声音没有画面。`r`n")

  $msg = "这个文件的画面是 $label 编码，Windows 自带播放器（电影和电视）解不出来，所以只有声音没有画面。`r`n`r`n" +
         "文件：$($f.Name)`r`n`r`n是否立即转换成 H.264？转换后任何播放器都能正常播放，画质基本无损，体积会略大。"
  $r = [Windows.Forms.MessageBox]::Show($msg, '画面编码不兼容', 'YesNo', 'Warning')
  if ($r -eq [Windows.Forms.DialogResult]::Yes) { Convert-ToH264 $f }
}

function Complete-Download([int]$code) {
  Clear-Events
  $script:running  = $false
  $script:proc     = $null
  Set-Busy $false
  if ($script:userStop) {
    $pb.Value = 0
    $lblStatus.Text = '已停止下载'
    $lblStatus.ForeColor = $C_SUB
  } elseif ($code -eq 0) {
    $pb.Value = 100
    $lblStatus.Text = '全部完成 · 文件已保存到输出目录'
    $lblStatus.ForeColor = $C_OK
    $okDir = $txtOut.Text.Trim()
    Test-CodecCompat $okDir
    if ($chkOpen.Checked) {
      if (Test-Path $okDir) { Start-Process explorer.exe $okDir }
    }
  } else {
    $lblStatus.Text = "结束（退出码 $code）· 部分链接可能失败，请看上方日志"
    $lblStatus.ForeColor = $C_ERR
  }
}

function Start-Download {
  if ($script:running) { return }
  $urls = @(Get-Urls)
  if ($urls.Count -eq 0) {
    [Windows.Forms.MessageBox]::Show(
      "请先粘贴视频链接，例如：`r`nhttps://www.bilibili.com/video/BV...`r`n`r`n支持 YouTube、B 站、抖音、微博、Vimeo 等上千个站点。",
      '还没有链接', 'OK', 'Information') | Out-Null
    $txtUrl.Focus()
    return
  }

  $outDir = $txtOut.Text.Trim()
  if (-not $outDir) { $outDir = $OutHome }
  if ($outDir -match '^[A-Za-z]:$') { $outDir = $outDir + '\' }
  try {
    if (-not (Test-Path $outDir)) { New-Item -ItemType Directory -Path $outDir -Force -ErrorAction Stop | Out-Null }
    $probe = Join-Path $outDir '.fetchr_probe.tmp'
    Set-Content -LiteralPath $probe -Value 'x' -ErrorAction Stop
    Remove-Item -LiteralPath $probe -Force -ErrorAction SilentlyContinue
  } catch {
    [Windows.Forms.MessageBox]::Show(
      "无法写入保存目录：`r`n$outDir`r`n`r`n请换一个你有写权限的文件夹（例如 D:\下载）。",
      '保存位置不可用', 'OK', 'Warning') | Out-Null
    $txtOut.Focus()
    return
  }
  $txtOut.Text = $outDir

  $tpl = $txtTpl.Text.Trim()
  if (-not $tpl) { $tpl = '%(title)s.%(ext)s' }
  $q    = $cboQ.SelectedIndex
  $box  = @('', 'chrome', 'edge', 'firefox')[[Math]::Max(0, [Math]::Min(3, $cboCookie.SelectedIndex))]
  $frag = @(0, 1, 4, 8, 16)[[Math]::Max(0, [Math]::Min(4, $cboJobs.SelectedIndex))]

  $argv = New-DownloadArgs -Urls $urls -BinDir $BinDir -Quality $q -Compat:($chkCompat.Checked) `
    -Playlist:($chkList.Checked) -Subs:($chkSubs.Checked) -EmbedSubs:($chkEmbed.Checked) `
    -Meta:($chkMeta.Checked) -CookieBrowser $box -Fragments $frag -Template $tpl -OutDir $outDir

  $argLine = ($argv | ForEach-Object { Quote-Arg $_ }) -join ' '

  Save-Cfg
  $script:userStop = $false
  $script:proc     = $null
  $script:bridge   = $null

  $logBox.Clear()
  $logBox.AppendText('命令：yt-dlp ' + $argLine + "`r`n`r`n")
  $pb.Value = 0
  $lblStatus.ForeColor = $C_SUB
  $lblStatus.Text = '正在连接站点，解析视频信息...'

  try {
    if ($script:BridgeOk) {
      $bridge = New-Object FetchrBridge
      $bridge.Start($YtDlp, $argLine, $outDir)
      $script:bridge = $bridge
      $script:proc   = $bridge.Process
    } else {
      # 兜底：该环境禁止运行时编译，只取退出状态，不显示实时日志
      $psi = New-Object Diagnostics.ProcessStartInfo
      $psi.FileName = $YtDlp
      $psi.Arguments = $argLine
      $psi.WorkingDirectory = $outDir
      $psi.UseShellExecute = $false
      $psi.CreateNoWindow = $true
      $proc = New-Object Diagnostics.Process
      $proc.StartInfo = $psi
      if (-not $proc.Start()) { throw '进程未能启动' }
      $script:proc = $proc
      $logBox.AppendText('（当前系统限制了日志采集，只显示完成状态）' + "`r`n")
    }
  } catch {
    $script:proc   = $null
    $script:bridge = $null
    $lblStatus.ForeColor = $C_ERR
    $lblStatus.Text = '无法启动 yt-dlp：' + $_.Exception.Message
    return
  }

  $script:running = $true
  Set-Busy $true
  $script:timer.Start()
}

$script:timer = New-Object Windows.Forms.Timer
$script:timer.Interval = 250

$script:timer.Add_Tick({
  if (-not $script:proc) { return }

  $chunk = @()
  if ($script:bridge) {
    $obj = $null
    while ($script:bridge.Lines.TryDequeue([ref]$obj)) {
      if ($null -ne $obj) { $chunk += [string]$obj }
    }
  }

  if ($chunk.Count -gt 0) {
    $logBox.AppendText(($chunk -join "`r`n") + "`r`n")
    if ($logBox.TextLength -gt 200000) {
      $logBox.Text = $logBox.Text.Substring($logBox.TextLength - 100000)
    }
    $logBox.SelectionStart = $logBox.TextLength
    $logBox.ScrollToCaret()

    $last = [string]$chunk[$chunk.Count - 1]
    if ($last -match '\[download\]\s+([\d.]+)%\s+of\s+~?\s*([\d.]+\s*[KMG]?i?B)') {
      $p = [double]$matches[1]
      if ($p -ge 0 -and $p -le 100) { $pb.Value = [int]$p }
      $lblStatus.Text = ('下载中 ' + [Math]::Round($p, 1) + '% · 共 ' + $matches[2])
    } elseif ($last -match '\[download\]\s+([\d.]+)%') {
      $p = [double]$matches[1]
      if ($p -ge 0 -and $p -le 100) { $pb.Value = [int]$p }
      $lblStatus.Text = ('下载中 ' + [Math]::Round($p, 1) + '%')
    } elseif ($last -match '^\[Merger\]') {
      $lblStatus.Text = '正在合并画面与音轨，生成最终文件...'
    } elseif ($last -match '^\[ExtractAudio\]') {
      $lblStatus.Text = '正在提取音轨...'
    } elseif ($last -match '^\[VideoConvertor\]|^\[VideoRemuxer\]') {
      $lblStatus.Text = '正在转换视频封装...'
    } elseif ($last -match '^\[Metadata\]') {
      $lblStatus.Text = '正在写入封面与元信息...'
    } elseif ($last -match '^\[youtube') {
      $lblStatus.Text = '已解析站点信息，准备开始下载...'
    } elseif ($last -match '^\[(\w+)\]') {
      $lblStatus.Text = ('处理中：' + $last.Trim())
    }
  }

  if ($script:proc.HasExited) {
    $code = 0
    try { $script:proc.WaitForExit(); $code = $script:proc.ExitCode } catch { $code = 1 }
    if ($script:bridge) {
      $rest = @()
      $obj2 = $null
      while ($script:bridge.Lines.TryDequeue([ref]$obj2)) {
        if ($null -ne $obj2) { $rest += [string]$obj2 }
      }
      if ($rest.Count -gt 0) {
        $logBox.AppendText(($rest -join "`r`n") + "`r`n")
        $logBox.SelectionStart = $logBox.TextLength
        $logBox.ScrollToCaret()
      }
    }
    $script:timer.Stop()
    Complete-Download $code
  }
})

# ---------------------------------------------------------------- 交互事件

$txtUrl.Add_TextChanged({ Update-UrlInfo })

$cboQ.Add_SelectedIndexChanged({
  $i = $cboQ.SelectedIndex
  if ($i -lt 0) { $i = 1 }
  $lblQDesc.Text = $script:QDesc[$i]
  if ($i -ge 4) {
    $chkEmbed.Checked = $false
    $chkEmbed.Enabled = $false
    $chkMeta.Text = '嵌入封面与歌手信息'
  } else {
    $chkEmbed.Enabled = $chkSubs.Checked
    $chkMeta.Text = '嵌入封面与作者信息'
  }
})

$chkSubs.Add_CheckedChanged({
  $chkEmbed.Enabled = $chkSubs.Checked
  if (-not $chkSubs.Checked) { $chkEmbed.Checked = $false }
})

$btnPaste.Add_Click({
  $t = ''
  try { $t = [Windows.Forms.Clipboard]::GetText() } catch { }
  if (-not $t) { $lblStatus.Text = '剪贴板里没有可用文本'; return }
  if ($txtUrl.Text.Trim()) { $txtUrl.AppendText("`r`n" + $t.Trim()) } else { $txtUrl.Text = $t.Trim() }
  Update-UrlInfo
})

$btnClear.Add_Click({
  $txtUrl.Clear()
  $logBox.Clear()
  $pb.Value = 0
  $lblStatus.ForeColor = $C_SUB
  $lblStatus.Text = '已清空'
  Update-UrlInfo
})

$btnOut.Add_Click({
  $dlg = New-Object Windows.Forms.FolderBrowserDialog
  $dlg.Description = '选择视频保存位置'
  $dlg.ShowNewFolderButton = $true
  if (Test-Path $txtOut.Text.Trim()) { $dlg.SelectedPath = $txtOut.Text.Trim() }
  if ($dlg.ShowDialog() -eq [Windows.Forms.DialogResult]::OK) { $txtOut.Text = $dlg.SelectedPath }
})

$btnStart.Add_Click({ Start-Download })

$btnStop.Add_Click({
  if ($script:proc -and -not $script:proc.HasExited) {
    $script:userStop = $true
    $lblStatus.ForeColor = $C_SUB
    $lblStatus.Text = '正在停止...'
    $btnStop.Enabled = $false
    try { & taskkill.exe /T /F /PID $script:proc.Id | Out-Null }
    catch { try { $script:proc.Kill() } catch { } }
  }
})

$btnOpenOut.Add_Click({
  $dir = $txtOut.Text.Trim()
  if (-not $dir) { $dir = $OutHome }
  if (-not (Test-Path $dir)) {
    try { New-Item -ItemType Directory -Path $dir -Force | Out-Null } catch { }
  }
  if (Test-Path $dir) { Start-Process explorer.exe $dir } else { $lblStatus.Text = '目录不存在：' + $dir }
})

$btnHelp.Add_Click({
  if (Test-Path $HelpFile) { Start-Process -FilePath $HelpFile }
  else {
    [Windows.Forms.MessageBox]::Show(
      "使用说明文件 README.txt 不在程序目录下。`r`n`r`n基本用法：粘贴视频链接，选择画质，点「开始下载」。",
      '使用说明', 'OK', 'Information') | Out-Null
  }
})

$form.Add_DragEnter({
  param($sender, $e)
  if ($e.Data.GetDataPresent([Windows.Forms.DataFormats]::Text)) { $e.Effect = [Windows.Forms.DragDropEffects]::Copy }
  else { $e.Effect = [Windows.Forms.DragDropEffects]::None }
})

$form.Add_DragDrop({
  param($sender, $e)
  try {
    $t = [string]$e.Data.GetData([Windows.Forms.DataFormats]::Text)
    if ($t) {
      if ($txtUrl.Text.Trim()) { $txtUrl.AppendText("`r`n" + $t.Trim()) } else { $txtUrl.Text = $t.Trim() }
      Update-UrlInfo
    }
  } catch { }
})

$form.Add_Shown({
  Apply-Cfg
  $lblQDesc.Text = $script:QDesc[[Math]::Max(0, [Math]::Min(5, $cboQ.SelectedIndex))]
  Update-UrlInfo
  if ($StartUrl) {
    $txtUrl.Text = $StartUrl
    Update-UrlInfo
    Start-Download
    return
  }
  if (-not $txtUrl.Text.Trim()) {
    try {
      $t = [Windows.Forms.Clipboard]::GetText()
      if ($t -and $t -match 'https?://') { $txtUrl.Text = $t.Trim(); Update-UrlInfo }
    } catch { }
  }
  $txtUrl.Focus()
})

$form.Add_FormClosing({
  param($sender, $e)
  if ($script:running) {
    $r = [Windows.Forms.MessageBox]::Show('下载还在进行中，确定要退出吗？', '确认退出', 'YesNo', 'Warning')
    if ($r -ne [Windows.Forms.DialogResult]::Yes) { $e.Cancel = $true; return }
    try { & taskkill.exe /T /F /PID $script:proc.Id | Out-Null } catch { }
    $script:timer.Stop()
    Clear-Events
  }
  Save-Cfg
})

if (-not (Test-Path $Ffmpeg)) {
  $lblStatus.ForeColor = $C_ERR
  $lblStatus.Text = '警告：缺少 ffmpeg.exe，高清合并与转 MP3 会失败'
}

# ---------------------------------------------------------------- 启动：自适应缩放
$form.KeyPreview = $true

# 拖拽 / 最大化时 Resize 会连续触发几十次，攒 70ms 只重排一次，避免闪烁
$script:rsTimer = New-Object Windows.Forms.Timer
$script:rsTimer.Interval = 70
$script:rsTimer.Add_Tick({
  $script:rsTimer.Stop()
  try { Sync-UiToWindow } catch { Write-UiDbg ("RESIZE-ERROR " + $_.Exception.Message) }
})
$form.Add_Resize({
  if ($script:zoomLock) { return }
  $script:rsTimer.Stop()
  $script:rsTimer.Start()
})

$form.Add_Load({
  try {
    Save-UiBaseline            # 记下当前渲染状态作为 100% 基准
    Write-UiDbg ("baseline=" + $script:BASE_W + "x" + $script:BASE_H + " items=" + $script:UiItems.Count + " picker=" + $script:PickerOk)
    $s = 0.0
    $raw = [string]$cfg['uiscale']
    if ($raw) {
      $v = 0.0
      if ([double]::TryParse($raw, [ref]$v)) {
        if ($v -ge 55 -and $v -le 220) { $s = $v / 100.0 }
      }
    }
    Write-UiDbg ("cfg uiscale=" + $raw + " parsed=" + $s)
    $fit = Get-FitZoom
    if ($s -le 0) {
      $s = $fit                # 首次运行：直接铺满当前屏幕
      if ($s -gt 1.25) { $s = 1.25 }
    } elseif ($s -gt $fit) {
      $s = $fit                # 换到更小的屏幕时自动回收，保证界面完整可见
    }
    Write-UiDbg ("fit=" + $fit + " final=" + $s)
    Set-Zoom $s
    Write-UiDbg ("client=" + $form.ClientSize.Width + "x" + $form.ClientSize.Height)
  } catch {
    Write-UiDbg ("LOAD-ERROR " + $_.Exception.GetType().Name + ": " + $_.Exception.Message + " @ " + $_.InvocationInfo.ScriptLineNumber + " :: " + $_.ScriptStackTrace)
  }
})

# 快捷键：Ctrl + 加号 / 减号缩放，Ctrl + 0 自适应当前屏幕
$form.Add_KeyDown({
  param($s, $e)
  if (-not $e.Control) { return }
  switch ([string]$e.KeyCode) {
    'Oemplus'  { Step-Zoom 1;  $e.SuppressKeyPress = $true }
    'Add'      { Step-Zoom 1;  $e.SuppressKeyPress = $true }
    'OemMinus' { Step-Zoom -1; $e.SuppressKeyPress = $true }
    'Subtract' { Step-Zoom -1; $e.SuppressKeyPress = $true }
    'D0'       { Set-Zoom (Get-FitZoom); $e.SuppressKeyPress = $true }
    'NumPad0'  { Set-Zoom (Get-FitZoom); $e.SuppressKeyPress = $true }
    default    { }
  }
})

[void]$form.ShowDialog()
