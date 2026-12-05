import AppKit
import NativeCompareCore

let args = CommandLine.arguments
if args.count == 3, args[1] == "--qa-stage-update" {
    Task.detached {
        exit(await QAUpdateProcess.stageArchive(path: args[2]))
    }
    dispatchMain()
}

if args.count == 3, args[1] == "--qa-update-rollback" {
    do { try QAUpdateProcess.proveRollback(path: args[2]); exit(0) }
    catch { fputs("QA update rollback: \(error.localizedDescription)\n", stderr); exit(1) }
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
let qaRestart: QAUpdateProcess.RestartFixture?
let qaWindowCommands = ["--qa-update-ready", "--qa-update-old"]
if args.dropFirst().contains(where: { qaWindowCommands.contains($0) }) {
    guard args.count == 3, qaWindowCommands.contains(args[1]) else { exit(2) }
    do {
        qaUpdate = args[1] == "--qa-update-ready" ? try QAUpdateProcess.windowReadiness(path: args[2]) : nil
        qaRestart = args[1] == "--qa-update-old" ? try QAUpdateProcess.restartFixture(path: args[2]) : nil
    }
    catch {
        fputs("QA update startup: \(error.localizedDescription)\n", stderr)
        exit(1)
    }
} else { qaUpdate = nil; qaRestart = nil }
let app = NSApplication.shared
let delegate = AppDelegate(qaUpdate: qaUpdate, qaRestart: qaRestart)
app.delegate = delegate
app.run()
