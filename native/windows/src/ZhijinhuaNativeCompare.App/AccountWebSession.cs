using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Zhijinhua.NativeCompare.Core;

namespace Zhijinhua.NativeCompare.App;

internal interface IWebFileChooser
{
    string? PickOpenFile(IWin32Window? owner, string filter);
    string? PickSaveFile(IWin32Window? owner, string suggestedName);
}

internal sealed class NativeWebFileChooser : IWebFileChooser
{
    public string? PickOpenFile(IWin32Window? owner, string filter)
    {
        using var dlg = new OpenFileDialog { Filter = filter };
        return dlg.ShowDialog(owner) == DialogResult.OK ? dlg.FileName : null;
    }

    public string? PickSaveFile(IWin32Window? owner, string suggestedName)
    {
        using var dlg = new SaveFileDialog { FileName = suggestedName };
        return dlg.ShowDialog(owner) == DialogResult.OK ? dlg.FileName : null;
    }
}

internal sealed class FixtureWebFileChooser(string root) : IWebFileChooser
{
    public string? PickOpenFile(IWin32Window? owner, string filter) => null;
    public string PickSaveFile(IWin32Window? owner, string suggestedName) =>
        Path.Combine(root, $"qa-download-{Guid.NewGuid():N}.bin");
}

internal sealed class TabEntry
{
    public string Id { get; init; } = "";
    public WebView2 View { get; init; } = null!;
    public bool Primary { get; init; }
    public bool IsNavigating { get; set; }
    public bool PageReady { get; set; }
    public string? LastError { get; set; }
}

internal sealed class AccountWebSession
{
    private readonly Guid _accountId;
    private readonly string _platform;
    private readonly CoreWebView2Environment _environment;
    private readonly bool _synthetic;
    private readonly string? _fixtureOrigin;
    private readonly IWebFileChooser _files;
    private readonly Form? _owner;
    private readonly List<TabEntry> _tabs = new();
    private string? _activeTabId;
    private bool _isSelectedAccount;
    private string _colorScheme = "light";
    private Control? _host;
    public AccountQaMetrics Qa { get; } = new();
    public Action? OnPageReady { get; set; }
    public Action<Keys>? OnShortcut { get; set; }
    public Func<Keys, bool>? RecognizesShortcut { get; set; }

    public AccountWebSession(Guid accountId, string platform, CoreWebView2Environment environment, bool synthetic, string? fixtureOrigin, IWebFileChooser files, Form? owner)
    {
        _accountId = accountId;
        _platform = platform;
        _environment = environment;
        _synthetic = synthetic;
        _fixtureOrigin = fixtureOrigin;
        _files = files;
        _owner = owner;
    }

    public bool IsPaused { get; private set; }
    public bool IsRunning => _tabs.Count > 0 && !IsPaused;
    public bool IsLoading => _tabs.Any(t => t.IsNavigating);
    public bool IsPageReady => _tabs.Any(t => t.Id == _activeTabId && t.PageReady);
    public WebView2? ActiveView => _tabs.FirstOrDefault(t => t.Id == _activeTabId)?.View ?? _tabs.FirstOrDefault()?.View;
    public IEnumerable<WebView2> AllViews => _tabs.Select(t => t.View);

    public void AttachHost(Control host) => _host = host;

    public async Task EnsurePrimaryAsync(string url)
    {
        IsPaused = false;
        if (_tabs.Count == 0) await OpenTabAsync(url, primary: true, tabId: null);
    }

    public async Task WaitForPageReadyAsync(TimeSpan timeout)
    {
        var deadline = DateTime.UtcNow.Add(timeout);
        while (DateTime.UtcNow < deadline)
        {
            if (IsPageReady) return;
            if (_tabs.Count > 0 && !_tabs.Any(t => t.IsNavigating) && _tabs.All(t => t.LastError != null)) return;
            await Task.Delay(50);
        }
    }

    public string FilterResumeUrl(string url, Func<string> fallback)
    {
        if (string.IsNullOrWhiteSpace(url)) return fallback();
        if (_synthetic)
        {
            if (!Uri.TryCreate(url, UriKind.Absolute, out var u) || !FixtureNetworkGate.IsAllowedNavigation(u, true, _fixtureOrigin))
                return fallback();
            return url;
        }
        return url;
    }

