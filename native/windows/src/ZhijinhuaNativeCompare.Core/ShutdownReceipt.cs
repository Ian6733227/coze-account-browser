using System.Security.Principal;
using System.Text.Json;

namespace Zhijinhua.NativeCompare.Core;

public sealed class ShutdownReceipt
{
    public string Nonce { get; set; } = "";
    public long At { get; set; }
    public string DataRoot { get; set; } = "";
    public string AppId { get; set; } = "";
    public string Owner { get; set; } = "";
    public int Pid { get; set; }
    public long StartedAt { get; set; }
}

public static class ShutdownReceiptWriter
{
    /// <summary>GUI hook — existing <c>write(paths, nonce)</c> plus optional update handshake fields.</summary>
    public static void Write(DataPaths paths, string nonce, long? startedAt = null, string? appId = null, bool updating = false)
    {
        var receipt = new ShutdownReceipt
        {
            Nonce = nonce,
            At = DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
            DataRoot = paths.Root,
            AppId = appId ?? paths.Identity.AppId,
            Owner = PrivatePath.CurrentSid,
            Pid = Environment.ProcessId,
            StartedAt = startedAt ?? new DateTimeOffset(System.Diagnostics.Process.GetCurrentProcess().StartTime.ToUniversalTime()).ToUnixTimeSeconds()
        };
        var path = Path.Combine(paths.Root, updating ? "update-shutdown-receipt.json" : "shutdown-receipt.json");
        AtomicWrite.WriteText(path, JsonSerializer.Serialize(receipt, UpdateJson.Manifest) + "\n");
    }
}

public static class ShutdownReceiptValidator
{
    public static ShutdownReceipt ReadRequired(string path)
    {
        if (!File.Exists(path)) throw new InvalidOperationException("退出收据缺失");
        return JsonSerializer.Deserialize<ShutdownReceipt>(File.ReadAllText(path), UpdateJson.Manifest)
            ?? throw new InvalidOperationException("退出收据无效");
    }

    public static void ValidateForPlan(ShutdownReceipt receipt, UpdateInstallPlan plan, AppIdentity identity)
    {
        if (receipt.Nonce != plan.Nonce) throw new InvalidOperationException("nonce 不匹配");
        var root = plan.CandidateDataRoot ?? plan.Target;
        if (!string.Equals(Path.GetFullPath(receipt.DataRoot), Path.GetFullPath(root), StringComparison.OrdinalIgnoreCase)
            && !string.Equals(Path.GetFullPath(receipt.DataRoot), Path.GetFullPath(plan.CandidateDataRoot ?? ""), StringComparison.OrdinalIgnoreCase))
            throw new InvalidOperationException("dataRoot 不匹配");
        if (receipt.AppId != identity.AppId) throw new InvalidOperationException("appId 不匹配");
        if (receipt.Owner != PrivatePath.CurrentSid) throw new InvalidOperationException("owner 缺失");
        if (receipt.Pid != plan.Pid) throw new InvalidOperationException("pid 不匹配");
        if (receipt.StartedAt <= 0 || receipt.At <= 0) throw new InvalidOperationException("时间戳缺失");
        if (plan.ShutdownStartedAt > 0 && Math.Abs(receipt.StartedAt - plan.ShutdownStartedAt) > 2)
            throw new InvalidOperationException("startedAt 不匹配");
        var age = DateTimeOffset.UtcNow.ToUnixTimeSeconds() - receipt.At;
        if (age > 600) throw new InvalidOperationException("收据过期");
    }

    private static string CurrentOwnerSid()
    {
        try { return WindowsIdentity.GetCurrent().User?.Value ?? Environment.UserName; }
        catch { return Environment.UserName; }
    }
}

/// <summary>New app only — helper waits for this file; helper must not write it.</summary>
public sealed class UpdateReadyMarker
{
    public string Nonce { get; set; } = "";
    public string Version { get; set; } = "";
    public string DataRoot { get; set; } = "";
    public string AppId { get; set; } = "";
    public long At { get; set; }
}

public static class UpdateReadyMarkerWriter
{
  public static void Write(string markerPath, string nonce, string version, string dataRoot, string appId)
    {
        var marker = new UpdateReadyMarker
        {
            Nonce = nonce,
            Version = version,
            DataRoot = dataRoot,
            AppId = appId,
            At = DateTimeOffset.UtcNow.ToUnixTimeSeconds()
        };
        AtomicWrite.WriteText(markerPath, JsonSerializer.Serialize(marker, UpdateJson.Manifest) + "\n");
    }
}
