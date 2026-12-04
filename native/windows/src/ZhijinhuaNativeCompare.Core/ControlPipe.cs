using System.IO.Pipes;
using System.Text;
using System.Text.Json;

namespace Zhijinhua.NativeCompare.Core;

public delegate Dictionary<string, object?> ControlHandler(Dictionary<string, object?> request);

public sealed class ControlPipeServer : IDisposable
{
    private const int MaxLineBytes = 16_384;
    private readonly DataPaths _paths;
    private readonly string _token;
    private readonly Func<Dictionary<string, object?>, Task<Dictionary<string, object?>>> _uiDispatch;
    private CancellationTokenSource? _cts;

    public ControlPipeServer(
        DataPaths paths,
        string token,
        Func<Dictionary<string, object?>, Task<Dictionary<string, object?>>> uiDispatch)
    {
        _paths = paths;
        _token = token;
        _uiDispatch = uiDispatch;
    }

    public void Start()
    {
        Directory.CreateDirectory(_paths.ControlDirectory);
        PrivatePath.SecureDirectory(_paths.ControlDirectory);
        var marker = new Dictionary<string, object>
        {
            ["digest"] = _paths.RootDigest,
            ["appId"] = _paths.Identity.AppId,
            ["ownerSid"] = PrivatePath.CurrentSid,
            ["startTicks"] = System.Diagnostics.Process.GetCurrentProcess().StartTime.ToUniversalTime().Ticks,
            ["pid"] = Environment.ProcessId,
            ["at"] = DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
            ["token"] = _token,
            ["endpointVersion"] = NativeMetadata.IpcEndpointVersion
        };
        AtomicWrite.WriteText(_paths.ControlMarker, JsonSerializer.Serialize(marker) + "\n");
        _cts = new CancellationTokenSource();
        _ = Task.Run(() => LoopAsync(_cts.Token));
    }

    private async Task LoopAsync(CancellationToken token)
    {
        var pipeBase = _paths.PipeName.Replace(@"\\.\pipe\", "", StringComparison.Ordinal);
        while (!token.IsCancellationRequested)
        {
            await using var server = new NamedPipeServerStream(
                pipeBase,
                PipeDirection.InOut,
                NamedPipeServerStream.MaxAllowedServerInstances,
                PipeTransmissionMode.Byte,
                PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly,
                MaxLineBytes,
                MaxLineBytes);
            try
            {
                await server.WaitForConnectionAsync(token).ConfigureAwait(false);
                using var reader = new StreamReader(server, Encoding.UTF8, leaveOpen: true);
                using var deadline = CancellationTokenSource.CreateLinkedTokenSource(token);
                deadline.CancelAfter(TimeSpan.FromSeconds(10));
                var line = await ReadBoundedLineAsync(reader, deadline.Token).ConfigureAwait(false);
                if (line == null || Encoding.UTF8.GetByteCount(line) > MaxLineBytes) continue;
                var request = ControlValue.Parse(line);
                var reply = await HandleAsync(request).ConfigureAwait(false);
                var json = JsonSerializer.Serialize(reply) + "\n";
                var bytes = Encoding.UTF8.GetBytes(json);
                await server.WriteAsync(bytes, token).ConfigureAwait(false);
            }
            catch (OperationCanceledException) { break; }
            catch { /* drop client */ }
        }
    }

    private async Task<Dictionary<string, object?>> HandleAsync(Dictionary<string, object?> request)
    {
        var requestId = request.GetValueOrDefault("requestId")?.ToString();
        try
        {
            ControlEndpointValidator.ValidateClientAccess(_paths);
            if (request.GetValueOrDefault("v")?.ToString() != "1" || string.IsNullOrWhiteSpace(requestId) || requestId.Length > 64)
                throw new ControlException("INVALID_REQUEST", "请求协议不正确。");
            if (request.GetValueOrDefault("auth")?.ToString() != _token)
                throw new ControlException("INVALID_REQUEST", "控制认证失败。");
            var allowed = new HashSet<string>(StringComparer.Ordinal) { "v", "requestId", "command", "auth", "account", "url", "collapsed" };
            foreach (var key in request.Keys)
                if (!allowed.Contains(key))
                    throw new ControlException("INVALID_REQUEST", $"未知字段: {key}");
            var result = await _uiDispatch(request).ConfigureAwait(false);
            return new Dictionary<string, object?> { ["ok"] = true, ["requestId"] = requestId, ["result"] = result };
        }
        catch (ControlException ex)
        {
            return new Dictionary<string, object?> { ["ok"] = false, ["requestId"] = requestId, ["error"] = new Dictionary<string, object?> { ["code"] = ex.Code, ["message"] = ex.Message } };
        }
        catch (Exception ex)
        {
            return new Dictionary<string, object?> { ["ok"] = false, ["requestId"] = requestId, ["error"] = new Dictionary<string, object?> { ["code"] = "INVALID_REQUEST", ["message"] = ex.Message } };
        }
    }

    private static async Task<string> ReadBoundedLineAsync(StreamReader reader, CancellationToken token) {
        var text = new StringBuilder(); var one = new char[1];
        while (text.Length <= MaxLineBytes) {
            var count = await reader.ReadAsync(one.AsMemory(), token).ConfigureAwait(false);
            if (count == 0 || one[0] == '\n') return text.ToString();
            text.Append(one[0]);
        }
        throw new IOException("请求过大");
    }
    public void Dispose() => _cts?.Cancel();
}

public static class ControlPipeClient
{
    public static Dictionary<string, object> Endpoint(DataPaths paths) => new()
    {
        ["protocolVersion"] = 1,
        ["endpointVersion"] = NativeMetadata.IpcEndpointVersion,
        ["transport"] = "pipe",
        ["directory"] = paths.ControlDirectory,
        ["pipe"] = paths.PipeName,
        ["address"] = paths.PipeName
    };

