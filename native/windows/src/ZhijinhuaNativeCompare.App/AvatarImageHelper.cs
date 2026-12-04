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
}