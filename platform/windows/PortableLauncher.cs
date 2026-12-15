using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows.Forms;

[assembly: AssemblyTitle("拍卖大亨决策助手")]
[assembly: AssemblyProduct("拍卖大亨决策助手")]
[assembly: AssemblyVersion("1.0.0.0")]

internal static class PortableLauncher
{
    private const string Title = "拍卖大亨决策助手";
    private const string Payload = "AuctionTycoonAdvisor.Payload.zip";
    private const string MainScript = "AuctionTycoonAdvisor.ps1";
    private const string WindowIcon = "auction-advisor.ico";
    private const int OcrMissing = 20;
    private const int RestartNeeded = 10;
    private static readonly Encoding Utf8 = new UTF8Encoding(false);

    private const string ProbeCommand =
        "$ErrorActionPreference='Stop'; [Console]::OutputEncoding=[Text.Encoding]::UTF8; " +
        "try { Add-Type -AssemblyName System.Runtime.WindowsRuntime; " +
        "$ocr=[Windows.Media.Ocr.OcrEngine,Windows.Foundation,ContentType=WindowsRuntime]; " +
        "$lang=[Windows.Globalization.Language,Windows.Globalization,ContentType=WindowsRuntime]; " +
        "if(-not $ocr::IsLanguageSupported($lang::new('zh-Hans-CN'))){exit 20}; exit 0 } " +
        "catch { [Console]::Error.WriteLine($_.Exception.Message); exit 1 }";

    private const string InstallCommand =
        "$ErrorActionPreference='Stop'; " +
        "try { foreach($feature in 'Basic','OCR') { " +
        "$name='Language.{0}~~~zh-CN~0.0.1.0' -f $feature; " +
        "$state=(Get-WindowsCapability -Online -Name $name).State; " +
        "if($state -eq 'InstallPending'){exit 10}; " +
        "if($state -ne 'Installed') { " +
        "$result=Add-WindowsCapability -Online -Name $name; " +
        "if($result.RestartNeeded){exit 10} } }; exit 0 } catch { exit 1 }";

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool CreateDirectory(string path, IntPtr securityAttributes);

    private sealed class Options
    {
        public bool Smoke;
        public string Replay;
        public string Log;
    }

    private sealed class ChildResult
    {
        public int Code;
        public string Output;
        public string Error;
    }

