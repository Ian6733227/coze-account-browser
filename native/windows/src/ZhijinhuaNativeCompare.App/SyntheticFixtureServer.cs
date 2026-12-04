using System.Net;
using System.Text;

namespace Zhijinhua.NativeCompare.App;

internal sealed class SyntheticFixtureServer : IDisposable
{
    private readonly HttpListener? _listener;
    private readonly bool _owned;
    private readonly string? _fixtureArchive;
    private CancellationTokenSource? _cts;

    public string BaseUrl { get; }

    public SyntheticFixtureServer(string? fixtureArchive = null)
    {
        _fixtureArchive = fixtureArchive;
        _owned = true;
        _listener = new HttpListener();
        _listener.Prefixes.Add("http://127.0.0.1:49201/");
        try { _listener.Start(); }
        catch
        {
            _listener.Prefixes.Clear();
            _listener.Prefixes.Add("http://127.0.0.1:49217/");
            _listener.Start();
        }
        BaseUrl = _listener.Prefixes.First().TrimEnd('/');
    }

    public SyntheticFixtureServer(string baseUrl, bool owned)
    {
        BaseUrl = baseUrl.TrimEnd('/');
        _owned = owned;
        _listener = owned ? new HttpListener() : null;
        if (_listener != null)
        {
            _listener.Prefixes.Add(BaseUrl + "/");
            _listener.Start();
        }
    }

    public void Start()
    {
        if (!_owned || _listener == null || _cts != null) return;
        _cts = new CancellationTokenSource();
        _ = Task.Run(() => Loop(_cts.Token));
    }

    public string HomeUrl(string platform, Guid accountId) =>
        $"{BaseUrl}/fixture/home?platform={Uri.EscapeDataString(platform)}&account={accountId:D}&persist=1";

    public string ProfileUrl(string platform) => $"{BaseUrl}/fixture/profile/{Uri.EscapeDataString(platform)}";

    private async Task Loop(CancellationToken token)
    {
        while (!token.IsCancellationRequested && _listener != null)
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
            ctx.Response.ContentType = "text/event-stream";
            ctx.Response.Headers["Cache-Control"] = "no-store";
            ctx.Response.SendChunked = true;
            try
            {
                for (var index = 0; index < 16 && _cts?.IsCancellationRequested != true; index++)
                {
                    ctx.Response.OutputStream.Write(Encoding.UTF8.GetBytes($"data: {index}\n\n"));
                    ctx.Response.OutputStream.Flush();
                    Thread.Sleep(1000);
                }
            }
            catch (Exception error) when (error is IOException or HttpListenerException or ObjectDisposedException) { }
        }
        else if (path == "/passport/account/info/v2/")
        {
            ctx.Response.ContentType = "application/json";
            ctx.Response.OutputStream.Write(Encoding.UTF8.GetBytes(System.Text.Json.JsonSerializer.Serialize(new {
                message = "success", data = new { uid = "synthetic", name = "合成昵称-coze", avatar_url = "/fixture/avatar.png" }
            })));
        }
        else if (path == "/payload.zip" && _fixtureArchive != null)
        {
            using var archive = File.OpenRead(_fixtureArchive);
            ctx.Response.ContentType = "application/zip";
            ctx.Response.ContentLength64 = archive.Length;
            archive.CopyTo(ctx.Response.OutputStream);
        }
        else if (path == "/fixture/avatar.png")
        {
            ctx.Response.ContentType = "image/png";
            ctx.Response.OutputStream.Write(Convert.FromBase64String("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="));
        }
        else if (path == "/fixture/download")
        {
            ctx.Response.ContentType = "application/octet-stream";
            ctx.Response.AddHeader("Content-Disposition", "attachment; filename=fixture.bin");
            ctx.Response.OutputStream.Write(Encoding.UTF8.GetBytes("native-compare-download-fixture"));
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
            WriteHtml(ctx, $"<html><body><span id='profile-name'>合成-{platform}</span></body></html>");
        }
        else if (path.StartsWith("/fixture/upload", StringComparison.Ordinal) && ctx.Request.HttpMethod == "POST")
        {
            ctx.Response.StatusCode = 200;
            WriteHtml(ctx, "{\"ok\":true}");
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
        _listener?.Close();
    }
}
