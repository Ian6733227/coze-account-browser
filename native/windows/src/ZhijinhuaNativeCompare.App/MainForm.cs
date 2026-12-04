using System.Text.Json;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Zhijinhua.NativeCompare.Core;

namespace Zhijinhua.NativeCompare.App;

public sealed class MainForm : Form
{
    private readonly DataPaths _paths;
    private readonly SharedConfig _config;
    private readonly AccountStore _store;
    private readonly ControlPipeServer _control;
    private readonly Panel _sidebar = new() { Width = 240 };
    private readonly Panel _webHost = new() { Dock = DockStyle.Fill };
    private readonly FlowLayoutPanel _accountList = new() { Dock = DockStyle.Fill, FlowDirection = FlowDirection.TopDown, AutoScroll = true };
    private readonly Panel _footer = new() { Height = 36, Dock = DockStyle.Bottom };
    private CoreWebView2Environment? _environment;
    private readonly Dictionary<Guid, AccountWebSession> _sessions = new();
    private Guid? _selected;
    private bool _busy;

    public MainForm(DataPaths paths, SharedConfig config, AccountStore store, string token)
    {
        _paths = paths;
        _config = config;
        _store = store;
        Text = config.Identity.DisplayName;
        Width = 1280;
        Height = 800;
        StartPosition = FormStartPosition.CenterScreen;
        var split = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 2 };
        split.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, _store.Ui.SidebarCollapsed ? 64 : 240));
        split.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        split.Controls.Add(_sidebar, 0, 0);
        split.Controls.Add(_webHost, 1, 0);
        Controls.Add(split);
        Controls.Add(_footer);
        _sidebar.Controls.Add(_accountList);
        var refresh = new Button { Text = "刷新", AutoSize = true };
        refresh.Click += (_, _) => RefreshOpenPages();
        var more = new Button { Text = "更多", AutoSize = true };
        more.Click += (_, _) => ShowMoreMenu(more);
        _footer.Controls.Add(refresh);
        _footer.Controls.Add(more);
        FormClosing += (_, e) =>
        {
            if (e.CloseReason == CloseReason.UserClosing)
            {
                e.Cancel = true;
                WindowState = FormWindowState.Minimized;
            }
        };
        _control = new ControlPipeServer(paths, token, HandleControl);
        _control.Start();
        Shown += async (_, _) =>
        {
            await EnsureEnvironmentAsync();
            BootstrapSessions();
            ReloadSidebar();
        };
    }

    private async Task EnsureEnvironmentAsync()
    {
        if (_environment != null) return;
        var userData = Path.Combine(_paths.Root, "WebView2Shared");
        _environment = await CoreWebView2Environment.CreateAsync(null, userData);
    }

    private void BootstrapSessions()
    {
        var startup = _store.StartupSelection();
        foreach (var account in _store.OrderedAccounts().Where(a => !a.Archived))
        {
            var session = SessionFor(account);
            if (startup?.accountId == account.Id)
            {
                _selected = account.Id;
                var platform = account.Platform ?? "coze";
                var home = _config.Platforms[platform].Home;
                session.EnsurePrimary(startup.Value.url ?? home);
            }
        }
        if (_selected == null)
            _selected = _store.OrderedAccounts().FirstOrDefault(a => !a.Archived)?.Id;
        LayoutWebView();
    }

    private AccountWebSession SessionFor(AccountRecord account)
    {
        if (_sessions.TryGetValue(account.Id, out var existing)) return existing;
        var session = new AccountWebSession(account.Id, _environment!, _config);
        _sessions[account.Id] = session;
        return session;
    }

    private void ReloadSidebar()
    {
        _accountList.Controls.Clear();
        var width = _store.Ui.SidebarCollapsed ? 64 : 240;
        _sidebar.Width = width;
        foreach (var account in _store.OrderedAccounts().Where(a => _config.MatchesPlatform(a, _store.Ui.PlatformView) && (!a.Archived || a.Id == _selected)))
        {
            var number = _store.AccountNumber(account.Id);
            var btn = new Button
            {
                Text = _store.Ui.SidebarCollapsed ? $"#{number}" : $"#{number} {account.DisplayName}",
                Width = width - 12,
                Tag = account.Id
            };
            btn.Click += (_, _) => SelectAccount(account.Id);
            _accountList.Controls.Add(btn);
        }
    }

    private void SelectAccount(Guid id)
    {
        _selected = id;
        LayoutWebView();
        ReloadSidebar();
    }

    private void LayoutWebView()
    {
        _webHost.Controls.Clear();
        if (_selected == null) return;
        var session = SessionFor(_store.Get(_selected.Value));
        var view = session.ActiveView;
        if (view == null) return;
        view.Dock = DockStyle.Fill;
        _webHost.Controls.Add(view);
    }

    private Dictionary<string, object?> HandleControl(Dictionary<string, object?> request)
    {
        var command = request["command"]?.ToString() ?? "";
        if (!new[] { "status", "accounts" }.Contains(command) && _busy)
            throw new ControlException("UI_BUSY", "请先保存或取消正在打开的编辑/确认窗口。");
        var homes = _config.Platforms.ToDictionary(p => p.Key, p => p.Value.Home);
        return command switch
        {
            "accounts" => new() { ["protocolVersion"] = 1, ["accounts"] = SnapshotAccounts() },
            "switch" => SelectFromControl(request["account"]?.ToString()),
            "open" => OpenFromControl(request, homes),
            "open-all" => OpenAll(homes),
            "sidebar" => ToggleSidebar(request["collapsed"]?.ToString() == "True" || request["collapsed"] is bool b && b),
            _ => Snapshot()
        };
    }

    private Dictionary<string, object?> Snapshot() => new()
    {
        ["protocolVersion"] = 1,
        ["version"] = _config.Identity.Version,
        ["endpointVersion"] = NativeMetadata.IpcEndpointVersion,
        ["selected"] = _selected?.ToString() ?? "",
        ["sidebarCollapsed"] = _store.Ui.SidebarCollapsed,
        ["accounts"] = SnapshotAccounts(),
        ["pages"] = SnapshotPages()
    };

    private List<Dictionary<string, object?>> SnapshotAccounts() =>
        _store.Accounts.Select((a, i) => new Dictionary<string, object?>
        {
            ["number"] = i + 1,
            ["id"] = a.Id.ToString(),
            ["platform"] = a.Platform ?? "coze",
            ["name"] = a.DisplayName,
            ["archived"] = a.Archived,
            ["selected"] = a.Id == _selected,
            ["running"] = _sessions.TryGetValue(a.Id, out var s) && s.IsRunning,
            ["paused"] = _sessions.TryGetValue(a.Id, out var s2) && s2.IsPaused,
            ["loading"] = _sessions.TryGetValue(a.Id, out var s3) && s3.IsLoading,
            ["crashed"] = false,
            ["error"] = null
        }).ToList();

    private List<Dictionary<string, object?>> SnapshotPages()
    {
        if (_selected == null || !_sessions.TryGetValue(_selected.Value, out var session)) return new();
        return session.TabSnapshots();
    }

    private Dictionary<string, object?> SelectFromControl(string? selector)
    {
        var account = AccountResolver.Resolve(_store, selector, _selected);
        if (account.Archived) throw new ControlException("ACCOUNT_ARCHIVED", "该账号已停用");
        BeginInvoke(() => SelectAccount(account.Id));
        return Snapshot();
    }

    private Dictionary<string, object?> OpenFromControl(Dictionary<string, object?> request, Dictionary<string, string> homes)
    {
        var account = AccountResolver.Resolve(_store, request.GetValueOrDefault("account")?.ToString(), _selected);
        var url = request["url"]?.ToString() ?? throw new ControlException("INVALID_REQUEST", "缺少 url");
        var platform = account.Platform ?? "coze";
        var normalized = URLPolicy.AccountPageURL(url, platform, homes);
        BeginInvoke(() =>
        {
            var session = SessionFor(account);
            session.OpenTab(normalized);
            SelectAccount(account.Id);
            if (WindowState == FormWindowState.Minimized) WindowState = FormWindowState.Normal;
            Show();
        });
        return Snapshot();
    }

    private Dictionary<string, object?> OpenAll(Dictionary<string, string> homes)
    {
        BeginInvoke(() =>
        {
            foreach (var account in _store.OrderedAccounts().Where(a => !a.Archived))
            {
                var platform = account.Platform ?? "coze";
                SessionFor(account).EnsurePrimary(homes[platform]);
            }
        });
        return Snapshot();
    }

    private Dictionary<string, object?> ToggleSidebar(bool collapsed)
    {
        BeginInvoke(() =>
        {
            _store.SetSidebarCollapsed(collapsed);
            ReloadSidebar();
        });
        return Snapshot();
    }

    private void RefreshOpenPages()
    {
        foreach (var session in _sessions.Values.Where(s => s.IsRunning))
            session.ReloadAll();
    }

    private void ShowMoreMenu(Control anchor)
    {
        var menu = new ContextMenuStrip();
        menu.Items.Add("帮助", null, (_, _) => MessageBox.Show("离线帮助见 embedded/ui/help；教程视频路径见 native/shared/assets-manifest.json"));
        menu.Items.Add("检查更新", null, (_, _) =>
        {
            if (UpdateVerifier.FeedPublished())
                MessageBox.Show("原生更新通道已配置；生产安装需用户确认。");
            else
                MessageBox.Show("原生对照版更新通道尚未发布，不会下载 Electron 包。");
        });
        var placeholder = menu.Items.Add("统一登录（敬请期待）");
        placeholder.Enabled = false;
        menu.Show(anchor, new Point(0, anchor.Height));
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing) _control.Dispose();
        base.Dispose(disposing);
    }
}

