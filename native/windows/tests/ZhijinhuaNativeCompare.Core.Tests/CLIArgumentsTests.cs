using Zhijinhua.NativeCompare.Core;
using Xunit;
namespace Zhijinhua.NativeCompare.Core.Tests;
public class CLIArgumentsTests
{
    [Fact] public void Existing_json_script_calls_and_timeout_boundaries() {
        var parsed = CliParser.Parse(new[] { "switch", "久耐 中文🙂", "--json", "--timeout", "100" });
        Assert.Equal("久耐 中文🙂", parsed.Account); Assert.Equal(100, parsed.Timeout.TotalMilliseconds);
        Assert.Equal(true, CliParser.Parse(new[] { "sidebar", "collapse", "--json" }).Collapsed);
        Assert.Equal(false, CliParser.Parse(new[] { "sidebar", "expand" }).Collapsed);
        Assert.Equal(30000, CliParser.Parse(new[] { "status", "--timeout", "30000" }).Timeout.TotalMilliseconds);
        Assert.Equal(1000, CliParser.Parse(new[] { "status", "--timeout", "1e3" }).Timeout.TotalMilliseconds);
    }
    [Fact] public void Invalid_args_are_rejected_before_control_dispatch() {
        string[][] cases = { new[] { "sidebar", "garbage" }, new[] { "status", "extra" }, new[] { "--data-root" }, new[] { "--timeout", "99" }, new[] { "--timeout", "30001" }, new[] { "--timeout", "100.1" }, new[] { "--account", "--json" }, new[] { "switch", "1", "--account", "2" }, new[] { "unknown" } };
        foreach (var args in cases) Assert.Throws<CliParseException>(() => CliParser.Parse(args));
    }
}
