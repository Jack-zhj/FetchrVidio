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

# 把界面选项翻译成 yt-dlp 参数数组；不依赖任何界面控件，便于自检
function New-DownloadArgs {
  param(
    [string[]]$Urls = @(),
    [string]$BinDir = '',
    [int]$Quality = 1,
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
    0 { $a.Add('-f'); $a.Add('bv*+ba/b');                        $a.Add('--merge-output-format'); $a.Add('mp4') }
    1 { $a.Add('-f'); $a.Add('bv*[height<=1080]+ba/b[height<=1080]/b'); $a.Add('--merge-output-format'); $a.Add('mp4') }
    2 { $a.Add('-f'); $a.Add('bv*[height<=720]+ba/b[height<=720]/b');   $a.Add('--merge-output-format'); $a.Add('mp4') }
    3 { $a.Add('-f'); $a.Add('bv*[height<=480]+ba/b[height<=480]/b');   $a.Add('--merge-output-format'); $a.Add('mp4') }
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
    $argv = New-DownloadArgs -Urls @($TestUrl) -BinDir $bd -Quality $q -OutDir 'C:\Temp\out'
    Write-Host ('[Q' + $q + '] ' + (($argv | ForEach-Object { Quote-Arg $_ }) -join ' '))
    Write-Host ''
  }
  $argv = New-DownloadArgs -Urls @($TestUrl) -BinDir $bd -Quality 1 -Playlist -Subs -EmbedSubs -Meta -CookieBrowser 'chrome' -Fragments 8 -OutDir 'C:\Temp\out'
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
    foreach ($line in (Get-Content -LiteralPath $CfgFile -Encoding UTF8)) {
      if ($line -match '^\s*([^=]+)=(.*)$') { $cfg[$matches[1].Trim()] = $matches[2].Trim() }
    }
  } catch { }
}

$C_BG     = [Drawing.Color]::FromArgb(255, 255, 255)
$C_PANEL  = [Drawing.Color]::FromArgb(247, 249, 251)
$C_CARD   = [Drawing.Color]::FromArgb(250, 251, 252)
$C_TEXT   = [Drawing.Color]::FromArgb(23, 26, 31)
$C_SUB    = [Drawing.Color]::FromArgb(108, 117, 128)
$C_HINT   = [Drawing.Color]::FromArgb(150, 158, 168)
$C_ACCENT = [Drawing.Color]::FromArgb(31, 111, 235)
$C_OK     = [Drawing.Color]::FromArgb(16, 124, 65)
$C_ERR    = [Drawing.Color]::FromArgb(190, 40, 40)

$script:running   = $false
$script:proc      = $null
$script:bridge    = $null
$script:userStop  = $false

# ---------------------------------------------------------------- 窗体

$form = New-Object Windows.Forms.Form
$form.Text = 'FetchrVidio · 视频下载器'
$form.AutoScaleDimensions = New-Object Drawing.SizeF(96, 96)
$form.AutoScaleMode = [Windows.Forms.AutoScaleMode]::Dpi
$form.ClientSize = New-Object Drawing.Size(940, 706)
$form.MinimumSize = New-Object Drawing.Size(760, 620)
$form.StartPosition = 'CenterScreen'
$form.BackColor = $C_BG
$form.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9)
$form.AllowDrop = $true

$hdr = New-Object Windows.Forms.Panel
$hdr.Location = New-Object Drawing.Point(0, 0)
$hdr.Size = New-Object Drawing.Size(940, 70)
$hdr.BackColor = $C_PANEL
$form.Controls.Add($hdr)

$logo = New-Object Windows.Forms.Label
$logo.Text = '↓'
$logo.Font = New-Object Drawing.Font('Microsoft YaHei UI', 17, [Drawing.FontStyle]::Bold)
$logo.ForeColor = [Drawing.Color]::White
$logo.BackColor = $C_ACCENT
$logo.TextAlign = 'MiddleCenter'
$logo.Size = New-Object Drawing.Size(36, 36)
$logo.Location = New-Object Drawing.Point(24, 15)
$hdr.Controls.Add($logo)

$lblTitle = New-Object Windows.Forms.Label
$lblTitle.Text = 'FetchrVidio 视频下载器'
$lblTitle.Font = New-Object Drawing.Font('Microsoft YaHei UI', 15, [Drawing.FontStyle]::Bold)
$lblTitle.ForeColor = $C_TEXT
$lblTitle.BackColor = [Drawing.Color]::Transparent
$lblTitle.AutoSize = $true
$lblTitle.Location = New-Object Drawing.Point(70, 12)
$hdr.Controls.Add($lblTitle)

