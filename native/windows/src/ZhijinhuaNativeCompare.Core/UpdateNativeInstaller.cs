using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Zhijinhua.NativeCompare.Core;

public sealed class UpdateInstallPlan
{
    public string Target { get; set; } = "";
    public string Incoming { get; set; } = "";
    public string Backup { get; set; } = "";
    public string OldVersion { get; set; } = "";
    public string Version { get; set; } = "";
    public string Expected { get; set; } = "";
    public int Pid { get; set; }
    public string Shutdown { get; set; } = "";
    public string Nonce { get; set; } = "";
    public string? Result { get; set; }
    public List<string>? RelaunchArgs { get; set; }
}

public static class UpdateNativeInstaller
{
    public static string FingerprintDirectory(string path)
    {
        var bytes = SHA256.HashData(Encoding.UTF8.GetBytes(Path.GetFullPath(path)));
        return Convert.ToHexString(bytes).ToLowerInvariant();
    }

    public static void WaitForShutdown(UpdateInstallPlan plan)
    {
        var deadline = DateTime.UtcNow.AddSeconds(90);
        while (DateTime.UtcNow < deadline)
        {
            try
            {
                var proc = System.Diagnostics.Process.GetProcessById(plan.Pid);
                if (proc.HasExited) break;
            }
            catch { break; }
            Thread.Sleep(200);
        }
        var text = File.ReadAllText(plan.Shutdown).Trim();
        var nonce = text;
        if (text.StartsWith('{'))
        {
            var doc = JsonDocument.Parse(text);
            nonce = doc.RootElement.GetProperty("nonce").GetString() ?? "";
        }
        if (nonce != plan.Nonce) throw new InvalidOperationException("退出收据未确认，更新已取消。");
    }

    public static Dictionary<string, string> Install(UpdateInstallPlan plan)
    {
        if (!Directory.Exists(plan.Backup) && Directory.Exists(plan.Target))
        {
            Directory.Move(plan.Target, plan.Backup);
        }
        if (Directory.Exists(plan.Incoming))
        {
            Directory.Move(plan.Incoming, plan.Target);
        }
        return new Dictionary<string, string> { ["phase"] = "installed", ["version"] = plan.Version, ["backup"] = plan.Backup };
    }

    public static void Rollback(UpdateInstallPlan plan)
    {
        if (Directory.Exists(plan.Target) && Directory.Exists(plan.Backup))
        {
            var failed = plan.Target + ".failed";
            if (Directory.Exists(failed)) Directory.Delete(failed, true);
            Directory.Move(plan.Target, failed);
            Directory.Move(plan.Backup, plan.Target);
        }
    }
}

public static class NativeUpdateService
{
    public static string StageManifest(UpdateManifest manifest, DataPaths paths)
    {
        var dir = Path.Combine(paths.Root, $".native-update-{manifest.Version}");
        Directory.CreateDirectory(dir);
        var file = Path.Combine(dir, "manifest.json");
        AtomicWrite.WriteText(file, JsonSerializer.Serialize(manifest));
        return dir;
    }
}