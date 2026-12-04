using System.IO.Compression;
using System.Text;
using Org.BouncyCastle.Crypto.Signers;
using Zhijinhua.NativeCompare.Core;
using Xunit;

namespace Zhijinhua.NativeCompare.Core.Tests;

public class UpdaterTests
{
    [Fact]
    public void ProductionUrl_rejects_loopback_and_http()
    {
        Assert.False(UpdateVerifier.IsApprovedProductionHttpsUrl("http://127.0.0.1:1/a"));
        Assert.False(UpdateVerifier.IsApprovedProductionHttpsUrl("https://127.0.0.1/a"));
        Assert.True(UpdateVerifier.IsApprovedProductionHttpsUrl("https://soft.jiunai.tech/download/zhijinhua-native-compare-1"));
    }

    [Fact]
    public void Ephemeral_sign_verify_roundtrip()
    {
        var identity = SharedConfig.Load().Identity;
        var (pubPem, priv) = UpdateSyntheticQa.GenerateEphemeralKeyPair();
        var manifest = new UpdateManifest
        {
            Schema = 1,
            AppId = identity.AppId,
            Platform = "win32",
            Arch = "x64",
            Version = "0.1.1",
            Size = 10,
            Sha256 = new string('a', 64),
            Urls = new List<string> { "https://soft.jiunai.tech/download/zhijinhua-native-compare-1" }
        };
        var envelope = UpdateSyntheticQa.SignManifest(manifest, priv);
        var verified = UpdateVerifier.Verify(envelope, identity.AppId, "win32", "x64", pubPem);
        Assert.Equal("0.1.1", verified.Version);
    }

    [Fact]
    public void Wrong_key_fails()
    {
        var identity = SharedConfig.Load().Identity;
        var (_, priv1) = UpdateSyntheticQa.GenerateEphemeralKeyPair();
        var (pub2, _) = UpdateSyntheticQa.GenerateEphemeralKeyPair();
        var manifest = new UpdateManifest
        {
            Schema = 1, AppId = identity.AppId, Platform = "win32", Arch = "x64",
            Version = "0.1.0", Size = 1, Sha256 = new string('b', 64),
            Urls = new List<string> { "https://soft.jiunai.tech/download/zhijinhua-native-compare-9" }
        };
        var envelope = UpdateSyntheticQa.SignManifest(manifest, priv1);
        Assert.Throws<InvalidOperationException>(() =>
            UpdateVerifier.Verify(envelope, identity.AppId, "win32", "x64", pub2));
    }

    [Fact]
    public void ZipSlip_rejected()
    {
        var owned = UpdateSyntheticQa.CreateOwnedRoot(Path.GetTempPath());
        try
        {
            var zip = Path.Combine(owned, "bad.zip");
            var stage = Path.Combine(owned, "stage");
            Directory.CreateDirectory(stage);
            using (var zipArchive = ZipFile.Open(zip, ZipArchiveMode.Create))
            {
                var e = zipArchive.CreateEntry("../evil.txt");
                using var s = e.Open();
                s.Write(Encoding.UTF8.GetBytes("x"));
            }
            Assert.Throws<InvalidOperationException>(() => NativeUpdatePipeline.ExtractAndValidateArchive(zip, owned));
        }
        finally { Directory.Delete(owned, true); }
    }

    [Fact]
    public void Fingerprint_changes_when_version_changes_at_same_path()
    {
        var owned = UpdateSyntheticQa.CreateOwnedRoot(Path.GetTempPath());
        try {
            var identity = SharedConfig.Load().Identity;
            var target = UpdateSyntheticQa.BuildFixtureApp(owned, identity, "0.1.0", Environment.ProcessPath!);
            var fp0 = UpdateNativeInstaller.FingerprintTargetDirectory(target);
            var metadata = Path.Combine(target, "app-identity.json");
            var changed = System.Text.Json.JsonSerializer.Deserialize<AppIdentity>(File.ReadAllText(metadata), UpdateJson.Identity)!;
            changed.Version = "0.1.1";
            File.WriteAllText(metadata, System.Text.Json.JsonSerializer.Serialize(changed, UpdateJson.Manifest));
            var fp1 = UpdateNativeInstaller.FingerprintTargetDirectory(target);
            Assert.Equal(32, Convert.FromBase64String(fp1).Length);
            Assert.NotEqual(fp0, fp1);
        } finally { Directory.Delete(owned, true); }
    }

    [Fact]
    public void Shutdown_receipt_requires_fields()
    {
        var plan = new UpdateInstallPlan
        {
            Nonce = "n",
            Pid = 1,
            ShutdownStartedAt = 100,
            CandidateDataRoot = @"C:\qa\data",
            Target = @"C:\qa\data\app",
            Shutdown = @"C:\qa\data\r.json"
        };
        var identity = SharedConfig.Load().Identity;
        var bad = new ShutdownReceipt { Nonce = "x", At = 1, DataRoot = plan.CandidateDataRoot, AppId = identity.AppId, Owner = "u", Pid = 1, StartedAt = 100 };
        Assert.Throws<InvalidOperationException>(() => ShutdownReceiptValidator.ValidateForPlan(bad, plan, identity));
    }
}