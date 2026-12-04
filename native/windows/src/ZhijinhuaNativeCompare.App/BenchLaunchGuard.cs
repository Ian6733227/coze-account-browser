using System.Text.Json;
using System.Text.RegularExpressions;
using Zhijinhua.NativeCompare.Core;

namespace Zhijinhua.NativeCompare.App;

internal static class BenchLaunchGuard
{
    private const string BenchToken = "native-compare-bench-v1";

    internal static void Validate(LaunchOptions launch, string[] args)
    {
        if (!args.Any(arg => arg.StartsWith("--bench-", StringComparison.Ordinal))) return;
        if (!launch.BenchMode || launch.SelfTest || launch.FixtureOnly || launch.UpdateHelperPlan != null ||
            launch.DataRoot == null || launch.BenchOutput == null || launch.BenchAccounts is not (0 or 1 or 5 or 10) ||
            Environment.GetEnvironmentVariable("NATIVE_BENCH_TOKEN") != BenchToken)
            throw new InvalidOperationException("Incomplete or incompatible benchmark arguments.");

        if (!Uri.TryCreate(launch.BenchUrl, UriKind.Absolute, out var fixture) || fixture.Scheme != "http" ||
            fixture.Host != "127.0.0.1" || fixture.Port < 1024 || fixture.UserInfo.Length != 0 ||
            fixture.AbsolutePath != "/" || fixture.Query.Length != 0 || fixture.Fragment.Length != 0)
            throw new InvalidOperationException("Benchmark fixture must be an exact loopback origin.");

        var root = Path.GetFullPath(launch.DataRoot);
        var output = Path.GetFullPath(launch.BenchOutput);
        var owner = Path.Combine(root, "ownership-manifest.json");
        var marker = Path.Combine(root, "OWNED.marker");
        PrivatePath.RequireOwned(root);
        PrivatePath.RequireOwned(owner);
        PrivatePath.RequireOwned(marker);
        PrivatePath.RequireOwned(Path.Combine(root, "bench.marker"));
        using var manifest = JsonDocument.Parse(File.ReadAllText(owner));
        var info = manifest.RootElement;
        if (File.ReadAllText(marker) != "native-comparison-owned\n" ||
            info.GetProperty("kind").GetString() != "bench-data" ||
            !Path.GetFullPath(info.GetProperty("dataRoot").GetString()!).Equals(root, StringComparison.OrdinalIgnoreCase) ||
            !Path.GetFullPath(info.GetProperty("runRoot").GetString()!).Equals(Path.GetDirectoryName(root), StringComparison.OrdinalIgnoreCase) ||
            !Regex.IsMatch(Path.GetFileName(output), @"^native-(cold|warm)-c[0-9]+-r[0-9]+\.jsonl$") ||
            !string.Equals(Path.GetDirectoryName(output), root, StringComparison.OrdinalIgnoreCase) ||
            File.Exists(output) || Directory.Exists(output))
            throw new InvalidOperationException("Benchmark files must be within the owned run directory.");

        var executable = Environment.ProcessPath ?? throw new InvalidOperationException("No benchmark executable.");
        var dist = Directory.GetParent(Path.GetDirectoryName(executable)!)!.FullName;
        using var build = JsonDocument.Parse(File.ReadAllText(Path.Combine(dist, "ownership-manifest.json")));
        if (Path.GetFileName(executable) != UpdateNativeInstaller.ApplicationExecutable ||
            build.RootElement.GetProperty("scope").GetString() != "native-comparison-build" ||
            !string.Equals(Path.GetFullPath(build.RootElement.GetProperty("root").GetString()!), dist, StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("Benchmark executable must be from an isolated native comparison build.");
    }
}