    [STAThread]
    private static int Main(string[] args)
    {
        bool unattended = Array.Exists(args, arg => arg.Equals("-SmokeTest", StringComparison.OrdinalIgnoreCase));
        Options options = null;
        string workDirectory = null;
        var extractedFiles = new List<string>();
        try
        {
            options = ReadOptions(args);
            string powershell = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),
                "System32", "WindowsPowerShell", "v1.0", "powershell.exe");
            if (Environment.Is64BitOperatingSystem && !Environment.Is64BitProcess)
            {
                string native = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Windows),
                    "Sysnative", "WindowsPowerShell", "v1.0", "powershell.exe");
                if (File.Exists(native)) powershell = native;
            }
            if (!File.Exists(powershell))
                throw new InvalidOperationException("需要 Windows 10 或 11 桌面版自带的 Windows PowerShell 5.1。");

            ChildResult probe = RunHidden(powershell, EncodedCommand(ProbeCommand), Path.GetTempPath());
            if (probe.Code == OcrMissing && !unattended)
            {
                DialogResult answer = MessageBox.Show(
                    "Windows 缺少简体中文 OCR。是否允许 Windows Update 安装所需系统能力？Windows 会另行请求管理员权限。",
                    Title, MessageBoxButtons.YesNo, MessageBoxIcon.Question);
                if (answer != DialogResult.Yes) return OcrMissing;
                int install = InstallOcr(powershell);
                if (install == RestartNeeded)
                    return Failure("请重启 Windows 以完成 OCR 安装，然后重新启动助手。", options, false, install);
                if (install != 0)
                    return Failure("系统 OCR 安装未完成。请检查 Windows Update，或在 Windows 的语言设置中安装简体中文光学字符识别。", options, false, install);
                probe = RunHidden(powershell, EncodedCommand(ProbeCommand), Path.GetTempPath());
            }
            if (probe.Code == OcrMissing)
                return Failure("简体中文 OCR 不可用。请先在 Windows 语言设置中安装简体中文光学字符识别。", options, unattended, OcrMissing);
            if (probe.Code != 0)
                return Failure("Windows PowerShell 或系统 OCR 初始化失败。\r\n" + probe.Error, options, unattended, probe.Code);

            workDirectory = CreateWorkDirectory();
            ExtractPayload(workDirectory, extractedFiles);
            var flags = new List<string> { "-NoLogo", "-NoProfile", "-ExecutionPolicy", "Bypass", "-STA", "-File", Path.Combine(workDirectory, MainScript) };
            if (options.Smoke) flags.Add("-SmokeTest");
            if (options.Replay != null) { flags.Add("-ReplayFile"); flags.Add(options.Replay); }

            ChildResult app = RunHidden(powershell, JoinArguments(flags), workDirectory);
            string output = app.Output + app.Error;
            WriteReport(options, output);
            if (app.Code != 0 && !unattended)
            {
                string message = String.IsNullOrWhiteSpace(output)
                    ? "助手启动失败，退出代码 " + app.Code + "。"
                    : output.Trim();
                if (message.Length > 1800) message = message.Substring(0, 1800);
                MessageBox.Show(message, Title, MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            return app.Code;
        }
        catch (Exception ex)
        {
            return Failure(ex.Message, options, unattended, 1);
        }
        finally
        {
            if (workDirectory != null) CleanUp(workDirectory, extractedFiles);
        }
    }

    private static Options ReadOptions(string[] args)
    {
        var options = new Options();
        for (int i = 0; i < args.Length; i++)
        {
            string option = args[i];
            if (option.Equals("-SmokeTest", StringComparison.OrdinalIgnoreCase))
            {
                options.Smoke = true;
                continue;
            }
            bool replay = option.Equals("-ReplayFile", StringComparison.OrdinalIgnoreCase);
            bool log = option.Equals("-LogFile", StringComparison.OrdinalIgnoreCase);
            if ((!replay && !log) || i + 1 >= args.Length)
                throw new ArgumentException("支持的参数为 -SmokeTest、-ReplayFile <图像路径> 与 -LogFile <日志路径>。");
            string path = Path.GetFullPath(args[++i]);
            if (replay) options.Replay = path;
            else options.Log = path;
        }
        if (options.Replay != null && !File.Exists(options.Replay))
            throw new FileNotFoundException("找不到回放图像。", options.Replay);
        return options;
    }

    private static string CreateWorkDirectory()
    {
        string basePath = Path.GetFullPath(Path.GetTempPath());
        for (int attempt = 0; attempt < 8; attempt++)
        {
            string path = Path.Combine(basePath, "AuctionTycoonAdvisor-" + Guid.NewGuid().ToString("N"));
            if (CreateDirectory(path, IntPtr.Zero)) return path;
            int error = Marshal.GetLastWin32Error();
            if (error != 80 && error != 183) throw new Win32Exception(error);
        }
        throw new IOException("无法创建助手专用临时目录。");
    }

    private static void ExtractPayload(string root, List<string> extractedFiles)
    {
        using (Stream data = Assembly.GetExecutingAssembly().GetManifestResourceStream(Payload))
        {
            if (data == null) throw new InvalidDataException("EXE 缺少内置文件。");
            using (var zip = new ZipArchive(data, ZipArchiveMode.Read))
            {
                if (zip.Entries.Count > 64) throw new InvalidDataException("内置文件数超出预期。");
                var names = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
                long total = 0;
                foreach (ZipArchiveEntry entry in zip.Entries)
                {
                    string name = entry.FullName;
                    if (String.IsNullOrWhiteSpace(name) || name.StartsWith(".", StringComparison.Ordinal) ||
                        name.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0 || name != Path.GetFileName(name) ||
                        name.EndsWith(".", StringComparison.Ordinal) || name.EndsWith(" ", StringComparison.Ordinal) ||
                        !names.Add(name))
                        throw new InvalidDataException("内置文件路径无效。");
                    total += entry.Length;
                    if (entry.Length < 0 || entry.Length > 8 * 1024 * 1024 || total > 24 * 1024 * 1024)
                        throw new InvalidDataException("内置文件大小超出预期。");
                    string path = Path.Combine(root, name);
                    using (Stream input = entry.Open())
                    using (var output = new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.None))
                    {
                        extractedFiles.Add(path);
                        input.CopyTo(output);
                    }
                }
                if (!names.Contains(MainScript) || !names.Contains("auction-catalog.csv") || !names.Contains(WindowIcon))
                    throw new InvalidDataException("EXE 缺少助手脚本、藏品图鉴或窗口图标。");
            }
        }
    }

    private static ChildResult RunHidden(string powershell, string arguments, string directory)
    {
        var start = new ProcessStartInfo
        {
            FileName = powershell,
            Arguments = arguments,
            WorkingDirectory = directory,
            UseShellExecute = false,
            CreateNoWindow = true,
            RedirectStandardOutput = true,
            RedirectStandardError = true,
            StandardOutputEncoding = Console.OutputEncoding,
            StandardErrorEncoding = Console.OutputEncoding
        };
        var output = new StringBuilder();
        var error = new StringBuilder();
        using (var process = new Process { StartInfo = start })
        {
            process.OutputDataReceived += (sender, args) => AppendLine(output, args.Data);
            process.ErrorDataReceived += (sender, args) => AppendLine(error, args.Data);
            process.Start();
            process.BeginOutputReadLine();
            process.BeginErrorReadLine();
            process.WaitForExit();
            return new ChildResult { Code = process.ExitCode, Output = output.ToString(), Error = error.ToString() };
        }
    }

    private static void AppendLine(StringBuilder buffer, string line)
    {
        if (line != null && buffer.Length < 32768) buffer.AppendLine(line);
    }

    private static int InstallOcr(string powershell)
    {
        var start = new ProcessStartInfo
        {
            FileName = powershell,
            Arguments = EncodedCommand(InstallCommand),
            WorkingDirectory = Environment.GetFolderPath(Environment.SpecialFolder.Windows),
            UseShellExecute = true,
            Verb = "runas",
            WindowStyle = ProcessWindowStyle.Hidden
        };
        using (Process process = Process.Start(start))
        {
            if (process == null) return 1;
            process.WaitForExit();
            return process.ExitCode;
        }
    }

    private static string EncodedCommand(string command)
    {
        return "-NoLogo -NoProfile -NonInteractive -EncodedCommand " +
            Convert.ToBase64String(Encoding.Unicode.GetBytes(command));
    }

    private static string JoinArguments(IEnumerable<string> arguments)
    {
        var parts = new List<string>();
        foreach (string argument in arguments)
        {
            if (argument.Length > 0 && argument.IndexOfAny(new[] { ' ', '\t', '"' }) < 0)
            {
                parts.Add(argument);
                continue;
            }
            var escaped = new StringBuilder().Append('"');
            int slashes = 0;
            foreach (char character in argument)
            {
                if (character == '\\') { slashes++; continue; }
                if (character == '"') escaped.Append('\\', 2 * slashes + 1);
                else escaped.Append('\\', slashes);
                escaped.Append(character);
                slashes = 0;
            }
            escaped.Append('\\', 2 * slashes).Append('"');
            parts.Add(escaped.ToString());
        }
        return String.Join(" ", parts);
    }

    private static void WriteReport(Options options, string contents)
    {
        if (options != null && options.Log != null) File.WriteAllText(options.Log, contents, Utf8);
        if (!String.IsNullOrEmpty(contents)) Console.Out.Write(contents);
    }

    private static int Failure(string message, Options options, bool unattended, int code)
    {
        try { WriteReport(options, message + Environment.NewLine); }
        catch (Exception) { }
        if (!unattended) MessageBox.Show(message, Title, MessageBoxButtons.OK, MessageBoxIcon.Error);
        return code;
    }

    private static void CleanUp(string workDirectory, List<string> files)
    {
        try
        {
            if ((File.GetAttributes(workDirectory) & FileAttributes.ReparsePoint) != 0) return;
            foreach (string file in files) File.Delete(file);
            Directory.Delete(workDirectory, false);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }
}
