using System.Text.Json;
using Microsoft.Web.WebView2.Core;
using Microsoft.Web.WebView2.WinForms;
using Zhijinhua.NativeCompare.Core;

namespace Zhijinhua.NativeCompare.App;

internal sealed class MainForm : Form
{
    private readonly DataPaths _paths;
    private readonly SharedConfig _config;
    private readonly AccountStore _store;
    private readonly LaunchOptions _launch;
    private readonly SyntheticFixtureServer? _fixture;
    private readonly ControlPipeServer _control;
    private readonly IReadOnlyList<(string Id, string Label)> _platformsOrdered;
    private readonly IReadOnlyList<(string Id, string Label)> _themesOrdered;
    private readonly UpdateHelperEntry.WindowReadiness? _qaUpdate;
    private readonly UpdateHelperEntry.RestartFixture? _qaRestart;
    private UpdateHelperEntry.RestartFixture? _approvedRestart;
    private bool? _restartProbeApproval;
    private readonly ImageList _avatarImages = new() { ImageSize = new Size(32, 32) };
    private readonly Dictionary<Guid, AccountWebSession> _sessions = new();
    private readonly Dictionary<string, Guid> _lastSelectedByPlatform = new(StringComparer.Ordinal);
    private readonly IWebFileChooser _fileChooser;
    private CoreWebView2Environment? _environment;
    private Guid? _selected;
    private bool _busy;
    private bool _suppressSidebar;
    private SplitContainer? _split;
    private readonly Panel _webHost = new() { Dock = DockStyle.Fill };
    private readonly ListView _sidebar = new() { Dock = DockStyle.Fill, View = View.Details, FullRowSelect = true, HideSelection = false, ShowItemToolTips = true };
    private readonly Panel _overlay = new() { Dock = DockStyle.Fill, BackColor = Color.FromArgb(160, 0, 0, 0) };
    private readonly ComboBox _platformFilter = new() { DropDownStyle = ComboBoxStyle.DropDownList, Width = 140 };
    private readonly ComboBox _themeBox = new() { DropDownStyle = ComboBoxStyle.DropDownList, Width = 120 };
    private readonly ComboBox _refreshBox = new() { DropDownStyle = ComboBoxStyle.DropDownList, Width = 90 };
    private readonly CheckBox _showHidden = new() { Text = "显示隐藏", AutoSize = true };
    private readonly TabControl _tabs = new() { Dock = DockStyle.Top, Height = 28 };
    private readonly NotifyIcon _tray = new();
    private System.Windows.Forms.Timer? _refreshTimer;
    private System.Windows.Forms.Timer? _profileTimer;
    private string _shutdownNonce = Guid.NewGuid().ToString();
    private bool _updateCheckInFlight;
    private const int SidebarCompactWidth = 76;
    private const int SidebarExpandedWidth = 220;
    private readonly FlowLayoutPanel _sideFooter = new() { Dock = DockStyle.Bottom, Height = 30, WrapContents = false };

    public MainForm(DataPaths paths, SharedConfig config, AccountStore store, string token, LaunchOptions launch,
        UpdateHelperEntry.WindowReadiness? qaUpdate = null, UpdateHelperEntry.RestartFixture? qaRestart = null)
    {
        _paths = paths;
        _config = config;
        _store = store;
        _launch = launch;
        _qaUpdate = qaUpdate;
        _qaRestart = qaRestart;
        _fileChooser = launch.Synthetic ? new FixtureWebFileChooser(paths.Root) : new NativeWebFileChooser();
        _platformsOrdered = UiCatalog.OrderedPlatforms(config);
        _themesOrdered = UiCatalog.OrderedThemes(config);
        if (launch.BenchMode)
            _fixture = SyntheticFixtureRegistry.AttachOrCreate(paths.Root, launch.BenchUrl);
        else if (launch.Synthetic)
            _fixture = SyntheticFixtureRegistry.AttachOrCreate(paths.Root, launch.FixtureBaseUrl);
        Text = config.Identity.DisplayName;
        Width = 1280;
        Height = _launch.BenchMode ? 800 : 840;
        StartPosition = FormStartPosition.CenterScreen;
        MinimumSize = new Size(960, 650);
        BuildLayout();
        _control = new ControlPipeServer(paths, token, DispatchOnUi);
        _control.Start();
        FormClosing += OnFormClosing;
        Shown += async (_, _) => await GuardedStartupAsync();
        _tray.Icon = SystemIcons.Application;
        _tray.Text = config.Identity.DisplayName;
        _tray.Visible = true;
        _tray.DoubleClick += (_, _) => RestoreFromTray();
        var trayMenu = new ContextMenuStrip();
        trayMenu.Items.Add("打开窗口", null, (_, _) => RestoreFromTray());
        trayMenu.Items.Add("退出", null, (_, _) => { _allowClose = true; Application.Exit(); });
        _tray.ContextMenuStrip = trayMenu;
    }

    private bool _allowClose;

    private async Task GuardedStartupAsync() {
        try { await OnShownAsync(); }
        catch (Exception error) {
            Environment.ExitCode = 1;
            if (_launch.Synthetic) {
                var path = _launch.QaManifest ?? Path.Combine(_paths.Root, "startup-error.json");
                AtomicWrite.WriteText(path, JsonSerializer.Serialize(new { exitCode = 1, results = new[] { new { caseName = "startup", ok = false, detail = error.Message } } }));
            } else { MessageBox.Show(this, error.Message, "原生对照版启动未完成"); }
            _allowClose = true; Close();
        }
    }

    private async Task OnShownAsync()
    {
        InitChromeFromStore();
        if (_launch.BenchMode && _launch.BenchAccounts is int benchCount)
            BenchAccountSeeder.Apply(_store, benchCount);
        await EnsureEnvironmentAsync();
        await BootstrapAllAccountsAsync();
        ReloadSidebar();
        ApplyTheme();
        ScheduleRefreshTimer();
        StartProfileSyncTimer();
        if (_qaUpdate != null)
        {
            await MarkUpdatedWindowReadyAsync(_qaUpdate);
            return;
        }
        if (_qaRestart != null)
        {
            await ExerciseUpdateMenuAsync(_qaRestart);
            return;
        }
        if (_launch.BenchMode && _launch.BenchUrl != null && _launch.BenchOutput != null && _launch.BenchAccounts is int accounts)
        {
            var driver = new BenchDriver(this, _launch.BenchOutput, accounts, new Uri(_launch.BenchUrl));
            var code = await driver.RunAsync();
            _allowClose = true;
            Environment.ExitCode = code;
            Close();
            return;
        }
        if (_launch.SelfTest)
        {
            var manifest = _launch.QaManifest ?? Path.Combine(_paths.Root, "self-test-results.json");
            var code = await new SelfTestRunner(this, _paths, manifest, _launch).RunAsync();
            _allowClose = true;
            Environment.ExitCode = code;
            Close();
            return;
        }
        if (!_launch.BenchMode)
            _ = ScheduleAutomaticUpdateCheckAsync(userInitiated: false);
    }

    private async Task MarkUpdatedWindowReadyAsync(UpdateHelperEntry.WindowReadiness update)
    {
        if (!Visible || _selected is not Guid id || !_sessions.TryGetValue(id, out var session))
            throw new InvalidOperationException("合成更新后窗口未就绪");
        await session.WaitForPageReadyAsync(TimeSpan.FromSeconds(20));
        var reply = await Task.Run(() => ControlPipeClient.Request(_paths, "status", new(), TimeSpan.FromSeconds(5)));
        if (!session.IsPageReady || !Equals(reply.GetValueOrDefault("ok"), true))
            throw new InvalidOperationException("合成更新后网页或控制服务未就绪");
        var expected = Guid.Parse(File.ReadAllText(Path.Combine(update.Root, "menu-selection.txt")));
        var expectedTab = File.ReadAllText(Path.Combine(update.Root, "menu-tab.txt"));
        var resumed = session.ExportResume();
        if (id != expected || resumed.Tabs.Count != 2 || resumed.ActiveTabId != expectedTab)
            throw new InvalidOperationException("更新后未恢复旧窗口选中的账号与网页状态");
        if (!await session.VerifyPersistenceProbeAsync(update.Plan.Nonce))
            throw new InvalidOperationException("更新后未恢复该测试会话的网页资料");
        update.Record();
        var deadline = DateTime.UtcNow.AddSeconds(20);
        while (!File.Exists(update.Plan.Result) && DateTime.UtcNow < deadline)
            await Task.Delay(100);
        Environment.ExitCode = File.Exists(update.Plan.Result) ? 0 : 1;
        _allowClose = true;
        Close();
    }

    private async Task ExerciseUpdateMenuAsync(UpdateHelperEntry.RestartFixture fixture)
    {
        var account = _store.OrderedAccounts().Skip(1).First();
        await SelectAccountAsync(account.Id, fromSidebar: false);
        var session = _sessions[account.Id];
        await session.OpenTabAsyncDefer(HomeUrl(account.Platform ?? "coze", account.Id) + "&update-tab=1");
        await session.WaitForPageReadyAsync(TimeSpan.FromSeconds(20));
        var activeTab = session.ExportResume().ActiveTabId;
        if (!session.IsPageReady || activeTab == null) throw new InvalidOperationException("旧窗口测试网页未就绪");
        await session.WritePersistenceProbeAsync(fixture.Plan.Nonce);
        if (!await session.VerifyPersistenceProbeAsync(fixture.Plan.Nonce))
            throw new InvalidOperationException("旧窗口未保存测试会话的网页资料");
        using var menu = BuildUpdateMenu();
        var restart = menu.DropDownItems["install-and-restart"] as ToolStripMenuItem
            ?? throw new InvalidOperationException("更新菜单没有安装重启选项");
        _restartProbeApproval = false;
        restart.PerformClick();
        if (_restartProbeApproval != null || _approvedRestart != null || File.Exists(fixture.Plan.Shutdown))
            throw new InvalidOperationException("取消后不应提交更新计划");
        AtomicWrite.WriteText(Path.Combine(fixture.Root, "menu-selection.txt"), account.Id.ToString());
        AtomicWrite.WriteText(Path.Combine(fixture.Root, "menu-tab.txt"), activeTab);
        _restartProbeApproval = true;
        restart.PerformClick();
        if (_approvedRestart == null) throw new InvalidOperationException("合成更新确认按钮没有触发安装");
    }

