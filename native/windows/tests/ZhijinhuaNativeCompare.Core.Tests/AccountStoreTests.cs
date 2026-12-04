using System.Text.Json;
using Zhijinhua.NativeCompare.Core;
using Xunit;

namespace Zhijinhua.NativeCompare.Core.Tests;

public class AccountStoreTests
{
    private static (DataPaths paths, SharedConfig config, string root) CreateTemp()
    {
        var config = SharedConfig.Load();
        var root = Path.Combine(Path.GetTempPath(), "native-store-test-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        PrivatePath.SecureDirectory(root);
        File.WriteAllText(Path.Combine(root, config.Identity.CandidateRootMarker), System.Text.Json.JsonSerializer.Serialize(new { appId = config.Identity.AppId, owner = Environment.UserName }));
        PrivatePath.SecureFile(Path.Combine(root, config.Identity.CandidateRootMarker));
        var paths = new DataPaths(root, config.Identity);
        paths.EnsureRoot();
        return (paths, config, root);
    }

    [Fact]
    public void ReorderSidebar_keeps_numbers_stable()
    {
        var (paths, config, root) = CreateTemp();
        try
        {
            var store = new AccountStore(paths, config);
            var a = store.Add("A", "", true, "coze");
            var b = store.Add("B", "", true, "coze");
            var na = store.AccountNumber(a.Id);
            store.MoveSidebarAccount(b.Id, "up", false, a.Id);
            Assert.Equal(na, store.AccountNumber(a.Id));
        }
        finally { Directory.Delete(root, true); }
    }

    [Fact]
    public void Malformed_accounts_file_preserved_on_failure()
    {
        var (paths, config, root) = CreateTemp();
        var bad = "[{\"id\":\"not-a-guid\",\"name\":\"x\"}]";
        File.WriteAllText(paths.AccountsFile, bad);
        try
        {
            Assert.Throws<System.Text.Json.JsonException>(() => new AccountStore(paths, config));
            Assert.Equal(bad, File.ReadAllText(paths.AccountsFile));
        }
        finally { Directory.Delete(root, true); }
    }

    [Fact]
    public void Theme_and_platform_invariants()
    {
        var (paths, config, root) = CreateTemp();
        try
        {
            var store = new AccountStore(paths, config);
            store.SetTheme("classic");
            store.SetPlatformView("all");
            Assert.Equal("classic", store.Ui.Theme);
            Assert.Equal("all", store.Ui.PlatformView);
        }
        finally { Directory.Delete(root, true); }
    }

    [Fact]
    public void Hide_does_not_remove_other_accounts()
    {
        var (paths, config, root) = CreateTemp();
        try
        {
            var store = new AccountStore(paths, config);
            var a = store.Accounts[0].Id;
            var b = store.Accounts[1].Id;
            store.ToggleArchive(a);
            Assert.True(store.Get(a).Archived);
            Assert.False(store.Get(b).Archived);
        }
        finally { Directory.Delete(root, true); }
    }
}