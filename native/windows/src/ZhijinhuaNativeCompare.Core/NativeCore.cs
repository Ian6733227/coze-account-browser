// Shared native compare core — mirrors macOS NativeCompareCore behavior.
using System.Collections.Concurrent;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Serialization;
using System.Text.RegularExpressions;

namespace Zhijinhua.NativeCompare.Core;

public static class NativeMetadata
{
    public const string IpcEndpointVersion = "native-compare-v1";
}

public sealed class AppIdentity
{
    public string AppId { get; set; } = "";
    public string BundleId { get; set; } = "";
    public string DisplayName { get; set; } = "";
    public string InternalName { get; set; } = "";
    public string Version { get; set; } = "";
    public int ProtocolVersion { get; set; }
    public string MinimumMacOS { get; set; } = "";
    public string DataDirName { get; set; } = "";
    public string ElectronDataDirName { get; set; } = "";
    public string CandidateRootMarker { get; set; } = "";
}

public sealed class SharedConfig
{
    public Dictionary<string, PlatformDef> Platforms { get; init; } = new();
    public Dictionary<string, ThemeDef> Themes { get; init; } = new();
    public Dictionary<string, string> ProfileScripts { get; init; } = new();
    public AppIdentity Identity { get; init; } = new();

    public static SharedConfig Load()
    {
        var options = new JsonSerializerOptions { PropertyNameCaseInsensitive = true };
        var identity = JsonSerializer.Deserialize<AppIdentity>(ResourceLoader.ReadText("app-identity.json"), options)!;
        var platforms = JsonSerializer.Deserialize<Dictionary<string, PlatformDef>>(ResourceLoader.ReadText("platforms.json"), options)!;
        var themes = JsonSerializer.Deserialize<Dictionary<string, ThemeDef>>(ResourceLoader.ReadText("themes.json"), options)!;
        var scripts = JsonSerializer.Deserialize<Dictionary<string, string>>(ResourceLoader.ReadText("profile-scripts.json"))!;
        return new SharedConfig { Identity = identity, Platforms = platforms, Themes = themes, ProfileScripts = scripts };
    }

    public bool KnownPlatform(string? id) => id != null && Platforms.ContainsKey(id);
    public bool KnownTheme(string? id) => id != null && Themes.ContainsKey(id);
    public bool MatchesPlatform(AccountRecord account, string view) => view == "all" || (account.Platform ?? "coze") == view;
}

public sealed class PlatformDef { public string Label { get; set; } = ""; public string Home { get; set; } = ""; }
public sealed class ThemeDef { public string Label { get; set; } = ""; public string Scheme { get; set; } = ""; public Dictionary<string, string> Colors { get; set; } = new(); }

public static class ResourceLoader
{
    public static string ReadText(string name)
    {
        var asm = typeof(ResourceLoader).Assembly;
        var full = asm.GetManifestResourceNames().FirstOrDefault(n => n.EndsWith(name, StringComparison.OrdinalIgnoreCase))
            ?? throw new FileNotFoundException(name);
        using var stream = asm.GetManifestResourceStream(full)!;
        using var reader = new StreamReader(stream, Encoding.UTF8);
        return reader.ReadToEnd();
    }
}

public sealed class DataPaths
{
    public string Root { get; }
    public AppIdentity Identity { get; }

    public DataPaths(string root, AppIdentity identity)
    {
        CandidateRootGuard.Validate(root, identity);
        Root = Path.GetFullPath(root);
        Identity = identity;
    }

    public static string DefaultRoot(AppIdentity identity)
    {
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        return Path.Combine(appData, identity.DataDirName);
    }

    public string AccountsFile => Path.Combine(Root, "accounts.json");
    public string UiStateFile => Path.Combine(Root, "ui-state.json");
    public string MarkerFile => Path.Combine(Root, Identity.CandidateRootMarker);
    public string LockFile => Path.Combine(Root, ".single-instance.lock");
    public string SessionsDirectory => Path.Combine(Root, "Sessions");

    public string RootDigest
    {
        get
        {
            var bytes = SHA256.HashData(Encoding.UTF8.GetBytes(Root));
            return Convert.ToHexString(bytes).ToLowerInvariant()[..16];
        }
    }

    public string ControlDirectory => Path.Combine(Root, ".control");

