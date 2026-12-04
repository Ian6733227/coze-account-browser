using System.Security.Cryptography;
using Zhijinhua.NativeCompare.App;
using Zhijinhua.NativeCompare.Core;

namespace Zhijinhua.NativeCompare;

internal static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        ApplicationConfiguration.Initialize();
        var config = SharedConfig.Load();
        var root = ParseDataRoot(args) ?? DataPaths.DefaultRoot(config.Identity);
        try
        {
            var paths = new DataPaths(root, config.Identity);
            if (!SingleInstance.TryAcquire(paths.LockFile))
            {
                MessageBox.Show("已有原生对照版实例正在运行（同一资料目录）。", config.Identity.DisplayName);
                return;
            }
            if (!WebView2Bootstrap.EnsureRuntime())
            {
                MessageBox.Show(
                    "未检测到 Microsoft Edge WebView2 固定版本或 Evergreen 运行时。\n请从 https://developer.microsoft.com/microsoft-edge/webview2/ 安装 Evergreen Runtime 后重试。",
                    config.Identity.DisplayName);
                return;
            }
            var store = new AccountStore(paths, config);
            var token = Convert.ToBase64String(RandomNumberGenerator.GetBytes(32)).TrimEnd('=').Replace('+', '-').Replace('/', '_');
            Application.Run(new MainForm(paths, config, store, token));
        }
        catch (Exception ex)
        {
            MessageBox.Show(ex.Message, config.Identity.DisplayName);
        }
    }

    private static string? ParseDataRoot(string[] args)
    {
        for (var i = 0; i < args.Length - 1; i++)
            if (args[i] == "--data-root") return args[i + 1];
        return null;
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
    public static bool EnsureRuntime()
    {
        var version = Microsoft.Web.WebView2.Core.CoreWebView2Environment.GetAvailableBrowserVersionString();
        return !string.IsNullOrWhiteSpace(version);
    }
}