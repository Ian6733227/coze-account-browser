using System.Text;
using System.Text.Json;
using Org.BouncyCastle.Crypto;
using Org.BouncyCastle.Crypto.Generators;
using Org.BouncyCastle.Crypto.Signers;
using Org.BouncyCastle.Security;

namespace Zhijinhua.NativeCompare.Core;

public static class UpdateSyntheticQa
{
    public static (string PublicKeyPem, AsymmetricKeyParameter PrivateKey) GenerateEphemeralKeyPair()
    {
        var gen = new Ed25519KeyPairGenerator();
        gen.Init(new Org.BouncyCastle.Crypto.Parameters.Ed25519KeyGenerationParameters(new SecureRandom()));
        var pair = gen.GenerateKeyPair();
        var pub = ((Org.BouncyCastle.Crypto.Parameters.Ed25519PublicKeyParameters)pair.Public).GetEncoded();
        var pem = "-----BEGIN PUBLIC KEY-----\n" + Convert.ToBase64String(pub, Base64FormattingOptions.InsertLineBreaks) + "\n-----END PUBLIC KEY-----\n";
        return (pem, pair.Private);
    }

    public static SignedUpdateEnvelope SignManifest(UpdateManifest manifest, AsymmetricKeyParameter privateKey)
    {
        var payload = JsonSerializer.SerializeToUtf8Bytes(manifest);
        var signer = new Ed25519Signer();
        signer.Init(true, privateKey);
        signer.BlockUpdate(payload, 0, payload.Length);
        return new SignedUpdateEnvelope
        {
            Payload = Convert.ToBase64String(payload),
            Signature = Convert.ToBase64String(signer.GenerateSignature())
        };
    }

    public static void WriteInjectedPublicKey(string qaRoot, string publicKeyPem) =>
        AtomicWrite.WriteText(Path.Combine(qaRoot, "update-public-key.qa.pem"), publicKeyPem);
}