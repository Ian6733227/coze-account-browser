import Foundation
import CryptoKit
import NativeCompareCore

/// Harness-only helpers: ephemeral keys and signed envelopes. Never embed private keys in repo.
enum UpdateSyntheticQA {
    struct Keypair {
        let privateKey: Curve25519.Signing.PrivateKey
        let publicDER: Data
    }

    static func generateKeypair() -> Keypair {
        let privateKey = Curve25519.Signing.PrivateKey()
        let der = Data(repeating: 0x00, count: 12) + privateKey.publicKey.rawRepresentation
        return Keypair(privateKey: privateKey, publicDER: der)
    }

    static func sign(manifest: UpdateManifest, keypair: Keypair) throws -> SignedUpdateEnvelope {
        let payload = try JSONEncoder().encode(manifest)
        let signature = try keypair.privateKey.signature(for: payload)
        return SignedUpdateEnvelope(
            payload: payload.base64EncodedString(),
            signature: signature.base64EncodedString()
        )
    }

    static func writeHarnessMarker(at root: URL, allowedOrigin: String) throws {
        let marker = root.appendingPathComponent("qa-download.marker")
        let body: [String: Any] = ["allowedOrigin": allowedOrigin]
        try JSONSerialization.data(withJSONObject: body).write(to: marker)
    }
}