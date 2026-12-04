using System.Diagnostics;
using System.Text.Json;
using Zhijinhua.NativeCompare.Core;

namespace Zhijinhua.NativeCompare.App;

internal static class UpdateHelperEntry
{
    public static int Run(string planPath)
    {
        try
        {
            var plan = JsonSerializer.Deserialize<UpdateInstallPlan>(File.ReadAllText(planPath), UpdateJson.Identity)!;
            var identity = SharedConfig.Load().Identity;
            var result = UpdateNativeInstaller.ExecuteOutsideHelper(plan, identity);
            var outPath = plan.Result ?? Path.Combine(Path.GetDirectoryName(planPath)!, "helper-result.json");
            File.WriteAllText(outPath, JsonSerializer.Serialize(result, UpdateJson.Manifest));
            return result.Phase == "installed" ? 0 : 2;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine(ex.Message);
            return 1;
        }
    }

    /// <summary>Owner hook: dispatch <c>--qa-old-app-shutdown &lt;plan.json&gt;</c> — simulates graceful old fixture process.</summary>
    public static int RunQaOldAppShutdown(string planPath)
    {
        try
        {
            var plan = JsonSerializer.Deserialize<UpdateInstallPlan>(File.ReadAllText(planPath), UpdateJson.Identity)!;
            var identity = SharedConfig.Load().Identity;
            plan.Pid = Environment.ProcessId;
            var receipt = new ShutdownReceipt
            {
                Nonce = plan.Nonce,
                At = DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
                DataRoot = plan.CandidateDataRoot,
                AppId = identity.AppId,
                Owner = Environment.UserName,
                Pid = plan.Pid,
                StartedAt = plan.ShutdownStartedAt
            };
            AtomicWrite.WriteText(plan.Shutdown, JsonSerializer.Serialize(receipt, UpdateJson.Manifest) + "\n");
            AtomicWrite.WriteText(planPath, JsonSerializer.Serialize(plan, UpdateJson.Manifest) + "\n");
            return 0;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine(ex.Message);
            return 1;
        }
    }

    /// <summary>Owner hook: dispatch <c>--qa-new-app-ready &lt;plan.json&gt;</c> — new fixture writes ready marker only.</summary>
    public static int RunQaNewAppReady(string planPath)
    {
        try
        {
            var plan = JsonSerializer.Deserialize<UpdateInstallPlan>(File.ReadAllText(planPath), UpdateJson.Identity)!;
            var identity = SharedConfig.Load().Identity;
            UpdateReadyMarkerWriter.Write(plan.ReadyMarker, plan.Nonce, plan.Version, plan.CandidateDataRoot, identity.AppId);
            var marker = Path.Combine(plan.Target, "fixture-data.txt");
            if (!File.Exists(marker)) File.WriteAllText(marker, "preserved\n");
            return 0;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine(ex.Message);
            return 1;
        }
    }

    /// <summary>Harness: spawn helper outside target with full dependency closure already copied.</summary>
    public static int SpawnHelperProcess(string helperExe, string planPath, out Process? process)
    {
        process = Process.Start(new ProcessStartInfo
        {
            FileName = helperExe,
            Arguments = $"--update-helper \"{planPath}\"",
            UseShellExecute = false
        });
        return process == null ? 1 : 0;
    }
}