$lblSub = New-Object Windows.Forms.Label
$lblSub.Text = '粘贴链接 → 选择参数 → 点「开始下载」，全程不用敲命令'
$lblSub.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9)
$lblSub.ForeColor = $C_SUB
$lblSub.BackColor = [Drawing.Color]::Transparent
$lblSub.AutoSize = $true
$lblSub.Location = New-Object Drawing.Point(72, 42)
$hdr.Controls.Add($lblSub)

$btnHelp = New-Object Windows.Forms.Button
$btnHelp.Text = '使用说明'
$btnHelp.Size = New-Object Drawing.Size(92, 30)
$btnHelp.Location = New-Object Drawing.Point(828, 20)
$btnHelp.FlatStyle = 'System'
$btnHelp.BackColor = $C_BG
$hdr.Controls.Add($btnHelp)

$lblUrlCap = New-Object Windows.Forms.Label
$lblUrlCap.Text = '视频链接（可以一次粘贴多条，每行一条）'
$lblUrlCap.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9, [Drawing.FontStyle]::Bold)
$lblUrlCap.ForeColor = $C_TEXT
$lblUrlCap.BackColor = [Drawing.Color]::Transparent
$lblUrlCap.AutoSize = $true
$lblUrlCap.Location = New-Object Drawing.Point(20, 80)
$form.Controls.Add($lblUrlCap)

$txtUrl = New-Object Windows.Forms.TextBox
$txtUrl.Multiline = $true
$txtUrl.ScrollBars = 'Vertical'
$txtUrl.WordWrap = $true
$txtUrl.AcceptsReturn = $true
$txtUrl.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9.5)
$txtUrl.ForeColor = $C_TEXT
$txtUrl.BackColor = [Drawing.Color]::White
$txtUrl.BorderStyle = 'FixedSingle'
$txtUrl.Size = New-Object Drawing.Size(800, 54)
$txtUrl.Location = New-Object Drawing.Point(20, 100)
$form.Controls.Add($txtUrl)

$btnPaste = New-Object Windows.Forms.Button
$btnPaste.Text = '粘贴剪贴板'
$btnPaste.Size = New-Object Drawing.Size(94, 26)
$btnPaste.Location = New-Object Drawing.Point(828, 100)
$btnPaste.FlatStyle = 'System'
$btnPaste.BackColor = $C_BG
$form.Controls.Add($btnPaste)

$btnClear = New-Object Windows.Forms.Button
$btnClear.Text = '清空'
$btnClear.Size = New-Object Drawing.Size(94, 26)
$btnClear.Location = New-Object Drawing.Point(828, 130)
$btnClear.FlatStyle = 'System'
$btnClear.BackColor = $C_BG
$form.Controls.Add($btnClear)

$lblUrlTip = New-Object Windows.Forms.Label
$lblUrlTip.Text = '尚未识别到链接'
$lblUrlTip.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8)
$lblUrlTip.ForeColor = $C_SUB
$lblUrlTip.BackColor = [Drawing.Color]::Transparent
$lblUrlTip.AutoSize = $true
$lblUrlTip.Location = New-Object Drawing.Point(20, 160)
$form.Controls.Add($lblUrlTip)

$grp = New-Object Windows.Forms.GroupBox
$grp.Text = '下载设置'
$grp.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9)
$grp.ForeColor = $C_TEXT
$grp.Location = New-Object Drawing.Point(16, 184)
$grp.Size = New-Object Drawing.Size(908, 346)
$grp.BackColor = $C_BG
$form.Controls.Add($grp)

$lblQ = New-Object Windows.Forms.Label
$lblQ.Text = '画质 / 格式'
$lblQ.ForeColor = $C_SUB
$lblQ.BackColor = [Drawing.Color]::Transparent
$lblQ.AutoSize = $true
$lblQ.Location = New-Object Drawing.Point(16, 30)
$grp.Controls.Add($lblQ)

$cboQ = New-Object Windows.Forms.ComboBox
$cboQ.DropDownStyle = 'DropDownList'
$cboQ.FlatStyle = 'System'
$cboQ.Size = New-Object Drawing.Size(320, 26)
$cboQ.Location = New-Object Drawing.Point(16, 50)
[void]$cboQ.Items.AddRange(@(
  '最佳画质（自动取最高，合并为 MP4）',
  '1080P 及以下（推荐）',
  '720P 及以下（体积更小）',
  '480P 及以下（极小体积）',
  '仅音频 → MP3（体积最小）',
  '仅音频 → 原格式（不转码，音质无损）'
))
$cboQ.SelectedIndex = 1
$grp.Controls.Add($cboQ)