    public string PipeName => $@"\\.\pipe\zhijinhua-native-compare-{UserMarker()}-{RootDigest}";
    public string ControlMarker => Path.Combine(ControlDirectory, "endpoint.json");

    private static string UserMarker()
    {
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile).ToLowerInvariant();
        return Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(home)))[..12];
    }

    public void EnsureRoot()
    {
        Directory.CreateDirectory(Root);
        PrivatePath.SecureDirectory(Root);
        if (!File.Exists(MarkerFile))
        {
            var marker = JsonSerializer.Serialize(new { appId = Identity.AppId, owner = Environment.UserName, createdAt = DateTimeOffset.UtcNow.ToUnixTimeSeconds() });
            File.WriteAllText(MarkerFile, marker + "\n");
            PrivatePath.SecureFile(MarkerFile);
        }
    }
}

public static class PrivatePath
{
    public static string CurrentSid => WindowsIdentity.GetCurrent().User!.Value;
    public static void SecureDirectory(string path) {
        var sid = WindowsIdentity.GetCurrent().User!;
        var acl = new DirectorySecurity();
        acl.SetAccessRuleProtection(true, false); acl.SetOwner(sid);
        acl.AddAccessRule(new FileSystemAccessRule(sid, FileSystemRights.FullControl, InheritanceFlags.ContainerInherit | InheritanceFlags.ObjectInherit, PropagationFlags.None, AccessControlType.Allow));
        new DirectoryInfo(path).SetAccessControl(acl);
    }
    public static void SecureFile(string path) {
        var sid = WindowsIdentity.GetCurrent().User!;
        var acl = new FileSecurity(); acl.SetAccessRuleProtection(true, false); acl.SetOwner(sid);
        acl.AddAccessRule(new FileSystemAccessRule(sid, FileSystemRights.FullControl, AccessControlType.Allow));
        new FileInfo(path).SetAccessControl(acl);
    }
    public static void RequireOwned(string path) {
        var attributes = File.GetAttributes(path);
        if ((attributes & FileAttributes.ReparsePoint) != 0) throw new IOException("路径不能是重解析点");
        var owner = Directory.Exists(path) ? new DirectoryInfo(path).GetAccessControl().GetOwner(typeof(SecurityIdentifier)) : new FileInfo(path).GetAccessControl().GetOwner(typeof(SecurityIdentifier));
        if (owner.Value != CurrentSid) throw new IOException("目录或文件不属于当前用户");
    }
}

public static class CandidateRootGuard
{
    public static void Validate(string root, AppIdentity identity)
    {
        var full = Path.GetFullPath(root).TrimEnd(Path.DirectorySeparatorChar);
        var old = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), identity.ElectronDataDirName);
        var home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile).TrimEnd(Path.DirectorySeparatorChar);
        var system = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
        if (full.Length < 4 || full.Equals(home, StringComparison.OrdinalIgnoreCase) || full.Equals(system, StringComparison.OrdinalIgnoreCase) ||
            full.Equals(old, StringComparison.OrdinalIgnoreCase) || full.StartsWith(old + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase) ||
            full.Split(Path.DirectorySeparatorChar).Any(p => p.Equals(identity.ElectronDataDirName, StringComparison.OrdinalIgnoreCase)))
            throw new InvalidOperationException("不能使用旧版资料或系统父目录");
        for (var current = new DirectoryInfo(full); current != null; current = current.Parent) {
            if (current.Exists && (current.Attributes & FileAttributes.ReparsePoint) != 0) throw new IOException("资料路径不能经过重解析点");
        }
        if (!Directory.Exists(full)) return;
        PrivatePath.RequireOwned(full);
        var marker = Path.Combine(full, identity.CandidateRootMarker);
        if (File.Exists(marker)) {
            PrivatePath.RequireOwned(marker);
            using var doc = JsonDocument.Parse(File.ReadAllText(marker));
            if (doc.RootElement.GetProperty("appId").GetString() != identity.AppId || doc.RootElement.GetProperty("owner").GetString() != Environment.UserName)
                throw new IOException("资料目录应用身份不匹配");
        } else if (Directory.EnumerateFileSystemEntries(full).Any()) {
            var qaMarker = Path.Combine(full, "self-test.marker");
            var qaOwner = Path.Combine(full, "ownership-manifest.json");
            if (!File.Exists(qaMarker) || !File.Exists(qaOwner)) throw new IOException("非空目录没有归属标记");
            PrivatePath.RequireOwned(qaMarker); PrivatePath.RequireOwned(qaOwner);
            using var doc = JsonDocument.Parse(File.ReadAllText(qaOwner));
            if (!doc.RootElement.TryGetProperty("synthetic", out var synthetic) || synthetic.ValueKind != JsonValueKind.True)
                throw new IOException("合成测试目录标记不正确");
        }
    }
}

