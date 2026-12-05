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
            using var diagnostics = JsonDocument.Parse(_form.QaBenchStatusJson());
            var processes = diagnostics.RootElement.GetProperty("processes");
            results.Add(new("webview2_process_attribution", processes.ValueKind == JsonValueKind.Array &&
                processes.EnumerateArray().Any(item => item.GetProperty("pid").GetInt32() > 0 &&
                    item.GetProperty("kind").GetString() == "Browser"), "the test profile's actual WebView2 process list"));
            results.AddRange(await CheckPackagedCliAsync());
            results.Add(new("five_platform_automatic_profile_readers", ready && await _form.VerifyProfileReadersAsync(),
                "nickname was populated by startup and timer callbacks against local fixtures"));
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
                var background = await _form.VerifyBackgroundActivityAsync();
                results.Add(new("background_pages_keep_working", background.Expected > 0 && background.Progressed == background.Expected,
                    $"{background.Progressed}/{background.Expected} background accounts received stream data and ran timers"));
                var chrome = await _form.VerifyNativeChromeAsync();
                results.Add(new("native_dark_theme", chrome.Theme, "theme applied to the native list and persisted"));
                results.Add(new("native_window_close_and_restore", chrome.Window, "window moved to the notification area and restored"));
                results.Add(new("native_offline_help", chrome.Help, "loaded the packaged file and tutorial control"));
                results.Add(new("native_sidebar_layout_at_three_widths", _form.VerifyCompactWindowLayout(),
                    "actual WinForms bounds for compact and expanded controls at widths 960, 1100 and 1440"));
                results.Add(new("native_platform_filter_selects_matching_live_view", await _form.VerifyPlatformSelectionAsync(),
                    "all platforms and each configured platform select a matching live account without recreating sessions"));
                var shortcuts = await _form.VerifyWebViewShortcutDispatchAsync();
                results.Add(new("webview_shortcut_zoom_dispatch", shortcuts.Zoom, "programmatic dispatch onto the selected live WebView2"));
                results.Add(new("webview_shortcut_navigation_dispatch", shortcuts.Navigation, "selected WebView2 fixture home and history round-trip"));
                results.Add(new("webview_shortcut_busy_and_text_keys", shortcuts.Busy, "zoom ignored while busy; Ctrl+Home reserved for page input"));
                results.Add(new("popup_preserves_opener_and_container", ready && await _form.VerifyPopupPreservesOpenerAsync(), "same-origin auth-style popup"));
                var lifecycle = await _form.VerifyPauseAndClearAsync();
                results.Add(new("pause_releases_view_and_reopens_saved_data", lifecycle.Pause, "temporary WebView2 profile"));
                results.Add(new("clear_affects_only_target_store", lifecycle.Clear, "temporary WebView2 profile"));
                results.Add(new("refresh_all_open_pages", await _form.VerifyRefreshAllAsync(),
                    "all open primary fixture documents show a new navigation time origin"));
                results.Add(new("timed_refresh_open_pages", await _form.VerifyRefreshAllAsync(timed: true),
                    "saved the 15 minute preference and exercised the scheduled callback with a short test interval"));
                results.Add(new("refresh_background_account_primary_and_extra_tabs", await _form.VerifyBackgroundTabRefreshAsync(),
                    "both live fixture documents reloaded without selecting the background account"));
                results.Add(new("attachment_download", await _form.VerifyAttachmentDownloadAsync(),
                    "downloaded attachment bytes match inside the test profile"));
                var list = await _form.VerifyAccountListOperationsAsync();
                results.Add(new("sidebar_order_and_number", list.Order, "display order persisted with the original account number"));
                results.Add(new("hide_preserves_live_account", list.Hidden, "hidden sidebar entry still has an active fixture document"));
                results.Add(new("clear_then_delete_owned_account", list.Deleted, "only the synthetic target was removed and the current account stayed selected"));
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

    private async Task<List<SelfTestCase>> CheckPackagedCliAsync()
    {
        async Task<(int Exit, Dictionary<string, object?> Body)> Run(params string[] args) {
            var cli = Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "cli", "zhijinhua-native-compare.exe"));
            var info = new System.Diagnostics.ProcessStartInfo(cli) { UseShellExecute = false, RedirectStandardOutput = true };
            foreach (var argument in args.Concat(new[] { "--json", "--data-root", _paths.Root })) info.ArgumentList.Add(argument);
            using var process = System.Diagnostics.Process.Start(info)!;
            using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(12));
            var output = await process.StandardOutput.ReadToEndAsync(timeout.Token);
            await process.WaitForExitAsync(timeout.Token);
            return (process.ExitCode, ControlValue.Parse(output));
        }
        var accounts = await Run("accounts");
        var result = accounts.Body.GetValueOrDefault("result") as Dictionary<string, object?>;
        var entries = result?.GetValueOrDefault("accounts") as List<object?>;
        if (accounts.Exit != 0 || entries == null || entries.Count < 2 || entries[1] is not Dictionary<string, object?> account)
            return new() { new("packaged_cli_accounts", false, "cannot read packaged CLI accounts") };
        var selection = await Run("switch", account["name"]!.ToString()!);
        var state = selection.Body.GetValueOrDefault("result") as Dictionary<string, object?>;
        var invalid = await Run("sidebar", "invalid");
        var after = await Run("status");
        var afterState = after.Body.GetValueOrDefault("result") as Dictionary<string, object?>;
        var collapse = await Run("sidebar", "collapse");
        var expanded = await Run("sidebar", "expand");
        var collapseState = collapse.Body.GetValueOrDefault("result") as Dictionary<string, object?>;
        var expandedState = expanded.Body.GetValueOrDefault("result") as Dictionary<string, object?>;
        return new() {
            new("packaged_cli_chinese_switch", selection.Exit == 0 && state?.GetValueOrDefault("selected")?.ToString() == account["id"]?.ToString(), "real CLI executable"),
            new("packaged_cli_invalid_exit2", invalid.Exit == 2 && after.Exit == 0 && Equals(state?.GetValueOrDefault("sidebarCollapsed"), afterState?.GetValueOrDefault("sidebarCollapsed")), "sidebar state preserved"),
            new("packaged_cli_compact_sidebar", collapse.Exit == 0 && collapseState?.GetValueOrDefault("sidebarCollapsed") is true &&
                expanded.Exit == 0 && expandedState?.GetValueOrDefault("sidebarCollapsed") is false, "collapsed and expanded the real account sidebar")
        };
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
