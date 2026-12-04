using System.Text.Json;
using Zhijinhua.NativeCompare.Core;

namespace Zhijinhua.NativeCompare.App;

internal static class UpdateHelperEntry
{
    public static int Run(string planPath)
    {
        try
        {
            var plan = JsonSerializer.Deserialize<UpdateInstallPlan>(File.ReadAllText(planPath))!;
            UpdateNativeInstaller.WaitForShutdown(plan);
            var result = UpdateNativeInstaller.Install(plan);
            var outPath = plan.Result ?? Path.Combine(Path.GetDirectoryName(planPath)!, "result.json");
            File.WriteAllText(outPath, JsonSerializer.Serialize(result));
            return 0;
        }
        catch (Exception ex)
        {
            Console.Error.WriteLine(ex.Message);
            return 1;
        }
    }
}