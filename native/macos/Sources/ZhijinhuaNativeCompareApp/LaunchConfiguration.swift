import Foundation
import NativeCompareCore

struct LaunchConfiguration {
    static let shared = LaunchConfiguration()
    let dataRoot: URL?
    let synthetic: Bool
    let selfTest: Bool
    let updateHelperPlan: URL?
    let qaManifestPath: URL?
    let fixtureOrigin: URL?
    let restartProbe: Bool

    private init() {
        let args = CommandLine.arguments
        var root: URL?
        var synthetic = false
        var selfTest = false
        var plan: URL?
        var manifest: URL?
        var origin: URL?
        var restart = false
        var i = 0
        while i < args.count {
            switch args[i] {
            case "--data-root" where i + 1 < args.count:
                root = URL(fileURLWithPath: args[i + 1], isDirectory: true)
                i += 1
            case "--synthetic":
                synthetic = true
            case "--self-test":
                selfTest = true
            case "--update-helper" where i + 1 < args.count:
                plan = URL(fileURLWithPath: args[i + 1])
                i += 1
            case "--qa-fixture-origin" where i + 1 < args.count:
                origin = URL(string: args[i + 1])
                i += 1
            case "--qa-restart":
                restart = true
            case "--qa-manifest" where i + 1 < args.count:
                manifest = URL(fileURLWithPath: args[i + 1])
                i += 1
            default: break
            }
            i += 1
        }
        dataRoot = root
        self.synthetic = synthetic
        self.selfTest = selfTest
        updateHelperPlan = plan
        qaManifestPath = manifest
        fixtureOrigin = origin
        restartProbe = restart
    }
}