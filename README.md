# FetchrVidio — yt-dlp + FFmpeg 一键安装整合包

把 [yt-dlp](https://github.com/yt-dlp/yt-dlp) 和 [FFmpeg](https://ffmpeg.org/) 打包成一个**双击即装的 Windows 图形安装程序**：自带运行时、不需要 Python、不需要管理员权限、安装目录随便放（D 盘、移动硬盘都行）。

装完就是一个**图形下载器**：粘贴链接 → 选画质 → 点「开始下载」，全程不用碰命令行。

- 图形界面：自动填入剪贴板链接、画质下拉菜单、实时进度与日志、批量链接、播放列表、字幕、Cookie、自定义目录
- 默认优先 H.264，避开 AV1 / VP9 在 Windows 自带播放器里「只有声音没画面」的坑
- 安装包：单个 `.exe`，双击弹向导，勾选组件 → 下一步 → 完事
- 便携版：`.zip` 解压即用，整个文件夹扔 U 盘带走
- 核心零限制：yt-dlp 是 Unlicense 公有领域授权，无广告、无水印、无下载次数、无画质锁

> 仓库只放源码和构建脚本，二进制（`ffmpeg.exe` 150 MB+）不进 Git —— 见 [Releases](../../releases) 页下载成品，或自己跑 `build\build.ps1` 构建。

## 安装

**方式一：安装包（推荐）**

1. 到 [Releases](../../releases) 下载 `ytdlp-toolkit-win10-x64.exe`
2. 双击运行 → 勾选组件 → 点「浏览…」选安装目录 → 「下一步」
3. 完成页点「启动下载器」，或双击桌面的「FetchrVidio 下载器」→ 粘贴链接 → 选画质 → 「开始下载」

**方式二：便携版**

下载 `ytdlp-toolkit-win10-x64.zip`，解压到任意位置：

```bat
下载器.bat           :: 打开图形下载器（主入口）
start.bat            :: 打开已配好环境的命令行
download.bat         :: 拖视频链接上去直接下载最高画质
download-mp3.bat     :: 拖链接上去只抽 mp3
setup.bat            :: 想装进系统时再跑这个
```

**方式三：静默部署（批量装机用）**

```bat
set SETUP_SILENT=1
set SETUP_DIR=D:\Tools\yt-dlp
ytdlp-toolkit-win10-x64.exe
```

日志写到 `%TEMP%\ytdlp-toolkit-install.log`，退出码 `0` 成功 / `1` 失败。

## 图形界面（主入口）

```
┌──────────────────────────────────────────────────────────┐
│ ↓  FetchrVidio 视频下载器                       使用说明  │
│    粘贴链接 → 选择参数 → 点「开始下载」，全程不用敲命令      │
├──────────────────────────────────────────────────────────┤
│ 视频链接（可以一次粘贴多条，每行一条）                      │
│ [ https://www.bilibili.com/video/BV...           ] 粘贴   │
│ 已识别 1 条链接，点「开始下载」即可                        │
├──────────────────────────────────────────────────────────┤
│ 下载设置                                                  │
│ 画质 / 格式        保存位置                                │
│ [1080P 及以下 ▾]   [D:\yt-dlp-toolkit\output] [浏览...]   │
│ □ 下载整个播放列表  文件名模板                             │
│ □ 同时下载字幕      [%(title)s.%(ext)s]                   │
│ □ 把字幕压进视频    分片并发                               │
│ □ 嵌入封面与作者    [自动（推荐）▾]                        │
│ 浏览器 Cookie       ☑ 下载完成后打开所在文件夹             │
│ [不使用（公开视频）▾]                                      │
├──────────────────────────────────────────────────────────┤
│ [Merger] Merging formats into "...【官方 MV】...mp4"      │
├──────────────────────────────────────────────────────────┤
│ ███████████████████████  [开始下载] [停止] [打开输出目录]  │
└──────────────────────────────────────────────────────────┘
```

打开时自动把剪贴板里的链接填进去；粘贴多条会依次下载。画质下拉的六档对应：最佳画质 / 1080P / 720P / 480P / 仅 MP3 / 仅音频原格式。

右上角 `−` / 百分比 / `+` 是界面缩放：点百分比数字等于「按当前屏幕自动适配」，也可以按 `Ctrl +`、`Ctrl -` 缩放，`Ctrl + 0` 直接自适应。首次启动会按屏幕分辨率挑一个刚好放得下的尺寸，所以 1366×768 的老笔记本和 4K 大屏都不会把底栏按钮挤出屏幕。

窗口还可以随意拖拽改大小，或者直接最大化（双击标题栏 / `Win + ↑`）：界面按新窗口尺寸整体等比缩放到「刚好铺满且完整可见」，顶栏和底栏铺满窗口宽度、中间卡片居中，不会出现只显示左上角一半、按钮跑出窗口、或多余滚动条。比例最大到刚好铺满就封顶。缩放比例记在 `%APPDATA%\FetchrVidio\config.ini`，换到更小的屏幕会自动收回。

启动参数（快捷方式、计划任务可用）：

```powershell
powershell -ExecutionPolicy Bypass -File fetchr-gui.ps1 -StartUrl "视频链接"
```

## 安装向导

```
┌──────────────────────────────────────────────────────────┐
│  yt-dlp + FFmpeg 安装向导                                  │
│  勾选需要的组件，点击「下一步」即可完成安装                   │
├──────────────────────────────────────────────────────────┤
│ ☑ yt-dlp 下载核心      必装      22.5 MB                   │
│ ☑ FFmpeg 音视频合并     强烈建议  157.8 MB                  │
│ ☑ ffprobe 媒体信息探测  可选      157.6 MB                  │
│ ☑ 加入系统 PATH        建议      无额外占用                 │
│ ☑ 创建桌面快捷方式      可选      无额外占用                 │
├──────────────────────────────────────────────────────────┤
│ 安装位置（可自定义，支持任意盘符）                            │
│ [ D:\Tools\yt-dlp              ] [ 浏览... ]               │
│ 目录不存在会自动创建，无写权限会提示重选                      │
│                          [ 取消 ]  [ 下一步 ]              │
└──────────────────────────────────────────────────────────┘
```

默认五项**全部勾选**，默认目录 `%LOCALAPPDATA%\Programs\yt-dlp-toolkit`（免管理员），但可以改成任意路径。只想下载不转码的话，取消 `ffprobe` 能省 157 MB。

卸载：运行安装目录下的 `uninstall.bat`（从 PATH 移除、删快捷方式），再删除目录即可。

## 常用命令

```bash
# 最高画质（自动选最佳视频流 + 音频流，调用 FFmpeg 合并）
yt-dlp -f "bv*+ba/b" "视频链接"

# 只要音频，转 mp3
yt-dlp -x --audio-format mp3 "视频链接"

# 限制在 1080p 以内
yt-dlp -f "bv*[height<=1080]+ba/b[height<=1080]" "视频链接"

# 整份播放列表，带序号命名
yt-dlp -o "%(playlist)s/%(playlist_index)s-%(title)s.%(ext)s" "播放列表链接"

# 连字幕一起下（中文优先 + 英文）
yt-dlp --write-subs --sub-langs "zh.*,en" "视频链接"

# 需要登录才能看的高清（B 站大会员 / YouTube 会员清晰度）
yt-dlp --cookies-from-browser chrome "视频链接"     # edge / firefox 同理

# 只解析不下载，先看有哪些清晰度
yt-dlp -F "视频链接"

# 更新本体（站点改版后靠它修复）
yt-dlp -U
```

## 仓库结构

```
FetchrVidio/
├─ src/
│  ├─ fetchr-gui.ps1           图形下载器（主入口，WinForms）
│  ├─ setup.ps1                图形安装向导（PowerShell 5.1 + WinForms，零依赖）
│  ├─ setup.bat                隐藏控制台拉起向导
│  ├─ launcher.cs              安装包启动器（解出载荷 → 运行 setup.bat）
│  ├─ install.bat / uninstall.bat  PATH 注册 / 移除
│  ├─ start.bat                打开已配好环境的终端
│  ├─ download.bat             拖拽链接下载视频
│  └─ download-mp3.bat         拖拽链接抽音频
├─ assets/app.ico              桌面快捷方式图标
├─ build/
│  └─ build.ps1                一键构建：下二进制 → 组装 → 出 zip + exe
├─ docs/USAGE.txt              随包分发的中文说明（安装后同目录可读）
└─ .github/workflows/build.yml 推 tag 时自动构建并发布 Release
```

## 自己构建

```powershell
# 全流程：下载官方二进制 → 组装 dist → 生成 zip 与 exe
powershell -NoProfile -ExecutionPolicy Bypass -File .\build\build.ps1

# 已有二进制时跳过下载
.\build\build.ps1 -SkipDownload
```

产物落在 `dist\`：`ytdlp-toolkit\`（目录）、`ytdlp-toolkit-win10-x64.zip`、`ytdlp-toolkit-win10-x64.exe`。

构建依赖：Windows 10/11 + PowerShell 5.1 + 已安装的 7-Zip（`7z.exe`，用来压载荷）。exe 的启动器用 .NET 自带的 C# 编译器现场生成，**不需要 NSIS / InnoSetup**。

## 实现要点

- **零依赖 GUI**：安装向导是手写的 WinForms 脚本（`setup.ps1`，UTF-8 带 BOM，否则 PowerShell 5.1 读中文会乱码），分发时不带任何运行时。
- **单文件安装器 = 启动器 + 追加的 ZIP 载荷**：`launcher.cs` 编译成 winexe（10 KB），尾部追加 zip 与「Int64 长度 + 16 字节 magic」，运行时自己定位载荷、解到 `%LOCALAPPDATA%\Temp\FetchrSetup_xxxx`、再前台等 `setup.bat` 跑完。
- **为什么不再用 IExpress**：wextract 走的是 Windows CAB 解压 API，在**簇大小大于 64 KB 的卷**（比如 311 GB 的 exFAT，默认 128 KB 簇）上会直接弹「不支持此系统的簇大小」并退出，向导都进不去。换成普通文件 IO + 系统自带 `tar.exe` 解 zip 后，与簇大小、文件系统无关；解压目录也刻意避开 `%TEMP%`（它可能被重定向到别的卷），固定落在系统盘用户目录。
- **载荷布局是扁平的**（`yt-dlp.exe` 与 `setup.ps1` 同级），因此 `setup.ps1` 同时兼容「扁平载荷」和「`bin\` 子目录」两种布局。
- **必须用 GPL 版 FFmpeg**：LGPL 构建剔除了 GPL 许可的 libx264，转码 H.264 会直接报 `Unknown encoder 'libx264'`。yt-dlp 的合并走流复制不受影响，但转码就废了。
- **弃用 7-Zip SFX**：7-Zip 26.01 的 extra 包已不再提供可执行 `RunProgram` 的安装型 SFX 模块（只剩 `7za`）。
- **日志采集绕开 PowerShell 事件系统**：`Form.ShowDialog()` 的模态循环里 `Register-ObjectEvent` 根本不派发（踩过坑），于是用 `Add-Type` 编译一个小 C# 桥接类挂 `OutputDataReceived`，把行写进 `ConcurrentQueue`，界面用 `Timer` 每 250ms 取走。
- **中文日志要按 ANSI 解码**：yt-dlp 的 Python 运行时向管道写的是系统代码页（中文 Windows 为 CP936），按 UTF-8 解码会把标题变成 `????`，所以用 `Encoding.Default`。设 `PYTHONUTF8=1` 反而会让 PyInstaller 版直接崩在 `Winsock 10106`。
- **DPI**：同一次 `Add-Type` 里调 `SetProcessDPIAware()`，125% / 150% 缩放下界面按真实像素绘制，不会被系统位图拉伸成模糊图。
- **界面缩放是自研的等比引擎**：WinForms 没有 CSS transform，所以启动时把每个控件的坐标 / 尺寸 / 字号记成基准表，缩放时整体乘系数重算，并重新裁剪圆角 `Region`（它不会随 `Size` 变），自绘控件额外接收一个 `UiScale` 让内边距和箭头同步放大。只缩放控件、不改布局代码，任何档位下比例关系都不会错位。
- **窗口尺寸反过来驱动缩放**：`Resize` 连续触发几十次，用 70ms 定时器去抖后按客户区反推比例（`min(宽/980, 高/800)`），所以最大化、拖边框、换分辨率都只走同一条重排路径；顶栏 / 底栏这类通栏容器宽度跟着窗口走，里面的内容按「父容器多出来的宽度」居中，中间卡片靠同一个偏移量对齐，宽屏上左右留白对称。不再用 `AutoScroll` 兜底，比例到「刚好铺满」就封顶。
- **`@( 'a=' + $x, 'b=' + $y )` 是个坑**：PowerShell 里逗号优先级高于 `+`，这样写会被拼成**一个**字符串（元素之间空格连接）。配置写入必须给每个元素单独加括号，否则 `config.ini` 会变成一行、下一版再也读不回来。
- **静默降级也曾藏了 bug**：自绘下拉框 `FlatPicker` 的 C# 里写了 `Math.Round(ah / 2)`，实参是 `int`，`Round(double)` 和 `Round(decimal)` 两个重载都匹配 → 编译报 CS0121；`Add-Type` 的失败被 `catch` 吞掉，于是所有下拉框一直悄悄退回系统 `ComboBox`（右侧那个灰色小按钮）。改成整数除法后编译通过。凡是「失败就退回备用实现」的地方，务必留一行日志，否则交付的是降级版还没人知道。

## 常见问题

**提示 `ffmpeg not found`？** `ffmpeg.exe` 必须和 `yt-dlp.exe` 在同一目录（yt-dlp 只在自身目录找）。别拆散目录结构。

**装完 PATH 了还是找不到命令？** 已打开的终端不会刷新环境变量，必须新开窗口。

**下载突然报错？** 站点改版，先更新本体：`yt-dlp -U`。

**某些网站下不了？** Netflix 这类 Widevine DRM 加密内容，任何开源工具都无解，这是加密与版权限制，不是工具问题。

**exe 被 SmartScreen 拦住？** 安装包未做数字签名，点「更多信息」→「仍要运行」即可。要免提示需要购买代码签名证书。

**旧版 exe 弹出「不支持此系统的簇大小」？** v1.3.0 及更早的安装包用 IExpress（CAB）封装，而 Windows 的 CAB 解压 API 不支持簇大小超过 64 KB 的卷（311 GB 的 exFAT 默认 128 KB 簇）。从 v1.3.1 起改成自研启动器 + zip 载荷，不再走 CAB，升级即可。临时办法：把 exe 复制到 C 盘（NTFS、4 KB 簇）再双击。

## 更新记录

**v1.3.2**（维护版，界面与下载逻辑无改动）

- `uninstall.bat` 真正能清掉 PATH 了：原来删的是安装目录下的 `bin`，而安装器加进 PATH 的是安装目录本身，两边对不上，卸载后 PATH 一直留着死路径。现在根目录和 `bin` 都清，比较前还会把 `D:\x`、`D:/x`、8.3 短名统一解析成真实路径。
- 安装版不再单独生成一份卸载脚本，直接复制包内那份，安装版与便携版共用同一份逻辑（以前就是两处各写一遍才跑偏的）。
- 安装器写 PATH 前先做同样的规范化比较，避免 `D:\x` 与 `D:/x` 被当成两条重复写入。
- 安装包 exe 补上版本资源：属性页不再显示 `0.0.0.0` 和空描述，改为「FetchrVidio 视频下载器 / 1.3.2」。
- 清理 `setup.bat`、`setup.ps1`、`build.ps1` 里残留的 IExpress / wextract 注释（v1.3.1 起已不用 CAB）。

**v1.3.1** — 换掉 IExpress，修「不支持此系统的簇大小」；窗口标题带版本号。

**v1.3.0** — 界面缩放与屏幕分辨率自适应（`−` / `+`、`Ctrl` + `+`/`-`/`0`），最大化与拖拽改尺寸不再只显示一角。

## 许可

本仓库的安装器与批处理脚本采用 [MIT](LICENSE)。随包分发的第三方组件各自遵循其原始许可：

- **yt-dlp** — Unlicense（公有领域），https://github.com/yt-dlp/yt-dlp
- **FFmpeg** — GPL v3 构建（含 libx264 / libx265 / libmp3lame），https://ffmpeg.org/legal.html

请仅下载你有权保存的内容，遵守所在平台的服务条款与当地法律。工具本身中立，用途由使用者负责。
