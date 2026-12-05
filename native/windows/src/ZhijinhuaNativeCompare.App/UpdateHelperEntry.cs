using System.Diagnostics;
using System.IO.Compression;
using System.Security.Cryptography;
using System.Text.Json;
using Zhijinhua.NativeCompare.Core;

namespace Zhijinhua.NativeCompare.App;

internal static class UpdateHelperEntry
{
    internal sealed record RestartFixture(string Root, string PlanPath, UpdateInstallPlan Plan)
    {
        public void LaunchAfterSaving(DataPaths paths)
        {
            AtomicWrite.WriteText(PlanPath, JsonSerializer.Serialize(Plan, UpdateJson.Manifest));
            ShutdownReceiptWriter.Write(paths, Plan.Nonce, Plan.ShutdownStartedAt, updating: true);
            var info = new ProcessStartInfo(Plan.HelperPath) { UseShellExecute = false, CreateNoWindow = true };
            info.ArgumentList.Add("--update-helper");
            info.ArgumentList.Add(PlanPath);
            using var process = Process.Start(info) ?? throw new InvalidOperationException("无法启动独立更新助手");
        }
    }

    internal static RestartFixture ReadRestartFixture(string planPath)
    {
        PrivatePath.RequireOwned(planPath);
        var plan = JsonSerializer.Deserialize<UpdateInstallPlan>(File.ReadAllText(planPath), UpdateJson.Identity)
            ?? throw new InvalidOperationException("合成更新方案无效");
        var root = Path.GetFullPath(plan.CandidateDataRoot);
        var identity = SharedConfig.Load().Identity;
        UpdatePlanPathGuard.ValidateQaPaths(plan, identity);
        var target = Path.GetDirectoryName(Environment.ProcessPath)!;
        var metaPath = Path.Combine(target, "app-identity.json");
        PrivatePath.RequireOwned(metaPath);
        var meta = JsonSerializer.Deserialize<AppIdentity>(File.ReadAllText(metaPath), UpdateJson.Identity)!;
        using var download = JsonDocument.Parse(File.ReadAllText(Path.Combine(root, "download-proof.json")));
        var proof = download.RootElement;
        if (!plan.QaFixture || plan.AppId != identity.AppId || meta.AppId != identity.AppId ||
            meta.BundleId != identity.BundleId + ".qa.fixture" || meta.Version != plan.OldVersion ||
            !string.Equals(target, Path.Combine(root, "target"), StringComparison.OrdinalIgnoreCase) ||
            !string.Equals(plan.Target, target, StringComparison.OrdinalIgnoreCase) ||
            !string.Equals(Path.GetFullPath(planPath), Path.Combine(root, "plan.json"), StringComparison.OrdinalIgnoreCase) ||
            !string.Equals(plan.Shutdown, Path.Combine(root, "update-shutdown-receipt.json"), StringComparison.OrdinalIgnoreCase) ||
            !proof.GetProperty("wrongBytesRejected").GetBoolean() ||
            !string.Equals(plan.Incoming, proof.GetProperty("staged").GetString(), StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("合成更新只允许从已验证的旧窗口与下载包启动");
        using var process = Process.GetCurrentProcess();
        plan.Pid = process.Id;
        plan.ShutdownStartedAt = new DateTimeOffset(process.StartTime.ToUniversalTime()).ToUnixTimeSeconds();
        plan.ExpectedFingerprint = UpdateNativeInstaller.FingerprintTargetDirectory(plan.Target);
        plan.ExpectedIncomingFingerprint = UpdateNativeInstaller.FingerprintTargetDirectory(plan.Incoming);
        return new RestartFixture(root, planPath, plan);
    }

    internal sealed record WindowReadiness(string Root, UpdateInstallPlan Plan)
    {
        public void Record()
        {
            var refuse = File.Exists(Path.Combine(Root, "refuse-ready.marker"));
            if (refuse)
                AtomicWrite.WriteText(Path.Combine(Root, "unready-child.pid"), Environment.ProcessId.ToString());
            AtomicWrite.WriteText(Path.Combine(Root, "native-window-ready.marker"), Environment.ProcessId.ToString());
            UpdateReadyMarkerWriter.Write(Plan.ReadyMarker, refuse ? "invalid-test-nonce" : Plan.Nonce, Plan.Version, Root, Plan.AppId!);
        }
    }

    internal static WindowReadiness ReadWindowPlan(string planPath)
    {
        PrivatePath.RequireOwned(planPath);
        var plan = JsonSerializer.Deserialize<UpdateInstallPlan>(File.ReadAllText(planPath), UpdateJson.Identity)
            ?? throw new InvalidOperationException("合成更新方案无效");
        var root = Path.GetFullPath(plan.CandidateDataRoot);
        var marker = Path.Combine(root, "OWNED.marker");
        PrivatePath.RequireOwned(root);
        PrivatePath.RequireOwned(marker);
        var running = Path.GetDirectoryName(Environment.ProcessPath)!;
        var metadataPath = Path.Combine(running, "app-identity.json");
        PrivatePath.RequireOwned(metadataPath);
        var meta = JsonSerializer.Deserialize<AppIdentity>(File.ReadAllText(metadataPath), UpdateJson.Identity)!;
        var identity = SharedConfig.Load().Identity;
        static bool SamePath(string left, string right) =>
            string.Equals(left, right, StringComparison.OrdinalIgnoreCase);
        if (!plan.QaFixture || !Path.GetFileName(root).StartsWith("native-updater-qa-", StringComparison.Ordinal) ||
            File.ReadAllText(marker) != plan.Nonce || !SamePath(running, Path.Combine(root, "target")) ||
            !SamePath(running, plan.Target) || !SamePath(Path.GetFullPath(planPath), Path.Combine(root, "quarantine", "qa-new-app-plan.json")) ||
            !SamePath(plan.ReadyMarker, Path.Combine(root, "update-ready.json")) ||
            !SamePath(plan.Result ?? "", Path.Combine(root, "helper-result.json")) ||
            plan.AppId != identity.AppId || meta.AppId != identity.AppId ||
            meta.BundleId != identity.BundleId + ".qa.fixture" || meta.Version != plan.Version)
            throw new InvalidOperationException("合成重启身份与目录不匹配");
        return new WindowReadiness(root, plan);
    }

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
            AtomicWrite.WriteText(outPath, JsonSerializer.Serialize(result, UpdateJson.Manifest));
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
            case "--qa-stage-update":
                if (metadata.Version != plan.OldVersion) return 2;
                UpdatePlanPathGuard.ValidateQaPaths(plan, identity);
                ProveArchiveDownloadAsync(plan, identity, root).GetAwaiter().GetResult();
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

    private static async Task ProveArchiveDownloadAsync(UpdateInstallPlan plan, AppIdentity identity, string root)
    {
        var archive = Path.Combine(root, "download.zip");
        ZipFile.CreateFromDirectory(plan.Incoming, archive);
        var digest = FileDigest(archive);
        using var server = new SyntheticFixtureServer(fixtureArchive: archive);
        server.Start();
        var marker = Path.Combine(root, "qa-download.marker");
        AtomicWrite.WriteText(marker, JsonSerializer.Serialize(new { allowedOrigin = server.BaseUrl }));
        var origin = UpdateQaDownloadOrigin.FromOwnedMarker(root) ?? throw new InvalidOperationException("合成下载源未确认");
        var (publicKey, privateKey) = UpdateSyntheticQa.GenerateEphemeralKeyPair();
        UpdateManifest SignedManifest(string hash)
        {
            var manifest = new UpdateManifest
            {
                Schema = 1, AppId = identity.AppId, Platform = "win32", Arch = "x64", Version = plan.Version,
                Size = new FileInfo(archive).Length, Sha256 = hash, Urls = new() { server.BaseUrl + "/payload.zip" }
            };
            var envelope = UpdateSyntheticQa.SignManifest(manifest, privateKey);
            return UpdateSyntheticQa.VerifyLoopbackManifest(envelope, identity, publicKey, origin);
        }

        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(45));
        var stageRoot = Path.Combine(root, "download-stage");
        var rejected = false;
        try
        {
            await NativeUpdatePipeline.DownloadToStagedFileAsync(SignedManifest(new string('0', 64)),
                Path.Combine(stageRoot, "incorrect.zip"), timeout.Token, origin);
        }
        catch (InvalidOperationException error) when (error.Message == "SHA256 不匹配") { rejected = true; }
        if (!rejected) throw new InvalidOperationException("签名包必须拒绝错误摘要");
        var file = await NativeUpdatePipeline.DownloadToStagedFileAsync(SignedManifest(digest),
            Path.Combine(stageRoot, "package.zip"), timeout.Token, origin);
        var staged = NativeUpdatePipeline.ExtractAndValidateArchive(file, stageRoot);
        var original = Directory.EnumerateFiles(plan.Incoming, "*", SearchOption.AllDirectories)
            .Select(path => Path.GetRelativePath(plan.Incoming, path)).Order(StringComparer.Ordinal).ToArray();
        var extracted = Directory.EnumerateFiles(staged, "*", SearchOption.AllDirectories)
            .Select(path => Path.GetRelativePath(staged, path)).Order(StringComparer.Ordinal).ToArray();
        if (!original.SequenceEqual(extracted) ||
            original.Any(path => FileDigest(Path.Combine(plan.Incoming, path)) != FileDigest(Path.Combine(staged, path))))
            throw new InvalidOperationException("解包文件不匹配");
        PrivatePath.SecureFile(Path.Combine(staged, "app-identity.json"));
        AtomicWrite.WriteText(Path.Combine(root, "download-proof.json"),
            JsonSerializer.Serialize(new { sha256 = digest, staged, wrongBytesRejected = true }));
    }

    private static string FileDigest(string path)
    {
        using var input = File.OpenRead(path);
        return Convert.ToHexString(SHA256.HashData(input)).ToLowerInvariant();
    }
}
