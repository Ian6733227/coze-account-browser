using System.Text;
using System.Text.Json;
using Org.BouncyCastle.Crypto.Parameters;
using Org.BouncyCastle.Crypto.Signers;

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

public static class UpdateVerifier
{
    public static UpdateManifest Verify(SignedUpdateEnvelope envelope, string expectedAppId, string platform, string arch)
    {
        var payload = Convert.FromBase64String(envelope.Payload);
        var signature = Convert.FromBase64String(envelope.Signature);
        if (signature.Length != 64)
            throw new InvalidOperationException("更新说明格式无效。");
        var pem = ResourceLoader.ReadText("update-public-key.pem");
        var der = Convert.FromBase64String(string.Concat(pem.Split('\n').Where(l => !l.StartsWith("-----"))));
        var rawKey = der[^32..];
        var key = new Ed25519PublicKeyParameters(rawKey, 0);
        var verifier = new Ed25519Signer();
        verifier.Init(false, key);
        verifier.BlockUpdate(payload, 0, payload.Length);
        if (!verifier.VerifySignature(signature))
            throw new InvalidOperationException("更新签名校验失败。");
        var manifest = JsonSerializer.Deserialize<UpdateManifest>(payload) ?? throw new InvalidOperationException();
        if (manifest.Schema != 1 || manifest.AppId != expectedAppId || manifest.Platform != platform || manifest.Arch != arch)
            throw new InvalidOperationException("更新说明与此应用不匹配。");
        return manifest;
    }

    public static bool FeedPublished()
    {
        var json = JsonDocument.Parse(ResourceLoader.ReadText("update-native-config.json"));
        return json.RootElement.TryGetProperty("defaultChannelPublished", out var prop) && prop.GetBoolean();
    }
}