    private void BuildLayout()
    {
        _sidebar.SmallImageList = _avatarImages;
        _sidebar.Columns.Add("", SidebarCompactWidth);
        _sidebar.Columns.Add("账号", 180);
        var titleBar = new FlowLayoutPanel { Dock = DockStyle.Top, Height = 36 };
        var title = new Label { Text = Text, AutoSize = true, Padding = new Padding(8, 8, 0, 0) };
        _platformFilter.Items.Add("全部");
        foreach (var (_, label) in _platformsOrdered) _platformFilter.Items.Add(label);
        var addBtn = new Button { Text = "+", Width = 32 };
        addBtn.Click += (_, _) => _ = AddAccountAsync();
        titleBar.Controls.Add(addBtn);
        titleBar.Controls.Add(_platformFilter);
        titleBar.Controls.Add(title);
        foreach (var (_, label) in _themesOrdered) _themeBox.Items.Add(label);
        _themeBox.SelectedIndexChanged += (_, _) =>
        {
            if (_themeBox.SelectedIndex < 0) return;
            ChooseTheme(_themesOrdered[_themeBox.SelectedIndex].Id);
        };
        foreach (var label in new[] { "刷新关", "15分", "30分", "60分", "24时" }) _refreshBox.Items.Add(label);
        _refreshBox.SelectedIndexChanged += (_, _) =>
        {
            var mins = new[] { 0, 15, 30, 60, 1440 }[Math.Max(0, _refreshBox.SelectedIndex)];
            _store.SetRefreshMinutes(mins);
            ScheduleRefreshTimer();
        };
        _showHidden.CheckedChanged += (_, _) => { _store.SetShowArchived(_showHidden.Checked); ReloadSidebar(); };
        _platformFilter.SelectedIndexChanged += async (_, _) =>
        {
            if (_suppressSidebar || _environment == null) return;
            try { await SetPlatformViewAsync(CurrentPlatformView()); }
            catch (Exception error)
            {
                ReloadSidebar();
                MessageBox.Show(this, error.Message, "切换平台未完成");
            }
        };
        var refreshBtn = new Button { Text = "↻", AccessibleName = "全部刷新", Width = 32, Height = 26, Margin = Padding.Empty };
        refreshBtn.Click += (_, _) => RefreshAllOpen();
        var moreBtn = new Button { Text = "⋯", AccessibleName = "更多", Width = 32, Height = 26, Margin = Padding.Empty };
        moreBtn.Click += (_, e) => ShowMoreMenu(moreBtn);
        _sideFooter.Controls.Add(refreshBtn);
        _sideFooter.Controls.Add(moreBtn);
        var sidePanel = new Panel { Dock = DockStyle.Fill };
        sidePanel.Controls.Add(_sidebar);
        sidePanel.Controls.Add(_sideFooter);
        // Theme/refresh/show-hidden controls are reachable from More, including compact mode.
        _split = new SplitContainer {
            Dock = DockStyle.Fill, Width = ClientSize.Width, Height = ClientSize.Height,
            FixedPanel = FixedPanel.Panel1, IsSplitterFixed = true, TabStop = false,
            SplitterDistance = _store.Ui.SidebarCollapsed ? SidebarCompactWidth : SidebarExpandedWidth
        };
        _split.Panel1.Controls.Add(sidePanel);
        _split.Panel2.Controls.Add(_webHost);
        _split.Panel2.Controls.Add(_tabs);
        _split.Panel2.Controls.Add(_overlay);
        _overlay.Visible = false;
        _overlay.BringToFront();
        Controls.Add(_split);
        Controls.Add(titleBar);
        _sidebar.MouseDoubleClick += (_, e) => ShowAccountMenu(e.Location);
        InstallAccountLongPress();
        _sidebar.MouseUp += SidebarMouseUp;
        _sidebar.SelectedIndexChanged += (_, _) =>
        {
            if (_suppressSidebar || _sidebar.SelectedItems.Count == 0) return;
            _ = SelectAccountAsync((Guid)_sidebar.SelectedItems[0].Tag, fromSidebar: true);
        };
        _tabs.SelectedIndexChanged += (_, _) =>
        {
            if (_selected == null || !_sessions.TryGetValue(_selected.Value, out var session)) return;
            var tabs = session.TabSnapshots(_store.Get(_selected.Value).Platform ?? "coze");
            if (_tabs.SelectedIndex >= 0 && _tabs.SelectedIndex < tabs.Count)
                session.ActivateTab(tabs[_tabs.SelectedIndex]["id"]!.ToString()!);
        };
        _tabs.MouseUp += TabsContextMenu;
    }

    private string CurrentPlatformView() =>
        _platformFilter.SelectedIndex <= 0 ? "all" : _platformsOrdered[_platformFilter.SelectedIndex - 1].Id;

    private void InitChromeFromStore()
    {
        _suppressSidebar = true;
        _platformFilter.SelectedIndex = UiCatalog.IndexOfPlatform(_platformsOrdered, _store.Ui.PlatformView);
        _themeBox.SelectedIndex = UiCatalog.IndexOfTheme(_themesOrdered, _store.Ui.Theme);
        _refreshBox.SelectedIndex = _store.Ui.RefreshMinutes switch { 15 => 1, 30 => 2, 60 => 3, 1440 => 4, _ => 0 };
        _showHidden.Checked = _store.Ui.ShowArchived;
        ApplySidebarWidth();
        _suppressSidebar = false;
    }

    private async Task EnsureEnvironmentAsync()
    {
        _environment ??= await CoreWebView2Environment.CreateAsync(null, Path.Combine(_paths.Root, "WebView2Shared"));
    }

    private async Task BootstrapAllAccountsAsync()
    {
        if (_launch.SelfTest && _launch.SelfTestPhase <= 1) EnsureSelfTestPlatformMix();
        var startup = _store.StartupSelection();
        _selected = startup?.accountId;
        foreach (var account in _store.OrderedAccounts().Where(a => !a.Archived && !_store.IsPaused(a.Id)))
        {
            var session = SessionFor(account);
            session.AttachHost(_webHost);
            var platform = account.Platform ?? "coze";
            var home = HomeUrl(platform, account.Id);
            var saved = _store.Ui.WebResume.FirstOrDefault(w => w.AccountId == account.Id);
            if (_launch.BenchMode)
                await session.EnsurePrimaryAsync(HomeUrl(platform, account.Id));
            else if (saved != null && saved.Tabs.Count > 0)
                await session.RestoreAsync(saved, () => HomeUrl(platform, account.Id));
            else if (account.Id == startup?.accountId && !_launch.Synthetic)
                await session.EnsurePrimaryAsync(startup?.url ?? home);
            else
                await session.EnsurePrimaryAsync(home);
        }
        if (_launch.BenchMode && _selected != null)
        {
            foreach (var (aid, session) in _sessions) session.SetSelected(aid == _selected);
        }
        else if (_selected != null)
            await SelectAccountAsync(_selected.Value, fromSidebar: false);
    }

    private void EnsureSelfTestPlatformMix()
    {
        var ids = _platformsOrdered.Select(p => p.Id).Take(5).ToList();
        for (var i = 0; i < Math.Min(_store.Accounts.Count, ids.Count); i++)
            _store.SetPlatform(_store.Accounts[i].Id, ids[i]);
        while (_store.Accounts.Count < 7 && _platformsOrdered.Count > 0)
        {
            var plat = _platformsOrdered[_store.Accounts.Count % _platformsOrdered.Count].Id;
            _store.Add($"合成 {_store.Accounts.Count + 1}", "", true, plat);
        }
        if (_store.Accounts.Count >= 7)
        {
            var dup = _store.Accounts[4].Platform ?? "coze";
            _store.SetPlatform(_store.Accounts[5].Id, dup);
            _store.SetPlatform(_store.Accounts[6].Id, dup);
        }
    }

    private string? FixtureOrigin => _fixture?.BaseUrl;

    private string HomeUrl(string platform, Guid accountId)
    {
        if (_launch.BenchMode && _launch.BenchUrl != null)
        {
            var baseUri = _launch.BenchUrl.TrimEnd('/');
            return $"{baseUri}/bench/home?account={Uri.EscapeDataString(accountId.ToString("D").ToLowerInvariant())}";
        }
        return _launch.Synthetic && _fixture != null ? _fixture.HomeUrl(platform, accountId) : _config.Platforms[platform].Home;
    }

    private AccountWebSession SessionFor(AccountRecord account)
    {
        if (_sessions.TryGetValue(account.Id, out var s)) return s;
        s = new AccountWebSession(account.Id, account.Platform ?? "coze", _environment!, _launch.Synthetic, FixtureOrigin, _fileChooser, this);
        s.AttachHost(_webHost);
        s.OnShortcut = HandleShortcut; s.RecognizesShortcut = RecognizesShortcut;
        s.OnPageReady = () => { if (!_busy) _ = SyncProfileOnceAsync(account.Id, automatic: true); };
        s.SetPreferredColorScheme(_config.Themes[_store.Ui.Theme].Scheme);
        _sessions[account.Id] = s;
        return s;
    }

