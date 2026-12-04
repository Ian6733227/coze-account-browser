using Zhijinhua.NativeCompare.Core;
using Xunit;

namespace Zhijinhua.NativeCompare.Core.Tests;

public class ControlEndpointTests
{
    [Fact]
    public void Endpoint_version_matches_metadata()
    {
        var config = SharedConfig.Load();
        var root = Path.Combine(Path.GetTempPath(), "ep-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(root);
        PrivatePath.SecureDirectory(root);
        File.WriteAllText(Path.Combine(root, config.Identity.CandidateRootMarker), System.Text.Json.JsonSerializer.Serialize(new { appId = config.Identity.AppId, owner = Environment.UserName }));
        PrivatePath.SecureFile(Path.Combine(root, config.Identity.CandidateRootMarker));
        try
        {
            var paths = new DataPaths(root, config.Identity);
            var ep = ControlPipeClient.Endpoint(paths);
            Assert.Equal(NativeMetadata.IpcEndpointVersion, ep["endpointVersion"]);
            Assert.ThrowsAny<IOException>(() => ControlPipeClient.Request(paths, "status", new(), TimeSpan.FromMilliseconds(50)));
        }
        finally { Directory.Delete(root, true); }
    }
}