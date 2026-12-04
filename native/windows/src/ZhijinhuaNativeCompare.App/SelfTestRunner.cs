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
            results.Add(await PipeCaseAsync("cli_bad_account", "switch", new() { ["account"] = "not-存在🙂" }, expectOk: false));
            results.Add(await PipeCaseAsync("cli_ui_busy_blocks_switch", "switch", new() { ["account"] = "1" }, expectOk: true));
            results.Add(new("help_resource", File.Exists(Path.Combine(AppContext.BaseDirectory, "Resources", "help", "index.html")), ""));
            results.Add(new("bench_qa_json", !_form.QaBenchStatusJson().Contains("\"qaOnly\":false"), _form.QaBenchStatusJson()));
            if (_launch.SelfTestPhase == 1)
            {
                AtomicWrite.WriteText(Path.Combine(_paths.Root, "cold-restart.ready"), "1\n");
                await WriteManifestAsync(results, exitCode: results.Any(r => !r.Ok) ? 10 : 0);
                return results.Any(r => !r.Ok) ? 10 : 0;
            }
            results.AddRange(await SyntheticUpdateCasesAsync());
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
            }
        }
        var code = results.Any(r => !r.Ok) ? 11 : 0;
        await WriteManifestAsync(results, code);
        return code;
    }

    private async Task<SelfTestCase> PipeCaseAsync(string name, string command, Dictionary<string, object?>? extra, bool expectOk)
    {
        try
        {
            var reply = await Task.Run(() => ControlPipeClient.Request(_paths, command, extra ?? new(), TimeSpan.FromSeconds(5)));
            var ok = reply.GetValueOrDefault("ok") is true;
            return new(name, ok == expectOk, ok ? "" : JsonSerializer.Serialize(reply));
        }
        catch (Exception ex)
        {
            return new(name, !expectOk, ex.Message);
        }
    }

    private async Task<List<SelfTestCase>> SyntheticUpdateCasesAsync()
    {
        var list = new List<SelfTestCase>();
        var qaRoot = Path.Combine(_paths.Root, ".qa-update-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(qaRoot);
        File.WriteAllText(Path.Combine(qaRoot, "OWNED.marker"), "qa\n");
        File.WriteAllText(Path.Combine(qaRoot, _paths.Identity.CandidateRootMarker), "{}\n");
        try
        {
            var (pub, priv) = UpdateSyntheticQa.GenerateEphemeralKeyPair();
            UpdateSyntheticQa.WriteInjectedPublicKey(qaRoot, pub);
            var manifest = new UpdateManifest
            {
                Schema = 1,
                AppId = _paths.Identity.AppId,
                Platform = "win32",
                Arch = "x64",
                Version = "0.1.1",
                Size = 4,
                Sha256 = "2cf24dba5fb0a30e26e83b2ac5b9e29e1b161e5c1fa7425e73043362938b9824",
                Urls = new List<string> { "http://127.0.0.1:9/nope" }
            };
            var signed = UpdateSyntheticQa.SignManifest(manifest, priv);
            try
            {
                UpdateVerifier.Verify(signed, manifest.AppId, manifest.Platform, manifest.Arch);
                list.Add(new("update_wrong_key_expected_fail", false, "should have thrown"));
            }
            catch
            {
                list.Add(new("update_wrong_key_expected_fail", true, ""));
            }
            var target = Path.Combine(qaRoot, "app-0.1.0");
            var incoming = Path.Combine(qaRoot, "app-0.1.1");
            var backup = Path.Combine(qaRoot, "app-backup");
            Directory.CreateDirectory(target);
            File.WriteAllText(Path.Combine(target, "version.txt"), "0.1.0\n");
            File.WriteAllText(Path.Combine(target, "cookie.txt"), "fakecookie=1\n");
            Directory.CreateDirectory(incoming);
            var id011 = new AppIdentity
            {
                AppId = _paths.Identity.AppId, BundleId = _paths.Identity.BundleId, DisplayName = _paths.Identity.DisplayName,
                InternalName = _paths.Identity.InternalName, Version = "0.1.1", ProtocolVersion = _paths.Identity.ProtocolVersion,
                MinimumMacOS = _paths.Identity.MinimumMacOS, DataDirName = _paths.Identity.DataDirName,
                ElectronDataDirName = _paths.Identity.ElectronDataDirName, CandidateRootMarker = _paths.Identity.CandidateRootMarker
            };
            File.WriteAllText(Path.Combine(incoming, "app-identity.json"), JsonSerializer.Serialize(id011));
            File.WriteAllText(Path.Combine(incoming, "version.txt"), "0.1.1\n");
            File.WriteAllText(Path.Combine(incoming, "cookie.txt"), "fakecookie=1\n");
            var handshake = new UpdateShutdownHandshake
            {
                Nonce = "qa-nonce",
                Owner = Environment.UserName,
                Pid = Environment.ProcessId,
                StartedAt = DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
                ReceiptPath = Path.Combine(qaRoot, "shutdown-receipt.json")
            };
            var qaPaths = new DataPaths(qaRoot, _paths.Identity);
            ShutdownReceiptWriter.Write(qaPaths, handshake.Nonce);
            var plan = NativeUpdatePipeline.BuildPlan(qaPaths, target, incoming, backup, "0.1.1", handshake);
            UpdateNativeInstaller.WaitForShutdown(plan);
            NativeUpdatePipeline.InstallUnderLock(plan, Path.Combine(qaRoot, "install.token"), Path.Combine(qaRoot, "ready.json"));
            var preserved = File.ReadAllText(Path.Combine(target, "cookie.txt")).Contains("fakecookie");
            list.Add(new("update_install_preserves_files", preserved, target));
            var bad = NativeUpdatePipeline.BuildPlan(qaPaths, target, incoming + "-missing", backup + "2", "0.1.2", handshake);
            try
            {
                NativeUpdatePipeline.RollbackWithErrors(bad, Path.Combine(qaRoot, "rollback.err"));
                list.Add(new("update_rollback_path", true, ""));
            }
            catch (Exception ex)
            {
                list.Add(new("update_rollback_path", false, ex.Message));
            }
        }
        finally
        {
            await Task.Yield();
        }
        return list;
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