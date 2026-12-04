using System.Text.Json;

namespace Zhijinhua.NativeCompare.App;

internal static class SyntheticFixtureRegistry
{
    public static string MarkerPath(string dataRoot) => Path.Combine(dataRoot, "fixture-base-url.marker");

    public static void Write(string dataRoot, string baseUrl, int pid) =>
        File.WriteAllText(MarkerPath(dataRoot), JsonSerializer.Serialize(new { baseUrl, pid, at = DateTimeOffset.UtcNow.ToUnixTimeSeconds() }) + "\n");

    public static string? ReadExistingBaseUrl(string dataRoot)
    {
        var path = MarkerPath(dataRoot);
        if (!File.Exists(path)) return null;
        var doc = JsonDocument.Parse(File.ReadAllText(path));
        return doc.RootElement.GetProperty("baseUrl").GetString();
    }

    public static SyntheticFixtureServer AttachOrCreate(string dataRoot, string? forcedBaseUrl)
    {
        if (!string.IsNullOrWhiteSpace(forcedBaseUrl))
        {
            Write(dataRoot, forcedBaseUrl.TrimEnd('/'), Environment.ProcessId);
            return new SyntheticFixtureServer(forcedBaseUrl.TrimEnd('/'), owned: false);
        }
        var existing = ReadExistingBaseUrl(dataRoot);
        if (existing != null)
            return new SyntheticFixtureServer(existing, owned: false);
        var server = new SyntheticFixtureServer();
        server.Start();
        Write(dataRoot, server.BaseUrl, Environment.ProcessId);
        return server;
    }

    public static SyntheticFixtureServer AttachExternal(string baseUrl) =>
        new(baseUrl.TrimEnd('/'), owned: false);
}