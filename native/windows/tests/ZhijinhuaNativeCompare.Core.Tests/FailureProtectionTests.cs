using System.Text.Json;
using Zhijinhua.NativeCompare.Core;
using Xunit;
namespace Zhijinhua.NativeCompare.Core.Tests;
public class FailureProtectionTests
{
    [Fact]
    public void Failed_metadata_save_preserves_memory_and_original_bytes()
    {
        var root = Path.Combine(Path.GetTempPath(), "native-save-failure-" + Guid.NewGuid().ToString("N"));
        var config = SharedConfig.Load(); var paths = new DataPaths(root, config.Identity);
        try {
            var store = new AccountStore(paths, config); var original = JsonSerializer.Serialize(store.Accounts); var originalBytes = File.ReadAllText(paths.AccountsFile);
            File.Move(paths.AccountsFile, paths.AccountsFile + ".original"); Directory.CreateDirectory(paths.AccountsFile);
            var failure = Record.Exception(() => store.Edit(store.Accounts[0].Id, "should not commit", "", false, null, null));
            Assert.True(failure is IOException or UnauthorizedAccessException);
            Assert.Equal(original, JsonSerializer.Serialize(store.Accounts));
            Assert.Equal(originalBytes, File.ReadAllText(paths.AccountsFile + ".original"));
        } finally { if (Directory.Exists(root)) Directory.Delete(root, true); }
    }
    [Fact]
    public void Encoded_auth_and_userinfo_are_rejected()
    {
        Assert.Throws<ArgumentException>(() => URLPolicy.PageURL("https://www.coze.cn/?%74oken=abc"));
        Assert.Throws<ArgumentException>(() => URLPolicy.PageURL("https://user:pass@www.coze.cn/"));
        Assert.Throws<ArgumentException>(() => URLPolicy.AccountPageURL("https://www.doubao.com:444/chat/", "doubao", new Dictionary<string,string> { ["doubao"] = "https://www.doubao.com/chat/" }));
    }
    [Fact]
    public void Typed_control_reply_retains_booleans_and_unicode()
    {
        var reply = ControlValue.Parse("{\"ok\":true,\"result\":{\"name\":\"中文🙂\",\"running\":false}}");
        Assert.Equal(true, reply["ok"]);
        var result = Assert.IsType<Dictionary<string, object?>>(reply["result"]);
        Assert.Equal("中文🙂", result["name"]); Assert.Equal(false, result["running"]);
    }
}
