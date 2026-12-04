using System.Text.Json;
using Org.BouncyCastle.Crypto;
using Org.BouncyCastle.Crypto.Generators;
using Org.BouncyCastle.Crypto.Parameters;
using Org.BouncyCastle.Crypto.Signers;
using Org.BouncyCastle.OpenSsl;
using Org.BouncyCastle.Security;

namespace Zhijinhua.NativeCompare.Core;

public static class UpdateSyntheticQa
{
    public static (string PublicKeyPem, AsymmetricKeyParameter PrivateKey) GenerateEphemeralKeyPair()
    {
        var gen = new Ed25519KeyPairGenerator();
        gen.Init(new Ed25519KeyGenerationParameters(new SecureRandom()));
        var pair = gen.GenerateKeyPair();
        var pub = (Ed25519PublicKeyParameters)pair.Public;
        var pem = ToPem(pub);
        return (pem, pair.Private);
    }

    public static SignedUpdateEnvelope SignManifest(UpdateManifest manifest, AsymmetricKeyParameter privateKey)
    {
        var payload = UpdateVerifier.CanonicalManifestBytes(manifest);
        var signer = new Ed25519Signer();
        signer.Init(true, privateKey);
        signer.BlockUpdate(payload, 0, payload.Length);
        return new SignedUpdateEnvelope
        {
            Payload = Convert.ToBase64String(payload),
            Signature = Convert.ToBase64String(signer.GenerateSignature())
        };
    }

    public static UpdateManifest VerifyLoopbackManifest(SignedUpdateEnvelope envelope, AppIdentity identity, string publicKey, UpdateQaDownloadOrigin origin) =>
        UpdateVerifier.VerifyCore(envelope, identity.AppId, "win32", "x64", publicKey, origin);

    public static string CreateOwnedRoot(string parent)
    {
        var root = Path.Combine(parent, "qa-owned-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        File.WriteAllText(Path.Combine(root, "OWNED.marker"), "qa\n");
        File.WriteAllText(Path.Combine(root, "ownership-manifest.json"), JsonSerializer.Serialize(new { owner = "UpdaterTests", root }) + "\n");
        File.WriteAllText(Path.Combine(root, "qa-download.marker"), JsonSerializer.Serialize(new { allowedOrigin = "http://127.0.0.1:49201" }) + "\n");
        return root;
    }

  /// <summary>Materialize 0.1.x fixture app dir by copying a host exe (tests/CI supply exe path).</summary>
    public static string BuildFixtureApp(string ownedRoot, AppIdentity template, string version, string hostExePath, string? persistMarker = null)
    {
        var dir = Path.Combine(ownedRoot, $"app-{version}");
        Directory.CreateDirectory(dir);
        var exeName = UpdateNativeInstaller.ApplicationExecutable;
        File.Copy(hostExePath, Path.Combine(dir, exeName), true);
        var id = new AppIdentity
        {
            AppId = template.AppId,
            BundleId = template.BundleId + ".qa.fixture",
            DisplayName = template.DisplayName,
            InternalName = template.InternalName,
            Version = version,
            ProtocolVersion = template.ProtocolVersion,
            MinimumMacOS = template.MinimumMacOS,
            DataDirName = template.DataDirName,
            ElectronDataDirName = template.ElectronDataDirName,
            CandidateRootMarker = template.CandidateRootMarker
        };
        AtomicWrite.WriteText(Path.Combine(dir, "app-identity.json"), JsonSerializer.Serialize(id, UpdateJson.Identity) + "\n");
        if (persistMarker != null)
            AtomicWrite.WriteText(Path.Combine(dir, "fixture-data.txt"), persistMarker + "\n");
        return dir;
    }

    private static string ToPem(Ed25519PublicKeyParameters pub)
    {
        using var sw = new StringWriter();
        var pem = new PemWriter(sw);
        pem.WriteObject(pub);
        pem.Writer.Flush();
        return sw.ToString();
    }
}
