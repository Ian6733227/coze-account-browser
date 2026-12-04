using System.IO.Pipes;
using System.Text;
using System.Text.Json;

namespace Zhijinhua.NativeCompare.Core;

public delegate Dictionary<string, object?> ControlHandler(Dictionary<string, object?> request);

public sealed class ControlPipeServer : IDisposable
{
    private readonly DataPaths _paths;
    private readonly string _token;
    private readonly ControlHandler _handler;
    private CancellationTokenSource? _cts;

    public ControlPipeServer(DataPaths paths, string token, ControlHandler handler)
    {
        _paths = paths;
        _token = token;
        _handler = handler;
    }

    public void Start()
    {
        Directory.CreateDirectory(_paths.ControlDirectory);
        var marker = new Dictionary<string, object>
        {
            ["digest"] = _paths.RootDigest,
            ["pid"] = Environment.ProcessId,
            ["at"] = DateTimeOffset.UtcNow.ToUnixTimeSeconds(),
            ["token"] = _token,
            ["endpointVersion"] = NativeMetadata.IpcEndpointVersion
        };
        File.WriteAllText(_paths.ControlMarker, JsonSerializer.Serialize(marker) + "\n");
        _cts = new CancellationTokenSource();
        _ = Task.Run(() => Loop(_cts.Token));
    }

    private async Task Loop(CancellationToken token)
    {
        while (!token.IsCancellationRequested)
        {
            await using var server = new NamedPipeServerStream(
                _paths.PipeName.Replace(@"\\.\pipe\", ""),
                PipeDirection.InOut,
                NamedPipeServerStream.MaxAllowedServerInstances,
                PipeTransmissionMode.Byte,
                PipeOptions.Asynchronous,
                16_384,
                16_384,
                null,
                HandleInheritability.None,
                PipeAccessRights.ReadWrite);
            try
            {
                await server.WaitForConnectionAsync(token);
                using var reader = new StreamReader(server, Encoding.UTF8, leaveOpen: true);
                var line = await reader.ReadLineAsync(token);
                if (line == null) continue;
                var request = JsonSerializer.Deserialize<Dictionary<string, object?>>(line) ?? new();
                var reply = Handle(request);
                var json = JsonSerializer.Serialize(reply) + "\n";
                var bytes = Encoding.UTF8.GetBytes(json);
                await server.WriteAsync(bytes, token);
            }
            catch (OperationCanceledException) { break; }
            catch { /* drop client */ }
        }
    }

    private Dictionary<string, object?> Handle(Dictionary<string, object?> request)
    {
        var requestId = request.GetValueOrDefault("requestId")?.ToString();
        try
        {
            if (request.GetValueOrDefault("v")?.ToString() != "1" || requestId is null)
                throw new ControlException("INVALID_REQUEST", "请求协议不正确。");
            if (request.GetValueOrDefault("auth")?.ToString() != _token)
                throw new ControlException("INVALID_REQUEST", "控制认证失败。");
            var result = _handler(request);
            return new Dictionary<string, object?> { ["ok"] = true, ["requestId"] = requestId, ["result"] = result };
        }
        catch (ControlException ex)
        {
            return new Dictionary<string, object?> { ["ok"] = false, ["requestId"] = requestId, ["error"] = new { code = ex.Code, message = ex.Message } };
        }
        catch (Exception ex)
        {
            return new Dictionary<string, object?> { ["ok"] = false, ["requestId"] = requestId, ["error"] = new { code = "INVALID_REQUEST", message = ex.Message } };
        }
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
        var marker = JsonDocument.Parse(File.ReadAllText(paths.ControlMarker));
        var token = marker.RootElement.GetProperty("token").GetString()!;
        var requestId = Guid.NewGuid().ToString();
        var body = new Dictionary<string, object?> { ["v"] = 1, ["requestId"] = requestId, ["command"] = command, ["auth"] = token };
        foreach (var kv in parameters) body[kv.Key] = kv.Value;
        var json = JsonSerializer.Serialize(body) + "\n";
        using var client = new NamedPipeClientStream(".", paths.PipeName.Replace(@"\\.\pipe\", ""), PipeDirection.InOut, PipeOptions.Asynchronous);
        client.Connect((int)timeout.TotalMilliseconds);
        var bytes = Encoding.UTF8.GetBytes(json);
        client.Write(bytes);
        using var reader = new StreamReader(client, Encoding.UTF8);
        var line = reader.ReadLine() ?? throw new IOException("响应超时");
        var reply = JsonSerializer.Deserialize<Dictionary<string, object?>>(line) ?? throw new IOException("响应无效");
        if (reply.GetValueOrDefault("requestId")?.ToString() != requestId)
            throw new IOException("requestId mismatch");
        return reply;
    }
}