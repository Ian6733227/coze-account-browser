using System.Text.Json;
using Zhijinhua.NativeCompare.Core;

namespace Zhijinhua.NativeCompare.App;

internal sealed class SelfTestRunner
{
    private readonly MainForm _form;
    private readonly DataPaths _paths;
    private readonly string _manifest;
    private readonly LaunchOptions _launch;

    public SelfTestRunner(MainForm form, DataPaths paths, string manifest, LaunchOptions launch)
    {
        _form = form;
        _paths = paths;
        _manifest = manifest;
        _launch = launch;
    }

    public async Task<int> RunAsync()
    {
        var results = new List<SelfTestCase>();
        if (_launch.SelfTestPhase == 0 || _launch.SelfTestPhase == 1)
        {
            var ready = await _form.WaitAllPagesReadyAsync(TimeSpan.FromSeconds(60));
            results.Add(new("all_pages_ready", ready, ready ? "" : "timeout"));
            var (isoOk, isoDetail) = await _form.VerifyIsolationStrictAsync();
            results.Add(new("isolation_storage_cookie", isoOk, isoDetail));
            results.Add(await PipeCaseAsync("cli_status", "status", null, expectOk: true));
            results.Add(await PipeCaseAsync("cli_bad_account", "switch", new() { ["account"] = "not-存在🙂" }, expectOk: false, expectCode: "ACCOUNT_NOT_FOUND"));
            _form.SetBusy(true);
            try {
                results.Add(await PipeCaseAsync("cli_ui_busy_blocks_switch", "switch", new() { ["account"] = "1" }, expectOk: false, expectCode: "UI_BUSY"));
                results.Add(await PipeCaseAsync("cli_status_while_busy", "status", null, expectOk: true));
            } finally { _form.SetBusy(false); }
            results.Add(new("help_resource", File.Exists(Path.Combine(AppContext.BaseDirectory, "Resources", "help", "index.html")), ""));
            results.Add(new("bench_qa_json", !_form.QaBenchStatusJson().Contains("\"qaOnly\":false"), _form.QaBenchStatusJson()));
            if (_launch.SelfTestPhase == 1)
            {
                await _form.SeedColdRestartAsync();
                AtomicWrite.WriteText(Path.Combine(_paths.Root, "cold-restart.ready"), "1\n");
                await WriteManifestAsync(results, exitCode: results.Any(r => !r.Ok) ? 10 : 0);
                return results.Any(r => !r.Ok) ? 10 : 0;
            }
            // Outside-helper acceptance runs in scripts/updater-harness.ps1, never wait on our own PID.
        }
        if (_launch.SelfTestPhase == 2)
        {
            if (!File.Exists(Path.Combine(_paths.Root, "cold-restart.ready")))
                results.Add(new("cold_restart_marker", false, "missing cold-restart.ready"));
            else
            {
                var ready = await _form.WaitAllPagesReadyAsync(TimeSpan.FromSeconds(60));
                var (isoOk, detail) = await _form.VerifyIsolationStrictAsync();
                results.Add(new("cold_restart_pages", ready, ""));
                results.Add(new("cold_restart_isolation", isoOk, detail));
                results.Add(new("cold_restart_saved_storage_cookie", await _form.VerifyColdRestartAsync(), "seeded before previous normal exit, never reset by page"));
            }
        }
        var code = results.Any(r => !r.Ok) ? 11 : 0;
        await WriteManifestAsync(results, code);
        return code;
    }

    private async Task<SelfTestCase> PipeCaseAsync(string name, string command, Dictionary<string, object?>? extra, bool expectOk, string? expectCode = null)
    {
        try
        {
            var reply = await Task.Run(() => ControlPipeClient.Request(_paths, command, extra ?? new(), TimeSpan.FromSeconds(5)));
            var ok = reply.GetValueOrDefault("ok") is true;
            var code = (reply.GetValueOrDefault("error") as Dictionary<string,object?>)?.GetValueOrDefault("code")?.ToString();
            return new(name, ok == expectOk && (expectCode == null || code == expectCode), ok ? "" : JsonSerializer.Serialize(reply));
        }
        catch (Exception ex)
        {
            return new(name, false, ex.Message);
        }
    }

    private async Task WriteManifestAsync(List<SelfTestCase> results, int exitCode)
    {
        var payload = new
        {
            at = DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
            exitCode,
            phase = _launch.SelfTestPhase,
            ownedPaths = new[] { _paths.Root, _paths.ControlDirectory },
            results = results.Select(r => new { caseName = r.Name, ok = r.Ok, detail = r.Detail })
        };
        await File.WriteAllTextAsync(_manifest, JsonSerializer.Serialize(payload, new JsonSerializerOptions { WriteIndented = true }));
    }

    private sealed record SelfTestCase(string Name, bool Ok, string Detail);
}