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

struct CLIParser {
    var command: String = "help"
    var root: URL?
    var account: String?
    var url: String?
    var collapsed: Bool?
    var timeout: TimeInterval = 10

    init(args: [String]) throws {
        var words: [String] = []
        var i = 0
        let list = Array(args.dropFirst())
        while i < list.count {
            let arg = list[i]
            if arg == "--data-root" {
                i += 1
                guard i < list.count else { throw CLIError.invalid("缺少 --data-root 参数") }
                root = URL(fileURLWithPath: list[i], isDirectory: true)
            } else if arg == "--account" {
                i += 1
                guard i < list.count else { throw CLIError.invalid("缺少 --account 参数") }
                account = list[i]
            } else if arg == "--timeout" {
                i += 1
                guard i < list.count, let ms = Int(list[i]), (100...30000).contains(ms) else {
                    throw CLIError.invalid("timeout 必须是 100–30000")
                }
                timeout = TimeInterval(ms) / 1000
            } else if arg == "--version" {
                words.append("version")
            } else if arg == "--help" || arg == "-h" {
                words.append("help")
            } else if arg.hasPrefix("-") {
                throw CLIError.invalid("不支持的选项")
            } else {
                words.append(arg)
            }
            i += 1
        }
        if words.isEmpty { words = ["help"] }
        command = words[0]
        if command == "switch", words.count == 2 {
            account = words[1]
        } else if command == "open", words.count == 2 {
            url = words[1]
        } else if command == "sidebar", words.count == 2, ["collapse", "expand"].contains(words[1]) {
            collapsed = words[1] == "collapse"
        } else if !["accounts", "status", "open-all", "launch", "endpoint", "version", "help"].contains(command) || words.count != 1 {
            throw CLIError.invalid("命令或参数不正确")
        }
        if account != nil && command != "open" && command != "switch" {
            throw CLIError.invalid("--account 仅用于 open/switch")
        }
    }
}

enum CLIError: Error {
    case invalid(String)
}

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
            let root = parser.root ?? DataPaths.defaultRoot(identity: identity)
            let paths = try DataPaths(root: root, identity: identity)
            if parser.command == "help" {
                print(HELP)
                return
            }
            if parser.command == "version" {
                _ = printJSON(["ok": true, "result": ["version": identity.version]], exit: 0)
                return
            }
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
        } catch {
            _ = printJSON(["ok": false, "error": ["code": "CONNECTION_FAILED", "message": error.localizedDescription]], exit: 1)
        }
    }

    static func launchApp(paths: DataPaths, synthetic: Bool) throws {
        if (try? ControlEndpointValidator.validateClientAccess(paths: paths)) != nil,
           let live = try? ControlClient.request(paths: paths, command: "status", params: [:], timeout: 1),
           live["ok"] as? Bool == true,
           let result = live["result"] as? [String: Any],
           result["endpointVersion"] as? String == NativeCompareMetadata.ipcEndpointVersion {
            return
        }
        let exe = ProcessInfo.processInfo.arguments[0]
        let appExec = URL(fileURLWithPath: exe).deletingLastPathComponent().appendingPathComponent("ZhijinhuaNativeCompare")
        let binary = FileManager.default.fileExists(atPath: appExec.path) ? appExec.path : exe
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