    public async Task RestoreAsync(AccountWebResume saved, Func<string> fallbackUrl)
    {
        if (_tabs.Count > 0) return;
        string? active = null;
        foreach (var tab in saved.Tabs)
        {
            var url = FilterResumeUrl(tab.Url, fallbackUrl);
            var id = string.IsNullOrWhiteSpace(tab.TabId) ? null : tab.TabId;
            await OpenTabAsync(url, tab.Primary, id);
            if (!string.IsNullOrWhiteSpace(saved.ActiveTabId) && saved.ActiveTabId == tab.TabId) active = tab.TabId;
        }
        _activeTabId = active ?? saved.ActiveTabId ?? _tabs.FirstOrDefault()?.Id;
        Layout();
    }

    public void OpenTab(string url) => _ = OpenTabAsync(url, false, null);

    public Task OpenTabAsyncDefer(string uri) => OpenTabAsync(uri, false, null);

    private async Task OpenTabAsync(string url, bool primary, string? tabId)
    {
        if (!FixtureNetworkGate.IsAllowedNavigation(Uri.TryCreate(url, UriKind.Absolute, out var u) ? u : null, _synthetic, _fixtureOrigin))
            throw new InvalidOperationException("不允许的导航地址。");
        if (_tabs.Any(t => t.View.Source?.ToString() == url))
        {
            _activeTabId = _tabs.First(t => t.View.Source?.ToString() == url).Id;
            Layout();
            return;
        }
        var entry = await CreateTabAsync(primary, tabId);
        entry.View.CoreWebView2!.Navigate(url);
        Layout();
    }

    private async Task<TabEntry> CreateTabAsync(bool primary, string? tabId) {
        if (_tabs.Count >= 32) throw new InvalidOperationException("该账号页面过多，请先关闭不用的页面。");
        var view = new ShortcutWebView2 { Dock = DockStyle.Fill, Visible = false };
        if (_host == null) throw new InvalidOperationException("网页容器未连接");
        _host.Controls.Add(view);
        view.CreateControl();
        try {
            var options = _environment.CreateCoreWebView2ControllerOptions();
            options.ProfileName = _accountId.ToString("D").ToLowerInvariant();
            await view.EnsureCoreWebView2Async(_environment, options);
            view.CoreWebView2.Profile.PreferredColorScheme = _colorScheme == "dark" ? CoreWebView2PreferredColorScheme.Dark : CoreWebView2PreferredColorScheme.Light;
            var entry = new TabEntry { Id = tabId ?? Guid.NewGuid().ToString(), View = view, Primary = primary };
            Wire(view, entry);
            _tabs.Add(entry); _activeTabId = entry.Id;
            return entry;
        } catch { view.Dispose(); throw; }
    }

    private void Wire(WebView2 view, TabEntry entry)
    {
        if (view is ShortcutWebView2 shortcuts) {
            shortcuts.DispatchShortcut = keys => {
                if (RecognizesShortcut?.Invoke(keys) != true) return false;
                view.BeginInvoke(new Action(() => OnShortcut?.Invoke(keys)));
                return true;
            };
        }
        if (_synthetic) {
            view.CoreWebView2!.AddWebResourceRequestedFilter("*", CoreWebView2WebResourceContext.All);
            view.CoreWebView2.WebResourceRequested += (_, e) => {
                if (!FixtureNetworkGate.IsAllowedNavigation(Uri.TryCreate(e.Request.Uri, UriKind.Absolute, out var u) ? u : null, true, _fixtureOrigin)) {
                    e.Response = _environment.CreateWebResourceResponse(new MemoryStream(), 403, "Synthetic fixture only", "Content-Type: text/plain");
                }
            };
        }
        view.CoreWebView2!.NavigationStarting += (_, e) =>
        {
            if (!FixtureNetworkGate.IsAllowedNavigation(Uri.TryCreate(e.Uri, UriKind.Absolute, out var u) ? u : null, _synthetic, _fixtureOrigin))
            {
                e.Cancel = true;
                entry.LastError = "blocked_scheme";
                return;
            }
            entry.IsNavigating = true;
            entry.PageReady = false;
        };
        view.CoreWebView2.NavigationCompleted += async (_, e) =>
        {
            entry.IsNavigating = false;
            if (!e.IsSuccess) entry.LastError = $"navigation {e.WebErrorStatus}";
            else
            {
                entry.PageReady = true;
                if (view == ActiveView) OnPageReady?.Invoke();
                if (!_synthetic) return;
                Qa.LastNavigationAt = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds();
                try
                {
                    var vis = await view.CoreWebView2.ExecuteScriptAsync("document.visibilityState");
                    Qa.VisibilityState = vis.Trim('"');
                    var ticks = await view.CoreWebView2.ExecuteScriptAsync("window.__timerTicks||0");
                    Qa.TimerTicks = int.TryParse(ticks, out var t) ? t : 0;
                    var bg = await view.CoreWebView2.ExecuteScriptAsync("window.__bgEvents||0");
                    Qa.BackgroundEvents = int.TryParse(bg, out var b) ? b : 0;
                }
                catch { /* qa optional */ }
            }
        };
        view.CoreWebView2.NewWindowRequested += async (_, e) =>
        {
            var deferral = e.GetDeferral();
            try
            {
                if (!FixtureNetworkGate.IsAllowedNavigation(Uri.TryCreate(e.Uri, UriKind.Absolute, out var u) ? u : null, _synthetic, _fixtureOrigin))
                {
                    e.Handled = true;
                    return;
                }
                e.Handled = true;
                var child = await CreateTabAsync(false, null);
                e.NewWindow = child.View.CoreWebView2;
                Layout();
            }
            finally { deferral.Complete(); }
        };
        view.CoreWebView2.DownloadStarting += (_, e) =>
        {
            var deferral = e.GetDeferral();
            view.BeginInvoke(() =>
            {
                try
                {
                    e.Handled = true;
                    var name = Path.GetFileName(e.ResultFilePath);
                    var dest = _files.PickSaveFile(_owner, name);
                    if (dest == null) { e.Cancel = true; return; }
                    e.ResultFilePath = dest;
                }
                catch (Exception) { e.Cancel = true; }
                finally { deferral.Complete(); }
            });
        };
    }

