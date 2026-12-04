namespace Zhijinhua.NativeCompare.App;

internal static class AvatarImageHelper
{
    public static string AvatarsDirectory(string dataRoot) =>
        Path.Combine(dataRoot, "avatars");

    public static string SaveSquarePng(string dataRoot, Guid accountId, string sourceImagePath)
    {
        Directory.CreateDirectory(AvatarsDirectory(dataRoot));
        var dest = Path.Combine(AvatarsDirectory(dataRoot), accountId.ToString("D") + ".png");
        using var src = Image.FromFile(sourceImagePath);
        using var bmp = CropScaleSquare(src, 128);
        bmp.Save(dest, System.Drawing.Imaging.ImageFormat.Png);
        return dest;
    }

    public static Bitmap CropScaleSquare(Image source, int size)
    {
        var side = Math.Min(source.Width, source.Height);
        var x = (source.Width - side) / 2;
        var y = (source.Height - side) / 2;
        var bmp = new Bitmap(size, size);
        using (var g = Graphics.FromImage(bmp))
        {
            g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
            g.DrawImage(source, new Rectangle(0, 0, size, size), new Rectangle(x, y, side, side), GraphicsUnit.Pixel);
        }
        return bmp;
    }

    public static Bitmap PlatformGlyph(string platform, int size)
    {
        var icon = Path.Combine(AppContext.BaseDirectory, "Resources", "platform-icons", platform + ".png");
        if (File.Exists(icon)) { using var original = Image.FromFile(icon); return CropScaleSquare(original, size); }
        var hash = platform.GetHashCode();
        var r = (hash & 0xFF);
        var g = ((hash >> 8) & 0xFF);
        var b = ((hash >> 16) & 0xFF);
        var bmp = new Bitmap(size, size);
        using var gph = Graphics.FromImage(bmp);
        gph.Clear(Color.FromArgb(255, r, g, b));
        using var pen = new Pen(Color.White, 2);
        gph.DrawEllipse(pen, 4, 4, size - 8, size - 8);
        return bmp;
    }
    private static bool Allowed(Uri url, string platform)
    {
        if (url.Scheme != "https" || !url.IsDefaultPort || url.UserInfo.Length > 0) return false;
        var byteHosts = new[] { "byteacctimg.com", "byteimg.com", "ibyteimg.com", "pstatp.com", "douyinpic.com", "bytedance.net" };
        IEnumerable<string> hosts = platform switch {
            "coze" => byteHosts.Append("coze.cn"), "doubao" => byteHosts.Append("doubao.com"),
            "workbuddy" => new[] { "workbuddy.cn", "qlogo.cn", "qpic.cn", "tencent-cloud.net" },
            "aily" => byteHosts.Concat(new[] { "feishu.cn", "feishucdn.com", "larksuitecdn.com" }),
            "qwenwork" => new[] { "qwenwork.cn", "alicdn.com", "dingtalk.com", "dingding.xin" }, _ => Array.Empty<string>()
        };
        return hosts.Any(h => url.Host.Equals(h, StringComparison.OrdinalIgnoreCase) || url.Host.EndsWith("." + h, StringComparison.OrdinalIgnoreCase));
    }
    public static async Task<string?> FetchApprovedAsync(string value, string platform)
    {
        if (!Uri.TryCreate(value, UriKind.Absolute, out var url) || !Allowed(url, platform)) return null;
        using var handler = new HttpClientHandler { AllowAutoRedirect = false, UseCookies = false, UseDefaultCredentials = false };
        using var client = new HttpClient(handler) { Timeout = TimeSpan.FromSeconds(10) };
        for (var redirect = 0; redirect < 4; redirect++) {
            using var response = await client.GetAsync(url, HttpCompletionOption.ResponseHeadersRead);
            if ((int)response.StatusCode is >= 300 and < 400) {
                if (response.Headers.Location == null) return null;
                url = new Uri(url, response.Headers.Location);
                if (!Allowed(url, platform)) return null;
                continue;
            }
            if (!response.IsSuccessStatusCode || response.Content.Headers.ContentLength is > 2097152) return null;
            await using var input = await response.Content.ReadAsStreamAsync();
            using var output = new MemoryStream(); var buffer = new byte[16384]; int read;
            while ((read = await input.ReadAsync(buffer)) > 0) {
                if (output.Length + read > 2097152) return null;
                output.Write(buffer, 0, read);
            }
            output.Position = 0;
            using var image = Image.FromStream(output);
            if (Math.Max(image.Width, image.Height) > 8192) return null;
            using var thumbnail = CropScaleSquare(image, 128);
            using var png = new MemoryStream(); thumbnail.Save(png, System.Drawing.Imaging.ImageFormat.Png);
            if (png.Length > 100000) return null;
            return "data:image/png;base64," + Convert.ToBase64String(png.ToArray());
        }
        return null;
    }
}