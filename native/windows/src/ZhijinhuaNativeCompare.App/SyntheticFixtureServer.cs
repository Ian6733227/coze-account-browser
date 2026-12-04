using System.Net;
using System.Text;

namespace Zhijinhua.NativeCompare.App;

internal sealed class SyntheticFixtureServer : IDisposable
{
    private readonly HttpListener _listener = new();
    private CancellationTokenSource? _cts;

    public string BaseUrl { get; private set; } = "";

    public void Start()
    {
        var prefix = "http://127.0.0.1:0/";
        _listener.Prefixes.Add("http://127.0.0.1:49201/");
        try { _listener.Start(); }
        catch
        {
            _listener.Prefixes.Clear();
            _listener.Prefixes.Add("http://127.0.0.1:49217/");
            _listener.Start();
        }
        BaseUrl = _listener.Prefixes.First().TrimEnd('/');
        _cts = new CancellationTokenSource();
        _ = Task.Run(() => Loop(_cts.Token));
    }

    public string HomeUrl(string platform, Guid accountId) =>
        $"{BaseUrl}/fixture/home?platform={Uri.EscapeDataString(platform)}&account={accountId:D}";

    private async Task Loop(CancellationToken token)
    {
        while (!token.IsCancellationRequested)
        {
            try
            {
                var ctx = await _listener.GetContextAsync().WaitAsync(token);
                _ = Task.Run(() => Handle(ctx), token);
            }
            catch (OperationCanceledException) { break; }
            catch { /* continue */ }
        }
    }

    private void Handle(HttpListenerContext ctx)
    {
        var path = ctx.Request.Url?.AbsolutePath ?? "/";
        if (path.StartsWith("/fixture/background-stream", StringComparison.Ordinal))
        {
            var body = Encoding.UTF8.GetBytes("data: tick\n\n");
            ctx.Response.ContentType = "text/event-stream";
            ctx.Response.OutputStream.Write(body);
        }
        else if (path.StartsWith("/fixture/home", StringComparison.Ordinal))
        {
            var htmlPath = Path.Combine(AppContext.BaseDirectory, "Resources", "fixtures", "platform-home.html");
            var html = File.Exists(htmlPath) ? File.ReadAllText(htmlPath) : "<html>fixture</html>";
            WriteHtml(ctx, html);
        }
        else if (path.StartsWith("/fixture/profile/", StringComparison.Ordinal))
        {
            var platform = path.Split('/').LastOrDefault() ?? "coze";
            WriteHtml(ctx, $"<html><body><span id='n'>合成-{platform}</span></body></html>");
        }
        else
        {
            ctx.Response.StatusCode = 404;
        }
        ctx.Response.Close();
    }

    private static void WriteHtml(HttpListenerContext ctx, string html)
    {
        var bytes = Encoding.UTF8.GetBytes(html);
        ctx.Response.ContentType = "text/html; charset=utf-8";
        ctx.Response.OutputStream.Write(bytes);
    }

    public void Dispose()
    {
        _cts?.Cancel();
        _listener.Close();
    }
}