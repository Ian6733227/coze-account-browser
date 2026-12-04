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
    private readonly LaunchOptions _launch;
    private readonly SyntheticFixtureServer? _fixture;
    private readonly ControlPipeServer _control;
    private bool _allowClose;
    private readonly Dictionary<Guid, AccountWebSession> _sessions = new();
    private CoreWebView2Environment? _environment;
    private Guid? _selected;
    private bool _busy;
    private readonly Panel _webHost = new() { Dock = DockStyle.Fill };
    private readonly ListView _sidebar = new() { Dock = DockStyle.Fill, View = View.Details, FullRowSelect = true };
    private readonly Panel _overlay = new() { Dock = DockStyle.Fill, BackColor = Color.Transparent };
    private readonly ComboBox _platformFilter = new() { DropDownStyle = ComboBoxStyle.DropDownList };
    private readonly ComboBox _themeBox = new() { DropDownStyle = ComboBoxStyle.DropDownList };
    private readonly ComboBox _refreshBox = new() { DropDownStyle = ComboBoxStyle.DropDownList };
    private readonly CheckBox _showHidden = new() { Text = "显示隐藏" };
    private readonly TabControl _tabs = new() { Dock = DockStyle.Top, Height = 32 };
    private readonly NotifyIcon _tray = new();
    private System.Windows.Forms.Timer? _refreshTimer;
    private string _shutdownNonce = Guid.NewGuid().ToString();

    public MainForm(DataPaths paths, SharedConfig config, AccountStore store, string token, LaunchOptions launch)
    {
        _paths = paths;
        _config = config;
        _store = store;
        _launch = launch;
        var synthetic = launch.Synthetic;
        if (synthetic)
        {
            _fixture = new SyntheticFixtureServer();
            _fixture.Start();
        }
        Text = config.Identity.DisplayName;
        Width = 1280;
        Height = 840;
        StartPosition = FormStartPosition.CenterScreen;
        KeyPreview = true;
        BuildLayout();
        _control = new ControlPipeServer(paths, token, DispatchOnUi);
        _control.Start();
        FormClosing += OnFormClosing;
        Shown += async (_, _) =>
        {
            InitChromeFromStore();
            await EnsureEnvironmentAsync();
            await BootstrapAllAccountsAsync();
            ReloadSidebar();
            ApplyTheme();
            ScheduleRefreshTimer();
            if (_launch.SelfTest)
            {
                var manifest = _launch.QaManifest ?? Path.Combine(_paths.Root, "self-test-results.json");
                var code = await new SelfTestRunner(this, _paths, manifest).RunAsync();
                _allowClose = true;
                ShutdownReceiptWriter.Write(_paths, _shutdownNonce);
                Close();
                Environment.ExitCode = code;
            }
        };
        _tray.Icon = SystemIcons.Application;
        _tray.Text = config.Identity.DisplayName;
        _tray.Visible = true;
        _tray.DoubleClick += (_, _) => RestoreFromTray();
        var trayMenu = new ContextMenuStrip();
        trayMenu.Items.Add("打开窗口", null, (_, _) => RestoreFromTray());
        trayMenu.Items.Add("退出", null, (_, _) => { _allowClose = true; Application.Exit(); });
        _tray.ContextMenuStrip = trayMenu;
    }

    private void InitChromeFromStore()
    {
        var themeIdx = Math.Max(0, _config.Themes.Keys.ToList().IndexOf(_store.Ui.Theme));
        _themeBox.SelectedIndex = themeIdx;
        var mins = _store.Ui.RefreshMinutes;
        _refreshBox.SelectedIndex = mins switch { 15 => 1, 30 => 2, 60 => 3, 1440 => 4, _ => 0 };
        _showHidden.Checked = _store.Ui.ShowArchived;
    }

    private void BuildLayout()
    {
        _sidebar.Columns.Add("账号", 220);
        var top = new FlowLayoutPanel { Dock = DockStyle.Top, Height = 36, AutoSize = true };
        _platformFilter.Items.Add("全部");
        foreach (var (id, def) in _config.Platforms.OrderBy(p => p.Key)) _platformFilter.Items.Add(def.Label);
        _platformFilter.SelectedIndex = 0;
        _platformFilter.SelectedIndexChanged += (_, _) => { _store.SetPlatformView(SelectedPlatformId()); ReloadSidebar(); };
        foreach (var (id, def) in _config.Themes.OrderBy(t => t.Key)) _themeBox.Items.Add(def.Label);
        _themeBox.SelectedIndexChanged += (_, _) =>
        {
            var themeId = _config.Themes.Keys.ElementAt(Math.Max(0, _themeBox.SelectedIndex));
            _store.SetTheme(themeId);
            ApplyTheme();
        };
        foreach (var (m, label) in new[] { (0, "刷新关"), (15, "15分"), (30, "30分"), (60, "60分"), (1440, "24时") })
            _refreshBox.Items.Add(label);
        _refreshBox.SelectedIndex = 0;
        _refreshBox.SelectedIndexChanged += (_, _) =>
        {
            var mins = new[] { 0, 15, 30, 60, 1440 }[Math.Max(0, _refreshBox.SelectedIndex)];
            _store.SetRefreshMinutes(mins);
            ScheduleRefreshTimer();
        };
        _showHidden.CheckedChanged += (_, _) => { _store.SetShowArchived(_showHidden.Checked); ReloadSidebar(); };
        var addBtn = new Button { Text = "添加" };
        addBtn.Click += (_, _) => AddAccount();
        top.Controls.AddRange(new Control[] { _platformFilter, addBtn, _showHidden, _themeBox, _refreshBox });
        var footer = new FlowLayoutPanel { Dock = DockStyle.Bottom, Height = 36 };
        var refreshBtn = new Button { Text = "刷新" };
        refreshBtn.Click += (_, _) => RefreshAllOpen();
        var moreBtn = new Button { Text = "更多" };
        moreBtn.Click += (_, e) => ShowMoreMenu(moreBtn);
        footer.Controls.Add(refreshBtn);
        footer.Controls.Add(moreBtn);
        var split = new SplitContainer { Dock = DockStyle.Fill, SplitterDistance = _store.Ui.SidebarCollapsed ? 72 : 240 };
        split.Panel1.Controls.Add(_sidebar);
        split.Panel2.Controls.Add(_webHost);
        split.Panel2.Controls.Add(_tabs);
        split.Panel2.Controls.Add(_overlay);
        _overlay.Visible = false;
        _overlay.BringToFront();
        Controls.Add(split);
        Controls.Add(footer);
        Controls.Add(top);
        _sidebar.MouseDoubleClick += (_, _) => EditSelected();
        _sidebar.MouseUp += SidebarMouseUp;
        _sidebar.SelectedIndexChanged += (_, _) =>
        {
            if (_sidebar.SelectedItems.Count == 0) return;
            SelectAccount((Guid)_sidebar.SelectedItems[0].Tag);
        };
    }

    private string SelectedPlatformId()
    {
        if (_platformFilter.SelectedIndex <= 0) return "all";
        return _config.Platforms.Keys.OrderBy(k => k).ElementAt(_platformFilter.SelectedIndex - 1);
    }

    private async Task EnsureEnvironmentAsync()
    {
        _environment ??= await CoreWebView2Environment.CreateAsync(null, Path.Combine(_paths.Root, "WebView2Shared"));
    }

    private async Task BootstrapAllAccountsAsync()
    {
        var startup = _store.StartupSelection();
        _selected = startup?.accountId ?? _store.OrderedAccounts().FirstOrDefault(a => !a.Archived)?.Id;
        foreach (var account in _store.OrderedAccounts().Where(a => !a.Archived && !_store.IsPaused(a.Id)))
        {
            var session = SessionFor(account);
            session.AttachHost(_webHost);
            var platform = account.Platform ?? "coze";
            var home = HomeUrl(platform, account.Id);
            var saved = _store.Ui.WebResume.FirstOrDefault(w => w.AccountId == account.Id);
            if (saved != null && saved.Tabs.Count > 0)
                await session.RestoreAsync(saved, () => HomeUrl(platform, account.Id));
            else if (account.Id == startup?.accountId)
                await session.EnsurePrimaryAsync(startup?.url ?? home);
            else
                await session.EnsurePrimaryAsync(home);
        }
        if (_selected != null) SelectAccount(_selected.Value);
    }

    private string HomeUrl(string platform, Guid accountId) =>
        _launch.Synthetic && _fixture != null ? _fixture.HomeUrl(platform, accountId) : _config.Platforms[platform].Home;

    private AccountWebSession SessionFor(AccountRecord account)
    {
        if (_sessions.TryGetValue(account.Id, out var s)) return s;
        s = new AccountWebSession(account.Id, account.Platform ?? "coze", _environment!, _launch.Synthetic);
        s.AttachHost(_webHost);
        _sessions[account.Id] = s;
        return s;
    }

    private void SelectAccount(Guid id)
    {
        if (_store.IsPaused(id))
        {
            _store.SetPaused(id, false);
            var account = _store.Get(id);
            SessionFor(account).OpenTab(HomeUrl(account.Platform ?? "coze", id));
        }
        _selected = id;
        foreach (var (aid, session) in _sessions) session.SetSelected(aid == id);
        _store.SetResume(id, SessionFor(_store.Get(id)).ActiveView?.Source?.ToString());
        ReloadSidebar();
        LayoutTabs();
    }

    private void ReloadSidebar()
    {
        _sidebar.Items.Clear();
        foreach (var account in _store.OrderedAccounts().Where(Visible))
        {
            var num = _store.AccountNumber(account.Id);
            var item = new ListViewItem(_store.Ui.SidebarCollapsed ? $"#{num}" : $"#{num} {account.DisplayName}") { Tag = account.Id };
            _sidebar.Items.Add(item);
        }
    }

    private bool Visible(AccountRecord a) =>
        _config.MatchesPlatform(a, _store.Ui.PlatformView) && (!a.Archived || _store.Ui.ShowArchived || a.Id == _selected);

    private void LayoutTabs()
    {
        _tabs.TabPages.Clear();
        if (_selected == null || !_sessions.TryGetValue(_selected.Value, out var session)) return;
        var snaps = session.TabSnapshots(_store.Get(_selected.Value).Platform ?? "coze");
        foreach (var snap in snaps)
        {
            var page = new TabPage($"页{_tabs.TabPages.Count + 1}");
            _tabs.TabPages.Add(page);
        }
    }

    private Dictionary<string, object?> DispatchOnUi(Dictionary<string, object?> request)
    {
        if (InvokeRequired) return (Dictionary<string, object?>)Invoke(() => DispatchOnUi(request))!;
        return HandleControl(request);
    }

    private Dictionary<string, object?> HandleControl(Dictionary<string, object?> request)
    {
        var command = request["command"]?.ToString() ?? "";
        if (!new[] { "status", "accounts" }.Contains(command) && _busy)
            throw new ControlException("UI_BUSY", "请先保存或取消正在打开的编辑/确认窗口。");
        if (command == "accounts") return new() { ["protocolVersion"] = 1, ["accounts"] = SnapshotAccounts() };
        var homes = _config.Platforms.ToDictionary(p => p.Key, p => _launch.Synthetic && _fixture != null ? _fixture.BaseUrl : p.Value.Home);
        return command switch
        {
            "switch" => MutateSwitch(request["account"]?.ToString()),
            "open" => MutateOpen(request, homes),
            "open-all" => MutateOpenAll(homes),
            "sidebar" => MutateSidebar(request),
            "status" => Snapshot(),
            _ => throw new ControlException("UNSUPPORTED_COMMAND", "不支持该控制命令。")
        };
    }

    private Dictionary<string, object?> MutateSwitch(string? selector)
    {
        var account = AccountResolver.Resolve(_store, selector, _selected);
        if (account.Archived) throw new ControlException("ACCOUNT_ARCHIVED", "该账号已停用");
        SelectAccount(account.Id);
        WindowState = FormWindowState.Normal;
        Show();
        return Snapshot();
    }

    private Dictionary<string, object?> MutateOpen(Dictionary<string, object?> request, Dictionary<string, string> homes)
    {
        var account = AccountResolver.Resolve(_store, request.GetValueOrDefault("account")?.ToString(), _selected);
        var url = request["url"]?.ToString() ?? throw new ControlException("INVALID_REQUEST", "缺少 url");
        if (_launch.Synthetic) throw new ControlException("INVALID_URL", "合成模式请使用 fixture URL");
        var normalized = URLPolicy.AccountPageURL(url, account.Platform ?? "coze", homes);
        SessionFor(account).OpenTab(normalized);
        SelectAccount(account.Id);
        return Snapshot();
    }

    private Dictionary<string, object?> MutateOpenAll(Dictionary<string, string> homes)
    {
        foreach (var account in _store.OrderedAccounts().Where(a => !a.Archived && !_store.IsPaused(a.Id)))
        {
            var platform = account.Platform ?? "coze";
            SessionFor(account).OpenTab(HomeUrl(platform, account.Id));
        }
        return Snapshot();
    }

    private Dictionary<string, object?> MutateSidebar(Dictionary<string, object?> request)
    {
        var collapsed = bool.Parse(request["collapsed"]?.ToString() ?? "false");
        _store.SetSidebarCollapsed(collapsed);
        ReloadSidebar();
        return Snapshot();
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
            ["paused"] = _store.IsPaused(a.Id),
            ["loading"] = _sessions.TryGetValue(a.Id, out var s2) && s2.IsLoading,
            ["crashed"] = false,
            ["error"] = null
        }).ToList();

    private List<Dictionary<string, object?>> SnapshotPages()
    {
        if (_selected == null || !_sessions.TryGetValue(_selected.Value, out var session)) return new();
        return session.TabSnapshots(_store.Get(_selected.Value).Platform ?? "coze");
    }

    public bool AllNonHiddenRunning()
    {
        var open = _store.OrderedAccounts().Where(a => !a.Archived && !_store.IsPaused(a.Id));
        return open.All(a => _sessions.TryGetValue(a.Id, out var s) && s.IsRunning);
    }

    public async Task<bool> VerifyIsolationAsync()
    {
        foreach (var account in _store.Accounts.Take(5))
        {
            if (!_sessions.TryGetValue(account.Id, out var session)) continue;
            var platform = account.Platform ?? "coze";
            var key = $"native-compare.{platform}.{account.Id:D}";
            var val = await session.ReadStorageKeyAsync(key);
            if (val != account.Id.ToString()) return false;
        }
        return true;
    }

    public string QaBenchStatusJson()
    {
        try
        {
            var pids = _sessions.Values
                .Select(s => s.ActiveView?.CoreWebView2?.BrowserProcessId)
                .Where(p => p is > 0)
                .Distinct()
                .ToList();
            return JsonSerializer.Serialize(new { qaOnly = true, browserProcessIds = pids, loadedSessions = _sessions.Count(s => s.Value.IsRunning) });
        }
        catch { return "{}"; }
    }

    private void SetBusy(bool busy)
    {
        _busy = busy;
        _overlay.Visible = busy;
        _overlay.BringToFront();
    }

    private void RefreshAllOpen()
    {
        if (_busy) return;
        foreach (var session in _sessions.Values.Where(s => s.IsRunning)) session.ReloadAll(skipIfNavigating: true);
    }

    private void ScheduleRefreshTimer()
    {
        _refreshTimer?.Stop();
        var mins = _store.Ui.RefreshMinutes;
        if (mins <= 0) return;
        _refreshTimer = new System.Windows.Forms.Timer { Interval = mins * 60_000 };
        _refreshTimer.Tick += (_, _) => RefreshAllOpen();
        _refreshTimer.Start();
    }

    private void ApplyTheme()
    {
        var theme = _config.Themes.GetValueOrDefault(_store.Ui.Theme) ?? _config.Themes["classic"];
        BackColor = ColorFromHex(theme.Colors.GetValueOrDefault("surface", "#ffffff"));
        _sidebar.BackColor = ColorFromHex(theme.Colors.GetValueOrDefault("sidebar", "#f7f7f5"));
    }

    private static Color ColorFromHex(string hex)
    {
        var v = Convert.ToInt32(hex.TrimStart('#'), 16);
        return Color.FromArgb((v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff);
    }

    private void AddAccount()
    {
        SetBusy(true);
        using var dlg = new Form { Text = "添加账号", Width = 360, Height = 200, StartPosition = FormStartPosition.CenterParent };
        var name = new TextBox { Text = "新账号", Dock = DockStyle.Top };
        var platform = new ComboBox { Dock = DockStyle.Top, DropDownStyle = ComboBoxStyle.DropDownList };
        foreach (var (id, def) in _config.Platforms) platform.Items.Add(def.Label);
        platform.SelectedIndex = 0;
        dlg.Controls.Add(platform);
        dlg.Controls.Add(name);
        if (dlg.ShowDialog(this) == DialogResult.OK)
        {
            var pid = _config.Platforms.Keys.ElementAt(platform.SelectedIndex);
            var record = _store.Add(name.Text, "", true, pid);
            SessionFor(record).OpenTab(HomeUrl(pid, record.Id));
            SelectAccount(record.Id);
            ReloadSidebar();
        }
        SetBusy(false);
    }

    private void EditSelected()
    {
        if (_sidebar.SelectedItems.Count == 0) return;
        var id = (Guid)_sidebar.SelectedItems[0].Tag;
        var account = _store.Get(id);
        SetBusy(true);
        using var dlg = new Form { Text = "编辑账号", Width = 360, Height = 220, StartPosition = FormStartPosition.CenterParent };
        var name = new TextBox { Text = account.Name, Dock = DockStyle.Top };
        var note = new TextBox { Text = account.Note, Dock = DockStyle.Top };
        var useProfile = new CheckBox { Text = "使用网页昵称", Checked = account.UseProfileName, Dock = DockStyle.Top };
        dlg.Controls.Add(useProfile);
        dlg.Controls.Add(note);
        dlg.Controls.Add(name);
        if (dlg.ShowDialog(this) == DialogResult.OK)
        {
            _store.Edit(id, name.Text, note.Text, useProfile.Checked, null, null);
            ReloadSidebar();
        }
        SetBusy(false);
    }

    private void SidebarMouseUp(object? sender, MouseEventArgs e)
    {
        if (e.Button != MouseButtons.Right) return;
        var item = _sidebar.GetItemAt(e.X, e.Y);
        if (item == null) return;
        var id = (Guid)item.Tag;
        var menu = new ContextMenuStrip();
        menu.Items.Add("编辑", null, (_, _) => { _sidebar.SelectedItems.Clear(); item.Selected = true; EditSelected(); });
        menu.Items.Add("暂停", null, (_, _) => { _sessions[id].Pause(); _store.SetPaused(id, true); });
        menu.Items.Add("隐藏/恢复", null, (_, _) => { _store.ToggleArchive(id); ReloadSidebar(); });
        menu.Items.Add("仅清除登录", null, (_, _) => ClearData(id));
        menu.Items.Add("删除", null, (_, _) => DeleteAccount(id));
        menu.Show(_sidebar, e.Location);
    }

    private void ClearData(Guid id)
    {
        if (MessageBox.Show("仅清除该账号登录资料？其它账号不受影响。", "确认", MessageBoxButtons.OKCancel, MessageBoxIcon.Warning) != DialogResult.OK) return;
        SetBusy(true);
        try
        {
            _sessions[id].ClearProfileAsync().GetAwaiter().GetResult();
            var account = _store.Get(id);
            SessionFor(account).EnsurePrimaryAsync(HomeUrl(account.Platform ?? "coze", id)).GetAwaiter().GetResult();
        }
        catch (Exception ex) { MessageBox.Show(ex.Message); }
        SetBusy(false);
    }

    private void DeleteAccount(Guid id)
    {
        var account = _store.Get(id);
        if (MessageBox.Show($"删除 #{_store.AccountNumber(id)} {account.Name}？", "确认", MessageBoxButtons.OKCancel, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) != DialogResult.OK) return;
        SetBusy(true);
        try
        {
            _sessions[id].ClearProfileAsync().GetAwaiter().GetResult();
            _sessions.Remove(id);
            _store.Remove(id);
            ReloadSidebar();
        }
        catch (Exception ex) { MessageBox.Show("清除失败，条目保留：" + ex.Message); }
        SetBusy(false);
    }

    private void ShowMoreMenu(Control anchor)
    {
        var menu = new ContextMenuStrip();
        menu.Items.Add("帮助", null, (_, _) => new HelpForm().ShowDialog(this));
        menu.Items.Add("检查更新", null, (_, _) =>
        {
            MessageBox.Show(UpdateVerifier.FeedPublished() ? "原生通道已配置，helper 负责安装/回退。" : "原生更新尚未发布。");
        });
        var uni = menu.Items.Add("统一登录（敬请期待）");
        uni.Enabled = false;
        menu.Show(anchor, new Point(0, anchor.Height));
    }

    private void OnFormClosing(object? sender, FormClosingEventArgs e)
    {
        if (_allowClose) return;
        if (e.CloseReason == CloseReason.UserClosing)
        {
            e.Cancel = true;
            Hide();
            _tray.ShowBalloonTip(1000, Text, "已最小化到通知区域", ToolTipIcon.Info);
        }
    }

    private void RestoreFromTray()
    {
        Show();
        WindowState = FormWindowState.Normal;
        Activate();
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        PersistState();
        ShutdownReceiptWriter.Write(_paths, _shutdownNonce);
        base.OnFormClosed(e);
    }

    private void PersistState()
    {
        var states = _sessions.Select(kv => kv.Value.ExportResume()).ToList();
        _store.SaveWebResume(states);
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            _control.Dispose();
            _fixture?.Dispose();
            _tray.Dispose();
        }
        base.Dispose(disposing);
    }
}