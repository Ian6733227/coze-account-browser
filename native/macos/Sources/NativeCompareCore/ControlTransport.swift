import Foundation

public final class ControlServer {
    private let paths: DataPaths
    private let token: String
    private let dispatcher: ControlDispatcher
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private let queue = DispatchQueue(label: "native-compare.control.server")

    public init(paths: DataPaths, token: String, dispatcher: ControlDispatcher) {
        self.paths = paths
        self.token = token
        self.dispatcher = dispatcher
    }

    public func start() throws {
        let dir = paths.controlDirectory
        if FileManager.default.fileExists(atPath: dir.path) {
            try ControlEndpointValidator.require(dir, type: .typeDirectory, mode: 0o700)
        } else { try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700]) }
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        let socketPath = paths.controlSocket.path
        guard socketPath.utf8.count < 104 else { throw POSIXError(.ENAMETOOLONG) }
        if FileManager.default.fileExists(atPath: socketPath) {
            try ControlEndpointValidator.require(paths.controlSocket, type: .typeSocket, mode: 0o600)
            // Only an owned, dead endpoint may be replaced after acquiring the root lock.
            let old = (try? Data(contentsOf: paths.controlMarker)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            guard old?["appId"] as? String == paths.identity.appId,
                  old?["digest"] as? String == paths.rootDigest,
                  let pid = old?["pid"] as? Int32, kill(pid, 0) != 0, errno == ESRCH else { throw POSIXError(.EEXIST) }
            try FileManager.default.removeItem(atPath: socketPath)
        }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        _ = withUnsafeMutablePointer(to: &addr.sun_path.0) { ptr in
            socketPath.withCString { strncpy(ptr, $0, 103) }
        }
        let bindResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindResult == 0 else { close(fd); throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: socketPath)
        guard listen(fd, 32) == 0 else { close(fd); throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        listenFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptConnections() }
        source.resume()
        acceptSource = source
        let marker: [String: Any] = [
            "digest": String(paths.rootDigest),
            "appId": paths.identity.appId,
            "pid": ProcessInfo.processInfo.processIdentifier,
            "at": Date().timeIntervalSince1970,
            "token": token,
            "endpointVersion": NativeCompareMetadata.ipcEndpointVersion
        ]
        let data = try JSONSerialization.data(withJSONObject: marker, options: [.sortedKeys])
        try data.write(to: paths.controlMarker)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: paths.controlMarker.path)
    }

    public func stop() {
        acceptSource?.cancel()
        acceptSource = nil
        if listenFD >= 0 {
            close(listenFD)
            listenFD = -1
        }
        try? FileManager.default.removeItem(at: paths.controlSocket)
    }

    private func acceptConnections() {
        repeat {
            let client = accept(listenFD, nil, nil)
            if client < 0 { break }
            DispatchQueue.global(qos: .utility).async { [weak self] in self?.serve(clientFD: client) }
        } while true
    }

    private func serve(clientFD: Int32) {
        defer { close(clientFD) }
        suppressBrokenPipeSignal(clientFD)
        // Accepted sockets can inherit O_NONBLOCK on Darwin. A client has not
        // necessarily written its request by the time the server accepts it.
        let flags = fcntl(clientFD, F_GETFL)
        guard flags >= 0, fcntl(clientFD, F_SETFL, flags & ~O_NONBLOCK) == 0 else { return }
        var tv = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(clientFD, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(clientFD, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var received = Data()
        var chunk = [UInt8](repeating: 0, count: 2048)
        let deadline = DispatchTime.now() + .seconds(5)
        while received.count < 16_384 {
            let n = read(clientFD, &chunk, chunk.count)
            if n > 0 {
                received.append(contentsOf: chunk.prefix(n))
                if received.contains(0x0A) { break }
            } else if n == 0 || errno != EINTR { break }
            if DispatchTime.now() > deadline { break }
        }
        let response: ControlResponse
        if let newline = received.firstIndex(of: 0x0A) {
            let line = received[..<newline]
            response = process(line: line)
        } else {
            response = .failure(requestId: nil, error: .init(code: "INVALID_REQUEST", message: "请求协议不正确。"))
        }
        let data = ControlJSON.encodeResponse(response)
        var payload = data
        payload.append(0x0A)
        try? writeAll(payload, to: clientFD)
    }

    private func process(line: Data) -> ControlResponse {
        let decoder = JSONDecoder()
        var requestId: String?
        do {
            guard let fields = try JSONSerialization.jsonObject(with: line) as? [String: Any],
                  Set(fields.keys).isSubset(of: ["v", "requestId", "command", "auth", "account", "url", "collapsed"]) else {
                throw ControlError(code: .invalidRequest, message: "未知请求字段。")
            }
            let request = try decoder.decode(ControlRequest.self, from: line)
            requestId = request.requestId
            let result: [String: AnyCodable] = try DispatchQueue.main.sync {
                try dispatcher.handle(request: request, authToken: request.auth, expectedToken: token)
            }
            return .success(requestId: request.requestId, result: result)
        } catch let error as ControlError {
            return .failure(requestId: requestId, error: .init(code: error.code.rawValue, message: error.message))
        } catch {
            return .failure(requestId: requestId, error: .init(code: "INVALID_REQUEST", message: error.localizedDescription))
        }
    }
}

public enum ControlClient {
    public static func endpoint(paths: DataPaths) -> [String: Any] {
        [
            "protocolVersion": 1,
            "endpointVersion": NativeCompareMetadata.ipcEndpointVersion,
            "transport": "unix",
            "directory": paths.controlDirectory.path,
            "socket": paths.controlSocket.path,
            "address": paths.controlSocket.path
        ]
    }

    public static func request(
        paths: DataPaths,
        command: String,
        params: [String: Any],
        timeout: TimeInterval
    ) throws -> [String: Any] {
        guard FileManager.default.fileExists(atPath: paths.controlSocket.path) else {
            throw NSError(domain: "NativeCompare", code: Int(EHOSTDOWN), userInfo: [NSLocalizedDescriptionKey: "控制接口未运行"])
        }
        try ControlEndpointValidator.validateClientAccess(paths: paths)
        let marker = try JSONSerialization.jsonObject(with: Data(contentsOf: paths.controlMarker)) as? [String: Any]
        let token = marker?["token"] as? String
        let requestId = UUID().uuidString
        var body: [String: Any] = ["v": 1, "requestId": requestId, "command": command]
        if let token { body["auth"] = token }
        for (k, v) in params { body[k] = v }
        let payload = try JSONSerialization.data(withJSONObject: body) + Data("\n".utf8)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        defer { close(fd) }
        suppressBrokenPipeSignal(fd)
        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let path = paths.controlSocket.path
        _ = withUnsafeMutablePointer(to: &addr.sun_path.0) { ptr in
            path.withCString { strncpy(ptr, $0, 103) }
        }
        let connectResult = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connectResult == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .ECONNREFUSED) }
        try writeAll(payload, to: fd)
        var received = Data()
        var chunk = [UInt8](repeating: 0, count: 4096)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            let n = read(fd, &chunk, chunk.count)
            if n > 0 {
                received.append(contentsOf: chunk.prefix(n))
                if received.contains(0x0A) { break }
            } else if n == 0 || errno != EINTR { break }
        }
        guard let newline = received.firstIndex(of: 0x0A) else {
            throw NSError(domain: "NativeCompare", code: 1, userInfo: [NSLocalizedDescriptionKey: "响应超时"])
        }
        guard var reply = try JSONSerialization.jsonObject(with: received[..<newline]) as? [String: Any] else {
            throw NSError(domain: "NativeCompare", code: 1)
        }
        if let rid = reply["requestId"] as? String, rid != requestId {
            throw NSError(domain: "NativeCompare", code: 1, userInfo: [NSLocalizedDescriptionKey: "requestId mismatch"])
        }
        return reply
    }
}

private func writeAll(_ payload: Data, to fd: Int32) throws {
    try payload.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
        guard let base = bytes.baseAddress else { return }
        var written = 0
        while written < bytes.count {
            let size = write(fd, base.advanced(by: written), bytes.count - written)
            if size < 0 && errno == EINTR { continue }
            guard size > 0 else { throw POSIXError(size < 0 ? POSIXErrorCode(rawValue: errno) ?? .EIO : .EIO) }
            written += size
        }
    }
}

/// A CLI client can time out or close before the server sends its reply.
/// A failed write must stay local to that socket instead of terminating the app.
private func suppressBrokenPipeSignal(_ fd: Int32) {
    var enabled: Int32 = 1
    _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
}