    public async Task SelectAccountAsync(Guid id, bool fromSidebar, string? requestedPlatform = null)
    {
        var targetAccount = _store.Get(id);
        var platform = targetAccount.Platform ?? "coze";
        await SessionFor(targetAccount).EnsurePrimaryAsync(HomeUrl(platform, id));
        if (requestedPlatform != null && _store.Ui.PlatformView != requestedPlatform) return;
        if (!_config.MatchesPlatform(targetAccount, _store.Ui.PlatformView)) _store.SetPlatformView(platform);
        if (_store.IsPaused(id))
        {
            _store.SetPaused(id, false);
            var account = _store.Get(id);
            var session = SessionFor(account);
            await session.EnsurePrimaryAsync(HomeUrl(account.Platform ?? "coze", id));
        }
        _selected = id;
        _lastSelectedByPlatform[platform] = id;
        foreach (var (aid, session) in _sessions) session.SetSelected(aid == id);
        var current = SessionFor(_store.Get(id));
        _store.SetResume(id, current.ActiveView?.Source?.ToString());
        if (!fromSidebar) ReloadSidebar();
        else LayoutTabs();
    }

    private async Task SetPlatformViewAsync(string view)
    {
        _store.SetPlatformView(view);
        if (_selected is Guid selected && _config.MatchesPlatform(_store.Get(selected), view))
        {
            ReloadSidebar();
            return;
        }
        var visible = _store.OrderedAccounts().Where(a => !a.Archived && _config.MatchesPlatform(a, view)).ToList();
        var next = visible.FirstOrDefault(a => _lastSelectedByPlatform.TryGetValue(view, out var last) && a.Id == last) ?? visible.FirstOrDefault();
        if (next != null)
        {
            await SelectAccountAsync(next.Id, fromSidebar: false, requestedPlatform: view);
            return;
        }
        _selected = null;
        foreach (var session in _sessions.Values) session.SetSelected(false);
        ReloadSidebar();
    }

    private void ReloadSidebar()
    {
        _suppressSidebar = true;
        _platformFilter.SelectedIndex = UiCatalog.IndexOfPlatform(_platformsOrdered, _store.Ui.PlatformView);
        _sidebar.Items.Clear();
        _avatarImages.Images.Clear();
        foreach (var account in _store.OrderedAccounts().Where(IsAccountVisible))
        {
            var num = _store.AccountNumber(account.Id);
            var img = ResolveAvatarBitmap(account);
            _avatarImages.Images.Add(img);
            var label = $"#{num} {account.DisplayName}";
            var item = new ListViewItem("", _avatarImages.Images.Count - 1) { Tag = account.Id, ToolTipText = label };
            item.SubItems.Add(label);
            if (account.Id == _selected) item.Selected = true;
            _sidebar.Items.Add(item);
        }
        if (_split != null)
        {
            _sidebar.Columns[0].Width = _store.Ui.SidebarCollapsed ? SidebarCompactWidth - SystemInformation.VerticalScrollBarWidth - 4 : 36;
            _sidebar.Columns[1].Width = _store.Ui.SidebarCollapsed ? 0 : SidebarExpandedWidth - 36 - SystemInformation.VerticalScrollBarWidth - 4;
        }
        _suppressSidebar = false;
    }

    private Bitmap ResolveAvatarBitmap(AccountRecord account)
    {
        var custom = Path.Combine(AvatarImageHelper.AvatarsDirectory(_paths.Root), account.Id.ToString("D") + ".png");
        if (account.AvatarMode == "custom" && File.Exists(custom))
        {
            using var img = Image.FromFile(custom);
            return AvatarImageHelper.CropScaleSquare(img, 32);
        }
        if (account.AvatarMode == "sync" && account.Profile.Avatar.StartsWith("data:image/png;base64,", StringComparison.Ordinal)) {
            try {
                using var bytes = new MemoryStream(Convert.FromBase64String(account.Profile.Avatar[22..]));
                using var image = Image.FromStream(bytes);
                return AvatarImageHelper.CropScaleSquare(image, 32);
            } catch { }
        }
        return AvatarImageHelper.PlatformGlyph(account.Platform ?? "coze", 32);
    }

    private bool IsAccountVisible(AccountRecord a) =>
        _config.MatchesPlatform(a, _store.Ui.PlatformView) && (!a.Archived || _store.Ui.ShowArchived || a.Id == _selected);

    private void LayoutTabs()
    {
        _tabs.TabPages.Clear();
        if (_selected == null || !_sessions.TryGetValue(_selected.Value, out var session)) return;
        var snaps = session.TabSnapshots(_store.Get(_selected.Value).Platform ?? "coze");
        for (var i = 0; i < snaps.Count; i++)
        {
            var page = new TabPage($"页{i + 1}");
            _tabs.TabPages.Add(page);
            if (snaps[i].GetValueOrDefault("active") is true) _tabs.SelectedIndex = i;
        }
    }

    private Task<Dictionary<string, object?>> DispatchOnUi(Dictionary<string, object?> request)
    {
        var completion = new TaskCompletionSource<Dictionary<string, object?>>(TaskCreationOptions.RunContinuationsAsynchronously);
        if (IsDisposed || !IsHandleCreated) { completion.SetException(new InvalidOperationException("界面未就绪")); return completion.Task; }
        BeginInvoke(new Action(async () =>
        {
            try { completion.SetResult(await HandleControlAsync(request)); }
            catch (Exception error) { completion.SetException(error); }
        }));
        return completion.Task;
    }

    private static readonly HashSet<string> AllowedControlKeys = new(StringComparer.Ordinal)
        { "v", "requestId", "command", "auth", "account", "url", "collapsed" };

    private async Task<Dictionary<string, object?>> HandleControlAsync(Dictionary<string, object?> request)
    {
        foreach (var key in request.Keys)
            if (!AllowedControlKeys.Contains(key))
                throw new ControlException("INVALID_REQUEST", $"未知字段: {key}");
        var command = request["command"]?.ToString() ?? "";
        if (!new[] { "status", "accounts" }.Contains(command) && _busy)
            throw new ControlException("UI_BUSY", "请先保存或取消正在打开的编辑/确认窗口。");
        if (command == "accounts") return new() { ["protocolVersion"] = 1, ["accounts"] = SnapshotAccounts() };
        var homes = _config.Platforms.ToDictionary(p => p.Key, p => _launch.Synthetic && _fixture != null ? _fixture.BaseUrl : p.Value.Home);
        return command switch
        {
            "switch" => await MutateSwitchAsync(request["account"]?.ToString()),
            "open" => await MutateOpenAsync(request, homes),
            "open-all" => await MutateOpenAllAsync(),
            "sidebar" => MutateSidebar(request),
            "status" => Snapshot(),
            _ => throw new ControlException("UNSUPPORTED_COMMAND", "不支持该控制命令。")
        };
    }

    private async Task<Dictionary<string, object?>> MutateSwitchAsync(string? selector)
    {
        var account = AccountResolver.Resolve(_store, selector, _selected);
        if (account.Archived) throw new ControlException("ACCOUNT_ARCHIVED", "该账号已停用");
        await SelectAccountAsync(account.Id, fromSidebar: false);
        WindowState = FormWindowState.Normal;
        Show();
        return Snapshot();
    }

    private async Task<Dictionary<string, object?>> MutateOpenAsync(Dictionary<string, object?> request, Dictionary<string, string> homes)
    {
        var account = AccountResolver.Resolve(_store, request.GetValueOrDefault("account")?.ToString(), _selected);
        if (account.Archived) throw new ControlException("ACCOUNT_ARCHIVED", "该账号已停用");
        var url = request["url"]?.ToString() ?? throw new ControlException("INVALID_REQUEST", "缺少 url");
        if (_launch.Synthetic) throw new ControlException("INVALID_URL", "合成模式请使用 fixture URL");
        var normalized = URLPolicy.AccountPageURL(url, account.Platform ?? "coze", homes);
        await SessionFor(account).OpenTabAsyncDefer(normalized);
        await SelectAccountAsync(account.Id, fromSidebar: false);
        return Snapshot();
    }

    private async Task<Dictionary<string, object?>> MutateOpenAllAsync()
    {
        foreach (var account in _store.OrderedAccounts().Where(a => !a.Archived && !_store.IsPaused(a.Id)))
        {
            var platform = account.Platform ?? "coze";
            await SessionFor(account).EnsurePrimaryAsync(HomeUrl(platform, account.Id));
        }
        return Snapshot();
    }

    private Dictionary<string, object?> MutateSidebar(Dictionary<string, object?> request)
    {
        var collapsed = bool.Parse(request["collapsed"]?.ToString() ?? "false");
        SetSidebarCollapsed(collapsed);
        return Snapshot();
    }

    private void SetSidebarCollapsed(bool collapsed)
    {
        _store.SetSidebarCollapsed(collapsed);
        ApplySidebarWidth();
        ReloadSidebar();
    }

    private void ApplySidebarWidth()
    {
        if (_split != null)
            _split.SplitterDistance = _store.Ui.SidebarCollapsed ? SidebarCompactWidth : SidebarExpandedWidth;
    }

