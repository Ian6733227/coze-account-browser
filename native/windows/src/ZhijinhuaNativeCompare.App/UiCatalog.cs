using Zhijinhua.NativeCompare.Core;

namespace Zhijinhua.NativeCompare.App;

internal static class UiCatalog
{
    public static IReadOnlyList<(string Id, string Label)> OrderedPlatforms(SharedConfig config) =>
        config.Platforms.OrderBy(p => p.Key, StringComparer.Ordinal).Select(p => (p.Key, p.Value.Label)).ToList();

    public static IReadOnlyList<(string Id, string Label)> OrderedThemes(SharedConfig config) =>
        config.Themes.OrderBy(t => t.Key, StringComparer.Ordinal).Select(t => (t.Key, t.Value.Label)).ToList();

    public static int IndexOfPlatform(IReadOnlyList<(string Id, string Label)> list, string view) =>
        view == "all" ? 0 : Math.Max(0, list.ToList().FindIndex(p => p.Id == view) + 1);

    public static int IndexOfTheme(IReadOnlyList<(string Id, string Label)> list, string themeId)
    {
        var i = list.ToList().FindIndex(t => t.Id == themeId);
        return i < 0 ? 0 : i;
    }
}