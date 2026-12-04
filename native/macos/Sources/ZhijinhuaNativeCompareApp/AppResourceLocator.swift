import AppKit
import Foundation

enum AppResourceLocator {
    static func url(name: String, ext: String, subdirectory: String? = nil) -> URL? {
        if let sub = subdirectory {
            return Bundle.module.url(forResource: name, withExtension: ext, subdirectory: sub)
        }
        return Bundle.module.url(forResource: name, withExtension: ext)
    }

    static func fixtureURL(named: String) -> URL? {
        url(name: named, ext: "html", subdirectory: "fixtures")
            ?? Bundle.module.resourceURL?.appendingPathComponent("fixtures/\(named).html")
    }

    static func helpIndexURL() -> URL? {
        url(name: "index", ext: "html", subdirectory: "help")
            ?? Bundle.module.resourceURL?.appendingPathComponent("help/index.html")
    }

    static func platformIcon(platform: String) -> NSImage? {
        guard let url = url(name: platform, ext: "png", subdirectory: "platform-icons") else { return nil }
        return NSImage(contentsOf: url)
    }
}