using System.Text.Json;

namespace Zhijinhua.NativeCompare.Core;

public sealed class UpdatePreferences
{
    public string Source { get; set; } = "auto";
    public bool Automatic { get; set; } = true;
}

public sealed class NativeUpdateFeed
{
    public required string FeedName { get; init; }
    public required Uri ServerFeed { get; init; }
}

public sealed class UpdateCheckOutcome
{
    public required string Phase { get; init; }
    public string? Version { get; init; }
    public string? ResolvedSource { get; init; }
    public string? Message { get; init; }
    public SignedUpdateEnvelope? Envelope { get; init; }

    public static UpdateCheckOutcome ChannelUnpublished() => new() { Phase = "channelUnpublished" };
    public static UpdateCheckOutcome Current() => new() { Phase = "current" };
    public static UpdateCheckOutcome Available(string version, string source, SignedUpdateEnvelope envelope) =>
        new() { Phase = "available", Version = version, ResolvedSource = source, Envelope = envelope };
    public static UpdateCheckOutcome Error(string message) => new() { Phase = "error", Message = message };
}

/// <summary>In-process CI/test hook only — production GUI never supplies a custom transport.</summary>
public interface IUpdateManifestTransport
{
    byte[] Fetch(Uri url);
}

public static class NativeUpdateClient
{
    public const int MaxManifestBytes = 65_536;
    public static readonly TimeSpan FetchTimeout = TimeSpan.FromSeconds(10);
    public const int MaxRedirects = 5;
    private static readonly Uri GithubReleases = new("https://github.com/Ian6733227/coze-account-browser/releases/latest/download/");

    public static string PreferencesFileName => "update-preferences.json";

    public static string PreferencesPath(DataPaths paths) => Path.Combine(paths.Root, PreferencesFileName);

    public static UpdatePreferences LoadPreferences(DataPaths paths)
    {
        var file = PreferencesPath(paths);
        if (!File.Exists(file)) return new UpdatePreferences();
        try
        {
            var prefs = JsonSerializer.Deserialize<UpdatePreferences>(File.ReadAllText(file), UpdateJson.Identity) ?? new UpdatePreferences();
            if (prefs.Source is not ("auto" or "server" or "github")) prefs.Source = "auto";
            return prefs;
        }
        catch { return new UpdatePreferences(); }
    }

    public static void SavePreferences(DataPaths paths, UpdatePreferences prefs)
    {
        if (prefs.Source is not ("auto" or "server" or "github"))
            throw new InvalidOperationException("更新设置无效。");
        AtomicWrite.WriteText(PreferencesPath(paths), JsonSerializer.Serialize(prefs, UpdateJson.Manifest) + "\n");
    }

    public static NativeUpdateFeed LoadFeed(string platform, string arch)
    {
        using var doc = JsonDocument.Parse(ResourceLoader.ReadText("update-native-config.json"));
        var feeds = doc.RootElement.GetProperty("feeds");
        var key = platform == "darwin" ? $"macos-{arch}" : $"windows-{arch}";
        var entry = feeds.GetProperty(key);
        var feedName = entry.GetProperty("feedName").GetString()!;
        var server = entry.GetProperty("serverFeed").GetString()!;
        if (!Uri.TryCreate(server, UriKind.Absolute, out var uri) ||
            server != $"https://soft.jiunai.tech/updates/zhijinhua-native-compare/{key}.json" || feedName != $"update-native-{key}.json")
            throw new InvalidOperationException("原生更新通道配置无效。");
        return new NativeUpdateFeed { FeedName = feedName, ServerFeed = uri };
    }

    public static UpdateCheckOutcome Check(
        AppIdentity identity,
        UpdatePreferences preferences,
        string platform = "win32",
        string arch = "x64",
        IUpdateManifestTransport? testTransport = null,
        string? qaPublicKeyPem = null)
    {
        if (testTransport == null && !UpdateVerifier.FeedPublished())
            return UpdateCheckOutcome.ChannelUnpublished();
        try
        {
            var feed = LoadFeed(platform, arch);
            var order = preferences.Source == "auto" ? new[] { "server", "github" } : new[] { preferences.Source };
            string? lastError = null;
            foreach (var source in order)
            {
                try
                {
                    var envelope = FetchEnvelope(source, feed, testTransport);
                    var manifest = UpdateVerifier.Verify(envelope, identity.AppId, platform, arch,
                        testTransport == null ? null : qaPublicKeyPem);
                    if (UpdateVersionOrdering.IsNewer(manifest.Version, identity.Version))
                        return UpdateCheckOutcome.Available(manifest.Version, source, envelope);
                    return UpdateCheckOutcome.Current();
                }
                catch (Exception ex)
                {
                    lastError = ex.Message;
                }
                if (preferences.Source != "auto") break;
            }
            return UpdateCheckOutcome.Error(lastError ?? "暂时无法检查更新，请稍后重试。");
        }
        catch (Exception ex)
        {
            return UpdateCheckOutcome.Error(ex.Message);
        }
    }