    public void SetSelected(bool selected)
    {
        _isSelectedAccount = selected;
        Layout();
    }

    public void SetPreferredColorScheme(string scheme)
    {
        _colorScheme = scheme;
        foreach (var tab in _tabs)
        {
            if (tab.View.CoreWebView2?.Profile == null) continue;
            tab.View.CoreWebView2.Profile.PreferredColorScheme = scheme switch
            {
                "dark" => CoreWebView2PreferredColorScheme.Dark,
                "light" => CoreWebView2PreferredColorScheme.Light,
                _ => CoreWebView2PreferredColorScheme.Auto
            };
        }
    }

    public void ActivateTab(string tabId)
    {
        if (_tabs.Any(t => t.Id == tabId))
        {
            _activeTabId = tabId;
            Layout();
        }
    }

    public void CloseTab(string tabId)
    {
        var tab = _tabs.FirstOrDefault(t => t.Id == tabId);
        if (tab == null || tab.Primary) return;
        tab.View.Dispose();
        _tabs.Remove(tab);
        if (_activeTabId == tabId) _activeTabId = _tabs.FirstOrDefault()?.Id;
        Layout();
    }

    private void Layout()
    {
        if (_host == null) return;
        foreach (var tab in _tabs)
        {
            if (!tab.View.IsHandleCreated) continue;
            var show = _isSelectedAccount && tab.Id == _activeTabId;
            tab.View.Visible = show;
            tab.View.Enabled = show;
            if (!Equals(tab.View.Parent, _host)) _host.Controls.Add(tab.View);
            if (show) tab.View.BringToFront();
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
        foreach (var tab in _tabs) tab.View.Dispose();
        _tabs.Clear();
        _activeTabId = null;
    }

    public async Task ClearProfileAsync()
    {
        foreach (var tab in _tabs) tab.View.Dispose();
        _tabs.Clear();
        _activeTabId = null;
        var options = _environment.CreateCoreWebView2ControllerOptions();
        options.ProfileName = _accountId.ToString("D").ToLowerInvariant();
        using var tmp = new WebView2();
        _host?.Controls.Add(tmp); tmp.CreateControl();
        await tmp.EnsureCoreWebView2Async(_environment, options);
        await tmp.CoreWebView2!.Profile.ClearBrowsingDataAsync();
        IsPaused = false;
    }

    public List<Dictionary<string, object?>> TabSnapshots(string platform) =>
        _tabs.Select(t => new Dictionary<string, object?>
        {
            ["id"] = t.Id,
            ["primary"] = t.Primary,
            ["active"] = t.Id == _activeTabId,
            ["location"] = t.View.Source?.GetLeftPart(UriPartial.Path),
            ["loading"] = t.IsNavigating,
            ["pageReady"] = t.PageReady,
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
        var view = ActiveView ?? _tabs.FirstOrDefault()?.View;
        if (view?.CoreWebView2 == null) return null;
        var jsonKey = System.Text.Json.JsonSerializer.Serialize(key);
        var result = await view.CoreWebView2.ExecuteScriptAsync($"localStorage.getItem({jsonKey})");
        if (result == "null") return null;
        return result.Trim('"');
    }

    public async Task<string?> ReadCookieMarkerAsync()
    {
        var view = ActiveView ?? _tabs.FirstOrDefault()?.View;
        if (view?.CoreWebView2 == null) return null;
        var cookies = await view.CoreWebView2.CookieManager.GetCookiesAsync(view.Source?.ToString());
        return cookies.FirstOrDefault(c => c.Name == "fixture_account")?.Value;
    }

    internal async Task WritePersistenceProbeAsync(string value) {
        if (!_synthetic || ActiveView?.CoreWebView2 is not { } web) throw new InvalidOperationException("仅限合成页面");
        var text = System.Text.Json.JsonSerializer.Serialize(value);
        await web.ExecuteScriptAsync("localStorage.setItem('cold-restart-proof'," + text + ");document.cookie='cold_restart='+encodeURIComponent(" + text + ")+';path=/;max-age=86400;SameSite=Lax'");
    }
    internal async Task<bool> VerifyPersistenceProbeAsync(string value) {
        if (!_synthetic || ActiveView?.CoreWebView2 is not { } web) return false;
        var stored = await ReadStorageKeyAsync("cold-restart-proof");
        var cookies = await web.CookieManager.GetCookiesAsync(ActiveView!.Source.ToString());
        return stored == value && cookies.Any(c => c.Name == "cold_restart" && c.Value == value);
    }

    public async Task<(string Name, string Avatar)?> ReadProfileAsync(string script)
    {
        var view = ActiveView;
        if (view?.CoreWebView2 == null || !IsPageReady) return null;
        var nonce = Guid.NewGuid().ToString("N");
        var completion = new TaskCompletionSource<(string Name, string Avatar)?>(TaskCreationOptions.RunContinuationsAsynchronously);
        EventHandler<CoreWebView2WebMessageReceivedEventArgs>? handler = null;
        handler = (_, e) =>
        {
            try
            {
                if (!Uri.TryCreate(e.Source, UriKind.Absolute, out var source) ||
                    !Uri.TryCreate(view.Source?.ToString(), UriKind.Absolute, out var current) ||
                    source.GetLeftPart(UriPartial.Authority) != current.GetLeftPart(UriPartial.Authority)) return;
                using var json = System.Text.Json.JsonDocument.Parse(e.WebMessageAsJson);
                var obj = json.RootElement;
                if (!obj.TryGetProperty("nonce", out var token) || token.GetString() != nonce) return;
                if (!obj.TryGetProperty("profile", out var profile) || profile.ValueKind != System.Text.Json.JsonValueKind.Object) { completion.TrySetResult(null); return; }
                var name = profile.TryGetProperty("name", out var n) && n.ValueKind == System.Text.Json.JsonValueKind.String ? n.GetString()?.Trim() ?? "" : "";
                var avatar = profile.TryGetProperty("avatarURL", out var a) && a.ValueKind == System.Text.Json.JsonValueKind.String ? a.GetString() ?? "" : "";
                completion.TrySetResult(name.Length is > 0 and <= 80 ? (name, avatar) : null);
            } catch { completion.TrySetResult(null); }
        };
        view.CoreWebView2.WebMessageReceived += handler;
        try
        {
            var key = System.Text.Json.JsonSerializer.Serialize(nonce);
            await view.CoreWebView2.ExecuteScriptAsync("(async()=>{let profile=null;try{profile=await (" + script + ");}catch{}window.chrome.webview.postMessage({nonce:" + key + ",profile});})()");
            return await completion.Task.WaitAsync(TimeSpan.FromSeconds(10));
        }
        catch (TimeoutException) { return null; }
        finally { view.CoreWebView2.WebMessageReceived -= handler; }
    }
}

internal sealed class AccountQaMetrics
{
    public string VisibilityState { get; set; } = "";
    public int TimerTicks { get; set; }
    public int BackgroundEvents { get; set; }
    public long LastNavigationAt { get; set; }
}

internal sealed class ShortcutWebView2 : WebView2
{
    [System.ComponentModel.Browsable(false)]
    [System.ComponentModel.DesignerSerializationVisibility(System.ComponentModel.DesignerSerializationVisibility.Hidden)]
    public Func<Keys, bool>? DispatchShortcut { get; set; }
    protected override bool ProcessCmdKey(ref Message message, Keys keyData) =>
        DispatchShortcut?.Invoke(keyData) == true || base.ProcessCmdKey(ref message, keyData);
}
