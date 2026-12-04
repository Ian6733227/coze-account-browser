import Foundation

public enum ControlEndpointValidator {
    static func require(_ url: URL, type: FileAttributeType, mode: Int) throws {
        let a = try FileManager.default.attributesOfItem(atPath: url.path)
        guard a[.type] as? FileAttributeType == type,
              (a[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              (a[.posixPermissions] as? NSNumber)?.intValue == mode else {
            throw NSError(domain: "NativeCompare", code: 1, userInfo: [NSLocalizedDescriptionKey: "本机控制通道类型、归属或权限不正确"])
        }
    }
    public static func validateClientAccess(paths: DataPaths) throws {
        try require(paths.controlDirectory, type: .typeDirectory, mode: 0o700)
        try require(paths.controlMarker, type: .typeRegular, mode: 0o600)
        try require(paths.controlSocket, type: .typeSocket, mode: 0o600)
        let marker = try JSONSerialization.jsonObject(with: Data(contentsOf: paths.controlMarker)) as? [String: Any]
        guard marker?["digest"] as? String == paths.rootDigest,
              marker?["endpointVersion"] as? String == NativeCompareMetadata.ipcEndpointVersion,
              marker?["appId"] as? String == paths.identity.appId,
              let token = marker?["token"] as? String, token.count >= 32,
              let pid = marker?["pid"] as? Int32, kill(pid, 0) == 0 else {
            throw NSError(domain: "NativeCompare", code: 1, userInfo: [NSLocalizedDescriptionKey: "控制端点版本、身份或存活状态不匹配"])
        }
    }
}
