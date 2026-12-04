using System.Text.Json;

namespace Zhijinhua.NativeCompare.Core;

public static class ShutdownReceiptWriter
{
    public static void Write(DataPaths paths, string nonce)
    {
        var payload = new { nonce, at = DateTimeOffset.UtcNow.ToUnixTimeSeconds(), dataRoot = paths.Root, owner = Environment.UserName, pid = Environment.ProcessId };
        AtomicWrite.WriteText(Path.Combine(paths.Root, "shutdown-receipt.json"), JsonSerializer.Serialize(payload) + "\n");
    }
}