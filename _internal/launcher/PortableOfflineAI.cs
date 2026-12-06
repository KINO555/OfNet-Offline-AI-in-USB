using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Text;
using System.Threading;
using System.Web.Script.Serialization;
using System.Windows.Forms;

[assembly: System.Reflection.AssemblyTitle("Ofnet")]
[assembly: System.Reflection.AssemblyProduct("Ofnet")]

internal sealed class Launcher : Form
{
    private readonly string root = AppDomain.CurrentDomain.BaseDirectory;
    private readonly string stopSignal = Path.Combine(Path.GetTempPath(), "aiusb-stop-" + Guid.NewGuid().ToString("N"));
    private readonly Label status = new Label();
    private readonly Label detail = new Label();
    private readonly Button start = new Button();
    private readonly Button stop = new Button();
    private readonly Button setup = new Button();
    private readonly Button terminal = new Button();
    private Process assistant;
    private Process setupWindow;
    private string chatUrl;
    private bool closingAfterStop;
    private bool stopRequested;
    private bool busyElsewhere;
    private bool terminalOnReady;
    private readonly bool openOnLaunch;

    [STAThread]
    private static void Main(string[] arguments)
    {
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        string projectKey;
        using (var hash = System.Security.Cryptography.SHA256.Create())
        {
            projectKey = BitConverter.ToString(hash.ComputeHash(Encoding.UTF8.GetBytes(
                AppDomain.CurrentDomain.BaseDirectory.ToUpperInvariant()))).Replace("-", "").Substring(0, 24);
        }
        bool ownsMutex;
        using (var mutex = new Mutex(true, @"Local\AIUSBLauncher-" + projectKey, out ownsMutex))
        {
            if (!ownsMutex)
            {
                MessageBox.Show("启动器已打开。请在任务栏切回 Ofnet。", "Ofnet",
                    MessageBoxButtons.OK, MessageBoxIcon.Information);
                return;
            }
            Application.Run(new Launcher(Array.IndexOf(arguments, "--launcher-only") < 0,
                Array.IndexOf(arguments, "--terminal") >= 0));
        }
    }

    private Launcher(bool openOnLaunch, bool startInTerminal)
    {
        this.openOnLaunch = openOnLaunch;
        Text = "Ofnet";
        Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath);
        ClientSize = new Size(490, 321);
        MinimumSize = new Size(506, 360);
        FormBorderStyle = FormBorderStyle.FixedSingle;
        MaximizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        AutoScaleMode = AutoScaleMode.Font;
        Font = new Font("Microsoft YaHei UI", 10f);
        BackColor = Color.FromArgb(245, 245, 247);
        ForeColor = Color.FromArgb(32, 33, 38);

        var mark = new PictureBox {
            Image = Icon == null ? null : Icon.ToBitmap(),
            Location = new Point(24, 25), Size = new Size(51, 51),
            SizeMode = PictureBoxSizeMode.Zoom,
            TabStop = false
        };
        var heading = new Label {
            Text = "Ofnet", Font = new Font("Segoe UI", 26, FontStyle.Bold),
            Location = new Point(82, 18), Size = new Size(300, 48)
        };
        var subtitle = new Label {
            Text = "本地对话与知识库", Location = new Point(88, 67), AutoSize = true,
            ForeColor = Color.FromArgb(96, 97, 107)
        };
        status.SetBounds(26, 125, 435, 32);
        status.Font = new Font(Font.FontFamily, 13f, FontStyle.Bold);
        detail.SetBounds(27, 162, 430, 53);
        detail.ForeColor = Color.FromArgb(96, 97, 107);

