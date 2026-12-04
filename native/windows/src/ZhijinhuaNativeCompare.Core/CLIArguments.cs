using System.Globalization;
namespace Zhijinhua.NativeCompare.Core;
public sealed class CliParseException : Exception { public CliParseException(string message) : base(message) { } }
public sealed record CliOptions(string Command, string? DataRoot, string? Account, string? Url, bool? Collapsed, TimeSpan Timeout);
public static class CliParser
{
    public const string Help = "zhijinhua-native-compare — 原生对照版 CLI\nlaunch | accounts | status | switch <编号|ID|名称> | open <HTTPS链接> [--account N] | open-all | sidebar collapse|expand | endpoint\n所有控制结果为JSON；支持 --json、--data-root、--timeout（100–30000毫秒）、--version。参数错误退出2，执行失败退出1。\n";
    public static CliOptions Parse(string[] args) {
        string? root = null, account = null, url = null; bool? collapsed = null;
        var timeout = TimeSpan.FromSeconds(10); var words = new List<string>();
        for (var i = 0; i < args.Length; i++) {
            var arg = args[i];
            if (arg is "--data-root" or "--account" or "--timeout") {
                if (++i >= args.Length || string.IsNullOrEmpty(args[i]) || args[i].StartsWith("--", StringComparison.Ordinal)) throw new CliParseException(arg + "需要参数");
                var value = args[i];
                if (arg == "--data-root") root = Path.GetFullPath(value);
                else if (arg == "--account") account = value;
                else {
                    if (!double.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture, out var ms) || !double.IsFinite(ms) || Math.Truncate(ms) != ms || ms < 100 || ms > 30000) throw new CliParseException("timeout必须是100到30000毫秒");
                    timeout = TimeSpan.FromMilliseconds(ms);
                }
            } else if (arg == "--json") { }
            else if (arg == "--version") words.Add("version");
            else if (arg is "--help" or "-h") words.Add("help");
            else if (arg.StartsWith('-')) throw new CliParseException("不支持的选项");
            else words.Add(arg);
        }
        if (words.Count == 0) words.Add("help");
        var command = words[0];
        if (account != null && command != "open") throw new CliParseException("--account仅用于open");
        if (command == "switch" && words.Count == 2) account = words[1];
        else if (command == "open" && words.Count == 2) url = words[1];
        else if (command == "sidebar" && words.Count == 2 && words[1] is "collapse" or "expand") collapsed = words[1] == "collapse";
        else if (!new[] { "accounts", "status", "open-all", "launch", "endpoint", "version", "help" }.Contains(command) || words.Count != 1) throw new CliParseException("命令或参数不正确");
        return new(command, root, account, url, collapsed, timeout);
    }
}
