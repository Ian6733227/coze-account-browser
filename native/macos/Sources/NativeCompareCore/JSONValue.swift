import Foundation

public enum JSONValue: Encodable {
    case string(String)
    case int(Int)
    case bool(Bool)
    case double(Double)
    case null
    case array([JSONValue])
    case object([String: JSONValue])

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let v): try container.encode(v)
        case .int(let v): try container.encode(v)
        case .bool(let v): try container.encode(v)
        case .double(let v): try container.encode(v)
        case .null: try container.encodeNil()
        case .array(let v): try container.encode(v)
        case .object(let v): try container.encode(v)
        }
    }

    public static func from(_ value: Any?) -> JSONValue {
        switch value {
        case nil: return .null
        case is NSNull: return .null
        case let v as String: return .string(v)
        case let v as Int: return .int(v)
        case let v as Bool: return .bool(v)
        case let v as Double: return .double(v)
        case let v as [String: Any]: return .object(v.mapValues { from($0) })
        case let v as [Any]: return .array(v.map { from($0) })
        default: return .string(String(describing: value!))
        }
    }
}

public struct ControlJSON {
    public static func encodeResponse(_ response: ControlResponse) -> Data {
        var dict: [String: Any] = ["ok": response.ok]
        if let requestId = response.requestId { dict["requestId"] = requestId }
        if let error = response.error {
            dict["error"] = ["code": error.code, "message": error.message]
        }
        if let result = response.result {
            dict["result"] = result.mapValues { $0.foundationValue }
        }
        return try! JSONSerialization.data(withJSONObject: dict)
    }
}

extension AnyCodable {
    var foundationValue: Any {
        switch value {
        case let v as String: return v
        case let v as Bool: return v
        case let v as Int: return v
        case let v as Double: return v
        case let v as [String: AnyCodable]: return v.mapValues { $0.foundationValue }
        case let v as [[String: Any]]: return v
        case let v as [Any]: return v
        default: return String(describing: value)
        }
    }
}