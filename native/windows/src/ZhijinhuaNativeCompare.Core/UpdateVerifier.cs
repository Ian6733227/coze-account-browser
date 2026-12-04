using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;
using Org.BouncyCastle.Crypto;
using Org.BouncyCastle.Crypto.Parameters;
using Org.BouncyCastle.Crypto.Signers;
using Org.BouncyCastle.OpenSsl;

namespace Zhijinhua.NativeCompare.Core;

public sealed class UpdateManifest
{
    public int Schema { get; set; }
    public string AppId { get; set; } = "";
    public string Platform { get; set; } = "";
    public string Arch { get; set; } = "";
    public string Version { get; set; } = "";
    public long Size { get; set; }
    public string Sha256 { get; set; } = "";
    public List<string> Urls { get; set; } = new();
}

public sealed class SignedUpdateEnvelope
{
    public string Payload { get; set; } = "";
    public string Signature { get; set; } = "";
}

public enum UpdateTrustAnchor
{
    ProductionPublicKeyPem,
    QaEphemeralPublicKeyPem
}

public static class UpdateJson
{
    public static readonly JsonSerializerOptions Manifest = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        WriteIndented = false
    };

    public static readonly JsonSerializerOptions Identity = new()
    {
        PropertyNameCaseInsensitive = true,
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase
    };
}

public static class UpdateVerifier
{
    private static readonly Regex Sha256Hex = new("^[0-9a-fA-F]{64}$", RegexOptions.Compiled);
    private static readonly Regex NumericSemVer = new(@"^\d+(\.\d+){1,3}$", RegexOptions.Compiled);

    public static byte[] CanonicalManifestBytes(UpdateManifest manifest) =>
        JsonSerializer.SerializeToUtf8Bytes(manifest, UpdateJson.Manifest);

    public static UpdateManifest Verify(
        SignedUpdateEnvelope envelope,
        string expectedAppId,
        string platform,
        string arch,
        string? publicKeyPem = null) =>
        VerifyCore(envelope, expectedAppId, platform, arch, publicKeyPem, qaOrigin: null);

    internal static UpdateManifest VerifyCore(
        SignedUpdateEnvelope envelope, string expectedAppId, string platform, string arch,
        string? publicKeyPem, UpdateQaDownloadOrigin? qaOrigin)
    {
        if (!TryDecodeBase64(envelope.Payload, out var payload) || !TryDecodeBase64(envelope.Signature, out var signature))
            throw new InvalidOperationException("更新说明格式无效。");
        if (signature.Length != 64)
            throw new InvalidOperationException("更新签名校验失败。");
        var key = LoadEd25519PublicKey(publicKeyPem ?? LoadProductionPublicKeyPem());
        var verifier = new Ed25519Signer();
        verifier.Init(false, key);
        verifier.BlockUpdate(payload, 0, payload.Length);
        if (!verifier.VerifySignature(signature))
            throw new InvalidOperationException("更新签名校验失败。");
        var manifest = JsonSerializer.Deserialize<UpdateManifest>(payload, UpdateJson.Manifest)
            ?? throw new InvalidOperationException("更新说明格式无效。");
        ValidateManifest(manifest, expectedAppId, platform, arch, productionUrls: qaOrigin == null);
        if (qaOrigin != null && !manifest.Urls.All(qaOrigin.Allows))
            throw new InvalidOperationException("QA 下载源不匹配");
        return manifest;
    }

    public static void ValidateManifest(UpdateManifest manifest, string expectedAppId, string platform, string arch, bool productionUrls)
    {
        if (manifest.Schema != 1) throw new InvalidOperationException("schema 无效");
        if (manifest.AppId != expectedAppId) throw new InvalidOperationException("appId 不匹配");
        if (manifest.Platform != platform || manifest.Arch != arch) throw new InvalidOperationException("平台不匹配");
        if (!NumericSemVer.IsMatch(manifest.Version)) throw new InvalidOperationException("version 无效");
        if (manifest.Size <= 0 || manifest.Size > 512 * 1024 * 1024) throw new InvalidOperationException("size 无效");
        if (!Sha256Hex.IsMatch(manifest.Sha256)) throw new InvalidOperationException("sha256 无效");
        if (manifest.Urls.Count == 0) throw new InvalidOperationException("缺少 URL");
        if (productionUrls && !manifest.Urls.All(IsApprovedProductionHttpsUrl))
            throw new InvalidOperationException("URL 未批准");
    }

    public static string LoadProductionPublicKeyPem() => ResourceLoader.ReadText("update-public-key.pem");

    public static Ed25519PublicKeyParameters LoadEd25519PublicKey(string pem)
    {
        using var reader = new StringReader(pem);
        var obj = new PemReader(reader).ReadObject();
        return obj switch
        {
            Ed25519PublicKeyParameters p => p,
            AsymmetricKeyParameter a when a is Ed25519PublicKeyParameters ep => ep,
            _ => throw new InvalidOperationException("公钥类型无效")
        };
    }

    public static bool IsApprovedProductionHttpsUrl(string urlString)
    {
        if (!Uri.TryCreate(urlString, UriKind.Absolute, out var url)) return false;
        if (url.Scheme != "https" || url.UserInfo.Length > 0) return false;
        if (url.Port != -1 && url.Port != 443) return false;
        if (url.Query.Length > 0 || url.Fragment.Length > 0) return false;
        if (url.Host is "127.0.0.1" or "localhost") return false;
        if (url.Host == "github.com")
            return url.AbsolutePath.StartsWith("/Ian6733227/coze-account-browser/releases/download/", StringComparison.OrdinalIgnoreCase);
        if (url.Host == "soft.jiunai.tech")
            return Regex.IsMatch(url.AbsolutePath, @"^/download/zhijinhua-native-compare-\d+$", RegexOptions.IgnoreCase);
        return false;
    }

    public static bool FeedPublished()
    {
        var json = JsonDocument.Parse(ResourceLoader.ReadText("update-native-config.json"));
        return json.RootElement.TryGetProperty("defaultChannelPublished", out var prop) && prop.GetBoolean();
    }

    private static bool TryDecodeBase64(string value, out byte[] bytes)
    {
        try { bytes = Convert.FromBase64String(value); return true; }
        catch { bytes = Array.Empty<byte>(); return false; }
    }
}

/// <summary>QA-only exact loopback origin; construct only from owned harness marker file.</summary>
public sealed class UpdateQaDownloadOrigin
{
    public Uri Origin { get; }

    private UpdateQaDownloadOrigin(Uri origin) => Origin = origin;

    public static UpdateQaDownloadOrigin? FromOwnedMarker(string ownedRoot)
    {
        var path = Path.Combine(ownedRoot, "qa-download.marker");
        if (!File.Exists(path) || !File.Exists(Path.Combine(ownedRoot, "OWNED.marker"))) return null;
        var json = JsonDocument.Parse(File.ReadAllText(path));
        if (!json.RootElement.TryGetProperty("allowedOrigin", out var el)) return null;
        if (!Uri.TryCreate(el.GetString(), UriKind.Absolute, out var uri)) return null;
        if (uri.Scheme != "http") return null;
        if (uri.Host is not ("127.0.0.1" or "localhost")) return null;
        if (uri.Port is < 1024 or > 65535) return null;
        return new UpdateQaDownloadOrigin(uri);
    }

    public bool Allows(string url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var u)) return false;
        return u.Scheme == Origin.Scheme && u.Host == Origin.Host && u.Port == Origin.Port;
    }
}