        ConfigureButton(start, "启动聊天", 26, 110);
        start.BackColor = Color.FromArgb(25, 90, 212);
        start.ForeColor = Color.White;
        start.FlatStyle = FlatStyle.Flat;
        start.FlatAppearance.BorderSize = 0;
        ConfigureButton(terminal, "终端聊天", 144, 106);
        ConfigureButton(setup, "模型设置", 258, 113);
        ConfigureButton(stop, "停止", 379, 85);
        var logs = new LinkLabel { Text = "日志", Location = new Point(26, 269), AutoSize = true };
        logs.LinkClicked += delegate { OpenLogs(); };
        start.Click += delegate { if (chatUrl != null) OpenChat(); else StartAssistant(true); };
        terminal.Click += delegate { if (chatUrl != null) OpenTerminal(); else StartAssistant(true, true); };
        stop.Click += delegate { RequestStop(); };
        setup.Click += delegate { OpenSetup(false); };
        Controls.AddRange(new Control[] { mark, heading, subtitle, status, detail, start, terminal, setup, stop, logs });
        AcceptButton = start;
        ResetControls();
        Shown += delegate
        {
            if (openOnLaunch) BeginInvoke(new Action(delegate { StartAssistant(true, startInTerminal); }));
        };
        FormClosing += OnClosing;
    }

    private static void ConfigureButton(Button button, string label, int x, int width)
    {
        button.Text = label;
        button.SetBounds(x, 215, width, 40);
    }

    private string InternalPath(string relative)
    {
        return Path.Combine(root, "_internal", relative);
    }

    private bool AssetsReady()
    {
        try
        {
            var serializer = new JavaScriptSerializer();
            var config = serializer.Deserialize<Dictionary<string, object>>(File.ReadAllText(InternalPath("config.json")));
            var model = (Dictionary<string, object>)config["model"];
            string path = Convert.ToString(model["file"]);
            bool modelExists = !String.IsNullOrWhiteSpace(path) &&
                File.Exists(Path.IsPathRooted(path) ? path : InternalPath(Path.Combine("models", path)));
            if (!modelExists && String.IsNullOrWhiteSpace(path) && Directory.Exists(InternalPath("models")))
                modelExists = Directory.GetFiles(InternalPath("models"), "*.gguf").Length > 0;
            var runtime = (Dictionary<string, object>)config["runtime"];
            string mode = Convert.ToString(runtime["mode"]);
            bool runtimeExists = File.Exists(InternalPath(@"runtime\llama.cpp\win-x64-cpu\llama-server.exe"));
            if (mode == "cuda" || mode == "vulkan")
                runtimeExists |= File.Exists(InternalPath(@"runtime\llama.cpp\win-x64-" + mode + @"\llama-server.exe"));
            return modelExists && runtimeExists;
        }
        catch (IOException) { return false; }
        catch (ArgumentException) { return false; }
        catch (KeyNotFoundException) { return false; }
        catch (InvalidCastException) { return false; }
    }

    private ProcessStartInfo PowerShell(string scriptName, string arguments, bool capture)
    {
        string script = InternalPath(Path.Combine("scripts", scriptName));
        if (!File.Exists(script)) throw new FileNotFoundException("请完整解压 ZIP 后再打开应用。", script);
        string executable = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        var info = new ProcessStartInfo(executable,
            "-NoProfile -STA -ExecutionPolicy Bypass -File " + Quote(script) + " " + arguments);
        info.UseShellExecute = false;
        info.CreateNoWindow = true;
        info.WorkingDirectory = root;
        info.RedirectStandardOutput = capture;
        info.RedirectStandardError = capture;
        if (capture)
        {
            info.StandardOutputEncoding = Encoding.UTF8;
            info.StandardErrorEncoding = Encoding.UTF8;
        }
        return info;
    }

    private static string Quote(string value) { return "\"" + value + "\""; }

    private void StartAssistant(bool openSetupIfMissing, bool useTerminal = false)
    {
        if (assistant != null || setupWindow != null) return;
        terminalOnReady = useTerminal;
        if (!Environment.Is64BitOperatingSystem)
        {
            SetStatus("需要 64 位 Windows", "这个便携包提供 Windows x64 运行时。");
            return;
        }
        if (openSetupIfMissing && !AssetsReady())
        {
            SetStatus("需要准备模型", "首次可联网下载模型，准备好后即可断网使用。");
            OpenSetup(true);
            return;
        }
        try
        {
            RemoveStopSignal();
            stopRequested = false;
            busyElsewhere = false;
            chatUrl = null;
            var process = new Process {
                StartInfo = PowerShell("Start-PortableOfflineAI.ps1",
                    "-SupervisorPid " + Process.GetCurrentProcess().Id + " -StopSignalPath " + Quote(stopSignal), true),
                EnableRaisingEvents = true
            };
            process.OutputDataReceived += delegate(object sender, DataReceivedEventArgs args)
            {
                if (args.Data != null) OnUi(delegate { if (assistant == process) ReadStartupStatus(args.Data); });
            };
            process.ErrorDataReceived += delegate { };
            process.Exited += delegate { OnUi(delegate { AssistantExited(process); }); };
            assistant = process;
            process.Start();
            process.BeginOutputReadLine();
            process.BeginErrorReadLine();
            ResetControls();
            SetStatus("正在启动", "正在检查本机和应用文件。首次准备缓存可能需要几分钟。");
        }
        catch (Exception error)
        {
            if (assistant != null) assistant.Dispose();
            assistant = null;
            ResetControls();
            SetStatus("无法启动", error.Message);
        }
    }

    private void ReadStartupStatus(string line)
    {
        if (line == "PORTABLE_AI_BUSY") busyElsewhere = true;
        if (stopRequested) return;
        if (line == "PORTABLE_AI_MODEL")
            SetStatus("正在准备模型", "首次使用会把模型复制到本机。之后启动会复用缓存。");
        if (line.StartsWith("PORTABLE_AI_COPY ", StringComparison.Ordinal))
            SetStatus("正在复制模型 · " + line.Substring("PORTABLE_AI_COPY ".Length) + "%", "你可以在此停止。下次启动可重新准备缓存。");
        if (line.StartsWith("PORTABLE_AI_LOADING ", StringComparison.Ordinal))
        {
            string mode = line.Substring("PORTABLE_AI_LOADING ".Length);
            SetStatus("正在加载模型", mode == "cpu" ? "正在使用 CPU 运行。加载完成后会打开聊天。" : "正在尝试使用显卡加速。");
        }
        if (!line.StartsWith("PORTABLE_AI_READY ", StringComparison.Ordinal)) return;
        Uri url;
        if (!Uri.TryCreate(line.Substring("PORTABLE_AI_READY ".Length), UriKind.Absolute, out url) ||
            url.Scheme != Uri.UriSchemeHttp || !url.IsLoopback) return;
        chatUrl = url.AbsoluteUri;
        ResetControls();
        SetStatus("离线助手已就绪", "浏览器无法打开时，点击「终端聊天」。用完后在这里停止服务。");
        if (terminalOnReady) OpenTerminal();
        else OpenChat();
    }

    private void OpenChat()
    {
        if (chatUrl == null) return;
        try { Process.Start(new ProcessStartInfo(chatUrl) { UseShellExecute = true }); }
        catch (Exception) { SetStatus("无法打开浏览器", "请点击「终端聊天」，或手动访问 " + chatUrl); }
    }

    private void OpenTerminal()
    {
        try
        {
            var info = PowerShell("Start-PortableChatConsole.ps1", "", false);
            info.CreateNoWindow = false;
            info.UseShellExecute = true;
            Process.Start(info);
        }
        catch (Exception error) { SetStatus("无法打开终端", error.Message); }
    }

    private void AssistantExited(Process process)
    {
        if (assistant != process) return;
        int result = process.ExitCode;
        process.Dispose();
        assistant = null;
        chatUrl = null;
        RemoveStopSignal();
        if (closingAfterStop) { Close(); return; }
        ResetControls();
        if (busyElsewhere)
            SetStatus("Ofnet 已在运行", "请返回原启动窗口。需要重新启动时，先退出原会话。");
        else if (result == 0 || stopRequested)
            SetStatus("已停止", "下次启动将尝试复用本机模型缓存。");
        else
            SetStatus("启动或运行失败", "可先重试一次。若仍失败，请打开日志，或在模型设置中选用更轻的型号。");
    }

    private void OpenSetup(bool startAfterSetup)
    {
        if (assistant != null || setupWindow != null) return;
        try
        {
            var process = new Process {
                StartInfo = PowerShell("Setup-PortableOfflineAIGui.ps1", "", false),
                EnableRaisingEvents = true
            };
            process.Exited += delegate
            {
                OnUi(delegate
                {
                    int code = process.ExitCode;
                    process.Dispose();
                    setupWindow = null;
                    ResetControls();
                    if (code == 0 && startAfterSetup) StartAssistant(false, terminalOnReady);
                    else if (code == 0) SetStatus("模型已选好", "点击启动聊天，使用刚选择的模型。");
                    else if (code == 2) SetStatus("已关闭设置", "需要时可再次打开模型设置。");
                    else SetStatus("模型设置未完成", "请检查网络或磁盘空间，稍后重新打开模型设置。");
                });
            };
            setupWindow = process;
            process.Start();
            ResetControls();
        }
        catch (Exception error)
        {
            if (setupWindow != null) setupWindow.Dispose();
            setupWindow = null;
            ResetControls();
            SetStatus("无法打开设置", error.Message);
        }
    }

    private void RequestStop()
    {
        if (assistant == null || stopRequested) return;
        try
        {
            File.WriteAllText(stopSignal, "");
            stopRequested = true;
            ResetControls();
            SetStatus("正在停止", "助手正在结束并清理本次会话。");
        }
        catch (IOException error) { SetStatus("暂时无法停止", error.Message); }
        catch (UnauthorizedAccessException error) { SetStatus("暂时无法停止", error.Message); }
    }

    private void OnClosing(object sender, FormClosingEventArgs args)
    {
        if (args.CloseReason == CloseReason.WindowsShutDown) return;
        if (setupWindow != null)
        {
            args.Cancel = true;
            SetStatus("模型设置仍在打开", "请先返回模型设置窗口，完成或取消当前操作。");
        }
        if (assistant != null)
        {
            args.Cancel = true;
            closingAfterStop = true;
            RequestStop();
        }
    }

    private void RemoveStopSignal()
    {
        try { File.Delete(stopSignal); }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    private void OpenLogs()
    {
        string path = InternalPath("logs");
        if (!Directory.Exists(path))
        {
            SetStatus("还没有日志", "启动一次后可以在这里查看日志。");
            return;
        }
        try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true }); }
        catch (Exception error) { SetStatus("无法打开日志", error.Message); }
    }

    private void ResetControls()
    {
        start.Text = chatUrl == null ? "启动聊天" : "打开聊天";
        start.Enabled = setupWindow == null && !stopRequested && (assistant == null || chatUrl != null);
        if (assistant == null && setupWindow == null) start.Enabled = true;
        terminal.Enabled = start.Enabled;
        stop.Enabled = assistant != null && !stopRequested;
        setup.Enabled = assistant == null && setupWindow == null;
        if (String.IsNullOrEmpty(status.Text)) SetStatus("准备就绪", "可启动本地聊天，也可在模型设置中选装模型。");
    }

    private void SetStatus(string title, string message)
    {
        status.Text = title;
        detail.Text = message;
    }

    private void OnUi(Action action)
    {
        if (!IsHandleCreated || IsDisposed) return;
        try { BeginInvoke(action); }
        catch (InvalidOperationException) { }
    }
}
