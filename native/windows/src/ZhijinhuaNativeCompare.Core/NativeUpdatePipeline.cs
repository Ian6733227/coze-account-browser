using System.Net.Http.Headers;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;

namespace Zhijinhua.NativeCompare.Core;

public sealed class UpdateShutdownHandshake
{
    public string Nonce { get; set; } = "";
    public string Owner { get; set; } = "";
    public int Pid { get; set; }
    public long StartedAt { get; set; }
    public string ReceiptPath { get; set; } = "";
}

public static class NativeUpdatePipeline
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromMinutes(5) };

    public static async Task<string> DownloadToStagedFileAsync(UpdateManifest manifest, string allowedHost, string destPath, CancellationToken token)
    {
        var url = manifest.Urls.FirstOrDefault(u => Uri.TryCreate(u, UriKind.Absolute, out var x) &&
            string.Equals(x.Host, allowedHost, StringComparison.OrdinalIgnoreCase) && x.Scheme == "http")
            ?? throw new InvalidOperationException("更新 URL 不在允许列表。");
        using var resp = await Http.GetAsync(url, HttpCompletionOption.ResponseHeadersRead, token);
        if ((int)resp.StatusCode is >= 300 and < 400)
            throw new InvalidOperationException("更新下载不允许重定向。");
        resp.EnsureSuccessStatusCode();
        if (resp.Content.Headers.ContentLength is long len && len != manifest.Size)
            throw new InvalidOperationException("更新大小不匹配。");
        await using var stream = await resp.Content.ReadAsStreamAsync(token);
        await using var file = File.Create(destPath);
        using var sha = SHA256.Create();
        var buffer = new byte[81920];
        long total = 0;
        int read;
        while ((read = await stream.ReadAsync(buffer, token)) > 0)
        {
            total += read;
            if (total > manifest.Size + 1024) throw new InvalidOperationException("更新大小超出预期。");
            sha.TransformBlock(buffer, 0, read, null, 0);
            await file.WriteAsync(buffer.AsMemory(0, read), token);
        }
        sha.TransformFinalBlock(Array.Empty<byte>(), 0, 0);
        var hash = Convert.ToHexString(sha.Hash!).ToLowerInvariant();
        if (!hash.Equals(manifest.Sha256, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("更新哈希校验失败。");
        return destPath;
    }

    public static void VerifyBundleIdentity(string stagedDir, string expectedAppId, string expectedVersion)
    {
        var identityPath = Path.Combine(stagedDir, "app-identity.json");
        if (!File.Exists(identityPath)) throw new InvalidOperationException("更新包缺少身份文件。");
        var id = JsonSerializer.Deserialize<AppIdentity>(File.ReadAllText(identityPath))!;
        if (id.AppId != expectedAppId || id.Version != expectedVersion)
            throw new InvalidOperationException("更新包身份不匹配。");
    }

    public static FileStream AcquireInstallLock(string lockPath)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(lockPath)!);
        return new FileStream(lockPath, FileMode.OpenOrCreate, FileAccess.ReadWrite, FileShare.None);
    }

    public static UpdateInstallPlan BuildPlan(DataPaths paths, string targetDir, string incomingDir, string backupDir, string version, UpdateShutdownHandshake handshake)
    {
        return new UpdateInstallPlan
        {
            Target = targetDir,
            Incoming = incomingDir,
            Backup = backupDir,
            Version = version,
            Expected = paths.Identity.AppId,
            Pid = handshake.Pid,
            Shutdown = handshake.ReceiptPath,
            Nonce = handshake.Nonce,
            OldVersion = paths.Identity.Version
        };
    }

    public static void InstallUnderLock(UpdateInstallPlan plan, string lockTokenPath, string readyMarker)
    {
        var expected = File.Exists(lockTokenPath) ? File.ReadAllText(lockTokenPath).Trim() : "";
        using (AcquireInstallLock(plan.Target + ".install.lock"))
        {
            if (expected.Length > 0 && File.Exists(lockTokenPath) && File.ReadAllText(lockTokenPath).Trim() != expected)
                throw new InvalidOperationException("安装锁 CAS 校验失败。");
            var result = UpdateNativeInstaller.Install(plan);
            AtomicWrite.WriteText(readyMarker, JsonSerializer.Serialize(result) + "\n");
        }
    }

    public static void RollbackWithErrors(UpdateInstallPlan plan, string errorLog)
    {
        try { UpdateNativeInstaller.Rollback(plan); }
        catch (Exception ex)
        {
            AtomicWrite.WriteText(errorLog, ex.Message + "\n");
            throw;
        }
    }

    public static async Task WaitReadyOrRollbackAsync(string readyMarker, UpdateInstallPlan plan, TimeSpan timeout, string errorLog)
    {
        var deadline = DateTime.UtcNow.Add(timeout);
        while (DateTime.UtcNow < deadline)
        {
            if (File.Exists(readyMarker)) return;
            await Task.Delay(200);
        }
        RollbackWithErrors(plan, errorLog);
        throw new TimeoutException("更新就绪标记超时，已回退。");
    }
}