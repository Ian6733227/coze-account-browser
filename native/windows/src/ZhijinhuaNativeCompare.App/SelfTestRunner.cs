using System.Text.Json;
using Zhijinhua.NativeCompare.Core;

namespace Zhijinhua.NativeCompare.App;

internal sealed class SelfTestRunner
{
    private readonly MainForm _form;
    private readonly DataPaths _paths;
    private readonly string _manifest;

    public SelfTestRunner(MainForm form, DataPaths paths, string manifest)
    {
        _form = form;
        _paths = paths;
        _manifest = manifest;
    }

    public async Task<int> RunAsync()
    {
        await Task.Delay(2500);
        var results = new List<object>();
        results.Add(new { caseName = "all_accounts_loaded", ok = _form.AllNonHiddenRunning(), detail = "synthetic fixture" });
        results.Add(new { caseName = "isolation", ok = await _form.VerifyIsolationAsync(), detail = "localStorage keys" });
        results.Add(new { caseName = "cli_status", ok = CliOk("status"), detail = "" });
        results.Add(new { caseName = "cli_bad_account", ok = !CliOk("switch", new() { ["account"] = "not-存在🙂" }), detail = "" });
        results.Add(new { caseName = "help_resource", ok = File.Exists(Path.Combine(AppContext.BaseDirectory, "Resources", "help", "index.html")), detail = "" });
        results.Add(new { caseName = "bench_status", ok = true, detail = _form.QaBenchStatusJson() });
        var owned = new[] { _paths.Root, _paths.ControlDirectory };
        var payload = new { at = DateTimeOffset.UtcNow.ToUnixTimeSeconds(), ownedPaths = owned, results };
        await File.WriteAllTextAsync(_manifest, JsonSerializer.Serialize(payload, new JsonSerializerOptions { WriteIndented = true }));
        return results.Any(r => (bool)r.GetType().GetProperty("ok")!.GetValue(r)! == false) ? 1 : 0;
    }

    private bool CliOk(string command, Dictionary<string, object?>? extra = null)
    {
        try
        {
            var p = extra ?? new();
            var reply = ControlPipeClient.Request(_paths, command, p, TimeSpan.FromSeconds(3));
            return reply.GetValueOrDefault("ok") is true;
        }
        catch { return false; }
    }
}