public sealed class ProfileSnapshot
{
    public string Name { get; set; } = "";
    public string Avatar { get; set; } = "";
    public double SyncedAt { get; set; }
}

public sealed class AccountRecord
{
    public Guid Id { get; set; }
    public string? Platform { get; set; }
    public bool? ProfileNamePreference { get; set; }
    public string Name { get; set; } = "";
    public string Note { get; set; } = "";
    public bool Archived { get; set; }
    public bool UseProfileName { get; set; } = true;
    public string AvatarMode { get; set; } = "sync";
    public string CustomAvatar { get; set; } = "";
    public ProfileSnapshot Profile { get; set; } = new();

    [JsonIgnore]
    public string DisplayName => UseProfileName && !string.IsNullOrWhiteSpace(Profile.Name) ? Profile.Name : Name;
}

public sealed class TabResumeState
{
    public string TabId { get; set; } = "";
    public string Url { get; set; } = "";
    public bool Primary { get; set; }
}

public sealed class AccountWebResume
{
    public Guid AccountId { get; set; }
    public List<TabResumeState> Tabs { get; set; } = new();
    public string? ActiveTabId { get; set; }
}

public sealed class UIState
{
    public bool SidebarCollapsed { get; set; }
    public ResumePointer? Resume { get; set; }
    public List<Guid> SidebarOrder { get; set; } = new();
    public string PlatformView { get; set; } = "all";
    public string Theme { get; set; } = "classic";
    public int RefreshMinutes { get; set; }
    public bool ShowArchived { get; set; }
    public List<Guid> PausedAccountIds { get; set; } = new();
    public List<AccountWebResume> WebResume { get; set; } = new();
}

public sealed class ResumePointer
{
    public Guid AccountId { get; set; }
    public string? Url { get; set; }
}

public sealed class AccountStore
{
    private static readonly JsonSerializerOptions StoreOptions = new() { PropertyNameCaseInsensitive = true, PropertyNamingPolicy = JsonNamingPolicy.CamelCase };
    private readonly DataPaths _paths;
    private readonly SharedConfig _config;
    private string? _committedAccounts;
    private string? _committedUi;
    public List<AccountRecord> Accounts { get; private set; }
    public UIState Ui { get; private set; }

    public AccountStore(DataPaths paths, SharedConfig config)
    {
        _paths = paths;
        _config = config;
        paths.EnsureRoot();
        if (File.Exists(paths.AccountsFile))
            Accounts = Validate(JsonSerializer.Deserialize<List<AccountRecord>>(File.ReadAllText(paths.AccountsFile), StoreOptions) ?? throw new InvalidOperationException());
        else
        {
            Accounts = Enumerable.Range(1, 5).Select(i => new AccountRecord { Id = Guid.NewGuid(), Name = $"扣子账号 {i}" }).ToList();
            Save(Accounts);
        }
        Ui = File.Exists(paths.UiStateFile)
            ? JsonSerializer.Deserialize<UIState>(File.ReadAllText(paths.UiStateFile), StoreOptions) ?? new UIState()
            : new UIState();
        Ui = NormalizeUi(Ui);
        _committedAccounts = JsonSerializer.Serialize(Accounts, StoreOptions);
        _committedUi = JsonSerializer.Serialize(Ui, StoreOptions);
    }

    public List<AccountRecord> OrderedAccounts()
    {
        var map = Accounts.ToDictionary(a => a.Id);
        var order = new List<Guid>(Ui.SidebarOrder.Where(map.ContainsKey));
        foreach (var a in Accounts)
            if (!order.Contains(a.Id)) order.Add(a.Id);
        return order.Select(id => map[id]).ToList();
    }

    public int? AccountNumber(Guid id)
    {
        var idx = Accounts.FindIndex(a => a.Id == id);
        return idx >= 0 ? idx + 1 : null;
    }

