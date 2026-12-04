namespace Zhijinhua.NativeCompare.Core;

public static class ControlEndpointValidator
{
    public static void ValidateClientAccess(DataPaths paths)
    {
        if (!Directory.Exists(paths.ControlDirectory))
            throw new IOException("控制通道尚未启动");
        if (!File.Exists(paths.ControlMarker))
            throw new IOException("本机控制通道权限不正确");
    }
}