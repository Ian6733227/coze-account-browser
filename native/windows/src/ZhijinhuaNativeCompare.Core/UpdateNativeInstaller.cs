using System.Diagnostics;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Zhijinhua.NativeCompare.Core;

public sealed class UpdateInstallPlan
{
    public string Target { get; set; } = "";
    public string Incoming { get; set; } = "";
    public string Backup { get; set; } = "";
    public string QuarantineRoot { get; set; } = "";
    public string HelperPath { get; set; } = "";
    public string ReadyMarker { get; set; } = "";
    public string LockPath { get; set; } = "";
    public string CandidateDataRoot { get; set; } = "";
    public string OldVersion { get; set; } = "";
    public string Version { get; set; } = "";
    public string ExpectedFingerprint { get; set; } = "";
    public int Pid { get; set; }
    public long ShutdownStartedAt { get; set; }
    public string Shutdown { get; set; } = "";
    public string Nonce { get; set; } = "";
    public string? Result { get; set; }
    public List<string>? RelaunchArgs { get; set; }
    public string? AppId { get; set; }
    public string? BundleId { get; set; }
    public string? RelaunchExecutable { get; set; }
    public bool QaFixture { get; set; }
}

public sealed class UpdateExecuteResult
{
    public string Phase { get; set; } = "";
    public string Version { get; set; } = "";
    public string Backup { get; set; } = "";
    public string? Rollback { get; set; }
}

public static class UpdateNativeInstaller
{
    public static string FingerprintTargetDirectory(string appDir)
    {
        var identityPath = Path.Combine(appDir, "app-identity.json");
        var identity = JsonSerializer.Deserialize<AppIdentity>(File.ReadAllText(identityPath), UpdateJson.Identity)
            ?? throw new InvalidOperationException("身份无效");
        var exe = Directory.GetFiles(appDir, "*.exe", SearchOption.TopDirectoryOnly).Single();
        var exeHash = SHA256.HashData(File.ReadAllBytes(exe));
        var manifestHash = SHA256.HashData(File.ReadAllBytes(identityPath));
        var attrs = new FileInfo(appDir).Attributes;
        var payload = new
        {
            path = Path.GetFullPath(appDir),
            identity.AppId,
            identity.BundleId,
            identity.Version,
            exeSha256 = Convert.ToHexString(exeHash).ToLowerInvariant(),
            identitySha256 = Convert.ToHexString(manifestHash).ToLowerInvariant(),
            attrs
        };
        return Convert.ToBase64String(SHA256.HashData(Encoding.UTF8.GetBytes(JsonSerializer.Serialize(payload, UpdateJson.Manifest))));
    }

    public static void WaitForShutdown(UpdateInstallPlan plan, AppIdentity identity)
    {
        var deadline = DateTime.UtcNow.AddSeconds(90);
        while (DateTime.UtcNow < deadline)
        {
            if (ProcessExitConfirmed(plan.Pid, plan.ShutdownStartedAt)) break;
            Thread.Sleep(200);
        }
        if (!ProcessExitConfirmed(plan.Pid, plan.ShutdownStartedAt))
            throw new InvalidOperationException("等待旧进程退出超时");
        var receipt = ShutdownReceiptValidator.ReadRequired(plan.Shutdown);
        ShutdownReceiptValidator.ValidateForPlan(receipt, plan, identity);
    }

    private static bool ProcessExitConfirmed(int pid, long expectedStartedAtUnix)
    {
        if (pid <= 0) return true;
        try
        {
            var proc = Process.GetProcessById(pid);
            if (proc.HasExited) return true;
            try
            {
                var start = proc.StartTime.ToUniversalTime();
                var expected = DateTimeOffset.FromUnixTimeSeconds(expectedStartedAtUnix).UtcDateTime;
                if (Math.Abs((start - expected).TotalSeconds) > 5)
                    throw new InvalidOperationException("PID 复用疑似");
            }
            catch (InvalidOperationException) { throw; }
            catch { /* access denied — not treated as exited */ }
            return false;
        }
        catch (ArgumentException)
        {
            return true;
        }
    }

