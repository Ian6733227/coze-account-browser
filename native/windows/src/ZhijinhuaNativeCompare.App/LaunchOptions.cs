namespace Zhijinhua.NativeCompare.App;

internal sealed class LaunchOptions
{
    public static LaunchOptions ForUpdateSmoke(string root) => new() { DataRoot = root, Synthetic = true };

    public static LaunchOptions Parse(string[] args)
    {
        var o = new LaunchOptions();
        for (var i = 0; i < args.Length; i++)
        {
            switch (args[i])
            {
                case "--data-root" when i + 1 < args.Length: o.DataRoot = args[++i]; break;
                case "--synthetic": o.Synthetic = true; break;
                case "--self-test": o.SelfTest = true; break;
                case "--self-test-root" when i + 1 < args.Length: o.DataRoot = args[++i]; o.SelfTest = true; break;
                case "--qa-manifest" when i + 1 < args.Length: o.QaManifest = args[++i]; break;
                case "--update-helper" when i + 1 < args.Length: o.UpdateHelperPlan = args[++i]; break;
                case "--fixture-base-url" when i + 1 < args.Length: o.FixtureBaseUrl = args[++i]; break;
                case "--fixture-only": o.FixtureOnly = true; o.Synthetic = true; break;
                case "--self-test-phase" when i + 1 < args.Length: o.SelfTestPhase = int.Parse(args[++i]); break;
                case "--bench-mode": o.BenchMode = true; break;
                case "--bench-url" when i + 1 < args.Length: o.BenchUrl = args[++i]; break;
                case "--bench-accounts" when i + 1 < args.Length:
                    o.BenchAccounts = int.TryParse(args[++i], out var count) ? count : null;
                    break;
                case "--bench-output" when i + 1 < args.Length: o.BenchOutput = args[++i]; break;
            }
        }
        o.Synthetic = o.Synthetic || o.SelfTest || o.FixtureOnly || o.BenchMode;
        return o;
    }

    public string? DataRoot { get; private set; }
    public bool Synthetic { get; private set; }
    public bool SelfTest { get; private set; }
    public string? QaManifest { get; private set; }
    public string? UpdateHelperPlan { get; private set; }
    public string? FixtureBaseUrl { get; private set; }
    public bool FixtureOnly { get; private set; }
    public int SelfTestPhase { get; private set; }
    public bool BenchMode { get; private set; }
    public string? BenchUrl { get; private set; }
    public int? BenchAccounts { get; private set; }
    public string? BenchOutput { get; private set; }
}
