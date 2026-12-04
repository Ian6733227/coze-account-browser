import Foundation

public struct ShutdownReceipt: Codable {
    public let nonce: String
    public let at: TimeInterval
    public let dataRoot: String
}

public enum ShutdownReceiptWriter {
    public static func write(paths: DataPaths, nonce: String) throws {
        let receipt = ShutdownReceipt(nonce: nonce, at: Date().timeIntervalSince1970, dataRoot: paths.root.path)
        let url = paths.root.appendingPathComponent("shutdown-receipt.json")
        let data = try JSONEncoder().encode(receipt)
        try AtomicFileWriter.write(data + Data("\n".utf8), to: url)
    }
}