$lblQDesc = New-Object Windows.Forms.Label
$lblQDesc.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
$lblQDesc.ForeColor = $C_SUB
$lblQDesc.BackColor = [Drawing.Color]::Transparent
$lblQDesc.AutoSize = $false
$lblQDesc.Size = New-Object Drawing.Size(416, 38)
$lblQDesc.Location = New-Object Drawing.Point(16, 82)
$grp.Controls.Add($lblQDesc)

$chkList = New-Object Windows.Forms.CheckBox
$chkList.Text = '下载整个播放列表（合集 / 多 P）'
$chkList.ForeColor = $C_TEXT
$chkList.BackColor = [Drawing.Color]::Transparent
$chkList.AutoSize = $true
$chkList.Location = New-Object Drawing.Point(16, 126)
$grp.Controls.Add($chkList)

$chkSubs = New-Object Windows.Forms.CheckBox
$chkSubs.Text = '同时下载字幕（中文优先，保存为 srt）'
$chkSubs.ForeColor = $C_TEXT
$chkSubs.BackColor = [Drawing.Color]::Transparent
$chkSubs.AutoSize = $true
$chkSubs.Location = New-Object Drawing.Point(16, 154)
$grp.Controls.Add($chkSubs)

$chkEmbed = New-Object Windows.Forms.CheckBox
$chkEmbed.Text = '把字幕压进视频文件'
$chkEmbed.ForeColor = $C_TEXT
$chkEmbed.BackColor = [Drawing.Color]::Transparent
$chkEmbed.AutoSize = $true
$chkEmbed.Enabled = $false
$chkEmbed.Location = New-Object Drawing.Point(34, 182)
$grp.Controls.Add($chkEmbed)

$chkMeta = New-Object Windows.Forms.CheckBox
$chkMeta.Text = '嵌入封面与作者信息'
$chkMeta.ForeColor = $C_TEXT
$chkMeta.BackColor = [Drawing.Color]::Transparent
$chkMeta.AutoSize = $true
$chkMeta.Location = New-Object Drawing.Point(16, 210)
$grp.Controls.Add($chkMeta)

$lblCookie = New-Object Windows.Forms.Label
$lblCookie.Text = '浏览器 Cookie（登录 / 会员清晰度才需要）'
$lblCookie.ForeColor = $C_SUB
$lblCookie.BackColor = [Drawing.Color]::Transparent
$lblCookie.AutoSize = $true
$lblCookie.Location = New-Object Drawing.Point(16, 246)
$grp.Controls.Add($lblCookie)

$cboCookie = New-Object Windows.Forms.ComboBox
$cboCookie.DropDownStyle = 'DropDownList'
$cboCookie.FlatStyle = 'System'
$cboCookie.Size = New-Object Drawing.Size(220, 26)
$cboCookie.Location = New-Object Drawing.Point(16, 266)
[void]$cboCookie.Items.AddRange(@('不使用（公开视频）', 'Chrome', 'Edge', 'Firefox'))
$cboCookie.SelectedIndex = 0
$grp.Controls.Add($cboCookie)

$lblOut = New-Object Windows.Forms.Label
$lblOut.Text = '保存位置'
$lblOut.ForeColor = $C_SUB
$lblOut.BackColor = [Drawing.Color]::Transparent
$lblOut.AutoSize = $true
$lblOut.Location = New-Object Drawing.Point(452, 30)
$grp.Controls.Add($lblOut)

$txtOut = New-Object Windows.Forms.TextBox
$txtOut.Text = $OutHome
$txtOut.ForeColor = $C_TEXT
$txtOut.BackColor = [Drawing.Color]::White
$txtOut.BorderStyle = 'FixedSingle'
$txtOut.Size = New-Object Drawing.Size(348, 25)
$txtOut.Location = New-Object Drawing.Point(452, 50)
$grp.Controls.Add($txtOut)

$btnOut = New-Object Windows.Forms.Button
$btnOut.Text = '浏览...'
$btnOut.Size = New-Object Drawing.Size(80, 27)
$btnOut.Location = New-Object Drawing.Point(808, 49)
$btnOut.FlatStyle = 'System'
$btnOut.BackColor = $C_BG
$grp.Controls.Add($btnOut)

