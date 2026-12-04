using System.Diagnostics;
using System.Text.Json;
namespace Zhijinhua.NativeCompare.Core;
public static class ControlEndpointValidator
{
    public static void ValidateClientAccess(DataPaths paths)
    {
        PrivatePath.RequireOwned(paths.ControlDirectory);
        PrivatePath.RequireOwned(paths.ControlMarker);
        using var doc = JsonDocument.Parse(File.ReadAllText(paths.ControlMarker));
        var value = doc.RootElement;
        if (value.GetProperty("digest").GetString() != paths.RootDigest || value.GetProperty("appId").GetString() != paths.Identity.AppId ||
            value.GetProperty("ownerSid").GetString() != PrivatePath.CurrentSid || value.GetProperty("endpointVersion").GetString() != NativeMetadata.IpcEndpointVersion)
            throw new IOException("控制端点归属、协议或身份不匹配");
        var process = Process.GetProcessById(value.GetProperty("pid").GetInt32());
        if (process.HasExited || process.StartTime.ToUniversalTime().Ticks != value.GetProperty("startTicks").GetInt64()) throw new IOException("控制端点已过期");
    }
}
