import Foundation

public final class SingleInstanceLock {
    private let url: URL
    private var handle: Int32 = -1

    public init(url: URL) {
        self.url = url
    }

    public func tryAcquire() -> Bool {
        let fd = open(url.path, O_CREAT | O_RDWR, 0o600)
        guard fd >= 0 else { return false }
        if flock(fd, LOCK_EX | LOCK_NB) != 0 {
            close(fd)
            return false
        }
        handle = fd
        let payload = "\(ProcessInfo.processInfo.processIdentifier)\n"
        _ = payload.withCString { write(fd, $0, strlen($0)) }
        return true
    }

    public func release() {
        if handle >= 0 {
            flock(handle, LOCK_UN)
            close(handle)
            handle = -1
        }
    }

    deinit { release() }
}