internal sealed class AccountWebSession
{
    private readonly Guid _accountId;
    private readonly CoreWebView2Environment _environment;
    private readonly SharedConfig _config;
    private readonly List<WebView2> _tabs = new();
    private WebView2? _active;

    public AccountWebSession(Guid accountId, CoreWebView2Environment environment, SharedConfig config)
    {
        _accountId = accountId;
        _environment = environment;
        _config = config;
    }

    public bool IsPaused { get; private set; }
    public bool IsRunning => _tabs.Count > 0 && !IsPaused;
    public bool IsLoading => _tabs.Any(t => t.CoreWebView2?.IsLoading == true);
    public WebView2? ActiveView => _active;

    public async void EnsurePrimary(string url)
    {
        if (_tabs.Count == 0)
            await OpenTabAsync(url, primary: true);
        else if (_active?.CoreWebView2 != null && string.IsNullOrEmpty(_active.Source?.ToString()))
            _active.CoreWebView2.Navigate(url);
    }

    public void OpenTab(string url) => _ = OpenTabAsync(url, primary: false);

    private async Task OpenTabAsync(string url, bool primary)
    {
        var view = new WebView2 { Dock = DockStyle.Fill };
        var options = _environment.CreateCoreWebView2ControllerOptions();
        options.ProfileName = _accountId.ToString("D").ToLowerInvariant();
        await view.EnsureCoreWebView2Async(_environment, options);
        view.CoreWebView2!.NewWindowRequested += (_, e) =>
        {
            e.Handled = true;
            OpenTab(e.Uri);
        };
        view.CoreWebView2.Navigate(url);
        _tabs.Add(view);
        _active = view;
    }

    public void ReloadAll()
    {
        foreach (var tab in _tabs)
            tab.CoreWebView2?.Reload();
    }

    public List<Dictionary<string, object?>> TabSnapshots() =>
        _tabs.Select((tab, idx) => new Dictionary<string, object?>
        {
            ["id"] = $"tab-{idx}",
            ["primary"] = idx == 0,
            ["active"] = tab == _active,
            ["location"] = tab.Source?.GetLeftPart(UriPartial.Path),
            ["loading"] = tab.CoreWebView2?.IsLoading ?? false,
            ["crashed"] = false,
            ["error"] = null
        }).ToList();
}