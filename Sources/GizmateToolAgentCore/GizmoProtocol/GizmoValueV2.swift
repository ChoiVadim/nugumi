import Foundation

/// JSON on the wire has no Swift enum tags and never coerces booleans or numbers to text.
public indirect enum GizmoValueV2: Codable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case null
    case array([GizmoValueV2])
    case object([String: GizmoValueV2])

    public init(from decoder: Decoder) throws {
        guard decoder.codingPath.count <= GizmoProtocolLimitsV2.maxDepth else {
            throw GizmoProtocolErrorV2("$", "JSON exceeds the maximum nesting depth")
        }
        let container = try decoder.singleValueContainer()
        if container.decodeNil() { self = .null }
        else if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Double.self) { self = .number(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else if let value = try? container.decode([GizmoValueV2].self) { self = .array(value) }
        else { self = .object(try container.decode([String: GizmoValueV2].self)) }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .null: try container.encodeNil()
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }

    public init<T: Encodable>(encoding value: T) throws {
        self = try JSONDecoder().decode(Self.self, from: JSONEncoder().encode(value))
    }

    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: JSONEncoder().encode(self))
    }

    public var stringValue: String? { if case .string(let value) = self { return value }; return nil }
    public var numberValue: Double? { if case .number(let value) = self { return value }; return nil }
    public var doubleValue: Double? { numberValue }
    public var boolValue: Bool? { if case .bool(let value) = self { return value }; return nil }
    public var objectValue: [String: GizmoValueV2]? { if case .object(let value) = self { return value }; return nil }
    public var arrayValue: [GizmoValueV2]? { if case .array(let value) = self { return value }; return nil }
    public subscript(key: String) -> GizmoValueV2? { objectValue?[key] }

    /// The JSON kind, as a message names it: "a string", "an object".
    public var kindName: String {
        switch self {
        case .string: return "a string"
        case .number: return "a number"
        case .bool: return "a boolean"
        case .null: return "null"
        case .array: return "an array"
        case .object: return "an object"
        }
    }
}

public struct GizmoProtocolErrorV2: Error, Equatable, Sendable, LocalizedError {
    public let path: String
    public let message: String
    public init(_ path: String, _ message: String) { self.path = path; self.message = message }
    public var errorDescription: String? { "\(path): \(message)" }
}

enum GizmoProtocolDecodingV2 {
    private struct Key: CodingKey {
        let stringValue: String
        let intValue: Int? = nil
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { return nil }
    }

    static func rejectUnknownKeys(_ decoder: Decoder, allowed: Set<String>) throws {
        let container = try decoder.container(keyedBy: Key.self)
        if let unknown = container.allKeys.first(where: { !allowed.contains($0.stringValue) }) {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath + [unknown], debugDescription: "Unknown V2 field: \(unknown.stringValue)"))
        }
    }
}

extension GizmoValueV2 {
    public func validate() throws {
        try validateBounds(path: "$", depth: 0)
        guard try JSONEncoder().encode(self).count <= GizmoProtocolLimitsV2.maxDocumentBytes else {
            throw GizmoProtocolErrorV2("$", "JSON exceeds the maximum document size")
        }
    }

    func validateBounds(path: String, depth: Int) throws {
        guard depth <= GizmoProtocolLimitsV2.maxDepth else { throw GizmoProtocolErrorV2(path, "JSON exceeds the maximum nesting depth") }
        switch self {
        case .number(let number):
            guard number.isFinite else { throw GizmoProtocolErrorV2(path, "Numbers must be finite") }
        case .string(let string):
            guard string.utf8.count <= GizmoProtocolLimitsV2.maxStringBytes else { throw GizmoProtocolErrorV2(path, "String is \(string.utf8.count) bytes; the maximum is \(GizmoProtocolLimitsV2.maxStringBytes)") }
        case .array(let items):
            guard items.count <= GizmoProtocolLimitsV2.maxCollectionItems else { throw GizmoProtocolErrorV2(path, "Array has \(items.count) items; the maximum is \(GizmoProtocolLimitsV2.maxCollectionItems)") }
            for (index, item) in items.enumerated() { try item.validateBounds(path: "\(path)[\(index)]", depth: depth + 1) }
        case .object(let fields):
            guard fields.count <= GizmoProtocolLimitsV2.maxCollectionItems else { throw GizmoProtocolErrorV2(path, "Object has \(fields.count) fields; the maximum is \(GizmoProtocolLimitsV2.maxCollectionItems)") }
            for (key, value) in fields {
                try GizmoValueV2.string(key).validateBounds(path: path, depth: depth + 1)
                try value.validateBounds(path: "\(path).\(key)", depth: depth + 1)
            }
        case .bool, .null: break
        }
    }
}