    private Dictionary<string, object?> Snapshot() => new()
    {
        ["protocolVersion"] = 1,
        ["version"] = _config.Identity.Version,
        ["endpointVersion"] = NativeMetadata.IpcEndpointVersion,
        ["selected"] = _selected?.ToString() ?? "",
        ["sidebarCollapsed"] = _store.Ui.SidebarCollapsed,
        ["busy"] = _busy,
        ["accounts"] = SnapshotAccounts(),
        ["pages"] = SnapshotPages(),
        ["qa"] = _launch.Synthetic ? QaBenchStatusJson() : null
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
            ["pageReady"] = _sessions.TryGetValue(a.Id, out var s3) && s3.IsPageReady,
            ["crashed"] = false,
            ["error"] = null
        }).ToList();

    private List<Dictionary<string, object?>> SnapshotPages()
    {
        if (_selected == null || !_sessions.TryGetValue(_selected.Value, out var session)) return new();
        return session.TabSnapshots(_store.Get(_selected.Value).Platform ?? "coze");
    }

    public async Task<bool> WaitAllPagesReadyAsync(TimeSpan timeout)
    {
        var accounts = _store.OrderedAccounts().Where(a => !a.Archived && !_store.IsPaused(a.Id)).ToList();
        foreach (var account in accounts)
        {
            if (!_sessions.TryGetValue(account.Id, out var session))
                return false;
            await session.WaitForPageReadyAsync(timeout);
            if (!session.IsPageReady) return false;
        }
        return true;
    }

    public async Task<(bool Ok, string Detail)> VerifyIsolationStrictAsync()
    {
        var accounts = _store.OrderedAccounts().Where(a => !a.Archived && !_store.IsPaused(a.Id)).Take(7).ToList();
        var parts = new List<string>();
        foreach (var account in accounts)
        {
            if (!_sessions.TryGetValue(account.Id, out var session))
                return (false, $"missing_session:{account.Id}");
            var platform = account.Platform ?? "coze";
            var key = $"native-compare.{platform}.{account.Id:D}";
            var storage = await session.ReadStorageKeyAsync(key);
            var cookie = await session.ReadCookieMarkerAsync();
            if (storage != account.Id.ToString()) return (false, $"storage:{account.Id}:{storage}");
            if (cookie != account.Id.ToString()) return (false, $"cookie:{account.Id}:{cookie}");
            parts.Add(account.Id.ToString()[..8]);
        }
        return (true, string.Join(",", parts));
    }

    internal async Task<bool> VerifyProfileReadersAsync() {
        if (!_launch.SelfTest) return false;
        var accounts = _store.Accounts.Where(a => !a.Archived && !_store.IsPaused(a.Id)).ToList();
        var platforms = accounts.Select(a => a.Platform ?? "coze").ToHashSet();
        if (!platforms.SetEquals(_config.Platforms.Keys)) return false;
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(25));
        try {
            while (!accounts.All(a => _store.Get(a.Id).Profile.Name == "合成昵称-" + (a.Platform ?? "coze")))
                await Task.Delay(100, timeout.Token);
        } catch (OperationCanceledException) {
            return false;
        }
        return true;
    }

    internal async Task<bool> VerifyRefreshAllAsync(bool timed = false)
    {
        if (!_launch.SelfTest) return false;
        var origins = new Dictionary<Guid, string>();
        foreach (var (id, session) in _sessions)
        {
            if (!session.IsRunning) continue;
            if (!session.IsPageReady || session.ActiveView?.CoreWebView2 is not { } view) return false;
            origins[id] = await view.ExecuteScriptAsync("performance.timeOrigin");
        }
        if (origins.Count < 2 || origins.Values.Contains("null")) return false;
        var previous = _store.Ui.RefreshMinutes;
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(12));
        try
        {
            if (timed)
            {
                _store.SetRefreshMinutes(15);
                if (new AccountStore(_paths, _config).Ui.RefreshMinutes != 15) return false;
                ScheduleRefreshTimer(testInterval: 500);
            }
            else RefreshAllOpen();
            while (origins.Count > 0)
            {
                foreach (var (id, before) in origins.ToArray())
                {
                    var session = _sessions[id];
                    if (!session.IsPageReady || session.ActiveView?.CoreWebView2 is not { } view) continue;
                    var after = await view.ExecuteScriptAsync("performance.timeOrigin").WaitAsync(timeout.Token);
                    if (after != "null" && after != before) origins.Remove(id);
                }
                if (origins.Count > 0) await Task.Delay(100, timeout.Token);
            }
            return true;
        }
        catch (OperationCanceledException) { return false; }
        finally
        {
            if (timed)
            {
                _store.SetRefreshMinutes(previous);
                ScheduleRefreshTimer();
            }
        }
    }

    internal async Task<bool> VerifyBackgroundTabRefreshAsync()
    {
        if (!_launch.SelfTest) return false;
        var selection = _selected;
        var account = _store.OrderedAccounts().FirstOrDefault(a => a.Id != selection && _sessions.GetValueOrDefault(a.Id)?.IsPageReady == true);
        if (account == null || !_sessions.TryGetValue(account.Id, out var session) || session.ActiveView?.CoreWebView2 is not { } primary)
            return false;
        await session.OpenTabAsyncDefer(HomeUrl(account.Platform ?? "coze", account.Id) + "&refresh-tab=1");
        var extraId = session.ExportResume().ActiveTabId;
        if (extraId == null || session.ActiveView?.CoreWebView2 is not { } extra || ReferenceEquals(primary, extra)) return false;
        using var deadline = new CancellationTokenSource(TimeSpan.FromSeconds(15));
        try
        {
            await session.WaitForPageReadyAsync(TimeSpan.FromSeconds(5));
            if (!session.IsPageReady) return false;
            async Task<string> OriginAsync(CoreWebView2 view) =>
                await view.ExecuteScriptAsync("window.__NATIVE_FIXTURE__ ? performance.timeOrigin : null").WaitAsync(deadline.Token);
            var primaryBefore = await OriginAsync(primary);
            var extraBefore = await OriginAsync(extra);
            if (primaryBefore == "null" || extraBefore == "null") return false;
            RefreshAllOpen();
            while (true)
            {
                if (!session.IsLoading)
                {
                    var primaryAfter = await OriginAsync(primary);
                    var extraAfter = await OriginAsync(extra);
                    if (primaryAfter != "null" && extraAfter != "null" && primaryAfter != primaryBefore && extraAfter != extraBefore)
                        return _selected == selection && session.ExportResume().ActiveTabId == extraId;
                }
                await Task.Delay(100, deadline.Token);
            }
        }
        catch (OperationCanceledException) { return false; }
        finally { session.CloseTab(extraId); }
    }

    internal async Task<bool> VerifyAttachmentDownloadAsync()
    {
        if (!_launch.SelfTest || FixtureOrigin == null || _selected == null ||
            _sessions[_selected.Value].ActiveView?.CoreWebView2 is not { } view) return false;
        var before = Directory.GetFiles(_paths.Root, "qa-download-*.bin").ToHashSet();
        view.Navigate(FixtureOrigin + "/fixture/download");
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(12));
        try
        {
            while (!timeout.IsCancellationRequested)
            {
                foreach (var path in Directory.GetFiles(_paths.Root, "qa-download-*.bin").Where(p => !before.Contains(p)))
                {
                    try { if (File.ReadAllText(path) == "native-compare-download-fixture") return true; }
                    catch (IOException) { /* download still owns the file */ }
                }
                await Task.Delay(100, timeout.Token);
            }
        }
        catch (OperationCanceledException) { }
        return false;
    }

    internal async Task<(int Progressed, int Expected)> VerifyBackgroundActivityAsync()
    {
        if (!_launch.SelfTest) return (0, 0);
        var selected = _selected;
        var targets = _sessions.Where(pair => pair.Key != selected && pair.Value.IsRunning).ToArray();
        async Task<(int Ticks, int Events)> Read(AccountWebSession session)
        {
            if (session.ActiveView?.CoreWebView2 is not { } view) return (0, 0);
            var reported = await view.ExecuteScriptAsync("[window.__timerTicks || 0, window.__bgEvents || 0]");
            var counts = JsonSerializer.Deserialize<int[]>(reported);
            return counts is [var ticks, var events] ? (ticks, events) : (0, 0);
        }

        var before = await Task.WhenAll(targets.Select(target => Read(target.Value)));
        await Task.Delay(TimeSpan.FromSeconds(5));
        var after = await Task.WhenAll(targets.Select(target => Read(target.Value)));
        var progressed = before.Zip(after).Count(sample =>
            sample.Second.Ticks > sample.First.Ticks && sample.Second.Events > sample.First.Events);
        return (selected == _selected ? progressed : 0, targets.Length);
    }

    internal async Task<bool> VerifyPopupPreservesOpenerAsync() {
        if (!_launch.SelfTest) return false;
        var account = _store.Accounts.First(a => !a.Archived && !_store.IsPaused(a.Id));
        await SelectAccountAsync(account.Id, false);
        var session = _sessions[account.Id];
        var opener = session.ActiveView ?? throw new InvalidOperationException("Missing opener");
        var before = session.TabSnapshots(account.Platform ?? "coze").Count;
        await opener.CoreWebView2.ExecuteScriptAsync("Boolean(window.open(location.pathname+location.search+'&popup=1','_blank'))");
        var deadline = DateTime.UtcNow.AddSeconds(10);
        while (DateTime.UtcNow < deadline) {
            var view = session.ActiveView;
            if (view != null && view != opener && session.IsPageReady) {
                var hasOpener = await view.CoreWebView2.ExecuteScriptAsync("Boolean(window.opener && window.opener.location.origin===location.origin && document.cookie.includes('fixture_account='))");
                var count = session.TabSnapshots(account.Platform ?? "coze").Count;
                if (session.TabSnapshots(account.Platform ?? "coze").FirstOrDefault(x => x.GetValueOrDefault("active") is true) is { } tab)
                    session.CloseTab(tab["id"]!.ToString()!);
                return hasOpener == "true" && count == before + 1;
            }
            await Task.Delay(100);
        }
        return false;
    }

    internal async Task<(bool Pause, bool Clear)> VerifyPauseAndClearAsync() {
        if (!_launch.SelfTest) return (false, false);
        var accounts = _store.Accounts.Where(a => !a.Archived).Take(2).ToArray();
        var first = accounts[0]; var other = accounts[1];
        var proof = JsonSerializer.Deserialize<Dictionary<string, string>>(File.ReadAllText(Path.Combine(_paths.Root, "cold-restart-probes.json")))!;
        var session = _sessions[first.Id]; var otherSession = _sessions[other.Id];

        PauseAccount(first.Id);
        var released = !session.IsRunning;
        await SelectAccountAsync(first.Id, false);
        await session.WaitForPageReadyAsync(TimeSpan.FromSeconds(20));
        var preserved = await session.VerifyPersistenceProbeAsync(proof[first.Id.ToString()]);
        await session.ClearProfileAsync();
        await session.EnsurePrimaryAsync(HomeUrl(first.Platform ?? "coze", first.Id));
        await session.WaitForPageReadyAsync(TimeSpan.FromSeconds(20));
        var cleared = session.IsPageReady && await session.ReadStorageKeyAsync("cold-restart-proof") == null &&
                      !await session.VerifyPersistenceProbeAsync(proof[first.Id.ToString()]);
        var otherKept = await otherSession.VerifyPersistenceProbeAsync(proof[other.Id.ToString()]);
        return (released && preserved, cleared && otherKept);
    }

    internal async Task SeedColdRestartAsync() {
        if (!_launch.SelfTest) throw new InvalidOperationException("仅限合成自检");
        var markers = new Dictionary<string, string>();
        foreach (var account in _store.Accounts.Where(a => !a.Archived && !_store.IsPaused(a.Id))) {
            var value = Guid.NewGuid().ToString("N"); markers[account.Id.ToString()] = value;
            await _sessions[account.Id].WritePersistenceProbeAsync(value);
        }
        AtomicWrite.WriteText(Path.Combine(_paths.Root, "cold-restart-probes.json"), JsonSerializer.Serialize(markers));
    }
    internal async Task<bool> VerifyColdRestartAsync() {
        if (!_launch.SelfTest) throw new InvalidOperationException("仅限合成自检");
        var markers = JsonSerializer.Deserialize<Dictionary<string,string>>(File.ReadAllText(Path.Combine(_paths.Root, "cold-restart-probes.json")))!;
        if (markers.Count != _store.Accounts.Count(a => !a.Archived && !_store.IsPaused(a.Id))) return false;
        foreach (var marker in markers) {
            if (!_sessions.TryGetValue(Guid.Parse(marker.Key), out var session) || !await session.VerifyPersistenceProbeAsync(marker.Value)) return false;
        }
        return true;
    }

    public string QaBenchStatusJson()
    {
        var metrics = _sessions.ToDictionary(kv => kv.Key.ToString(), kv => kv.Value.Qa);
        var processes = _environment?.GetProcessInfos()
            .Select(info => new { pid = info.ProcessId, kind = info.Kind.ToString() }).ToArray();
        return JsonSerializer.Serialize(new { qaOnly = true, processes, accounts = metrics });
    }

    internal List<AccountRecord> StoreAccountsForBench() =>
        _store.OrderedAccounts().Where(a => !a.Archived && !_store.IsPaused(a.Id)).ToList();

    internal async Task WaitBenchNavigationAsync(Guid accountId, string expectedUrl, TimeSpan timeout)
    {
        var session = SessionFor(_store.Get(accountId));
        var deadline = DateTime.UtcNow + timeout;
        while (DateTime.UtcNow < deadline)
        {
            var view = session.ActiveView;
            if (view?.CoreWebView2 != null && !session.IsLoading && string.Equals(view.Source?.ToString(), expectedUrl, StringComparison.Ordinal))
                return;
            await Task.Delay(50);
        }
        throw new TimeoutException($"Timed out loading {expectedUrl}");
    }

    internal async Task<string> ExecuteBenchScriptAsync(Guid accountId, string expression)
    {
        var view = SessionFor(_store.Get(accountId)).ActiveView;
        if (view?.CoreWebView2 == null) throw new InvalidOperationException("WebView not ready");
        return await view.CoreWebView2.ExecuteScriptAsync(expression);
    }

    internal (object[] Attributed, object[] Unattributed) WebView2ProcessSnapshot()
    {
        if (_environment == null) return ([], []);
        try
        {
            var infos = _environment.GetProcessInfos();
            var rows = infos.Select(info => new { pid = info.ProcessId, kind = info.Kind.ToString() }).ToArray();
            return (rows, Array.Empty<object>());
        }
        catch
        {
            return ([new { error = "GetProcessInfos_unavailable" }], []);
        }
    }

    internal void SetBusy(bool busy)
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

    private void ScheduleRefreshTimer(int? testInterval = null)
    {
        _refreshTimer?.Stop();
        _refreshTimer?.Dispose();
        _refreshTimer = null;
        var mins = _store.Ui.RefreshMinutes;
        if (mins <= 0) return;
        var fixtureInterval = _launch.SelfTest ? testInterval : null;
        _refreshTimer = new System.Windows.Forms.Timer { Interval = fixtureInterval ?? mins * 60_000 };
        _refreshTimer.Tick += (_, _) =>
        {
            if (fixtureInterval != null) _refreshTimer?.Stop();
            RefreshAllOpen();
        };
        _refreshTimer.Start();
    }

    private void StartProfileSyncTimer()
    {
        _profileTimer = new System.Windows.Forms.Timer { Interval = 20_000 };
        _profileTimer.Tick += async (_, _) =>
        {
            if (_busy) return;
            foreach (var account in _store.OrderedAccounts().Where(a => !a.Archived))
            {
                if (_busy) break;
                await SyncProfileOnceAsync(account.Id, automatic: true);
            }
        };
        _profileTimer.Start();
    }

    private void ApplyTheme()
    {
        var theme = _config.Themes.GetValueOrDefault(_store.Ui.Theme) ?? _config.Themes["classic"];
        BackColor = ColorFromHex(theme.Colors.GetValueOrDefault("surface", "#ffffff"));
        ForeColor = ColorFromHex(theme.Colors.GetValueOrDefault("text", "#171717"));
        _platformFilter.ForeColor = SystemColors.WindowText; _themeBox.ForeColor = SystemColors.WindowText; _refreshBox.ForeColor = SystemColors.WindowText;
        _sidebar.BackColor = ColorFromHex(theme.Colors.GetValueOrDefault("sidebar", "#f7f7f5"));
        _sidebar.ForeColor = ColorFromHex(theme.Colors.GetValueOrDefault("text", "#171717"));
        foreach (var session in _sessions.Values) session.SetPreferredColorScheme(theme.Scheme);
    }

    private void ChooseTheme(string id)
    {
        _store.SetTheme(id);
        ApplyTheme();
    }

    internal async Task<(bool Theme, bool Window, bool Help)> VerifyNativeChromeAsync()
    {
        if (!_launch.SelfTest) return (false, false, false);
        var original = _store.Ui.Theme;
        var dark = _config.Themes.First(theme => theme.Value.Scheme == "dark");
        ChooseTheme(dark.Key);
        var themeApplied = _sidebar.BackColor == ColorFromHex(dark.Value.Colors["sidebar"]) &&
            new AccountStore(_paths, _config).Ui.Theme == dark.Key;
        ChooseTheme(original);

        Close();
        var minimized = !base.Visible && !IsDisposed;
        RestoreFromTray();
        var restored = minimized && base.Visible && WindowState == FormWindowState.Normal;

        using var help = new HelpForm(_paths.Root);
        help.Show(this);
        using var stop = new CancellationTokenSource(TimeSpan.FromSeconds(8));
        try
        {
            while (!await help.HasLoadedTutorialHelpAsync().WaitAsync(stop.Token)) await Task.Delay(100, stop.Token);
            return (themeApplied, restored, true);
        }
        catch (OperationCanceledException) { return (themeApplied, restored, false); }
    }

    private static Color ColorFromHex(string hex)
    {
        var v = Convert.ToInt32(hex.TrimStart('#'), 16);
        return Color.FromArgb((v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff);
    }

    private async Task AddAccountAsync()
    {
        SetBusy(true);
        try
        {
            using var dlg = new AccountEditorDialog(_config, _paths, null, isAdd: true);
            if (dlg.ShowDialog(this) != DialogResult.OK || dlg.Result == null) return;
            var r = dlg.Result;
            AccountRecord record;
            try
            {
                record = _store.Add(r.Name, r.Note, r.UseProfileName, r.Platform);
                if (r.AvatarMode == "custom" && r.PickedImagePath != null)
                {
                    AvatarImageHelper.SaveSquarePng(_paths.Root, record.Id, r.PickedImagePath);
                    _store.Edit(record.Id, r.Name, r.Note, r.UseProfileName, "custom", record.Id.ToString("D") + ".png");
                }
                else _store.Edit(record.Id, r.Name, r.Note, r.UseProfileName, r.AvatarMode, null);
            }
            catch (Exception ex)
            {
                MessageBox.Show(this, "保存失败：" + ex.Message, Text, MessageBoxButtons.OK, MessageBoxIcon.Error);
                return;
            }
            var session = SessionFor(record);
            await session.EnsurePrimaryAsync(HomeUrl(r.Platform, record.Id));
            await SelectAccountAsync(record.Id, fromSidebar: false);
        }
        finally { SetBusy(false); }
    }

    private async Task EditSelectedAsync()
    {
        if (_sidebar.SelectedItems.Count == 0) return;
        var id = (Guid)_sidebar.SelectedItems[0].Tag;
        var account = _store.Get(id);
        SetBusy(true);
        try
        {
            using var dlg = new AccountEditorDialog(_config, _paths, account, isAdd: false);
            if (dlg.ShowDialog(this) != DialogResult.OK || dlg.Result == null) return;
            var r = dlg.Result;
            try
            {
                if (r.PickedImagePath != null)
                    AvatarImageHelper.SaveSquarePng(_paths.Root, id, r.PickedImagePath);
                _store.Edit(id, r.Name, r.Note, r.UseProfileName, r.AvatarMode, r.AvatarMode == "custom" ? id.ToString("D") + ".png" : null);
            }
            catch (Exception ex)
            {
                MessageBox.Show(this, "保存失败：" + ex.Message, Text, MessageBoxButtons.OK, MessageBoxIcon.Error);
                return;
            }
            ReloadSidebar();
        }
        finally { SetBusy(false); }
    }

    private void SidebarMouseUp(object? sender, MouseEventArgs e) { if (e.Button == MouseButtons.Right) ShowAccountMenu(e.Location); }
    private void ShowAccountMenu(Point point) {
        if (_busy) return;
        var item = _sidebar.GetItemAt(point.X, point.Y); if (item == null) return;
        var id = (Guid)item.Tag;
        var menu = new ContextMenuStrip();
        menu.Items.Add("编辑", null, (_, _) => { item.Selected = true; _ = EditSelectedAsync(); });
        menu.Items.Add("上移", null, (_, _) => { _store.MoveSidebarAccount(id, "up", _store.Ui.ShowArchived, _selected); ReloadSidebar(); });
        menu.Items.Add("下移", null, (_, _) => { _store.MoveSidebarAccount(id, "down", _store.Ui.ShowArchived, _selected); ReloadSidebar(); });
        menu.Items.Add("同步资料", null, (_, _) => _ = SyncProfileOnceAsync(id));
        menu.Items.Add("暂停", null, (_, _) => PauseAccount(id));
        menu.Items.Add("隐藏/恢复", null, (_, _) => { _store.ToggleArchive(id); ReloadSidebar(); });
        menu.Items.Add("仅清除登录", null, (_, _) => _ = ClearDataAsync(id));
        menu.Items.Add("删除", null, (_, _) => _ = DeleteAccountAsync(id));
        menu.Show(_sidebar, point);
    }
    private void InstallAccountLongPress() {
        var timer = new System.Windows.Forms.Timer { Interval = 600 }; var origin = Point.Empty;
        _sidebar.MouseDown += (_, e) => { if (e.Button == MouseButtons.Left) { origin = e.Location; timer.Start(); } };
        _sidebar.MouseMove += (_, e) => { if (Math.Abs(e.X - origin.X) + Math.Abs(e.Y - origin.Y) > 6) timer.Stop(); };
        _sidebar.MouseUp += (_, _) => timer.Stop();
        timer.Tick += (_, _) => { timer.Stop(); ShowAccountMenu(origin); };
        _sidebar.Disposed += (_, _) => timer.Dispose();
        _sidebar.KeyDown += (_, e) => {
            if ((e.KeyCode == Keys.Apps || (e.Shift && e.KeyCode == Keys.F10)) && _sidebar.SelectedItems.Count > 0) {
                var rect = _sidebar.SelectedItems[0].Bounds; ShowAccountMenu(new Point(rect.Left + 8, rect.Top + 8)); e.SuppressKeyPress = true;
            }
        };
    }

    private void TabsContextMenu(object? sender, MouseEventArgs e)
    {
        if (e.Button != MouseButtons.Right || _selected == null) return;
        var idx = _tabs.SelectedIndex;
        if (idx < 0) return;
        var menu = new ContextMenuStrip();
        menu.Items.Add("关闭标签", null, (_, _) =>
        {
            var snaps = _sessions[_selected.Value].TabSnapshots(_store.Get(_selected.Value).Platform ?? "coze");
            if (idx < snaps.Count) _sessions[_selected.Value].CloseTab(snaps[idx]["id"]!.ToString()!);
            LayoutTabs();
        });
        menu.Show(_tabs, e.Location);
    }

    private void PauseAccount(Guid id)
    {
        if (_sessions.TryGetValue(id, out var session))
        {
            var resume = session.ExportResume();
            var list = _store.Ui.WebResume.Where(w => w.AccountId != id).ToList();
            list.Add(resume);
            _store.SaveWebResume(list);
            session.Pause();
        }
        _store.SetPaused(id, true);
    }

    private readonly HashSet<Guid> _profileSyncInFlight = new();
    private async Task SyncProfileOnceAsync(Guid id, bool automatic = false)
    {
        if (!_profileSyncInFlight.Add(id)) return;
        try
        {
            var account = _store.Get(id);
            var platform = account.Platform ?? "coze";
            if (account.Archived || (automatic && !account.UseProfileName && account.AvatarMode != "sync") ||
                !_sessions.TryGetValue(id, out var session) || !session.IsRunning ||
                !_config.ProfileScripts.TryGetValue(platform, out var script)) return;
            var view = session.ActiveView;
            if (view == null) return;
            if (!_launch.Synthetic) {
                var location = view.Source;
                var home = new Uri(_config.Platforms[platform].Home);
                if (location == null || location.Scheme != "https" || !location.IsDefaultPort || location.Host != home.Host) return;
            }
            // Fixed per-platform readers only; this is not an arbitrary JavaScript IPC API.
            var result = await session.ReadProfileAsync(script);
            if (result == null || _busy || view != session.ActiveView || view.IsDisposed) return;
            var current = _store.Get(id);
            var avatar = current.Profile.Avatar;
            if (!_launch.Synthetic && current.AvatarMode == "sync")
                avatar = await AvatarImageHelper.FetchApprovedAsync(result.Value.Avatar, platform) ?? avatar;
            if (_busy || view != session.ActiveView || view.IsDisposed) return;
            current = _store.Get(id);
            if (current.Profile.Name == result.Value.Name && current.Profile.Avatar == avatar) return;
            _store.Profile(id, result.Value.Name, avatar);
            ReloadSidebar();
        }
        catch (Exception) { /* unavailable profile leaves the last known data unchanged */ }
        finally { _profileSyncInFlight.Remove(id); }
    }

    private async Task ClearDataAsync(Guid id)
    {
        SetBusy(true);
        try
        {
            if (MessageBox.Show(this, "仅清除该账号登录资料？其它账号不受影响。", "确认", MessageBoxButtons.OKCancel, MessageBoxIcon.Warning) != DialogResult.OK)
                return;
            var session = SessionFor(_store.Get(id));
            await session.ClearProfileAsync();
            var account = _store.Get(id);
            await SessionFor(account).EnsurePrimaryAsync(HomeUrl(account.Platform ?? "coze", id));
        }
        catch (Exception ex)
        {
            MessageBox.Show(this, ex.Message, Text, MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
        finally { SetBusy(false); }
    }

    private async Task DeleteAccountAsync(Guid id)
    {
        SetBusy(true);
        try
        {
            var account = _store.Get(id);
            if (MessageBox.Show(this, $"删除 #{_store.AccountNumber(id)} {account.Name}？", "确认", MessageBoxButtons.OKCancel, MessageBoxIcon.Warning, MessageBoxDefaultButton.Button2) != DialogResult.OK)
                return;
            await DeleteConfirmedAccountAsync(id);
        }
        catch (Exception ex)
        {
            MessageBox.Show(this, "清除失败，条目保留：" + ex.Message, Text, MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
        finally { SetBusy(false); }
    }

    private async Task DeleteConfirmedAccountAsync(Guid id)
    {
        var session = SessionFor(_store.Get(id));
        await session.ClearProfileAsync();
        _sessions.Remove(id);
        _store.Remove(id);
        if (_selected == id)
        {
            _selected = _store.OrderedAccounts().FirstOrDefault(a => !a.Archived)?.Id;
            if (_selected != null)
            {
                await SelectAccountAsync(_selected.Value, fromSidebar: false);
                return;
            }
        }
        ReloadSidebar();
    }

    internal async Task<(bool Order, bool Hidden, bool Deleted)> VerifyAccountListOperationsAsync()
    {
        if (!_launch.SelfTest) return (false, false, false);
        var current = _selected;
        var before = _store.OrderedAccounts().Select(a => a.Id).ToArray();
        var target = before.First(id => id != current);
        var number = _store.AccountNumber(target);
        _store.MoveSidebarAccount(target, before[0] == target ? "down" : "up", false, current);
        ReloadSidebar();
        var saved = new AccountStore(_paths, _config);
        var order = !saved.OrderedAccounts().Select(a => a.Id).SequenceEqual(before) && saved.AccountNumber(target) == number;
        _store.ToggleArchive(target);
        ReloadSidebar();
        var hidden = _sidebar.Items.Cast<ListViewItem>().All(item => !Equals(item.Tag, target)) &&
            _sessions.TryGetValue(target, out var session) && session.IsRunning;

        SetBusy(true);
        try { await DeleteConfirmedAccountAsync(target); }
        finally { SetBusy(false); }
        var after = new AccountStore(_paths, _config).Accounts.Select(a => a.Id).ToHashSet();
        return (order, hidden, after.SetEquals(before.Where(id => id != target)) && _selected == current &&
            !_sessions.ContainsKey(target));
    }

    private void ShowMoreMenu(Control anchor)
    {
        if (_busy) return;
        var menu = new ContextMenuStrip();
        menu.Items.Add(_store.Ui.SidebarCollapsed ? "展开账号栏" : "收起账号栏", null, (_, _) => {
            SetSidebarCollapsed(!_store.Ui.SidebarCollapsed);
        });
        var themes = new ToolStripMenuItem("主题");
        foreach (var theme in _themesOrdered) {
            var choice = new ToolStripMenuItem(theme.Label) { Checked = _store.Ui.Theme == theme.Id };
            choice.Click += (_, _) => ChooseTheme(theme.Id); themes.DropDownItems.Add(choice);
        }
        menu.Items.Add(themes);
        var timer = new ToolStripMenuItem("定时刷新");
        foreach (var minutes in new[] { 0, 15, 30, 60, 1440 }) {
            var choice = new ToolStripMenuItem(minutes == 0 ? "关闭" : $"每{minutes}分钟") { Checked = _store.Ui.RefreshMinutes == minutes };
            choice.Click += (_, _) => { _store.SetRefreshMinutes(minutes); ScheduleRefreshTimer(); }; timer.DropDownItems.Add(choice);
        }
        menu.Items.Add(timer);
        menu.Items.Add(_store.Ui.ShowArchived ? "不显示隐藏账号" : "显示隐藏账号", null, (_, _) => { _store.SetShowArchived(!_store.Ui.ShowArchived); ReloadSidebar(); });
        var page = new ToolStripMenuItem("当前网页");
        foreach (var (label, action, shortcut) in new[] {
            ("后退", "back", "Ctrl+["),
            ("前进", "forward", "Ctrl+]"),
            ("当前平台首页", "home", "Alt+Home"),
            ("刷新当前网页", "reload", "Ctrl+R"),
            ("放大", "zoom-in", "Ctrl+="),
            ("缩小", "zoom-out", "Ctrl+-"),
            ("原始大小", "zoom-reset", "Ctrl+0")
        }) {
            var choice = new ToolStripMenuItem(label) { ShortcutKeyDisplayString = shortcut };
            choice.Click += (_, _) => NavigateCurrentPage(action);
            page.DropDownItems.Add(choice);
        }
        menu.Items.Add(page);
        menu.Items.Add(new ToolStripSeparator());
        menu.Items.Add("帮助与视频教程", null, (_, _) => { SetBusy(true); try { new HelpForm(_paths.Root).ShowDialog(this); } finally { SetBusy(false); } });
        var tools = new ToolStripMenuItem("其他工具（可选）");
        foreach (var tool in new[] { ("软件目录", "https://soft.jiunai.tech/"), ("远程显示", "https://soft.jiunai.tech/mac-remote-display/"), ("显示控制", "https://soft.jiunai.tech/mac-display-control/") }) {
            tools.DropDownItems.Add(tool.Item1, null, (_, _) => System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(tool.Item2) { UseShellExecute = true }));
        }
        menu.Items.Add(tools);
        menu.Items.Add(BuildUpdateMenu());
        menu.Items.Add(new ToolStripMenuItem("久耐统一登录（预留）") { Enabled = false });
        menu.Show(anchor, new Point(0, anchor.Height));
    }

    private static bool RecognizesShortcut(Keys keys) =>
        keys == (Keys.Control | Keys.W) || ShortcutNavigation(keys) != null ||
        ((keys & Keys.Modifiers) == Keys.Control &&
            (keys & Keys.KeyCode) >= Keys.D1 && (keys & Keys.KeyCode) <= Keys.D9);

    private static string? ShortcutNavigation(Keys keys)
    {
        var key = keys & Keys.KeyCode;
        var modifiers = keys & Keys.Modifiers;
        if (modifiers == Keys.Alt)
            return key switch { Keys.Left => "back", Keys.Right => "forward", Keys.Home => "home", _ => null };
        if (modifiers == (Keys.Control | Keys.Shift) && key == Keys.Oemplus) return "zoom-in";
        if (modifiers != Keys.Control) return null;
        return key switch
        {
            Keys.OemOpenBrackets => "back",
            Keys.OemCloseBrackets => "forward",
            Keys.Add or Keys.Oemplus => "zoom-in",
            Keys.Subtract or Keys.OemMinus => "zoom-out",
            Keys.D0 or Keys.NumPad0 => "zoom-reset",
            Keys.R => "reload",
            _ => null
        };
    }

    protected override bool ProcessCmdKey(ref Message message, Keys keyData)
    {
        if (!RecognizesShortcut(keyData)) return base.ProcessCmdKey(ref message, keyData);
        HandleShortcut(keyData);
        return true;
    }

    private void HandleShortcut(Keys keys) {
        if (_busy) return;
        var key = keys & Keys.KeyCode; var modifiers = keys & Keys.Modifiers;
        if (modifiers == Keys.Control && key >= Keys.D1 && key <= Keys.D9) {
            var number = (int)key - (int)Keys.D1;
            if (number < _store.Accounts.Count && !_store.Accounts[number].Archived) _ = SelectAccountAsync(_store.Accounts[number].Id, false);
            return;
        }
        var action = ShortcutNavigation(keys);
        if (action != null) NavigateCurrentPage(action);
        else if (keys == (Keys.Control | Keys.W) && _selected is Guid id && _sessions.TryGetValue(id, out var session))
        {
            var tab = session.TabSnapshots(_store.Get(id).Platform ?? "coze").FirstOrDefault(t => t.GetValueOrDefault("active") is true);
            if (tab != null) { session.CloseTab(tab["id"]!.ToString()!); LayoutTabs(); }
        }
    }

    private void NavigateCurrentPage(string action)
    {
        if (_busy || _selected is not Guid id || !_sessions.TryGetValue(id, out var session) ||
            session.ActiveView is not { CoreWebView2: { } web } view) return;
        switch (action)
        {
            case "back" when web.CanGoBack: web.GoBack(); break;
            case "forward" when web.CanGoForward: web.GoForward(); break;
            case "home": web.Navigate(HomeUrl(_store.Get(id).Platform ?? "coze", id)); break;
            case "reload": web.Reload(); break;
            case "zoom-in": view.ZoomFactor = Math.Min(2, view.ZoomFactor + 0.1); break;
            case "zoom-out": view.ZoomFactor = Math.Max(0.5, view.ZoomFactor - 0.1); break;
            case "zoom-reset": view.ZoomFactor = 1; break;
        }
    }

    internal bool VerifyCompactWindowLayout()
    {
        if (!_launch.Synthetic || _split == null) return false;
        var originalSize = Size;
        var originalCollapsed = _store.Ui.SidebarCollapsed;
        try
        {
            foreach (var width in new[] { 960, 1100, 1440 })
            {
                Size = new Size(width, MinimumSize.Height);
                foreach (var collapsed in new[] { true, false })
                {
                    SetSidebarCollapsed(collapsed);
                    _sideFooter.PerformLayout();
                    if (_split.Panel1.Width != (collapsed ? SidebarCompactWidth : SidebarExpandedWidth) ||
                        _sideFooter.Controls.Cast<Control>().Any(button => !button.Visible || !_sideFooter.ClientRectangle.Contains(button.Bounds)) ||
                        _sidebar.Bounds.IntersectsWith(_sideFooter.Bounds) || _webHost.Width < 640)
                        return false;
                }
            }
            return true;
        }
        finally
        {
            Size = originalSize;
            SetSidebarCollapsed(originalCollapsed);
        }
    }

    internal async Task<bool> VerifyPlatformSelectionAsync()
    {
        if (!_launch.Synthetic) return false;
        var previousView = _store.Ui.PlatformView;
        var previousSelection = _selected;
        var accounts = _store.OrderedAccounts().Where(a => !a.Archived).ToList();
        var views = accounts.ToDictionary(a => a.Id, a => _sessions.GetValueOrDefault(a.Id)?.ActiveView);
        if (views.Values.Any(view => view == null)) return false;
        try
        {
            foreach (var platform in new[] { "all" }.Concat(_platformsOrdered.Select(p => p.Id)))
            {
                await SetPlatformViewAsync(platform);
                var expected = accounts.Where(a => _config.MatchesPlatform(a, platform)).Select(a => a.Id).ToList();
                var rows = _sidebar.Items.Cast<ListViewItem>().Select(item => (Guid)item.Tag!);
                if (!expected.SequenceEqual(rows) || _selected is not Guid active || !expected.Contains(active) ||
                    CurrentPlatformView() != platform || _sidebar.SelectedItems.Count != 1 ||
                    !Equals(_sidebar.SelectedItems[0].Tag, active))
                    return false;
            }
            return accounts.All(a => ReferenceEquals(_sessions[a.Id].ActiveView, views[a.Id]));
        }
        finally
        {
            await SetPlatformViewAsync(previousView);
            if (previousSelection is Guid id) await SelectAccountAsync(id, fromSidebar: false);
        }
    }

    internal async Task<(bool Zoom, bool Navigation, bool Busy)> VerifyWebViewShortcutDispatchAsync()
    {
        if (!_launch.Synthetic || _selected is not Guid id || !_sessions.TryGetValue(id, out var session) ||
            session.ActiveView is not { CoreWebView2: { } web } view) return (false, false, false);
        var original = view.Source;
        var home = HomeUrl(_store.Get(id).Platform ?? "coze", id);
        var fixturePage = home + "&shortcut=1";
        async Task<bool> WaitForAsync(Func<bool> condition)
        {
            for (var i = 0; i < 100; i++)
            {
                if (condition()) return true;
                await Task.Delay(50);
            }
            return false;
        }
        bool Queue(Keys keys) => session.QueueShortcut(view, keys);
        try
        {
            view.ZoomFactor = 1;
            var zoom = Queue(Keys.Control | Keys.Shift | Keys.Oemplus) &&
                await WaitForAsync(() => view.ZoomFactor > 1) &&
                Queue(Keys.Control | Keys.OemMinus) && await WaitForAsync(() => Math.Abs(view.ZoomFactor - 1) < 0.01) &&
                Queue(Keys.Control | Keys.Add) && await WaitForAsync(() => view.ZoomFactor > 1) &&
                Queue(Keys.Control | Keys.NumPad0) && await WaitForAsync(() => view.ZoomFactor == 1);
            web.Navigate(fixturePage);
            var navigation = await WaitForAsync(() => view.Source?.AbsoluteUri == fixturePage && session.IsPageReady) &&
                Queue(Keys.Alt | Keys.Home) && await WaitForAsync(() => view.Source?.AbsoluteUri == home && session.IsPageReady) &&
                Queue(Keys.Control | Keys.OemOpenBrackets) && await WaitForAsync(() => view.Source?.AbsoluteUri == fixturePage && session.IsPageReady) &&
                Queue(Keys.Control | Keys.OemCloseBrackets) && await WaitForAsync(() => view.Source?.AbsoluteUri == home && session.IsPageReady);
            var before = view.ZoomFactor;
            SetBusy(true);
            var accepted = Queue(Keys.Control | Keys.Add);
            var dispatched = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            view.BeginInvoke(new Action(() => dispatched.SetResult()));
            await dispatched.Task;
            var busy = accepted && view.ZoomFactor == before && !Queue(Keys.Control | Keys.Home);
            return (zoom, navigation, busy);
        }
        finally
        {
            SetBusy(false);
            view.ZoomFactor = 1;
            if (original != null && view.Source != original) web.Navigate(original.AbsoluteUri);
        }
    }

    private void OnFormClosing(object? sender, FormClosingEventArgs e)
    {
        if (_allowClose) {
            try
            {
                PersistState();
                ShutdownReceiptWriter.Write(_paths, _shutdownNonce);
                _approvedRestart?.LaunchAfterSaving(_paths);
            }
            catch (Exception error)
            {
                e.Cancel = _qaRestart == null;
                if (_qaRestart == null) MessageBox.Show(this, error.Message, "退出保存未完成");
                else
                {
                    Environment.ExitCode = 1;
                    AtomicWrite.WriteText(Path.Combine(_paths.Root, "startup-error.json"),
                        JsonSerializer.Serialize(new { error = error.Message }));
                }
            }
            return;
        }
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

    private ToolStripMenuItem BuildUpdateMenu()
    {
        var prefs = NativeUpdateClient.LoadPreferences(_paths);
        var menu = new ToolStripMenuItem("软件更新");
        menu.DropDownItems.Add($"当前版本 {_config.Identity.Version}").Enabled = false;
        menu.DropDownItems.Add(_updateCheckInFlight ? "正在检查更新…" : "检查更新", null, async (_, _) =>
        {
            await ScheduleAutomaticUpdateCheckAsync(userInitiated: true);
        }).Enabled = !_updateCheckInFlight;
        if (_qaRestart is { } pending)
        {
            var restart = new ToolStripMenuItem("安装并重新启动…") { Name = "install-and-restart" };
            restart.Click += (_, _) => ConfirmUpdateRestart(pending);
            menu.DropDownItems.Add(restart);
        }
        menu.DropDownItems.Add(new ToolStripSeparator());
        var automatic = new ToolStripMenuItem("启动时自动检查更新") { Checked = prefs.Automatic };
        automatic.Click += (_, _) =>
        {
            try
            {
                prefs.Automatic = !prefs.Automatic;
                NativeUpdateClient.SavePreferences(_paths, prefs);
                automatic.Checked = prefs.Automatic;
            }
            catch (Exception ex) { MessageBox.Show(this, ex.Message, "设置保存失败", MessageBoxButtons.OK, MessageBoxIcon.Error); }
        };
        menu.DropDownItems.Add(automatic);
        var source = new ToolStripMenuItem("更新来源");
        foreach (var (id, label) in new[] { ("auto", "自动选择（官网优先）"), ("server", "官网"), ("github", "GitHub") })
        {
            var item = new ToolStripMenuItem(label) { Checked = prefs.Source == id };
            item.Click += (_, _) =>
            {
                try
                {
                    prefs.Source = id;
                    NativeUpdateClient.SavePreferences(_paths, prefs);
                    foreach (ToolStripMenuItem sibling in source.DropDownItems)
                        sibling.Checked = sibling == item;
                }
                catch (Exception ex) { MessageBox.Show(this, ex.Message, "设置保存失败", MessageBoxButtons.OK, MessageBoxIcon.Error); }
            };
            source.DropDownItems.Add(item);
        }
        menu.DropDownItems.Add(source);
        return menu;
    }

    private void ConfirmUpdateRestart(UpdateHelperEntry.RestartFixture fixture)
    {
        if (_busy) return;
        using var prompt = new Form
        {
            Text = $"安装版本 {fixture.Plan.Version}并重新启动？",
            FormBorderStyle = FormBorderStyle.FixedDialog, StartPosition = FormStartPosition.CenterParent,
            ShowInTaskbar = false, MinimizeBox = false, MaximizeBox = false, ClientSize = new Size(380, 126)
        };
        var message = new Label { Text = "工作台会先保存会话，再退出并安装已校验的更新。", AutoSize = true, Location = new Point(18, 24) };
        var install = new Button { Text = "安装并重新启动", DialogResult = DialogResult.OK, Size = new Size(116, 30), Location = new Point(144, 76) };
        var cancel = new Button { Text = "稍后", DialogResult = DialogResult.Cancel, Size = new Size(88, 30), Location = new Point(272, 76) };
        prompt.Controls.AddRange(new Control[] { message, install, cancel });
        prompt.AcceptButton = cancel;
        prompt.CancelButton = cancel;
        if (_restartProbeApproval is bool approve)
        {
            _restartProbeApproval = null;
            prompt.Shown += (_, _) => prompt.BeginInvoke(new Action(() => (approve ? install : cancel).PerformClick()));
        }
        SetBusy(true);
        DialogResult answer;
        try { answer = prompt.ShowDialog(this); }
        finally { SetBusy(false); }
        if (answer != DialogResult.OK) return;
        _approvedRestart = fixture;
        _allowClose = true;
        Close();
    }

    private async Task ScheduleAutomaticUpdateCheckAsync(bool userInitiated)
    {
        if (_updateCheckInFlight || _busy) return;
        var prefs = NativeUpdateClient.LoadPreferences(_paths);
        if (!userInitiated && !prefs.Automatic) return;
        _updateCheckInFlight = true;
        try
        {
            var outcome = await Task.Run(() => NativeUpdateClient.Check(_config.Identity, prefs));
            if (!IsDisposed && !_busy) await ShowUpdateOutcomeAsync(outcome, userInitiated);
        }
        finally { _updateCheckInFlight = false; }
    }

    private async Task ShowUpdateOutcomeAsync(UpdateCheckOutcome outcome, bool userInitiated)
    {
        (string Title, string Text) info = outcome.Phase switch
        {
            "channelUnpublished" => ("检查更新", "原生对照版更新尚未发布。"),
            "current" => ("已是最新版本", $"当前版本 {_config.Identity.Version}。"),
            "available" => ("发现新版", $"版本 {outcome.Version}。可按发布说明手动安装。"),
            _ => ("暂时无法检查更新", outcome.Message ?? "请稍后重试。")
        };
        if (!userInitiated && outcome.Phase != "available") return;
        if (userInitiated && outcome.Envelope is { } envelope)
        {
            SetBusy(true);
            DialogResult answer;
            try
            {
                answer = MessageBox.Show(this, $"版本 {outcome.Version}。是否下载已签名的安装包？",
                    info.Title, MessageBoxButtons.YesNo, MessageBoxIcon.Information, MessageBoxDefaultButton.Button2);
            }
            finally { SetBusy(false); }
            if (answer != DialogResult.Yes) return;
            try
            {
                using var deadline = new CancellationTokenSource(TimeSpan.FromMinutes(5));
                var path = await NativeUpdatePipeline.DownloadForManualInstallAsync(
                    envelope, outcome.ResolvedSource ?? "server", _paths, _config.Identity, deadline.Token);
                if (!IsDisposed)
                    MessageBox.Show(this, path, "安装包已校验，可手动安装", MessageBoxButtons.OK, MessageBoxIcon.Information);
            }
            catch (Exception error) { if (!IsDisposed) MessageBox.Show(this, error.Message, "下载安装包未完成"); }
            return;
        }
        SetBusy(true);
        try { MessageBox.Show(this, info.Text, info.Title, MessageBoxButtons.OK, MessageBoxIcon.Information); }
        finally { SetBusy(false); }
    }

    protected override void OnFormClosed(FormClosedEventArgs e)
    {
        base.OnFormClosed(e);
    }

    private void PersistState()
    {
        var states = _sessions.Values.Where(s => !s.IsPaused).Select(s => s.ExportResume()).ToList();
        _store.SaveWebResume(states);
    }

    protected override void Dispose(bool disposing)
    {
        if (disposing)
        {
            _control.Dispose();
            _fixture?.Dispose();
            _tray.Dispose();
            _avatarImages.Dispose();
        }
        base.Dispose(disposing);
    }
}
