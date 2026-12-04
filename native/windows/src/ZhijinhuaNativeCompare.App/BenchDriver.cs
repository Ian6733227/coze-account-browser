using System.Diagnostics;
using System.Text.Json;
using Zhijinhua.NativeCompare.Core;

namespace Zhijinhua.NativeCompare.App;

internal static class BenchAccountSeeder
{
    public static void Apply(AccountStore store, int wanted)
    {
        if (wanted == 0)
        {
            foreach (var account in store.Accounts.Where(a => !a.Archived).ToList())
                store.ToggleArchive(account.Id);
            return;
        }
        while (store.Accounts.Count(a => !a.Archived) < wanted)
            store.Add($"合成 {store.Accounts.Count + 1}", "", true, "coze");
        var open = store.OrderedAccounts().Where(a => !a.Archived).ToList();
        foreach (var extra in open.Skip(wanted))
            store.ToggleArchive(extra.Id);
    }
}

internal sealed class BenchDriver
{
    private const int SampleSeconds = 30;
    private readonly MainForm _form;
    private readonly string _output;
    private readonly int _accountCount;
    private readonly Uri _fixtureBase;
    private readonly long _startedMono;

    public BenchDriver(MainForm form, string output, int accountCount, Uri fixtureBase)
    {
        _form = form;
        _output = output;
        _accountCount = accountCount;
        _fixtureBase = fixtureBase;
        _startedMono = Stopwatch.GetTimestamp();
    }

    public async Task<int> RunAsync()
    {
        try
        {
            await ExerciseAsync();
            Append(new { type = "bench_done", ts = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(), exit = "normal" });
            return 0;
        }
        catch (Exception ex)
        {
            Append(new { type = "bench_error", ts = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(), error = ex.Message });
            return 1;
        }
    }

    private async Task ExerciseAsync()
    {
        var accounts = _form.StoreAccountsForBench();
        if (accounts.Count != _accountCount)
            throw new InvalidOperationException($"账号数量 {accounts.Count} != {_accountCount}");
        const string probeReload = "(()=>({stored:localStorage.getItem('bench-account'),cookie:document.cookie,account:window.__benchReady?.account,rows:document.querySelectorAll('#list>.row').length,width:innerWidth,height:innerHeight}))()";
        const string probeLive = "(()=>({tick:window.__benchReady?.tick||0,bg:window.__benchReady?.bg||0,visibility:window.__benchReady?.visibility||document.visibilityState}))()";
        double? firstReadyMs = null;
        var readyAccounts = await Task.WhenAll(accounts.Select(async account =>
        {
            var id = account.Id.ToString("D").ToLowerInvariant();
            var expected = BenchHomeHref(id);
            await _form.WaitBenchNavigationAsync(account.Id, expected, TimeSpan.FromSeconds(60));
            var reloadJson = await _form.ExecuteBenchScriptAsync(account.Id, probeReload);
            using var reload = JsonDocument.Parse(reloadJson);
            var stored = reload.RootElement.GetProperty("stored").GetString();
            var cookie = reload.RootElement.GetProperty("cookie").GetString() ?? "";
            if (stored != id || reload.RootElement.GetProperty("account").GetString() != id ||
                reload.RootElement.GetProperty("rows").GetInt32() != 400 ||
                !cookie.Split(';').Any(value => value.Trim() == $"bench_account={id}"))
                throw new InvalidOperationException($"账号 {id} DOM/存储探针失败");
            var liveJson = await _form.ExecuteBenchScriptAsync(account.Id, probeLive);
            using var live = JsonDocument.Parse(liveJson);
            if (firstReadyMs == null)
            {
                firstReadyMs = ElapsedMs();
                Append(new { type = "bench_first_ready", ts = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() });
            }
            return new
            {
                id,
                stored,
                cookie,
                viewport = new { width = reload.RootElement.GetProperty("width").GetInt32(), height = reload.RootElement.GetProperty("height").GetInt32() },
                tick = live.RootElement.TryGetProperty("tick", out var t) ? t.GetInt32() : 0,
                bg = live.RootElement.TryGetProperty("bg", out var b) ? b.GetInt32() : 0,
                visibility = live.RootElement.TryGetProperty("visibility", out var v) ? v.GetString() : "unknown",
                ready = true,
                attributed_pids = new[] { new { pid = Environment.ProcessId, kind = "main" } },
            };
        }));
        Append(new
        {
            type = "bench_ready",
            ts = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(),
            started_to_ready_ms = ElapsedMs(),
            first_ready_ms = firstReadyMs,
            parent_timing_note = "harness measures spawn-to-ready separately via native-runner",
            accounts = readyAccounts,
            background_policy = "documented_in_app",
        });
        for (var sec = 1; sec <= SampleSeconds; sec++)
        {
            await Task.Delay(1000);
            var pageTelemetry = new List<object>();
            foreach (var account in accounts)
            {
                var liveJson = await _form.ExecuteBenchScriptAsync(account.Id, probeLive);
                using var live = JsonDocument.Parse(liveJson);
                pageTelemetry.Add(new
                {
                    id = account.Id.ToString(),
                    tick = live.RootElement.TryGetProperty("tick", out var t) ? t.GetInt32() : 0,
                    bg = live.RootElement.TryGetProperty("bg", out var b) ? b.GetInt32() : 0,
                    visibility = live.RootElement.TryGetProperty("visibility", out var v) ? v.GetString() : "unknown",
                });
            }
            var processes = _form.WebView2ProcessSnapshot();
            Append(new
            {
                type = "bench_sample",
                ts = DateTimeOffset.UtcNow.ToUnixTimeMilliseconds(),
                second = sec,
                page = pageTelemetry,
                webview2 = processes.Attributed,
                webview2_unattributed = processes.Unattributed,
            });
        }
    }

    private string BenchHomeHref(string accountId)
    {
        var baseUri = _fixtureBase.ToString().TrimEnd('/');
        return $"{baseUri}/bench/home?account={Uri.EscapeDataString(accountId)}";
    }

    private double ElapsedMs() => 1000.0 * (Stopwatch.GetTimestamp() - _startedMono) / Stopwatch.Frequency;

    private void Append(object row)
    {
        var line = JsonSerializer.Serialize(row) + Environment.NewLine;
        File.AppendAllText(_output, line);
    }
}
