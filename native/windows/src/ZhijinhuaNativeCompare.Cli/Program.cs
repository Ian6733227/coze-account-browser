using System.Diagnostics;
using System.Text.Json;
using Zhijinhua.NativeCompare.Core;

return CliMain(args);

static int CliMain(string[] args)
{
    try
    {
        var parsed = CliParser.Parse(args);
        var config = SharedConfig.Load();
        var root = parsed.DataRoot ?? DataPaths.DefaultRoot(config.Identity);
        var paths = new DataPaths(root, config.Identity);
        if (parsed.Command == "help") { Console.Write(CliParser.Help); return 0; }
        if (parsed.Command == "version") { Print(new { ok = true, result = new { version = config.Identity.Version } }); return 0; }
        if (parsed.Command == "endpoint") { Print(new { ok = true, result = ControlPipeClient.Endpoint(paths) }); return 0; }
        if (parsed.Command == "launch")
        {
            LaunchGui(paths);
            var deadline = DateTime.UtcNow.Add(parsed.Timeout);
            while (DateTime.UtcNow < deadline)
            {
                try
                {
                    var reply = ControlPipeClient.Request(paths, "status", new(), TimeSpan.FromSeconds(1));
                    Print(reply);
                    return reply.GetValueOrDefault("ok") is true ? 0 : 1;
                }
                catch { Thread.Sleep(150); }
            }
            Print(new { ok = false, error = new { code = "CONNECTION_FAILED", message = "控制接口未就绪" } });
            return 1;
        }
        var parameters = new Dictionary<string, object?>();
        if (parsed.Command == "switch") parameters["account"] = parsed.Account;
        if (parsed.Command == "open")
        {
            parameters["url"] = parsed.Url;
            if (parsed.Account != null) parameters["account"] = parsed.Account;
        }
        if (parsed.Command == "sidebar") parameters["collapsed"] = parsed.Collapsed;
        var response = ControlPipeClient.Request(paths, parsed.Command, parameters, parsed.Timeout);
        Print(response);
        return response.GetValueOrDefault("ok") is true ? 0 : 1;
    }
    catch (CliParseException ex)
    {
        Print(new { ok = false, error = new { code = "INVALID_ARGUMENT", message = ex.Message } });
        return 2;
    }
    catch (Exception ex)
    {
        Print(new { ok = false, error = new { code = "CONNECTION_FAILED", message = ex.Message } });
        return 1;
    }
}

static void LaunchGui(DataPaths paths)
{
    var exe = Path.Combine(AppContext.BaseDirectory, "智进化AI聚合工作台-原生对照版.exe");
    if (!File.Exists(exe))
        exe = Path.Combine(AppContext.BaseDirectory, "..", "ZhijinhuaNativeCompare.App", "bin", "Release", "net10.0-windows", "win-x64", "智进化AI聚合工作台-原生对照版.exe");
    Process.Start(new ProcessStartInfo(exe, $"--data-root \"{paths.Root}\"") { UseShellExecute = true });
}

static void Print(object obj) => Console.WriteLine(JsonSerializer.Serialize(obj));

file sealed class CliParseException : Exception
{
    public CliParseException(string message) : base(message) { }
}

file static class CliParser
{
    public static string Help => """
zhijinhua-native-compare — 智进化 AI 聚合工作台 · 原生对照版本机控制 CLI
  launch | accounts | status | switch <id> | open <url> [--account N] | open-all | sidebar collapse|expand | endpoint | --version
""";

    public static (string Command, string? DataRoot, string? Account, string? Url, bool? Collapsed, TimeSpan Timeout) Parse(string[] args)
    {
        string? root = null, account = null, url = null;
        bool? collapsed = null;
        var timeout = TimeSpan.FromSeconds(10);
        var words = new List<string>();
        for (var i = 0; i < args.Length; i++)
        {
            if (args[i] == "--data-root") root = args[++i];
            else if (args[i] == "--account") account = args[++i];
            else if (args[i] == "--timeout" && int.TryParse(args[++i], out var ms)) timeout = TimeSpan.FromMilliseconds(ms);
            else if (args[i] == "--version") words.Add("version");
            else if (args[i] is "--help" or "-h") words.Add("help");
            else if (args[i].StartsWith('-')) throw new CliParseException("不支持的选项");
            else words.Add(args[i]);
        }
        if (words.Count == 0) words.Add("help");
        var cmd = words[0];
        if (cmd == "switch" && words.Count == 2) account = words[1];
        if (cmd == "open" && words.Count == 2) url = words[1];
        if (cmd == "sidebar" && words.Count == 2) collapsed = words[1] == "collapse";
        return (cmd, root, account, url, collapsed, timeout);
    }
}