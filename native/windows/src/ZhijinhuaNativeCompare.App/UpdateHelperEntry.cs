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
            PrivatePath.RequireOwned(planPath);
            var plan = JsonSerializer.Deserialize<UpdateInstallPlan>(File.ReadAllText(planPath), UpdateJson.Identity)!;
            var identity = SharedConfig.Load().Identity;
            if (plan.QaFixture) UpdatePlanPathGuard.ValidateQaPaths(plan, identity);
            else if (!UpdateVerifier.FeedPublished()) throw new InvalidOperationException("原生更新通道尚未启用");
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

    internal static int RunQa(string command, string planPath)
    {
        try {
            PrivatePath.RequireOwned(planPath);
            var plan = JsonSerializer.Deserialize<UpdateInstallPlan>(File.ReadAllText(planPath), UpdateJson.Identity)!;
            var identity = SharedConfig.Load().Identity;
            var root = Path.GetFullPath(plan.CandidateDataRoot);
            var owned = Path.Combine(root, "OWNED.marker");
            PrivatePath.RequireOwned(root);
            PrivatePath.RequireOwned(owned);
            if (!plan.QaFixture || !Path.GetFileName(root).StartsWith("native-updater-qa-", StringComparison.Ordinal) ||
                !Path.GetFullPath(planPath).StartsWith(root + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase) ||
                File.ReadAllText(owned) != plan.Nonce)
                throw new InvalidOperationException("合成更新目录不匹配");
            var local = Path.GetDirectoryName(Environment.ProcessPath)!;
            if (!string.Equals(local, Path.GetFullPath(plan.Target), StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("应从隔离测试目标启动");
            var metadata = JsonSerializer.Deserialize<AppIdentity>(File.ReadAllText(Path.Combine(local, "app-identity.json")), UpdateJson.Identity)!;
            if (metadata.AppId != identity.AppId || metadata.BundleId != identity.BundleId + ".qa.fixture")
                throw new InvalidOperationException("不是合成程序");
            var persisted = Path.Combine(root, "persistence.txt");
            if (!File.Exists(persisted) || File.ReadAllText(persisted) != plan.Nonce)
                throw new InvalidOperationException("资料未保留");
            switch (command) {
            case "--qa-old-app-shutdown":
                if (metadata.Version != plan.OldVersion || plan.Shutdown != Path.Combine(root, "shutdown-receipt.json"))
                    throw new InvalidOperationException("旧版本或收据路径不匹配");
                using (var process = Process.GetCurrentProcess()) {
                    plan.Pid = process.Id;
                    plan.ShutdownStartedAt = new DateTimeOffset(process.StartTime.ToUniversalTime()).ToUnixTimeSeconds();
                }
                UpdatePlanPathGuard.ValidateQaPaths(plan, identity);
                plan.ExpectedFingerprint = UpdateNativeInstaller.FingerprintTargetDirectory(plan.Target);
                plan.ExpectedIncomingFingerprint = UpdateNativeInstaller.FingerprintTargetDirectory(plan.Incoming);
                ShutdownReceiptWriter.Write(new DataPaths(root, identity), plan.Nonce, plan.ShutdownStartedAt);
                AtomicWrite.WriteText(planPath, JsonSerializer.Serialize(plan, UpdateJson.Manifest));
                break;
            case "--qa-new-app-ready":
                if (metadata.Version != plan.Version || File.Exists(Path.Combine(root, "refuse-ready.marker"))) return 2;
                if (plan.ReadyMarker != Path.Combine(root, "update-ready.json")) return 3;
                UpdateReadyMarkerWriter.Write(plan.ReadyMarker, plan.Nonce, metadata.Version, root, identity.AppId);
                break;
            case "--qa-rollback-launch":
                if (metadata.Version != plan.OldVersion) return 4;
                AtomicWrite.WriteText(Path.Combine(root, "rollback-launch.txt"), metadata.Version);
                break;
            default:
                return 2;
            }
            return 0;
        }
        catch (Exception error) {
            Console.Error.WriteLine(error.Message);
            return 1;
        }
    }
}
