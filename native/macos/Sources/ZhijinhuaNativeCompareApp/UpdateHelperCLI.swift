import Foundation
import NativeCompareCore

enum UpdateHelperCLI {
    static func run(planURL: URL) -> Int32 {
        do {
            let plan = try JSONDecoder().decode(UpdateInstallPlan.self, from: Data(contentsOf: planURL))
            let identity = try AppIdentity.load()
            if let planAppId = plan.appId, planAppId != identity.appId {
                throw UpdateError.manifestRejected("plan appId 不匹配")
            }
            let result = try UpdateNativeInstaller.execute(plan: plan, identity: identity)
            let out = plan.result ?? planURL.deletingLastPathComponent().appendingPathComponent("result.json").path
            var payload: [String: Any] = result
            payload["at"] = Date().timeIntervalSince1970
            try JSONSerialization.data(withJSONObject: payload).write(to: URL(fileURLWithPath: out))
            return 0
        } catch {
            fputs("\(error.localizedDescription)\n", stderr)
            return 1
        }
    }
}