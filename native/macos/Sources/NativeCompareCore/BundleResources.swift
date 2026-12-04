import Foundation

public enum BundleResources {
    public static func data(named name: String, extension ext: String, bundle: Bundle = .module) -> Data? {
        guard let url = bundle.url(forResource: name, withExtension: ext) else { return nil }
        return try? Data(contentsOf: url)
    }
}