    public static UpdateExecuteResult ExecuteOutsideHelper(UpdateInstallPlan plan, AppIdentity identity)
    {
        if (!string.IsNullOrEmpty(plan.AppId) && plan.AppId != identity.AppId)
            throw new InvalidOperationException("plan appId 不匹配");
        plan.Version = JsonSerializer.Deserialize<AppIdentity>(
            File.ReadAllText(Path.Combine(plan.Incoming, "app-identity.json")), UpdateJson.Identity)!.Version;
        UpdatePlanPathGuard.ValidatePlan(
            identity, plan.Target, plan.Incoming, plan.Backup, plan.QuarantineRoot,
            plan.CandidateDataRoot, plan.HelperPath);
        if (!File.Exists(plan.HelperPath))
            throw new InvalidOperationException("helper 未复制到 target 外");
        Directory.CreateDirectory(Path.GetDirectoryName(plan.LockPath)!);
        using var lockStream = new FileStream(plan.LockPath, FileMode.CreateNew, FileAccess.Write, FileShare.None);
        try
        {
            WaitForShutdown(plan, identity);
            var current = FingerprintTargetDirectory(plan.Target);
            if (!string.Equals(current, plan.ExpectedFingerprint, StringComparison.Ordinal))
                throw new InvalidOperationException("CAS 指纹不匹配");
            if (File.Exists(plan.Backup))
                throw new InvalidOperationException("backup 已存在");
            Directory.CreateDirectory(plan.QuarantineRoot);
            var moved = false;
            try
            {
                if (Directory.Exists(plan.Target))
                {
                    Directory.Move(plan.Target, plan.Backup);
                    moved = true;
                }
                Directory.Move(plan.Incoming, plan.Target);
                var relaunch = Path.Combine(plan.Target, FindMainExe(plan.Target));
                var args = plan.QaFixture
                    ? $"--qa-new-app-ready \"{WriteQaNewAppPlan(plan)}\""
                    : (plan.RelaunchArgs != null ? string.Join(' ', plan.RelaunchArgs) : "");
                var relaunchProc = Process.Start(new ProcessStartInfo
                {
                    FileName = relaunch,
                    Arguments = args,
                    UseShellExecute = false
                }) ?? throw new InvalidOperationException("无法启动新应用");
                WaitForReadyMarker(plan, identity, TimeSpan.FromSeconds(45));
                return new UpdateExecuteResult { Phase = "installed", Version = plan.Version, Backup = plan.Backup };
            }
            catch (Exception ex)
            {
                var rollback = RollbackAfterFailure(plan, moved, ex.Message);
                return new UpdateExecuteResult { Phase = "rolled_back", Version = plan.OldVersion, Backup = plan.Backup, Rollback = rollback };
            }
        }
        finally
        {
            lockStream.Close();
            File.Delete(plan.LockPath);
        }
    }

    private static string RollbackAfterFailure(UpdateInstallPlan plan, bool moved, string reason)
    {
        var quarantine = Path.Combine(plan.QuarantineRoot, "failed-" + Guid.NewGuid().ToString("N"));
        try
        {
            if (Directory.Exists(plan.Target))
            {
                Directory.Move(plan.Target, quarantine);
            }
            if (moved && Directory.Exists(plan.Backup))
            {
                Directory.Move(plan.Backup, plan.Target);
            }
            var oldExe = plan.RelaunchExecutable != null
                ? Path.Combine(plan.Target, Path.GetFileName(plan.RelaunchExecutable))
                : Path.Combine(plan.Target, FindMainExe(plan.Target));
            if (File.Exists(oldExe))
            {
                Process.Start(new ProcessStartInfo
                {
                    FileName = oldExe,
                    Arguments = plan.RelaunchArgs != null ? string.Join(' ', plan.RelaunchArgs) : "",
                    UseShellExecute = false
                });
            }
            return reason;
        }
        catch (Exception ex)
        {
            throw new InvalidOperationException("回退失败: " + ex.Message, ex);
        }
    }

    private static void WaitForReadyMarker(UpdateInstallPlan plan, AppIdentity identity, TimeSpan timeout)
    {
        var deadline = DateTime.UtcNow.Add(timeout);
        while (DateTime.UtcNow < deadline)
        {
            if (File.Exists(plan.ReadyMarker))
            {
                var marker = JsonSerializer.Deserialize<UpdateReadyMarker>(File.ReadAllText(plan.ReadyMarker), UpdateJson.Manifest)
                    ?? throw new InvalidOperationException("ready 标记无效");
                if (marker.Nonce != plan.Nonce) throw new InvalidOperationException("ready nonce 不匹配");
                if (marker.AppId != identity.AppId) throw new InvalidOperationException("ready appId 不匹配");
                if (marker.Version != plan.Version) throw new InvalidOperationException("ready version 不匹配");
                return;
            }
            Thread.Sleep(200);
        }
        throw new TimeoutException("新应用 ready 标记超时");
    }

    private static string FindMainExe(string appDir) =>
        Directory.GetFiles(appDir, "*.exe", SearchOption.TopDirectoryOnly).Single();

    private static string WriteQaNewAppPlan(UpdateInstallPlan plan)
    {
        var qaPlanPath = Path.Combine(plan.QuarantineRoot, "qa-new-app-plan.json");
        AtomicWrite.WriteText(qaPlanPath, JsonSerializer.Serialize(plan, UpdateJson.Manifest));
        return qaPlanPath;
    }

    public static void CopyHelperOutsideTarget(string publishedAppExe, string helperDestDir)
    {
        Directory.CreateDirectory(helperDestDir);
        var name = Path.GetFileName(publishedAppExe);
        var dest = Path.Combine(helperDestDir, name);
        File.Copy(publishedAppExe, dest, overwrite: true);
        var srcDir = Path.GetDirectoryName(publishedAppExe)!;
        foreach (var dll in Directory.GetFiles(srcDir, "*.dll"))
        {
            var t = Path.Combine(helperDestDir, Path.GetFileName(dll));
            if (!File.Exists(t)) File.Copy(dll, t);
        }
        if (File.Exists(Path.Combine(srcDir, $"{name}.deps.json")))
            File.Copy(Path.Combine(srcDir, $"{name}.deps.json"), Path.Combine(helperDestDir, $"{name}.deps.json"), true);
        if (File.Exists(Path.Combine(srcDir, $"{name}.runtimeconfig.json")))
            File.Copy(Path.Combine(srcDir, $"{name}.runtimeconfig.json"), Path.Combine(helperDestDir, $"{name}.runtimeconfig.json"), true);
    }
}