    public AccountRecord Get(Guid id) => Accounts.FirstOrDefault(a => a.Id == id) ?? throw new InvalidOperationException("没有找到这个账号");

    public void MoveSidebarAccount(Guid id, string direction, bool showArchived, Guid? selected)
    {
        _ = Get(id);
        var visible = OrderedAccounts().Where(a => _config.MatchesPlatform(a, Ui.PlatformView) && (!a.Archived || showArchived || a.Id == selected)).ToList();
        var index = visible.FindIndex(a => a.Id == id);
        if (index < 0) return;
        var neighbor = direction == "up" ? index - 1 : index + 1;
        if (neighbor < 0 || neighbor >= visible.Count) return;
        var order = OrderedAccounts().Select(a => a.Id).ToList();
        (order[order.IndexOf(id)], order[order.IndexOf(visible[neighbor].Id)]) = (order[order.IndexOf(visible[neighbor].Id)], order[order.IndexOf(id)]);
        Ui.SidebarOrder = order;
        PersistUi();
    }

    public void Remove(Guid id)
    {
        Get(id);
        Accounts = Accounts.Where(a => a.Id != id).ToList();
        Ui.SidebarOrder.RemoveAll(x => x == id);
        if (Ui.Resume?.AccountId == id) Ui.Resume = null;
        Save(Accounts);
        PersistUi();
    }

    public void SetSidebarCollapsed(bool value) { Ui.SidebarCollapsed = value; PersistUi(); }
    public void SetTheme(string theme) { if (_config.KnownTheme(theme)) { Ui.Theme = theme; PersistUi(); } }
    public void SetRefreshMinutes(int minutes) { if (new[] { 0, 15, 30, 60, 1440 }.Contains(minutes)) { Ui.RefreshMinutes = minutes; PersistUi(); } }
    public void SetPlatformView(string view) { if (view == "all" || _config.KnownPlatform(view)) { Ui.PlatformView = view; PersistUi(); } }
    public void SetShowArchived(bool value) { Ui.ShowArchived = value; PersistUi(); }
    public bool IsPaused(Guid id) => Ui.PausedAccountIds.Contains(id);
    public void SetPaused(Guid id, bool paused)
    {
        Get(id);
        if (paused) { if (!Ui.PausedAccountIds.Contains(id)) Ui.PausedAccountIds.Add(id); }
        else Ui.PausedAccountIds.RemoveAll(x => x == id);
        PersistUi();
    }
    public void SaveWebResume(List<AccountWebResume> states) { Ui.WebResume = states; PersistUi(); }
    public void ToggleArchive(Guid id) { Get(id); var a = Accounts.First(x => x.Id == id); a.Archived = !a.Archived; Save(Accounts); }
    public void SetPlatform(Guid id, string platform)
    {
        if (!_config.KnownPlatform(platform)) throw new InvalidOperationException("平台无效");
        Get(id);
        Accounts = Accounts.Select(a => a.Id == id ? new AccountRecord
        {
            Id = a.Id, Platform = platform == "coze" ? null : platform, Name = a.Name, Note = a.Note,
            UseProfileName = a.UseProfileName, Archived = a.Archived, AvatarMode = a.AvatarMode,
            CustomAvatar = a.CustomAvatar, Profile = a.Profile, ProfileNamePreference = a.ProfileNamePreference
        } : a).ToList();
        Save(Accounts);
    }
    public AccountRecord Add(string name, string note, bool useProfileName, string platform)
    {
        if (!_config.KnownPlatform(platform)) throw new InvalidOperationException("平台无效");
        var record = new AccountRecord { Id = Guid.NewGuid(), Name = name, Note = note, UseProfileName = useProfileName, Platform = platform == "coze" ? null : platform };
        var list = new List<AccountRecord>(Accounts) { record };
        Save(list);
        return record;
    }
    public void Edit(Guid id, string name, string note, bool useProfileName, string? avatarMode, string? customAvatar)
    {
        Get(id);
        Accounts = Accounts.Select(a => a.Id == id ? new AccountRecord
        {
            Id = a.Id, Platform = a.Platform, Name = name, Note = note, UseProfileName = useProfileName,
            Archived = a.Archived, AvatarMode = avatarMode ?? a.AvatarMode, CustomAvatar = customAvatar ?? a.CustomAvatar,
            Profile = a.Profile, ProfileNamePreference = a.ProfileNamePreference
        } : a).ToList();
        Save(Accounts);
    }
    public void Profile(Guid id, string name, string avatar)
    {
        Get(id);
        Accounts = Accounts.Select(a => a.Id == id ? new AccountRecord
        {
            Id = a.Id, Platform = a.Platform, Name = a.Name, Note = a.Note, Archived = a.Archived,
            UseProfileName = a.UseProfileName, AvatarMode = a.AvatarMode, CustomAvatar = a.CustomAvatar,
            Profile = new ProfileSnapshot { Name = name, Avatar = avatar, SyncedAt = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() },
            ProfileNamePreference = a.ProfileNamePreference
        } : a).ToList();
        Save(Accounts);
    }
    public void SetResume(Guid accountId, string? url)
    {
        var account = Get(accountId);
        var homes = _config.Platforms.ToDictionary(p => p.Key, p => p.Value.Home);
        Ui.Resume = new ResumePointer { AccountId = accountId, Url = url == null ? null : URLPolicy.SafeResumeURL(url, account.Platform ?? "coze", homes) };
        PersistUi();
    }