$lblOutTip = New-Object Windows.Forms.Label
$lblOutTip.Text = '默认为程序目录下的 output 文件夹，可改成任意盘符'
$lblOutTip.Font = New-Object Drawing.Font('Microsoft YaHei UI', 7.5)
$lblOutTip.ForeColor = $C_HINT
$lblOutTip.BackColor = [Drawing.Color]::Transparent
$lblOutTip.AutoSize = $true
$lblOutTip.Location = New-Object Drawing.Point(452, 80)
$grp.Controls.Add($lblOutTip)

$lblTpl = New-Object Windows.Forms.Label
$lblTpl.Text = '文件名模板'
$lblTpl.ForeColor = $C_SUB
$lblTpl.BackColor = [Drawing.Color]::Transparent
$lblTpl.AutoSize = $true
$lblTpl.Location = New-Object Drawing.Point(452, 106)
$grp.Controls.Add($lblTpl)

$txtTpl = New-Object Windows.Forms.TextBox
$txtTpl.Text = '%(title)s.%(ext)s'
$txtTpl.ForeColor = $C_TEXT
$txtTpl.BackColor = [Drawing.Color]::White
$txtTpl.BorderStyle = 'FixedSingle'
$txtTpl.Size = New-Object Drawing.Size(436, 25)
$txtTpl.Location = New-Object Drawing.Point(452, 126)
$grp.Controls.Add($txtTpl)

$lblTplTip = New-Object Windows.Forms.Label
$lblTplTip.Text = '可用：%(title)s 标题  %(id)s 编号  %(uploader)s 作者  %(ext)s 扩展名'
$lblTplTip.Font = New-Object Drawing.Font('Microsoft YaHei UI', 7.5)
$lblTplTip.ForeColor = $C_HINT
$lblTplTip.BackColor = [Drawing.Color]::Transparent
$lblTplTip.AutoSize = $true
$lblTplTip.Location = New-Object Drawing.Point(452, 156)
$grp.Controls.Add($lblTplTip)

$lblJobs = New-Object Windows.Forms.Label
$lblJobs.Text = '分片并发（提速，受站点限制）'
$lblJobs.ForeColor = $C_SUB
$lblJobs.BackColor = [Drawing.Color]::Transparent
$lblJobs.AutoSize = $true
$lblJobs.Location = New-Object Drawing.Point(452, 184)
$grp.Controls.Add($lblJobs)

$cboJobs = New-Object Windows.Forms.ComboBox
$cboJobs.DropDownStyle = 'DropDownList'
$cboJobs.FlatStyle = 'System'
$cboJobs.Size = New-Object Drawing.Size(150, 26)
$cboJobs.Location = New-Object Drawing.Point(452, 204)
[void]$cboJobs.Items.AddRange(@('自动（推荐）', '1 线程（最稳）', '4 线程', '8 线程', '16 线程（最快）'))
$cboJobs.SelectedIndex = 0
$grp.Controls.Add($cboJobs)

$chkOpen = New-Object Windows.Forms.CheckBox
$chkOpen.Text = '下载完成后打开所在文件夹'
$chkOpen.ForeColor = $C_TEXT
$chkOpen.BackColor = [Drawing.Color]::Transparent
$chkOpen.AutoSize = $true
$chkOpen.Checked = $true
$chkOpen.Location = New-Object Drawing.Point(452, 242)
$grp.Controls.Add($chkOpen)

$lblNote = New-Object Windows.Forms.Label
$lblNote.Text = '仅下载你拥有版权或已获授权的内容，并遵守平台条款。'
$lblNote.Font = New-Object Drawing.Font('Microsoft YaHei UI', 7.5)
$lblNote.ForeColor = $C_HINT
$lblNote.BackColor = [Drawing.Color]::Transparent
$lblNote.AutoSize = $false
$lblNote.Size = New-Object Drawing.Size(436, 30)
$lblNote.Location = New-Object Drawing.Point(452, 274)
$grp.Controls.Add($lblNote)

$logBox = New-Object Windows.Forms.RichTextBox
$logBox.ReadOnly = $true
$logBox.BorderStyle = 'FixedSingle'
$logBox.BackColor = [Drawing.Color]::FromArgb(253, 253, 254)
$logBox.ForeColor = [Drawing.Color]::FromArgb(70, 78, 88)
$logBox.Font = New-Object Drawing.Font('Consolas', 8.5)
$logBox.Size = New-Object Drawing.Size(908, 104)
$logBox.Location = New-Object Drawing.Point(16, 538)
$logBox.Text = '就绪。粘贴链接后点右下角「开始下载」；下载高清视频时会先分别取画面与音轨再合并，请耐心等待。'
$form.Controls.Add($logBox)

