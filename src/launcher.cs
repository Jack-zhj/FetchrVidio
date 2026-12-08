using System;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Text;
using System.Windows.Forms;

// 版本资源：让资源管理器/属性页显示正常名称与版本，而不是 0.0.0.0 + 空描述。
// 每次发版只需改这里的三行。
[assembly: AssemblyTitle("FetchrVidio 安装程序")]
[assembly: AssemblyProduct("FetchrVidio 视频下载器")]
[assembly: AssemblyDescription("FetchrVidio 视频下载器安装程序（yt-dlp + FFmpeg）")]
[assembly: AssemblyCompany("FetchrVidio")]
[assembly: AssemblyFileVersion("1.3.2.0")]
[assembly: AssemblyVersion("1.3.2.0")]
[assembly: AssemblyInformationalVersion("1.3.2")]

namespace FetchrSetup
{
    // 单文件安装器：启动器 + 追加的 ZIP 载荷。
    // 不用 IExpress/wextract，因为 Windows 的 CAB 解压 API 在簇大小 > 64KB 的卷
    // （例如 311GB 的 exFAT，默认 128KB 簇）上会直接报「不支持此系统的簇大小」。
    // 这里用普通文件 IO + tar.exe 解压，不依赖 CAB，也不会把临时目录放到可能异常的卷上。
    internal static class Program
    {
        private const string Magic = "FETCHR_PAYLOAD_1";        // 必须是 16 字节，与 build.ps1 里一致
        private const int MagicLen = 16;
        private const int FooterLen = 8 + MagicLen;             // Int64 长度 + magic

        [STAThread]
        private static int Main(string[] args)
        {
            string work = null;
            try
            {
                Log("start, exe=" + Process.GetCurrentProcess().MainModule.FileName);
                string self = Process.GetCurrentProcess().MainModule.FileName;
                long fileLen = new FileInfo(self).Length;
                if (fileLen <= FooterLen) throw new Exception("安装包不完整（缺少载荷）。");

                long payloadLen;
                using (FileStream fs = new FileStream(self, FileMode.Open, FileAccess.Read, FileShare.Read))
                {
                    fs.Seek(-FooterLen, SeekOrigin.End);
                    byte[] footer = new byte[FooterLen];
                    if (fs.Read(footer, 0, FooterLen) != FooterLen) throw new Exception("读取安装包尾部失败。");
                    payloadLen = BitConverter.ToInt64(footer, 0);
                    string magic = Encoding.ASCII.GetString(footer, 8, MagicLen);
                    if (magic != Magic) throw new Exception("安装包格式不认识（可能是下载不完整）。");
                    if (payloadLen <= 0 || payloadLen > fileLen) throw new Exception("载荷长度异常。");

                    long start = fileLen - FooterLen - payloadLen;
                    work = CreateWorkDir();
                    Log("fileLen=" + fileLen + " payloadLen=" + payloadLen + " work=" + work);
                    string zipPath = Path.Combine(work, "payload.zip");
                    fs.Seek(start, SeekOrigin.Begin);
                    CopyRange(fs, zipPath, payloadLen);
                    Log("payload copied");

                    string appDir = Path.Combine(work, "app");
                    Directory.CreateDirectory(appDir);
                    Extract(zipPath, appDir);
                    Log("extracted -> " + appDir);

                    string setup = Path.Combine(appDir, "setup.bat");
                    if (!File.Exists(setup)) throw new Exception("安装包里没有 setup.bat。");
                    Log("running setup.bat");

                    ProcessStartInfo psi = new ProcessStartInfo("cmd.exe", "/c \"" + setup + "\"");
                    psi.WorkingDirectory = appDir;
                    psi.UseShellExecute = false;
                    // 让 setup.bat 拥有自己的控制台窗口：出错时 pause 的提示能被看到
                    psi.CreateNoWindow = false;
                    using (Process p = Process.Start(psi))
                    {
                        p.WaitForExit();
                        int rc = p.ExitCode;
                        Log("setup exit=" + rc);
                        if (rc != 0)
                        {
                            if (Environment.GetEnvironmentVariable("SETUP_SILENT") != "1")
                                MessageBox.Show("安装没有完成（退出码 " + rc + "）。\n\n安装日志：%TEMP%\\ytdlp-toolkit-install.log",
                                    "FetchrVidio 安装程序", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                        }
                        return rc;
                    }
                }
            }
            catch (Exception ex)
            {
                Log("ERROR: " + ex);
                MessageBox.Show("安装程序无法启动：\n\n" + ex.Message +
                    "\n\n可以改用便携包（zip）：解压后直接运行 下载器.bat。",
                    "FetchrVidio 安装程序", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return 1;
            }
            finally
            {
                if (work != null)
                {
                    try { Directory.Delete(work, true); } catch { }
                }
            }
        }

        // 排查用日志：启动器静默失败时，用户只需看这一个文件
        private static void Log(string line)
        {
            try
            {
                string path = Path.Combine(
                    Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
                    "Temp", "fetchrvidio-launcher.log");
                File.AppendAllText(path, DateTime.Now.ToString("HH:mm:ss.fff") + "  " + line + Environment.NewLine);
            }
            catch { }
        }

        // 解压到系统盘用户目录，不用 %TEMP%，避免 TEMP 被重定向到 exFAT 等大簇卷
        private static string CreateWorkDir()
        {
            string root = Path.Combine(
                Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Temp");
            try { Directory.CreateDirectory(root); } catch { root = Path.GetTempPath(); }
            string dir = Path.Combine(root, "FetchrSetup_" + Guid.NewGuid().ToString("N").Substring(0, 8));
            Directory.CreateDirectory(dir);
            return dir;
        }

        private static void CopyRange(FileStream src, string destPath, long count)
        {
            byte[] buf = new byte[1 << 20];
            using (FileStream dst = new FileStream(destPath, FileMode.Create, FileAccess.Write, FileShare.None))
            {
                long left = count;
                while (left > 0)
                {
                    int n = src.Read(buf, 0, (int)Math.Min(buf.Length, left));
                    if (n <= 0) throw new Exception("读取安装包数据时提前结束。");
                    dst.Write(buf, 0, n);
                    left -= n;
                }
            }
        }

        private static void Extract(string zipPath, string destDir)
        {
            // Win10 1803+ 自带 bsdtar，解 zip 比 PowerShell 快且不弹窗口
            string tar = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "tar.exe");
            if (File.Exists(tar))
            {
                ProcessStartInfo psi = new ProcessStartInfo(tar, "-xf \"" + zipPath + "\" -C \"" + destDir + "\"");
                psi.UseShellExecute = false;
                psi.CreateNoWindow = true;
                psi.WindowStyle = ProcessWindowStyle.Hidden;
                using (Process p = Process.Start(psi))
                {
                    p.WaitForExit();
                    if (p.ExitCode == 0) return;
                }
            }

            string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System),
                @"WindowsPowerShell\v1.0\powershell.exe");
            string cmd = "-NoProfile -ExecutionPolicy Bypass -Command \"Expand-Archive -LiteralPath '" +
                         zipPath + "' -DestinationPath '" + destDir + "' -Force\"";
            ProcessStartInfo psi2 = new ProcessStartInfo(ps, cmd);
            psi2.UseShellExecute = false;
            psi2.CreateNoWindow = true;
            psi2.WindowStyle = ProcessWindowStyle.Hidden;
            using (Process p2 = Process.Start(psi2))
            {
                p2.WaitForExit();
                if (p2.ExitCode != 0) throw new Exception("解压安装包失败（tar 与 Expand-Archive 都不可用）。");
            }
        }
    }
}
