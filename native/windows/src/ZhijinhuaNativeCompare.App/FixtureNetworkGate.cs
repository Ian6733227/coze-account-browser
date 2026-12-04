namespace Zhijinhua.NativeCompare.App;

internal static class FixtureNetworkGate
{
    public static bool IsAllowedNavigation(Uri? uri, bool synthetic, string? fixtureOrigin)
    {
        if (uri == null) return false;
        if (uri.AbsoluteUri == "about:blank") return true;
        if (!synthetic)
        {
            if (uri.Scheme is not ("https" or "http")) return false;
            return true;
        }
        if (fixtureOrigin == null) return false;
        if (!Uri.TryCreate(fixtureOrigin, UriKind.Absolute, out var origin)) return false;
        if (!string.Equals(uri.Scheme, origin.Scheme, StringComparison.OrdinalIgnoreCase)) return false;
        if (!string.Equals(uri.Host, origin.Host, StringComparison.OrdinalIgnoreCase)) return false;
        if (uri.Port != origin.Port) return false;
        return true; // exact loopback origin; fixtures may include /passport and /bench paths
    }
}