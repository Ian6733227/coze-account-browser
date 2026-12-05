import AppKit
import NativeCompareCore

let args = CommandLine.arguments
if args.count == 3, args[1] == "--qa-stage-update" {
    Task.detached {
        exit(await QAUpdateProcess.stageArchive(path: args[2]))
    }
    dispatchMain()
}

if args.count == 3, ["--qa-update-old", "--qa-update-rollback"].contains(args[1]) {
    exit(QAUpdateProcess.run(command: args[1], path: args[2]))
}

if let plan = LaunchConfiguration.shared.updateHelperPlan {
    let code = UpdateHelperCLI.run(planURL: plan)
    exit(code)
}

if args.contains(where: { $0.hasPrefix("--bench-") }) {
    do {
        let config = try SharedConfig.load()
        let launch = LaunchConfiguration.shared
        let bench = try BenchDriver.validateLaunchEnvironment(
            bundleId: Bundle.main.bundleIdentifier ?? "",
            identity: config.identity,
            dataRoot: launch.dataRoot
        )
        if !bench.mode {
            fputs("NATIVE_BENCH_INVALID: incomplete or unauthorized bench launch\n", stderr)
            exit(2)
        }
    } catch {
        fputs("NATIVE_BENCH_INVALID: \(error.localizedDescription)\n", stderr)
        exit(2)
    }
}

let qaUpdate: QAUpdateProcess.WindowReadiness?
if args.dropFirst().contains("--qa-update-ready") {
    guard args.count == 3, args[1] == "--qa-update-ready" else { exit(2) }
    do { qaUpdate = try QAUpdateProcess.windowReadiness(path: args[2]) }
    catch {
        fputs("QA update startup: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
} else { qaUpdate = nil }
let app = NSApplication.shared
let delegate = AppDelegate(qaUpdate: qaUpdate)
app.delegate = delegate
app.run()