    public (Guid accountId, string? url)? StartupSelection()
    {
        var visible = OrderedAccounts().Where(a => !a.Archived && _config.MatchesPlatform(a, Ui.PlatformView)).ToList();
        if (visible.Count == 0) return null;
        var picked = visible.FirstOrDefault(a => a.Id == Ui.Resume?.AccountId) ?? visible[0];
        var url = picked.Id == Ui.Resume?.AccountId ? Ui.Resume?.Url : null;
        return (picked.Id, url);
    }

    private void Save(List<AccountRecord> accounts)
    {
        try {
            var validated = Validate(accounts);
            var text = JsonSerializer.Serialize(validated, StoreOptions);
            AtomicWrite.WriteText(_paths.AccountsFile, text + "\n");
            Accounts = validated; _committedAccounts = text;
        } catch {
            if (_committedAccounts != null) Accounts = JsonSerializer.Deserialize<List<AccountRecord>>(_committedAccounts, StoreOptions)!;
            throw;
        }
    }
    private void PersistUi() {
        try {
            var text = JsonSerializer.Serialize(Ui, StoreOptions);
            AtomicWrite.WriteText(_paths.UiStateFile, text + "\n"); _committedUi = text;
        } catch {
            if (_committedUi != null) Ui = JsonSerializer.Deserialize<UIState>(_committedUi, StoreOptions)!;
            throw;
        }
    }

    private UIState NormalizeUi(UIState ui)
    {
        var ids = Accounts.Select(a => a.Id).ToHashSet();
        ui.SidebarOrder = ui.SidebarOrder.Where(ids.Contains).ToList();
        if (!_config.KnownTheme(ui.Theme)) ui.Theme = "classic";
        if (!_config.KnownPlatform(ui.PlatformView) && ui.PlatformView != "all") ui.PlatformView = "all";
        if (!new[] { 0, 15, 30, 60, 1440 }.Contains(ui.RefreshMinutes)) ui.RefreshMinutes = 0;
        if (ui.Resume != null && !ids.Contains(ui.Resume.AccountId)) ui.Resume = null;
        ui.PausedAccountIds = ui.PausedAccountIds.Where(ids.Contains).ToList();
        ui.WebResume = ui.WebResume.Where(w => ids.Contains(w.AccountId)).ToList();
        return ui;
    }

    public static List<AccountRecord> Validate(List<AccountRecord> accounts)
    {
        var seen = new HashSet<string>();
        foreach (var a in accounts)
        {
            var id = a.Id.ToString().ToLowerInvariant();
            if (a.Id == Guid.Empty || string.IsNullOrWhiteSpace(a.Name) || a.Name.Length > 80 || !seen.Add(id))
                throw new InvalidOperationException("账号记录无效");
        }
        return accounts;
    }
}

public static class AtomicWrite
{
    public static void WriteText(string path, string text)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        var tmp = path + ".tmp." + Environment.ProcessId;
        File.WriteAllText(tmp, text);
        PrivatePath.SecureFile(tmp);
        if (File.Exists(path)) File.Replace(tmp, path, null);
        else File.Move(tmp, path);
    }
}

