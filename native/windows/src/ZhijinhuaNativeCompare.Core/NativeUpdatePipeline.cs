using System.IO.Compression;
using System.Net;
using System.Reflection.PortableExecutable;
using System.Text;
using System.Security.Cryptography;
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
    private const long MaxZipUncompressed = 256 * 1024 * 1024;

    public static HttpClient CreateProductionDownloadClient() =>
        new(new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false })
        {
            Timeout = TimeSpan.FromMinutes(10)
        };

    public static async Task<string> DownloadToStagedFileAsync(
        UpdateManifest manifest,
        string destPath,
        CancellationToken token,
        UpdateQaDownloadOrigin? qaOrigin = null,
        string? preferredHost = null)
    {
        var url = manifest.Urls.FirstOrDefault(candidate => preferredHost == null ||
            Uri.TryCreate(candidate, UriKind.Absolute, out var address) && address.Host == preferredHost)
            ?? throw new InvalidOperationException("所选来源没有可用的下载地址");
        if (qaOrigin == null)
        {
            if (!UpdateVerifier.IsApprovedProductionHttpsUrl(url))
                throw new InvalidOperationException("运行时禁止该下载源");
        }
        else if (!qaOrigin.Allows(url))
        {
            throw new InvalidOperationException("QA 下载源不匹配");
        }

        Directory.CreateDirectory(Path.GetDirectoryName(destPath)!);
        if (File.Exists(destPath)) throw new IOException("下载目标必须是新文件");
        await using var dest = new FileStream(destPath, FileMode.CreateNew, FileAccess.Write, FileShare.None);

        using var http = CreateProductionDownloadClient();
        using var response = await GetPackageResponseAsync(http, new Uri(url), token);
        response.EnsureSuccessStatusCode();
        if (response.Content.Headers.ContentLength is long len && len != manifest.Size)
            throw new InvalidOperationException("Content-Length 不匹配");
        await using var body = await response.Content.ReadAsStreamAsync(token);
        using var sha = SHA256.Create();
        var buffer = new byte[81920];
        long total = 0;
        int read;
        while ((read = await body.ReadAsync(buffer, token)) > 0)
        {
            total += read;
            if (total != manifest.Size && total > manifest.Size)
                throw new InvalidOperationException("下载超出声明大小");
            sha.TransformBlock(buffer, 0, read, null, 0);
            await dest.WriteAsync(buffer.AsMemory(0, read), token);
        }
        sha.TransformFinalBlock(Array.Empty<byte>(), 0, 0);
        if (total != manifest.Size) throw new InvalidOperationException("下载大小不匹配");
        var hash = Convert.ToHexString(sha.Hash!).ToLowerInvariant();
        if (!hash.Equals(manifest.Sha256, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("SHA256 不匹配");
        return destPath;
    }

    private static async Task<HttpResponseMessage> GetPackageResponseAsync(HttpClient http, Uri original, CancellationToken token)
    {
        var next = original;
        for (var redirects = 0; redirects <= 5; redirects++)
        {
            using var request = new HttpRequestMessage(HttpMethod.Get, next);
            var response = await http.SendAsync(request, HttpCompletionOption.ResponseHeadersRead, token);
            if ((int)response.StatusCode is < 300 or >= 400) return response;
            var location = response.Headers.Location;
            response.Dispose();
            if (location == null || original.Host != "github.com") break;
            next = new Uri(next, location);
            if (next.Scheme != "https" || !next.IsDefaultPort || next.UserInfo.Length != 0 || next.Fragment.Length != 0 ||
                next.Host is not ("release-assets.githubusercontent.com" or "objects.githubusercontent.com")) break;
        }
        throw new InvalidOperationException("更新包重定向无效");
    }

    public static async Task<string> DownloadForManualInstallAsync(
        SignedUpdateEnvelope envelope, string source, DataPaths paths, AppIdentity identity, CancellationToken token)
    {
        if (!UpdateVerifier.FeedPublished()) throw new InvalidOperationException("原生更新尚未发布");
        var manifest = UpdateVerifier.Verify(envelope, identity.AppId, "win32", "x64");
        if (!UpdateVersionOrdering.IsNewer(manifest.Version, identity.Version))
            throw new InvalidOperationException("更新版本不再高于当前版本");
        var root = Path.Combine(paths.Root, ".native-update-work-" + Guid.NewGuid().ToString("N"));
        var archive = Path.Combine(root, "native-update.zip");
        await DownloadToStagedFileAsync(manifest, archive, token,
            preferredHost: source == "github" ? "github.com" : "soft.jiunai.tech");
        var application = ExtractAndValidateArchive(archive, root);
        var package = JsonSerializer.Deserialize<AppIdentity>(
            File.ReadAllText(Path.Combine(application, "app-identity.json")), UpdateJson.Identity);
        if (package == null || package.AppId != identity.AppId || package.BundleId != identity.BundleId || package.Version != manifest.Version)
            throw new InvalidOperationException("更新包身份不匹配");
        return archive;
    }

    public static string ExtractAndValidateArchive(string zipPath, string ownedStageRoot)
    {
        Directory.CreateDirectory(ownedStageRoot);
        var stage = Path.Combine(ownedStageRoot, "payload-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(stage);
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        long uncompressed = 0;
        using (var zip = ZipFile.OpenRead(zipPath))
        {
            if (zip.Entries.Count is 0 or > 5000)
                throw new InvalidOperationException("压缩包目录条目数无效");
            foreach (var entry in zip.Entries)
            {
                var name = entry.FullName;
                var directory = name.EndsWith('/');
                var segments = name.TrimEnd('/').Split('/');
                if (segments.Any(segment => segment.Length == 0 || segment is "." or ".." || segment.EndsWith('.') || segment.EndsWith(' ') ||
                    segment.IndexOfAny(Path.GetInvalidFileNameChars()) >= 0))
                    throw new InvalidOperationException("压缩路径非法");

                var unixType = (entry.ExternalAttributes >> 16) & 0xf000;
                if (unixType is not (0 or 0x8000 or 0x4000) ||
                    (entry.ExternalAttributes & (int)FileAttributes.ReparsePoint) != 0)
                    throw new InvalidOperationException("压缩包包含链接或特殊文件");
                var canonical = string.Join('/', segments).Normalize(NormalizationForm.FormC);
                if (!seen.Add(canonical)) throw new InvalidOperationException("压缩路径重复");
                if (entry.Length < 0 || entry.Length > MaxZipUncompressed - uncompressed)
                    throw new InvalidOperationException("解压大小超过限制");
                uncompressed += entry.Length;

                var dest = Path.GetFullPath(Path.Combine(stage, canonical));
                if (!dest.StartsWith(stage + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
                    throw new InvalidOperationException("压缩路径越界");
                if (directory) {
                    if (entry.Length != 0) throw new InvalidOperationException("目录含有文件数据");
                    Directory.CreateDirectory(dest);
                } else {
                    Directory.CreateDirectory(Path.GetDirectoryName(dest)!);
                    entry.ExtractToFile(dest, overwrite: false);
                }
            }
        }
        var appDir = FindSingleAppPayload(stage);
        VerifyPayloadPeAndIdentity(appDir);
        return appDir;
    }

    private static string FindSingleAppPayload(string stage)
    {
        var identityFiles = Directory.GetFiles(stage, "app-identity.json", SearchOption.AllDirectories);
        if (identityFiles.Length != 1) throw new InvalidOperationException("包内身份文件数量无效");
        return Path.GetDirectoryName(identityFiles[0])!;
    }

    public static void VerifyPayloadPeAndIdentity(string appDir)
    {
        var identityPath = Path.Combine(appDir, "app-identity.json");
        var id = JsonSerializer.Deserialize<AppIdentity>(File.ReadAllText(identityPath), UpdateJson.Identity)
            ?? throw new InvalidOperationException("身份 JSON 无效");
        if (id.AppId.Contains("electron", StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("拒绝 Electron 身份");
        var exe = Path.Combine(appDir, UpdateNativeInstaller.ApplicationExecutable);
        if (!File.Exists(exe)) throw new InvalidOperationException("缺少可执行文件");
        ValidatePeHeader(exe);
    }

    private static void ValidatePeHeader(string exePath)
    {
        using var file = new FileStream(exePath, FileMode.Open, FileAccess.Read, FileShare.Read);
        using var pe = new PEReader(file);
        if (pe.PEHeaders.CoffHeader.Machine != Machine.Amd64 || pe.PEHeaders.PEHeader?.Magic != PEMagic.PE32Plus)
            throw new InvalidOperationException("更新包必须包含 Windows x64 可执行文件");
    }

    public static UpdateInstallPlan BuildPlan(
        AppIdentity identity,
        string targetDir,
        string incomingDir,
        string backupDir,
        string quarantineRoot,
        string helperPath,
        string readyMarker,
        string lockPath,
        string candidateDataRoot,
        UpdateShutdownHandshake handshake,
        string expectedFingerprint,
        string? resultPath = null)
    {
        UpdatePlanPathGuard.ValidatePlan(
            identity,
            targetDir,
            incomingDir,
            backupDir,
            quarantineRoot,
            candidateDataRoot,
            helperPath);
        return new UpdateInstallPlan
        {
            Target = targetDir,
            Incoming = incomingDir,
            Backup = backupDir,
            QuarantineRoot = quarantineRoot,
            HelperPath = helperPath,
            ReadyMarker = readyMarker,
            LockPath = lockPath,
            CandidateDataRoot = candidateDataRoot,
            OldVersion = identity.Version,
            Version = JsonSerializer.Deserialize<AppIdentity>(File.ReadAllText(Path.Combine(incomingDir, "app-identity.json")), UpdateJson.Identity)!.Version,
            ExpectedIncomingFingerprint = UpdateNativeInstaller.FingerprintTargetDirectory(incomingDir),
            ExpectedFingerprint = expectedFingerprint,
            Pid = handshake.Pid,
            ShutdownStartedAt = handshake.StartedAt,
            Shutdown = handshake.ReceiptPath,
            Nonce = handshake.Nonce,
            Result = resultPath,
            AppId = identity.AppId,
            BundleId = identity.BundleId
        };
    }
}

public static class UpdatePlanPathGuard
{
    public static void ValidateQaPaths(UpdateInstallPlan plan, AppIdentity identity)
    {
        var root = Path.GetFullPath(plan.CandidateDataRoot);
        var marker = Path.Combine(root, "OWNED.marker");
        _ = new DataPaths(root, identity);
        PrivatePath.RequireOwned(marker);
        if (!Path.GetFileName(root).StartsWith("native-updater-qa-", StringComparison.Ordinal) || File.ReadAllText(marker) != plan.Nonce)
            throw new InvalidOperationException("不属于当前合成更新");
        ValidatePlan(identity, plan.Target, plan.Incoming, plan.Backup, plan.QuarantineRoot, root, plan.HelperPath);
        foreach (var relative in new[] { plan.Target, plan.Incoming, plan.HelperPath })
            for (var path = Path.GetFullPath(relative); Under(path, root); path = Path.GetDirectoryName(path)!)
                if ((File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0)
                    throw new InvalidOperationException("更新路径不能经过重解析点");
    }

    public static void ValidatePlan(
        AppIdentity identity,
        string targetDir,
        string incomingDir,
        string backupDir,
        string quarantineRoot,
        string candidateDataRoot,
        string helperPath)
    {
        var target = Path.GetFullPath(targetDir);
        var incoming = Path.GetFullPath(incomingDir);
        var backup = Path.GetFullPath(backupDir);
        var quarantine = Path.GetFullPath(quarantineRoot);
        var dataRoot = Path.GetFullPath(candidateDataRoot);
        if (target.Contains(identity.ElectronDataDirName, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("目标不能位于 Electron 路径");
        var owned = Path.Combine(dataRoot, "OWNED.marker");
        var manifest = Path.Combine(dataRoot, "ownership-manifest.json");
        var qa = File.Exists(owned) && File.Exists(manifest);
        if (qa)
        {
            if (!Under(target, dataRoot) || !Under(incoming, dataRoot) || !Under(quarantine, dataRoot)) throw new InvalidOperationException("QA 目标不在 owned root");
            if (!Under(backup, quarantine)) throw new InvalidOperationException("QA backup 路径无效");
        }
        else
        {
            var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
            var allowed = Path.Combine(local, identity.DataDirName, "install");
            if (!Under(target, allowed))
                throw new InvalidOperationException("生产目标路径越界");
        }
        if (Under(Path.GetFullPath(helperPath), target))
            throw new InvalidOperationException("helper 不能在 target 内");
        if (!Directory.Exists(incoming)) throw new InvalidOperationException("incoming 不存在");
        if (new[] { target, incoming, backup, quarantine }.Distinct(StringComparer.OrdinalIgnoreCase).Count() != 4)
            throw new InvalidOperationException("更新各路径不得重叠");
        if (qa && !Under(Path.GetFullPath(helperPath), dataRoot))
            throw new InvalidOperationException("QA helper 目录越界");
    }
    private static bool Under(string child, string parent) =>
        child.StartsWith(parent.TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase);
}
