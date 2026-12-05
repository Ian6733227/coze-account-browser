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
    public string? ExpectedIncomingFingerprint { get; set; }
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
        var exe = Path.Combine(appDir, FindMainExe(appDir));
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
        if (plan.AppId != identity.AppId || plan.Pid <= 0 || plan.ShutdownStartedAt <= 0)
            throw new InvalidOperationException("更新计划身份或退出收据无效");
        if (!Version.TryParse(plan.Version, out var version) || !Version.TryParse(plan.OldVersion, out var old) || version <= old)
            throw new InvalidOperationException("更新版本必须高于已安装版本");
        UpdatePlanPathGuard.ValidatePlan(
            identity, plan.Target, plan.Incoming, plan.Backup, plan.QuarantineRoot,
            plan.CandidateDataRoot, plan.HelperPath);
        if (!File.Exists(plan.HelperPath) ||
            !string.Equals(Path.GetFullPath(plan.HelperPath), Environment.ProcessPath, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("helper 须从计划指定的独立目录启动");
        var root = Path.GetFullPath(plan.CandidateDataRoot);
        foreach (var path in new[] { plan.ReadyMarker, plan.Shutdown, plan.LockPath, plan.Result! }) {
            if (string.IsNullOrWhiteSpace(path) || !Path.GetFullPath(path).StartsWith(root + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
                throw new InvalidOperationException("更新收据路径越界");
        }
        if (File.Exists(plan.ReadyMarker) || File.Exists(plan.Result))
            throw new InvalidOperationException("更新运行必须使用新的收据路径");
        Directory.CreateDirectory(Path.GetDirectoryName(plan.LockPath)!);
        using var lockStream = new FileStream(plan.LockPath, FileMode.CreateNew, FileAccess.Write, FileShare.None);
        try
        {
            WaitForShutdown(plan, identity);
            var current = FingerprintTargetDirectory(plan.Target);
            if (!string.Equals(current, plan.ExpectedFingerprint, StringComparison.Ordinal))
                throw new InvalidOperationException("CAS 指纹不匹配");
            if (File.Exists(plan.Backup) || Directory.Exists(plan.Backup))
                throw new InvalidOperationException("backup 已存在");
            if (FingerprintTargetDirectory(plan.Incoming) != plan.ExpectedIncomingFingerprint)
                throw new InvalidOperationException("入包指纹变化");
            ValidatePayloadIdentity(plan.Target, identity, plan.OldVersion, plan.QaFixture);
            ValidatePayloadIdentity(plan.Incoming, identity, plan.Version, plan.QaFixture);
            Directory.CreateDirectory(plan.QuarantineRoot);
            var moved = false;
            Process? relaunchProc = null;
            try
            {
                if (Directory.Exists(plan.Target))
                {
                    Directory.Move(plan.Target, plan.Backup);
                    moved = true;
                }
                Directory.Move(plan.Incoming, plan.Target);
                var relaunch = Path.Combine(plan.Target, FindMainExe(plan.Target));
                var info = new ProcessStartInfo(relaunch) { UseShellExecute = false };
                var args = plan.QaFixture ? new[] { "--qa-new-app-ready", WriteQaNewAppPlan(plan) } : plan.RelaunchArgs?.ToArray() ?? Array.Empty<string>();
                foreach (var argument in args) info.ArgumentList.Add(argument);
                relaunchProc = Process.Start(info) ?? throw new InvalidOperationException("无法启动新应用");
                WaitForReadyMarker(plan, identity, relaunchProc, TimeSpan.FromSeconds(45));
                return new UpdateExecuteResult { Phase = "installed", Version = plan.Version, Backup = plan.Backup };
            }
            catch (Exception ex)
            {
                if (relaunchProc != null) StopUnreadyChild(relaunchProc);
                var rollback = RollbackAfterFailure(plan, moved, ex.Message);
                return new UpdateExecuteResult { Phase = "rolled_back", Version = plan.OldVersion, Backup = plan.Backup, Rollback = rollback };
            }
            finally { relaunchProc?.Dispose(); }
        }
        finally
        {
            lockStream.Close();
            File.Delete(plan.LockPath);
        }
    }

    private static void StopUnreadyChild(Process child)
    {
        try
        {
            if (!child.HasExited) child.Kill();
        }
        catch (InvalidOperationException) when (child.HasExited)
        {
            // The same child exited while the helper was stopping it.
        }
        if (!child.WaitForExit(5000))
            throw new InvalidOperationException("新程序未退出。已保留当前程序和回退备份，尚未换回旧版本。");
    }

    private static string RollbackAfterFailure(UpdateInstallPlan plan, bool moved, string reason)
    {
        var quarantine = Path.Combine(plan.QuarantineRoot, "failed-" + Guid.NewGuid().ToString("N"));
        try
        {
            if (!moved) return reason;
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
            if (!File.Exists(oldExe)) throw new FileNotFoundException("回退应用可执行文件缺失");
            var info = new ProcessStartInfo(oldExe) { UseShellExecute = false };
            var args = plan.QaFixture ? new[] { "--qa-rollback-launch", WriteQaNewAppPlan(plan) } : plan.RelaunchArgs?.ToArray() ?? Array.Empty<string>();
            foreach (var argument in args) info.ArgumentList.Add(argument);
            using var child = Process.Start(info) ?? throw new InvalidOperationException("无法重开回退应用");
            if (plan.QaFixture && (!child.WaitForExit(10000) || child.ExitCode != 0))
                throw new InvalidOperationException("回退版本运行确认失败");
            return reason;
        }
        catch (Exception ex)
        {
            throw new InvalidOperationException("回退失败: " + ex.Message, ex);
        }
    }

    private static void WaitForReadyMarker(UpdateInstallPlan plan, AppIdentity identity, Process child, TimeSpan timeout)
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
                if (!string.Equals(marker.DataRoot, plan.CandidateDataRoot, StringComparison.OrdinalIgnoreCase)) throw new InvalidOperationException("ready 资料目录不匹配");
                return;
            }
            if (child.HasExited) throw new InvalidOperationException("新应用在就绪前退出");
            Thread.Sleep(200);
        }
        throw new TimeoutException("新应用 ready 标记超时");
    }

    private static void ValidatePayloadIdentity(string path, AppIdentity identity, string version, bool qa)
    {
        NativeUpdatePipeline.VerifyPayloadPeAndIdentity(path);
        var metadata = JsonSerializer.Deserialize<AppIdentity>(File.ReadAllText(Path.Combine(path, "app-identity.json")), UpdateJson.Identity)!;
        var bundle = qa ? identity.BundleId + ".qa.fixture" : identity.BundleId;
        if (metadata.AppId != identity.AppId || metadata.BundleId != bundle || metadata.Version != version)
            throw new InvalidOperationException("更新包含不同应用或版本");
    }

    public const string ApplicationExecutable = "智进化AI聚合工作台-原生对照版.exe";
    private static string FindMainExe(string appDir)
    {
        if (!File.Exists(Path.Combine(appDir, ApplicationExecutable)))
            throw new FileNotFoundException("缺少原生应用可执行文件");
        return ApplicationExecutable;
    }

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
