using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.Web.WebView2.Core;
using Zhijinhua.NativeCompare.App;
using Zhijinhua.NativeCompare.Core;

namespace Zhijinhua.NativeCompare;

internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        if (args.Length == 2 && args[0] is "--qa-rollback-launch" or "--qa-stage-update")
        {
            Environment.ExitCode = UpdateHelperEntry.RunQa(args[0], args[1]);
            return;
        }
        UpdateHelperEntry.WindowReadiness? qaUpdate = null;
        UpdateHelperEntry.RestartFixture? qaRestart = null;
        var qaCommands = new[] { "--qa-new-app-ready", "--qa-old-app-shutdown" };
        if (args.Any(qaCommands.Contains))
        {
            if (args.Length != 2 || !qaCommands.Contains(args[0])) { Environment.ExitCode = 2; return; }
            try
            {
                if (args[0] == "--qa-new-app-ready") qaUpdate = UpdateHelperEntry.ReadWindowPlan(args[1]);
                else qaRestart = UpdateHelperEntry.ReadRestartFixture(args[1]);
            }
            catch (Exception error)
            {
                using var stderr = new StreamWriter(Console.OpenStandardError(), new System.Text.UTF8Encoding(false));
                stderr.WriteLine($"QA native update startup: {error.Message}");
                Environment.ExitCode = 1;
                return;
            }
        }
        var fixtureRoot = qaUpdate?.Root ?? qaRestart?.Root;
        var launch = fixtureRoot == null ? LaunchOptions.Parse(args) : LaunchOptions.ForUpdateSmoke(fixtureRoot);
        try { BenchLaunchGuard.Validate(launch, args); }
        catch (Exception ex) when (args.Any(arg => arg.StartsWith("--bench-", StringComparison.Ordinal)))
        {
            Console.Error.WriteLine("NATIVE_BENCH_INVALID: " + ex.Message);
            Environment.Exit(2);
            return;
        }
        if (launch.UpdateHelperPlan != null)
        {
            Environment.ExitCode = UpdateHelperEntry.Run(launch.UpdateHelperPlan);
            return;
        }
        ApplicationConfiguration.Initialize();
        var config = SharedConfig.Load();
        var root = launch.DataRoot ?? DataPaths.DefaultRoot(config.Identity);
        try
        {
            if (launch.BenchMode) root = Path.Combine(root, "state");
            else if (launch.Synthetic)
            {
                if (launch.DataRoot == null) throw new InvalidOperationException("合成模式必须指定独立测试目录");
                var marker = Path.Combine(root, "self-test.marker");
                if (fixtureRoot == null && !File.Exists(marker))
                    throw new InvalidOperationException("自检需要带 self-test.marker 的自有资料目录。");
            }
            if (launch.FixtureOnly)
            {
                var fixturePaths = new DataPaths(root, config.Identity); fixturePaths.EnsureRoot();
                File.WriteAllText(Path.Combine(root, "self-test.marker"), "fixture-host\n");
                using var server = new SyntheticFixtureServer();
                server.Start();
                SyntheticFixtureRegistry.Write(root, server.BaseUrl, Environment.ProcessId);
                var stop = Path.Combine(root, "fixture-stop.signal");
                while (!File.Exists(stop)) Thread.Sleep(200);
                return;
            }
            var paths = new DataPaths(root, config.Identity);
            paths.EnsureRoot();
            if (!SingleInstance.TryAcquire(paths.LockFile))
            {
                MessageBox.Show("已有原生对照版实例正在运行（同一资料目录）。", config.Identity.DisplayName);
                return;
            }
            if (!WebView2Bootstrap.EnsureRuntime())
            {
                MessageBox.Show(
                    "未检测到 Microsoft Edge WebView2 Evergreen 运行时。\n请从 https://developer.microsoft.com/microsoft-edge/webview2/ 安装后重试。",
                    config.Identity.DisplayName);
                return;
            }
            var store = new AccountStore(paths, config);
            var token = Convert.ToBase64String(RandomNumberGenerator.GetBytes(32)).TrimEnd('=').Replace('+', '-').Replace('/', '_');
            Directory.CreateDirectory(paths.Root);
            if (!launch.BenchMode)
            {
                File.WriteAllText(Path.Combine(paths.Root, "ownership-manifest.json"),
                    JsonSerializer.Serialize(new { appId = config.Identity.AppId, root, synthetic = launch.Synthetic, phase = launch.SelfTestPhase }));
            }
            Application.Run(new MainForm(paths, config, store, token, launch, qaUpdate, qaRestart));
        }
        catch (Exception ex)
        {
            Environment.ExitCode = 1;
            if (!launch.Synthetic) MessageBox.Show(ex.Message, config.Identity.DisplayName);
        }
    }
}

internal static class SingleInstance
{
    private static FileStream? _lock;

    public static bool TryAcquire(string path)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        try
        {
            _lock = new FileStream(path, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
            return true;
        }
        catch { return false; }
    }
}

internal static class WebView2Bootstrap
{
    public static bool EnsureRuntime() =>
        !string.IsNullOrWhiteSpace(CoreWebView2Environment.GetAvailableBrowserVersionString());
}