    public static Dictionary<string, object?> Request(DataPaths paths, string command, Dictionary<string, object?> parameters, TimeSpan timeout)
    {
        ControlEndpointValidator.ValidateClientAccess(paths);
        var marker = JsonDocument.Parse(File.ReadAllText(paths.ControlMarker));
        if (marker.RootElement.GetProperty("digest").GetString() != paths.RootDigest)
            throw new IOException("控制端点归属不匹配。");
        if (marker.RootElement.GetProperty("endpointVersion").GetString() != NativeMetadata.IpcEndpointVersion)
            throw new IOException("控制端点版本不匹配。");
        var token = marker.RootElement.GetProperty("token").GetString()!;
        var requestId = Guid.NewGuid().ToString();
        var body = new Dictionary<string, object?> { ["v"] = 1, ["requestId"] = requestId, ["command"] = command, ["auth"] = token };
        foreach (var kv in parameters) body[kv.Key] = kv.Value;
        var json = JsonSerializer.Serialize(body) + "\n";
        if (Encoding.UTF8.GetByteCount(json) > 16_384) throw new IOException("请求过大");
        var pipeName = paths.PipeName.Replace(@"\\.\pipe\", "", StringComparison.Ordinal);
        using var client = new NamedPipeClientStream(".", pipeName, PipeDirection.InOut, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
        client.Connect((int)timeout.TotalMilliseconds);
        var bytes = Encoding.UTF8.GetBytes(json);
        client.Write(bytes);
        using var reader = new StreamReader(client, Encoding.UTF8);
        var line = reader.ReadLine() ?? throw new IOException("响应超时");
        var reply = ControlValue.Parse(line);
        if (reply.GetValueOrDefault("requestId")?.ToString() != requestId)
            throw new IOException("requestId mismatch");
        return reply;
    }
}
public static class ControlValue
{
    public static Dictionary<string, object?> Parse(string json)
    {
        using var document = JsonDocument.Parse(json);
        return Convert(document.RootElement) as Dictionary<string, object?> ?? throw new IOException("对象格式无效");
    }
    static object? Convert(JsonElement e) => e.ValueKind switch
    {
        JsonValueKind.Object => e.EnumerateObject().ToDictionary(x => x.Name, x => Convert(x.Value)),
        JsonValueKind.Array => e.EnumerateArray().Select(Convert).ToList(),
        JsonValueKind.String => e.GetString(), JsonValueKind.True => true, JsonValueKind.False => false,
        JsonValueKind.Number => e.TryGetInt64(out var n) ? (object)n : e.GetDouble(), JsonValueKind.Null => null,
        _ => throw new IOException("JSON类型无效")
    };
}
