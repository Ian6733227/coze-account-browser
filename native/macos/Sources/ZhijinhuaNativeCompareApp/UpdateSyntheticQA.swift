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
        let der = Data([0x30,0x2a,0x30,0x05,0x06,0x03,0x2b,0x65,0x70,0x03,0x21,0x00]) + privateKey.publicKey.rawRepresentation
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