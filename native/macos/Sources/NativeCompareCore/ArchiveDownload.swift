import Foundation
import CryptoKit
import Darwin

/// Owns exactly one fresh output file; cookies and credential storage are disabled.
final class ArchiveDownload: NSObject, URLSessionDataDelegate {
    private let expected: Int
    private let digest: String
    private let destination: URL
    private let approved: (URL) -> Bool
    private var count = 0
    private var digestState = SHA256()
    private var handle: FileHandle?
    private var continuation: CheckedContinuation<Void, Error>?
    private var session: URLSession?
    private var failure: Error?
    init(expected: Int, digest: String, destination: URL, approved: @escaping (URL) -> Bool) {
        self.expected = expected; self.digest = digest.lowercased(); self.destination = destination; self.approved = approved
    }
    func start(url: URL) async throws {
        try await withCheckedThrowingContinuation { (pending: CheckedContinuation<Void, Error>) in
            continuation = pending
            let fd = open(destination.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
            guard fd >= 0 else { complete(POSIXError(.EEXIST)); return }
            handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
            let config = URLSessionConfiguration.ephemeral
            config.httpCookieStorage = nil; config.httpShouldSetCookies = false; config.urlCredentialStorage = nil
            config.requestCachePolicy = .reloadIgnoringLocalCacheData
            config.timeoutIntervalForRequest = 30; config.timeoutIntervalForResource = 300
            session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
            session!.dataTask(with: url).resume()
        }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, approved(url) else {
            failure = UpdateError.downloadRejected("重定向目标未获准"); completionHandler(nil); return
        }
        var clean = URLRequest(url: url); clean.httpShouldHandleCookies = false
        completionHandler(clean)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              response.expectedContentLength == -1 || response.expectedContentLength == expected else {
            failure = UpdateError.downloadRejected("HTTP 状态或大小不匹配"); completionHandler(.cancel); return
        }
        completionHandler(.allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive bytes: Data) {
        guard count + bytes.count <= expected else { failure = UpdateError.downloadRejected("下载大小超限"); dataTask.cancel(); return }
        do { try handle?.write(contentsOf: bytes); digestState.update(data: bytes); count += bytes.count }
        catch { failure = error; dataTask.cancel() }
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let failure = failure ?? error { complete(failure); return }
        let actual = digestState.finalize().map { String(format: "%02x", $0) }.joined()
        guard count == expected, actual == digest else { complete(UpdateError.downloadRejected("下载大小或 SHA256 不匹配")); return }
        complete(nil)
    }
    private func complete(_ error: Error?) {
        do { try handle?.synchronize(); try handle?.close() } catch { if failure == nil { failure = error } }
        handle = nil
        let pending = continuation; continuation = nil
        session?.finishTasksAndInvalidate(); session = nil
        if let error = failure ?? error { pending?.resume(throwing: error) } else { pending?.resume() }
    }
}
