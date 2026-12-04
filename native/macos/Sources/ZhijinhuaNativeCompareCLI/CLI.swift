import Foundation
import NativeCompareCore

let HELP = """
zhijinhua-native-compare — 智进化 AI 聚合工作台 · 原生对照版本机控制 CLI
  launch                         启动应用并等待控制通道就绪
  accounts                       列出账号
  status                         查询状态
  switch <编号|ID|名称>            切换账号
  open <HTTPS链接> [--account N]   打开安全 URL
  open-all                       打开全部未隐藏账号
  sidebar collapse|expand        收起/展开侧栏
  endpoint                       查询 IPC 端点
  --version
"""


func printJSON(_ object: Any, exit code: Int32 = 0) -> Never? {
    let data = try! JSONSerialization.data(withJSONObject: object, options: [])
    if let line = String(data: data, encoding: .utf8) { print(line) }
    if code > 0 { Darwin.exit(code) }
    return nil
}

@main
struct CLI {
    static func main() {
        do {
            let parser = try CLIParser(args: CommandLine.arguments)
            let identity = try AppIdentity.load()
            if parser.command == "help" {
                print(HELP)
                return
            }
            if parser.command == "version" {
                _ = printJSON(["ok": true, "result": ["version": identity.version]], exit: 0)
                return
            }
            let root = parser.root ?? DataPaths.defaultRoot(identity: identity)
            let paths = try DataPaths(root: root, identity: identity)
            if parser.command == "endpoint" {
                _ = printJSON(["ok": true, "result": ControlClient.endpoint(paths: paths)], exit: 0)
                return
            }
            if parser.command == "launch" {
                try launchApp(paths: paths, synthetic: ProcessInfo.processInfo.environment["NATIVE_COMPARE_SYNTHETIC"] == "1")
                let reply = try waitForStatus(paths: paths, timeout: parser.timeout)
                _ = printJSON(reply, exit: (reply["ok"] as? Bool) == true ? 0 : 1)
                return
            }
            var params: [String: Any] = [:]
            if parser.command == "switch", let account = parser.account { params["account"] = account }
            if parser.command == "open" {
                guard let url = parser.url else { throw CLIError.invalid("缺少 URL") }
                params["url"] = url
                if let account = parser.account { params["account"] = account }
            }
            if parser.command == "sidebar", let collapsed = parser.collapsed { params["collapsed"] = collapsed }
            let reply = try ControlClient.request(paths: paths, command: parser.command, params: params, timeout: parser.timeout)
            _ = printJSON(reply, exit: (reply["ok"] as? Bool) == true ? 0 : 1)
        } catch let CLIError.invalid(message) {
            _ = printJSON(["ok": false, "error": ["code": "INVALID_ARGUMENT", "message": message]], exit: 2)
        } catch let error as ControlError {
            _ = printJSON(["ok": false, "error": ["code": error.code.rawValue, "message": error.message]], exit: 1)
        } catch {
            _ = printJSON(["ok": false, "error": ["code": "CONNECTION_FAILED", "message": error.localizedDescription]], exit: 1)
        }
    }

    static func launchApp(paths: DataPaths, synthetic: Bool) throws {
        if FileManager.default.fileExists(atPath: paths.controlSocket.path) {
            let live = try ControlClient.request(paths: paths, command: "status", params: [:], timeout: 1)
            guard live["ok"] as? Bool == true, let result = live["result"] as? [String: Any],
                  result["endpointVersion"] as? String == NativeCompareMetadata.ipcEndpointVersion,
                  result["version"] as? String == paths.identity.version else {
                throw ControlError(code: .versionMismatch, message: "正在运行另一版本，请正常退出后重试。")
            }
            return
        }
        let exe = ProcessInfo.processInfo.arguments[0]
        let appExec = URL(fileURLWithPath: exe).deletingLastPathComponent().appendingPathComponent("ZhijinhuaNativeCompare")
        guard FileManager.default.isExecutableFile(atPath: appExec.path), appExec.path != URL(fileURLWithPath: exe).path else { throw CLIError.invalid("找不到原生 GUI 可执行文件") }
        let binary = appExec.path
        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        var args = ["--data-root", paths.root.path]
        if synthetic { args.append("--synthetic") }
        process.arguments = args
        try process.run()
    }

    static func waitForStatus(paths: DataPaths, timeout: TimeInterval) throws -> [String: Any] {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let reply = try? ControlClient.request(paths: paths, command: "status", params: [:], timeout: 1) {
                return reply
            }
            Thread.sleep(forTimeInterval: 0.15)
        }
        throw NSError(domain: "NativeCompare", code: 1, userInfo: [NSLocalizedDescriptionKey: "控制接口未就绪"])
    }
}