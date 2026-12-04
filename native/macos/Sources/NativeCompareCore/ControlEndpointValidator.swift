import Foundation

public enum ControlEndpointValidator {
    public static func validateClientAccess(paths: DataPaths) throws {
        let dir = paths.controlDirectory
        let fm = FileManager.default
        guard fm.fileExists(atPath: dir.path) else {
            throw NSError(domain: "NativeCompare", code: Int(ENOENT), userInfo: [NSLocalizedDescriptionKey: "控制通道尚未启动"])
        }
        let attrs = try fm.attributesOfItem(atPath: dir.path)
        if let perms = attrs[.posixPermissions] as? NSNumber, perms.intValue & 0o077 != 0 {
            throw NSError(domain: "NativeCompare", code: 1, userInfo: [NSLocalizedDescriptionKey: "本机控制目录权限不正确"])
        }
        let markerURL = paths.controlMarker
        guard fm.fileExists(atPath: markerURL.path) else {
            throw NSError(domain: "NativeCompare", code: 1, userInfo: [NSLocalizedDescriptionKey: "本机控制通道权限不正确"])
        }
        let marker = try JSONSerialization.jsonObject(with: Data(contentsOf: markerURL)) as? [String: Any]
        guard marker?["digest"] as? String == String(paths.rootDigest),
              marker?["endpointVersion"] as? String == NativeCompareMetadata.ipcEndpointVersion else {
            throw NSError(domain: "NativeCompare", code: 1, userInfo: [NSLocalizedDescriptionKey: "控制端点版本或归属不匹配"])
        }
        let socket = paths.controlSocket.path
        let sattrs = try fm.attributesOfItem(atPath: socket)
        if let type = sattrs[.type] as? FileAttributeType, type != .typeSocket {
            throw NSError(domain: "NativeCompare", code: 1, userInfo: [NSLocalizedDescriptionKey: "控制通道类型不正确"])
        }
    }
}