$footer = New-Object Windows.Forms.Panel
$footer.Location = New-Object Drawing.Point(0, 652)
$footer.Size = New-Object Drawing.Size(940, 54)
$footer.BackColor = $C_PANEL
$form.Controls.Add($footer)

$pb = New-Object Windows.Forms.ProgressBar
$pb.Location = New-Object Drawing.Point(20, 10)
$pb.Size = New-Object Drawing.Size(540, 14)
$pb.Minimum = 0
$pb.Maximum = 100
$pb.Value = 0
$footer.Controls.Add($pb)

$lblStatus = New-Object Windows.Forms.Label
$lblStatus.Text = '就绪'
$lblStatus.Font = New-Object Drawing.Font('Microsoft YaHei UI', 8.5)
$lblStatus.ForeColor = $C_SUB
$lblStatus.BackColor = [Drawing.Color]::Transparent
$lblStatus.AutoSize = $false
$lblStatus.Size = New-Object Drawing.Size(540, 17)
$lblStatus.Location = New-Object Drawing.Point(20, 30)
$footer.Controls.Add($lblStatus)

$btnStart = New-Object Windows.Forms.Button
$btnStart.Text = '开始下载'
$btnStart.Size = New-Object Drawing.Size(112, 38)
$btnStart.Location = New-Object Drawing.Point(580, 8)
$btnStart.FlatStyle = 'Flat'
$btnStart.FlatAppearance.BorderSize = 0
$btnStart.BackColor = $C_ACCENT
$btnStart.ForeColor = [Drawing.Color]::White
$btnStart.Font = New-Object Drawing.Font('Microsoft YaHei UI', 9.5, [Drawing.FontStyle]::Bold)
$footer.Controls.Add($btnStart)

$btnStop = New-Object Windows.Forms.Button
$btnStop.Text = '停止'
$btnStop.Size = New-Object Drawing.Size(96, 38)
$btnStop.Location = New-Object Drawing.Point(700, 8)
$btnStop.FlatStyle = 'System'
$btnStop.BackColor = $C_BG
$btnStop.Enabled = $false
$footer.Controls.Add($btnStop)

$btnOpenOut = New-Object Windows.Forms.Button
$btnOpenOut.Text = '打开输出目录'
$btnOpenOut.Size = New-Object Drawing.Size(120, 38)
$btnOpenOut.Location = New-Object Drawing.Point(804, 8)
$btnOpenOut.FlatStyle = 'System'
$btnOpenOut.BackColor = $C_BG
$footer.Controls.Add($btnOpenOut)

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
    $lines = @(
      'quality='     + [string]$cboQ.SelectedIndex,
      'cookie='      + [string]$cboCookie.SelectedIndex,
      'jobs='        + [string]$cboJobs.SelectedIndex,
      'out='         + $txtOut.Text.Trim(),
      'template='    + $txtTpl.Text.Trim(),
      'playlist='    + [string]([int]$chkList.Checked),
      'subs='        + [string]([int]$chkSubs.Checked),
      'embedsubs='   + [string]([int]$chkEmbed.Checked),
      'meta='        + [string]([int]$chkMeta.Checked),
      'openfolder='  + [string]([int]$chkOpen.Checked)
    )
    Set-Content -LiteralPath $CfgFile -Value $lines -Encoding UTF8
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
    if ($chkOpen.Checked) {
      $dir = $txtOut.Text.Trim()
      if (Test-Path $dir) { Start-Process explorer.exe $dir }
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

  $argv = New-DownloadArgs -Urls $urls -BinDir $BinDir -Quality $q `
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
    } elseif ($last -match '^\[(\w+)\]') {
      $lblStatus.Text = $last.Trim()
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

# 高 DPI 屏幕（125% / 150%）上已经按真实像素渲染，这里只保证窗口不小于可用尺寸
$appliedDpi = 96
try {
  $appliedDpi = [int](Get-ItemProperty -Path 'HKCU:\Control Panel\Desktop\WindowMetrics' -Name AppliedDPI -ErrorAction Stop).AppliedDPI
} catch { }
if ($appliedDpi -ge 144) {
  # 200% 及以上：基础布局在窄屏上会偏挤，允许窗体随内容拉伸
  $form.MinimumSize = New-Object Drawing.Size(940, 706)
}

[void]$form.ShowDialog()
