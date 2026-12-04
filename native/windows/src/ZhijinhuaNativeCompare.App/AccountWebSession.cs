using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Zhijinhua.NativeCompare.Core;

namespace Zhijinhua.NativeCompare.App;

internal sealed class TabEntry
{
    public string Id { get; init; } = "";
    public WebView2 View { get; init; } = null!;
    public bool Primary { get; init; }
    public bool IsNavigating { get; set; }
    public string? LastError { get; set; }
}

internal sealed class AccountWebSession
{
    private readonly Guid _accountId;
    private readonly string _platform;
    private readonly CoreWebView2Environment _environment;
    private readonly bool _synthetic;
    private readonly List<TabEntry> _tabs = new();
    private string? _activeTabId;
    private Control? _host;

    public AccountWebSession(Guid accountId, string platform, CoreWebView2Environment environment, bool synthetic)
    {
        _accountId = accountId;
        _platform = platform;
        _environment = environment;
        _synthetic = synthetic;
    }

    public bool IsPaused { get; private set; }
    public bool IsRunning => _tabs.Count > 0 && !IsPaused;
    public bool IsLoading => _tabs.Any(t => t.IsNavigating);
    public WebView2? ActiveView => _tabs.FirstOrDefault(t => t.Id == _activeTabId)?.View ?? _tabs.FirstOrDefault()?.View;

    public void AttachHost(Control host) => _host = host;

    public async Task EnsurePrimaryAsync(string url)
    {
        if (_tabs.Count == 0) await OpenTabAsync(url, primary: true);
    }

    public async Task RestoreAsync(AccountWebResume saved, Func<string> fallbackUrl)
    {
        if (_tabs.Count > 0) return;
        foreach (var tab in saved.Tabs)
        {
            var url = string.IsNullOrWhiteSpace(tab.Url) ? fallbackUrl() : tab.Url;
            await OpenTabAsync(url, tab.Primary);
        }
        _activeTabId = saved.ActiveTabId ?? _tabs.FirstOrDefault()?.Id;
        Layout();
    }

    public void OpenTab(string url) => _ = OpenTabAsync(url, false);

    private async Task OpenTabAsync(string url, bool primary)
    {
        if (_tabs.Any(t => t.View.Source?.ToString() == url))
        {
            _activeTabId = _tabs.First(t => t.View.Source?.ToString() == url).Id;
            Layout();
            return;
        }
        var view = new WebView2 { Dock = DockStyle.Fill, Visible = false };
        var options = _environment.CreateCoreWebView2ControllerOptions();
        options.ProfileName = _accountId.ToString("D").ToLowerInvariant();
        await view.EnsureCoreWebView2Async(_environment, options);
        var entry = new TabEntry { Id = Guid.NewGuid().ToString(), View = view, Primary = primary };
        if (view.CoreWebView2 != null) Wire(view, entry);
        _tabs.Add(entry);
        _activeTabId = entry.Id;
        if (_synthetic && !url.StartsWith("http://127.0.0.1", StringComparison.Ordinal))
            url = url; // caller must pass fixture URL
        view.CoreWebView2!.Navigate(url);
        if (_host != null) { _host.Controls.Add(view); }
        Layout();
    }

    private void Wire(WebView2 view, TabEntry entry)
    {
        view.CoreWebView2!.NavigationStarting += (_, _) => entry.IsNavigating = true;
        view.CoreWebView2.NavigationCompleted += (_, e) =>
        {
            entry.IsNavigating = false;
            if (!e.IsSuccess) entry.LastError = $"navigation {e.WebErrorStatus}";
        };
        view.CoreWebView2.NewWindowRequested += (_, e) =>
        {
            e.Handled = true;
            OpenTab(e.Uri);
        };
        view.CoreWebView2.DownloadStarting += (_, e) =>
        {
            var dest = Path.Combine(Path.GetTempPath(), "native-compare-dl-" + Path.GetFileName(e.DownloadOperation.ResultFilePath));
            e.ResultFilePath = dest;
            e.Handled = false;
        };
    }

    public void SetSelected(bool selected) => Layout(selected);

    private void Layout(bool selectedAccount = false)
    {
        if (_host == null) return;
        foreach (var tab in _tabs)
        {
            if (!tab.View.IsHandleCreated) continue;
            var show = selectedAccount && tab.Id == _activeTabId;
            tab.View.Visible = show;
            tab.View.Enabled = show;
            if (!tab.View.Parent?.Equals(_host) == true) _host.Controls.Add(tab.View);
            tab.View.BringToFront();
        }
    }

    public void ReloadAll(bool skipIfNavigating)
    {
        foreach (var tab in _tabs)
        {
            if (skipIfNavigating && tab.IsNavigating) continue;
            tab.View.CoreWebView2?.Reload();
        }
    }

    public void Pause()
    {
        IsPaused = true;
        foreach (var tab in _tabs) { tab.View.Dispose(); }
        _tabs.Clear();
        _activeTabId = null;
    }

    public async Task ClearProfileAsync()
    {
        foreach (var tab in _tabs) tab.View.Dispose();
        _tabs.Clear();
        var options = _environment.CreateCoreWebView2ControllerOptions();
        options.ProfileName = _accountId.ToString("D").ToLowerInvariant();
        // Recreate environment profile by clearing via a ephemeral view
        using var tmp = new WebView2();
        await tmp.EnsureCoreWebView2Async(_environment, options);
        await tmp.CoreWebView2!.Profile.ClearBrowsingDataAsync();
        IsPaused = false;
    }

    public List<Dictionary<string, object?>> TabSnapshots(string platform) =>
        _tabs.Select((t, i) => new Dictionary<string, object?>
        {
            ["id"] = t.Id,
            ["primary"] = t.Primary,
            ["active"] = t.Id == _activeTabId,
            ["location"] = t.View.Source?.GetLeftPart(UriPartial.Path),
            ["loading"] = t.IsNavigating,
            ["crashed"] = false,
            ["error"] = t.LastError
        }).ToList();

    public AccountWebResume ExportResume() => new()
    {
        AccountId = _accountId,
        ActiveTabId = _activeTabId,
        Tabs = _tabs.Select(t => new TabResumeState { TabId = t.Id, Url = t.View.Source?.ToString() ?? "", Primary = t.Primary }).ToList()
    };

    public async Task<string?> ReadStorageKeyAsync(string key)
    {
        var view = ActiveView;
        if (view?.CoreWebView2 == null) return null;
        var result = await view.CoreWebView2.ExecuteScriptAsync($"localStorage.getItem('{key}')");
        return result.Trim('"');
    }
}