import AppKit
import ImageIO
import UniformTypeIdentifiers
import NativeCompareCore

enum AvatarCodec {
    static func decode(_ url: String) -> Data? {
        guard AvatarPolicy.isValidDataURL(url), let data = Data(base64Encoded: String(url.dropFirst("data:image/png;base64,".count))) else { return nil }
        return data
    }
    static func pngDataURL(_ data: Data) throws -> String {
        guard data.count <= AvatarPolicy.maxUploadBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, max(width, height) <= AvatarPolicy.maxDimension,
              let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 192, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else {
            throw NSError(domain: "NativeAvatar", code: 1, userInfo: [NSLocalizedDescriptionKey: "请选择8MB以内的有效图片。"])
        }
        let size = min(thumb.width, thumb.height)
        guard let square = thumb.cropping(to: CGRect(x: (thumb.width - size) / 2, y: (thumb.height - size) / 2, width: size, height: size)) else { throw NSError(domain: "NativeAvatar", code: 2) }
        let output = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else { throw NSError(domain: "NativeAvatar", code: 3) }
        CGImageDestinationAddImage(target, square, nil)
        guard CGImageDestinationFinalize(target), output.length <= 100_000 else { throw NSError(domain: "NativeAvatar", code: 4) }
        return "data:image/png;base64," + (output as Data).base64EncodedString()
    }
}

final class AvatarPickerButton: NSButton {
    var imageDataURL = ""
    var onPick: (() -> Void)?
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        target = self; action = #selector(choose)
    }
    required init?(coder: NSCoder) { nil }
    @objc private func choose() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.png, .jpeg, .heic, .tiff, .gif]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            do {
                imageDataURL = try AvatarCodec.pngDataURL(Data(contentsOf: url))
                title = "已选择头像"
                onPick?()
            }
            catch { NSAlert(error: error).runModal() }
        }
    }
}

/// An independent ephemeral fetch: no website cookies, credentials, arbitrary redirects or unbounded body.
final class AvatarFetch: NSObject, URLSessionDataDelegate {
    private let platform: String
    private var data = Data()
    private var done: ((String?) -> Void)?
    private var session: URLSession?
    init(platform: String) { self.platform = platform }
    func start(url: URL, completion: @escaping (String?) -> Void) {
        guard AvatarPolicy.trustedAvatarHost(url.absoluteString, platform: platform) else { completion(nil); return }
        done = completion
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForResource = 10
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        session!.dataTask(with: url).resume()
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        guard let url = request.url, AvatarPolicy.trustedAvatarHost(url.absoluteString, platform: platform) else { completionHandler(nil); return }
        var clean = URLRequest(url: url); clean.httpShouldHandleCookies = false
        completionHandler(clean)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              response.expectedContentLength <= AvatarPolicy.maxFetchBytes else { completionHandler(.cancel); return }
        completionHandler(.allow)
    }
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        if data.count + chunk.count > AvatarPolicy.maxFetchBytes { dataTask.cancel(); return }
        data.append(chunk)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let result = error == nil ? try? AvatarCodec.pngDataURL(data) : nil
        let callback = done; done = nil
        session.finishTasksAndInvalidate()
        self.session = nil
        DispatchQueue.main.async { callback?(result) }
    }
}