    private static SignedUpdateEnvelope FetchEnvelope(string source, NativeUpdateFeed feed, IUpdateManifestTransport? testTransport)
    {
        return source switch
        {
            "server" => DecodeEnvelope(FetchJson(feed.ServerFeed, testTransport, url => url == feed.ServerFeed)),
            "github" => DecodeEnvelope(FetchGitHubManifest(feed, testTransport)),
            _ => throw new InvalidOperationException("内部错误")
        };
    }

    private static byte[] FetchGitHubManifest(NativeUpdateFeed feed, IUpdateManifestTransport? testTransport)
    {
        var initial = new Uri(GithubReleases, feed.FeedName);
        return FetchJson(initial, testTransport, url =>
        {
            if (url.Scheme != "https" || !url.IsDefaultPort || url.UserInfo.Length > 0 || url.Fragment.Length > 0) return false;
            if (url.AbsoluteUri == initial.AbsoluteUri || url.Host is "release-assets.githubusercontent.com" or "objects.githubusercontent.com") return true;
            return url.Host == "github.com" && url.Query.Length == 0 &&
                url.AbsolutePath.StartsWith("/Ian6733227/coze-account-browser/releases/download/", StringComparison.Ordinal) &&
                url.Segments.Last() == feed.FeedName;
        });
    }

    private static SignedUpdateEnvelope DecodeEnvelope(byte[] data) =>
        JsonSerializer.Deserialize<SignedUpdateEnvelope>(data, UpdateJson.Manifest)
        ?? throw new InvalidOperationException("更新说明格式无效。");

    private static byte[] FetchJson(Uri url, IUpdateManifestTransport? testTransport, Func<Uri, bool> allowed)
    {
        if (testTransport != null)
        {
            if (!allowed(url)) throw new InvalidOperationException("请求地址未获准");
            var data = testTransport.Fetch(url);
            if (data.Length > MaxManifestBytes) throw new InvalidOperationException("更新说明过大。");
            return data;
        }
        return ProductionManifestFetcher.Fetch(url, allowed);
    }
}

public static class UpdateVersionOrdering
{
    public static bool IsNewer(string candidate, string current)
    {
        static int[] Parts(string value) => value.Split('.', StringSplitOptions.None).Select(p => int.TryParse(p, out var n) ? n : -1).ToArray();
        var a = Parts(candidate);
        var b = Parts(current);
        if (a.Any(p => p < 0) || b.Any(p => p < 0)) return false;
        var count = Math.Max(a.Length, b.Length);
        for (var i = 0; i < count; i++)
        {
            var left = i < a.Length ? a[i] : 0;
            var right = i < b.Length ? b[i] : 0;
            if (left != right) return left > right;
        }
        return false;
    }
}

internal static class ProductionManifestFetcher
{
    public static byte[] Fetch(Uri url, Func<Uri, bool> allowed)
    {
        using var handler = new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false };
        using var client = new HttpClient(handler);
        using var deadline = new CancellationTokenSource(NativeUpdateClient.FetchTimeout);
        for (var redirects = 0; redirects <= NativeUpdateClient.MaxRedirects; redirects++)
        {
            if (!allowed(url)) throw new InvalidOperationException("请求地址未获准");
            using var request = new HttpRequestMessage(HttpMethod.Get, url);
            request.Headers.TryAddWithoutValidation("Accept", "application/json");
            using var response = client.Send(request, HttpCompletionOption.ResponseHeadersRead, deadline.Token);
            if ((int)response.StatusCode is 301 or 302 or 303 or 307 or 308 && response.Headers.Location is { } location)
            {
                url = new Uri(url, location);
                continue;
            }
            if (!response.IsSuccessStatusCode) throw new InvalidOperationException("更新服务暂不可用。");
            if (response.Content.Headers.ContentLength is > NativeUpdateClient.MaxManifestBytes)
                throw new InvalidOperationException("更新说明过大。");
            using var stream = response.Content.ReadAsStream(deadline.Token);
            using var result = new MemoryStream();
            var buffer = new byte[8192];
            int count;
            while ((count = stream.ReadAsync(buffer.AsMemory(), deadline.Token).AsTask().GetAwaiter().GetResult()) > 0)
            {
                if (count > NativeUpdateClient.MaxManifestBytes - result.Length)
                    throw new InvalidOperationException("更新说明过大。");
                result.Write(buffer, 0, count);
            }
            return result.ToArray();
        }
        throw new InvalidOperationException("更新服务重定向过多。");
    }
}