public static class URLPolicy
{
    private static readonly HashSet<string> CozeHosts = new(StringComparer.OrdinalIgnoreCase) { "coze.cn", "www.coze.cn", "space.coze.cn" };

    public static string AccountPageURL(string value, string platform, IReadOnlyDictionary<string, string> homes)
    {
        if (platform == "coze") return PageURL(value);
        if (!homes.TryGetValue(platform, out var home) || value.Length > 4096) throw new ArgumentException("请使用该平台登记的首页链接。");
        if (!Uri.TryCreate(value, UriKind.Absolute, out var url) || !Uri.TryCreate(home, UriKind.Absolute, out var homeUri))
            throw new ArgumentException("链接格式不正确。");
        var path = url.AbsolutePath.TrimEnd('/');
        if (string.IsNullOrEmpty(path)) path = "/";
        var homePath = homeUri.AbsolutePath.TrimEnd('/');
        if (string.IsNullOrEmpty(homePath)) homePath = "/";
        if (url.Scheme != homeUri.Scheme || url.Host != homeUri.Host || url.Port != homeUri.Port || url.UserInfo.Length > 0 || !string.IsNullOrEmpty(url.Query) || !string.IsNullOrEmpty(url.Fragment) || path != homePath)
            throw new ArgumentException("请使用该平台登记的首页链接。");
        return url.ToString();
    }

    public static string PageURL(string value)
    {
        if (value.Length > 4096 || !Uri.TryCreate(value, UriKind.Absolute, out var url))
            throw new ArgumentException("链接格式不正确。");
        if (url.Scheme != "https" || url.UserInfo.Length > 0 || url.Host is null || !CozeHosts.Contains(url.Host) || !url.IsDefaultPort)
            throw new ArgumentException("仅支持扣子官网的HTTPS页面链接。");
        if (Regex.IsMatch(url.AbsolutePath, "%2f|%5c", RegexOptions.IgnoreCase)) throw new ArgumentException("编码路径分隔符不允许");
        var route = Uri.UnescapeDataString(url.AbsolutePath).Replace('\\', '/');
        if (route != "/" && !Regex.IsMatch(route, @"^/(session|project|space|task|chat|workspaces|agent|agents|store|overview|home)(/|$)"))
            throw new ArgumentException("页面路径不正确。");
        foreach (var key in url.Query.TrimStart('?').Split('&', StringSplitOptions.RemoveEmptyEntries).Select(p => p.Split('=')[0]))
            if (Regex.IsMatch(Uri.UnescapeDataString(key), @"(token|password|secret|authorization|api.?key|^code$)", RegexOptions.IgnoreCase))
                throw new ArgumentException("认证参数不允许。");
        return url.ToString();
    }

    public static string? SafeResumeURL(string value, string platform, IReadOnlyDictionary<string, string> homes)
    {
        try
        {
            var full = AccountPageURL(value, platform, homes);
            var uri = new Uri(full);
            return uri.GetLeftPart(UriPartial.Path);
        }
        catch { return null; }
    }
}

public static class AccountResolver
{
    public static AccountRecord Resolve(AccountStore store, string? selector, Guid? fallback)
    {
        var raw = selector?.Trim() ?? "";
        if (string.IsNullOrEmpty(raw) && fallback != null) return store.Get(fallback.Value);
        if (string.IsNullOrEmpty(raw) || raw.Length > 80) throw new ControlException("INVALID_ACCOUNT", "请使用账号编号、固定ID或名称。");
        if (Regex.IsMatch(raw, @"^[1-9]\d*$"))
        {
            if (int.TryParse(raw, out var n) && n <= store.Accounts.Count) return store.Accounts[n - 1];
        }
        if (Guid.TryParse(raw, out var id))
        {
            var byId = store.Accounts.FirstOrDefault(a => a.Id == id);
            if (byId != null) return byId;
        }
        var byName = store.Accounts.Where(a => a.Name == raw || (a.UseProfileName && a.Profile.Name == raw)).ToList();
        if (byName.Count > 1) throw new ControlException("AMBIGUOUS_ACCOUNT", "有多个同名账号");
        if (byName.Count == 1) return byName[0];
        throw new ControlException("ACCOUNT_NOT_FOUND", "没有找到该账号");
    }
}

public sealed class ControlException : Exception
{
    public string Code { get; }
    public ControlException(string code, string message) : base(message) => Code = code;
}
