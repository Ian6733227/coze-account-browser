using Zhijinhua.NativeCompare.Core;
using Xunit;

namespace Zhijinhua.NativeCompare.Core.Tests;

public class URLPolicyTests
{
    [Fact]
    public void CozeHomeAllowed()
    {
        var url = URLPolicy.PageURL("https://www.coze.cn/");
        Assert.Equal("https://www.coze.cn/", url);
    }

    [Fact]
    public void SafeResumeStripsQuery()
    {
        var homes = new Dictionary<string, string> { ["coze"] = "https://www.coze.cn/" };
        var safe = URLPolicy.SafeResumeURL("https://www.coze.cn/space/1?x=1", "coze", homes);
        Assert.Equal("https://www.coze.cn/space/1", safe);
    }
}