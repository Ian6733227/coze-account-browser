import Foundation
import NativeCompareCore

enum UpdateHelperCLI {
    static func run(planURL: URL) -> Int32 {
        do {
            let plan = try JSONDecoder().decode(UpdateInstallPlan.self, from: Data(contentsOf: planURL))
            let identity = try AppIdentity.load()
            try UpdateNativeInstaller.waitForShutdown(plan: plan)
            let result = try UpdateNativeInstaller.install(plan: plan, bundleId: identity.bundleId)
            let out = plan.result ?? planURL.deletingLastPathComponent().appendingPathComponent("result.json").path
            let payload = try JSONSerialization.data(withJSONObject: result.merging(["at": String(Date().timeIntervalSince1970)]) { a, _ in a })
            try payload.write(to: URL(fileURLWithPath: out))
            if let args = plan.relaunchArgs, args.contains("--data-root") {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                proc.arguments = ["-a", plan.target, "--args"] + args
                try proc.run()
            }
            return 0
        } catch {
            fputs("\(error.localizedDescription)\n", stderr)
            return 1
        }
    }
}