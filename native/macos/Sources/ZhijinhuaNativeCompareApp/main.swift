import AppKit
import NativeCompareCore

if let plan = LaunchConfiguration.shared.updateHelperPlan {
    let code = UpdateHelperCLI.run(planURL: plan)
    exit(code)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()