import AppKit
import NativeCompareCore

let args = CommandLine.arguments
if args.count == 3, args[1] == "--qa-stage-update" {
    Task.detached {
        exit(await QAUpdateProcess.stageArchive(path: args[2]))
    }
    dispatchMain()
}

if args.count == 3, ["--qa-update-old", "--qa-update-ready", "--qa-update-rollback"].contains(args[1]) {
    exit(QAUpdateProcess.run(command: args[1], path: args[2]))
}

if let plan = LaunchConfiguration.shared.updateHelperPlan {
    let code = UpdateHelperCLI.run(planURL: plan)
    exit(code)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.run()
