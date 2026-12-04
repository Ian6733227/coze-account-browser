import Foundation

/// Loopback-only HTTP server for QA; never contacts real platforms.
final class SyntheticFixtureServer {
    private var listenFD: Int32 = -1
    private let queue = DispatchQueue(label: "native-compare.fixture")
    private(set) var port: UInt16 = 0

    var baseURL: URL { URL(string: "http://127.0.0.1:\(port)")! }

    func start() throws {
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var yes: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout.size(ofValue: yes)))
        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bindOk = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard bindOk == 0 else { close(fd); throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        var len = socklen_t(MemoryLayout<sockaddr_in>.size)
        getsockname(fd, withUnsafeMutablePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { $0 } }, &len)
        port = UInt16(bigEndian: addr.sin_port)
        guard listen(fd, 64) == 0 else { close(fd); throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        listenFD = fd
        queue.async { [weak self] in self?.acceptLoop(fd: fd) }
    }

    func stop() {
        if listenFD >= 0 { close(listenFD); listenFD = -1 }
    }

    func homeURL(platform: String, accountId: UUID) -> URL {
        var comps = URLComponents(url: baseURL.appendingPathComponent("/fixture/home"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [
            URLQueryItem(name: "platform", value: platform),
            URLQueryItem(name: "account", value: accountId.uuidString.lowercased())
        ]
        return comps.url!
    }

    func profileFixtureHTML(platform: String, displayName: String) -> String {
        switch platform {
        case "doubao":
            return """
            <html><body>
            <img data-testid="chat_header_avatar_button" src="/fixture/avatar.png"/>
            <span>\(displayName)</span>
            </body></html>
            """
        case "aily":
            return """
            <html><body>
            <div data-testid="sidebar_footer_user_menu_trigger"><img alt="\(displayName)" src="/fixture/avatar.png"/></div>
            </body></html>
            """
        case "workbuddy":
            return """
            <html><body>
            <button class="user-menu-trigger" data-track-id="user_avatar_menu">
            <span class="user-menu-trigger-name">\(displayName)</span>
            <img class="user-menu-trigger-avatar-img" src="/fixture/avatar.png"/>
            </button></body></html>
            """
        case "qwenwork":
            return """
            <html><body><script>
            sessionStorage.setItem('qwen-work.auth-identity.v1', JSON.stringify({
              version:1,userId:'1',displayName:'\(displayName)',avatarUrl:'/fixture/avatar.png',cachedAt:Date.now()
            }));
            </script></body></html>
            """
        default:
            return """
            <html><body><script>
            window.__cozeProfile = {name:'\(displayName)', avatarURL:'/fixture/avatar.png'};
            </script></body></html>
            """
        }
    }

    private func acceptLoop(fd: Int32) {
        while true {
            let client = accept(fd, nil, nil)
            if client < 0 { break }
            DispatchQueue.global(qos: .utility).async { [weak self] in self?.handle(client: client) }
        }
    }

    private func handle(client: Int32) {
        defer { close(client) }
        var enabled: Int32 = 1
        _ = setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &enabled, socklen_t(MemoryLayout<Int32>.size))
        var buf = [UInt8](repeating: 0, count: 8192)
        let n = read(client, &buf, buf.count)
        guard n > 0, let req = String(bytes: buf.prefix(n), encoding: .utf8) else { return }
        let line = req.split(separator: "\n").first.map(String.init) ?? ""
        let parts = line.split(separator: " ")
        guard parts.count >= 2 else { return }
        let path = String(parts[1])
        respond(client: client, path: path)
    }

    private func respond(client: Int32, path: String) {
        if path.hasPrefix("/fixture/background-stream") {
            let body = "data: tick\n\n"
            let resp = http(status: 200, type: "text/event-stream", body: body)
            _ = resp.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
            return
        }
        if path == "/fixture/avatar.png" {
            let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==")!
            let resp = http(status: 200, type: "image/png", bodyData: png)
            _ = resp.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
            return
        }
        if path.hasPrefix("/fixture/profile/") {
            let platform = path.replacingOccurrences(of: "/fixture/profile/", with: "").components(separatedBy: "?").first ?? "coze"
            let html = profileFixtureHTML(platform: platform, displayName: "合成昵称-\(platform)")
            let resp = http(status: 200, type: "text/html; charset=utf-8", body: html)
            _ = resp.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
            return
        }
        if path.hasPrefix("/fixture/home") || path == "/fixture/home" {
            if let file = AppResourceLocator.fixtureURL(named: "platform-home"),
               let html = try? String(contentsOf: file) {
                let resp = http(status: 200, type: "text/html; charset=utf-8", body: html)
                _ = resp.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
                return
            }
        }
        if path == "/fixture/upload" {
            let html = "<html><body><input type='file' id='f'/><script>document.getElementById('f').onchange=()=>localStorage.setItem('upload','1')</script></body></html>"
            let resp = http(status: 200, type: "text/html", body: html)
            _ = resp.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
            return
        }
        let resp = http(status: 404, type: "text/plain", body: "not found")
        _ = resp.withUnsafeBytes { write(client, $0.baseAddress, $0.count) }
    }

    private func http(status: Int, type: String, body: String) -> Data {
        http(status: status, type: type, bodyData: Data(body.utf8))
    }

    private func http(status: Int, type: String, bodyData: Data) -> Data {
        var d = Data("HTTP/1.1 \(status) OK\r\nContent-Type: \(type)\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n".utf8)
        d.append(bodyData)
        return d
    }
}