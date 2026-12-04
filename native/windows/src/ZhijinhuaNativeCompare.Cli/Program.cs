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
        if (parsed.Command == "help") { Console.Write(CliParser.Help); return 0; }
        if (parsed.Command == "version") { Print(new { ok = true, result = new { version = config.Identity.Version } }); return 0; }
        var paths = new DataPaths(root, config.Identity);
        if (parsed.Command == "endpoint") { Print(new { ok = true, result = ControlPipeClient.Endpoint(paths) }); return 0; }
        if (parsed.Command == "launch")
        {
            if (TryLiveAttach(paths)) { Print(new { ok = true, result = new { attached = true } }); return 0; }
            LaunchGui(paths, synthetic: Environment.GetEnvironmentVariable("NATIVE_COMPARE_SYNTHETIC") == "1");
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
    catch (ControlException ex)
    { Print(new { ok = false, error = new { code = ex.Code, message = ex.Message } }); return 1; }
    catch (Exception ex)
    {
        Print(new { ok = false, error = new { code = "CONNECTION_FAILED", message = ex.Message } });
        return 1;
    }
}

static bool TryLiveAttach(DataPaths paths)
{
    try
    {
        ControlEndpointValidator.ValidateClientAccess(paths);
        var reply = ControlPipeClient.Request(paths, "status", new(), TimeSpan.FromSeconds(1));
        if (reply.GetValueOrDefault("ok") is not true) return false;
        if (reply.GetValueOrDefault("result") is Dictionary<string, object?> result) {
            if (result.GetValueOrDefault("endpointVersion")?.ToString() != NativeMetadata.IpcEndpointVersion || result.GetValueOrDefault("version")?.ToString() != paths.Identity.Version)
                throw new ControlException("VERSION_MISMATCH", "正在运行另一版本，请正常退出后重试。");
            return true;
        }
        return false;
    }
    catch (ControlException) { throw; }
    catch { if (File.Exists(paths.ControlMarker)) throw; return false; }
}

static void LaunchGui(DataPaths paths, bool synthetic)
{
    var fromEnv = Environment.GetEnvironmentVariable("NATIVE_COMPARE_APP_EXE");
    if (!string.IsNullOrWhiteSpace(fromEnv) && File.Exists(fromEnv))
    {
        StartApp(fromEnv, paths, synthetic);
        return;
    }
    var cliDir = Path.GetDirectoryName(Environment.ProcessPath) ?? AppContext.BaseDirectory;
    var candidates = new[]
    {
        Path.Combine(cliDir, "..", "app", "智进化AI聚合工作台-原生对照版.exe"),
        Path.Combine(cliDir, "智进化AI聚合工作台-原生对照版.exe")
    };
    var exe = candidates.Select(Path.GetFullPath).FirstOrDefault(File.Exists)
        ?? throw new FileNotFoundException("找不到原生 GUI 可执行文件，请设置 NATIVE_COMPARE_APP_EXE。");
    if (Path.GetFileName(Environment.ProcessPath)?.Contains("zhijinhua-native-compare", StringComparison.OrdinalIgnoreCase) == true
        && string.Equals(Path.GetFullPath(exe), Path.GetFullPath(Environment.ProcessPath!), StringComparison.OrdinalIgnoreCase))
        throw new InvalidOperationException("CLI 不能启动自身。");
    StartApp(exe, paths, synthetic);
}

static void StartApp(string exe, DataPaths paths, bool synthetic)
{
    var args = $"--data-root \"{paths.Root}\"";
    if (synthetic) args += " --synthetic";
    Process.Start(new ProcessStartInfo(exe, args) { UseShellExecute = true });
}

static void Print(object obj) => Console.WriteLine(JsonSerializer.Serialize(obj));
