import Foundation

public struct CLIParser {
    public var command: String = "help"
    public var root: URL?
    public var account: String?
    public var url: String?
    public var collapsed: Bool?
    public var timeout: TimeInterval = 10

    public init(args: [String]) throws {
        var words: [String] = []
        var i = 0
        let list = Array(args.dropFirst())
        while i < list.count {
            let arg = list[i]
            if arg == "--json" {
                // Explicit compatibility marker; output is already JSON.
            } else if arg == "--data-root" {
                i += 1
                guard i < list.count, !list[i].isEmpty, !list[i].hasPrefix("--") else { throw CLIError.invalid("缺少 --data-root 参数") }
                root = URL(fileURLWithPath: list[i], isDirectory: true)
            } else if arg == "--account" {
                i += 1
                guard i < list.count, !list[i].isEmpty, !list[i].hasPrefix("--") else { throw CLIError.invalid("缺少 --account 参数") }
                account = list[i]
            } else if arg == "--timeout" {
                i += 1
                guard i < list.count, let ms = Double(list[i]), ms.isFinite, ms.rounded(.towardZero) == ms, (100...30000).contains(ms) else {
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
        if account != nil && command != "open" { throw CLIError.invalid("--account 仅用于 open") }
        if command == "switch", words.count == 2 {
            account = words[1]
        } else if command == "open", words.count == 2 {
            url = words[1]
        } else if command == "sidebar", words.count == 2, ["collapse", "expand"].contains(words[1]) {
            collapsed = words[1] == "collapse"
        } else if !["accounts", "status", "open-all", "launch", "endpoint", "version", "help"].contains(command) || words.count != 1 {
            throw CLIError.invalid("命令或参数不正确")
        }
    }
}

public enum CLIError: Error {
    case invalid(String)
}

