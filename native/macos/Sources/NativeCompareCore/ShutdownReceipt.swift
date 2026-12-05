import Foundation

public struct ShutdownReceipt: Codable, Sendable {
    public let nonce: String
    public let at: TimeInterval
    public let dataRoot: String
    public let pid: Int32?
    public let owner: String?
    public let startedAt: TimeInterval?

    public init(nonce: String, at: TimeInterval, dataRoot: String, pid: Int32? = nil, owner: String? = nil, startedAt: TimeInterval? = nil) {
        self.nonce = nonce
        self.at = at
        self.dataRoot = dataRoot
        self.pid = pid
        self.owner = owner
        self.startedAt = startedAt
    }
}

public enum ShutdownReceiptWriter {
    /// Existing AppDelegate hook: `write(paths:nonce:)`. Optional `pid` / `startedAt` for helper handshake.
    public static func write(
        paths: DataPaths,
        nonce: String,
        pid: Int32? = nil,
        startedAt: TimeInterval? = nil,
        updating: Bool = false
    ) throws {
        let owner = String(getuid())
        let receipt = ShutdownReceipt(
            nonce: nonce,
            at: Date().timeIntervalSince1970,
            dataRoot: paths.root.path,
            pid: pid,
            owner: owner,
            startedAt: startedAt
        )
        let url = paths.root.appendingPathComponent(updating ? "update-shutdown-receipt.json" : "shutdown-receipt.json")
        let data = try JSONEncoder().encode(receipt)
        try AtomicFileWriter.write(data + Data("\n".utf8), to: url)
    }
}

public enum ShutdownReceiptReader {
    public static func read(url: URL) throws -> ShutdownReceipt {
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(ShutdownReceipt.self, from: data)
    }

    public static func validate(receipt: ShutdownReceipt, plan: UpdateInstallPlan) throws {
        guard receipt.nonce == plan.nonce else {
            throw UpdateError.shutdownMismatch("退出收据 nonce 不匹配")
        }
        let expectedRoot = plan.candidateDataRoot ?? receipt.dataRoot
        guard receipt.dataRoot == expectedRoot else {
            throw UpdateError.shutdownMismatch("退出收据 dataRoot 不匹配")
        }
        if let planPid = plan.shutdownPid, let receiptPid = receipt.pid, planPid != receiptPid {
            throw UpdateError.shutdownMismatch("退出收据 pid 不匹配")
        }
        if let planStarted = plan.shutdownStartedAt, let receiptStarted = receipt.startedAt {
            guard abs(planStarted - receiptStarted) < 1.0 else {
                throw UpdateError.shutdownMismatch("退出收据 startedAt 不匹配")
            }
        }
    }
}
