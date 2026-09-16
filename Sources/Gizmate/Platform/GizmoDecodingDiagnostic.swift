import Foundation
import GizmateToolAgentCore

/// The sentence an agent repairs a payload against: the JSON path of the
/// field in `$.a.b[0].c` form, what is wrong with it, and, when the wire
/// schema knows the field, what it expects. `DecodingError.localizedDescription`
/// is "The data couldn't be read because it isn't in the correct format." and
/// its `debugDescription` names Swift types and `CodingKeys`, none of which
/// the caller sent (tester2, 2026-09-16: "origin: No value associated with
/// key CodingKeys(stringValue: "origin", intValue: nil)").
enum GizmoDecodingDiagnostic {
    /// `root` is the path of the value that was decoded (`$` for a whole
    /// argument, `$.inputs.source` for one binding); `definition` is the
    /// `$defs` entry of the wire schema it was decoded as, when there is one.
    static func message(_ error: DecodingError, root: String = "$", definition: String? = nil) -> String {
        let context: DecodingError.Context
        var path: [CodingKey]
        switch error {
        case .dataCorrupted(let value): context = value; path = value.codingPath
        case .keyNotFound(let key, let value): context = value; path = value.codingPath + [key]
        case .typeMismatch(_, let value): context = value; path = value.codingPath
        case .valueNotFound(_, let value): context = value; path = value.codingPath
        @unknown default: return error.localizedDescription
        }
        let location = root + path.map { key in key.intValue.map { "[\($0)]" } ?? ".\(key.stringValue)" }.joined()
        let expected = definition.flatMap { expectation(definition: $0, path: path) }
        let reason: String
        switch error {
        case .keyNotFound:
            reason = expected.map { "Required field is missing; expected \($0)" } ?? "Required field is missing"
        case .typeMismatch(let type, _):
            let found = context.debugDescription.range(of: "found an? [a-z]+", options: .regularExpression)
                .map { context.debugDescription[$0].dropFirst("found ".count) }.map(String.init) ?? "another type"
            reason = "Expected \(expected ?? kind(of: type)) but found \(found)"
        case .valueNotFound:
            reason = "Expected \(expected ?? "a value") but found null"
        case .dataCorrupted:
            // An enum's raw-value failure: "Cannot initialize GizmoBindingKindV2 from invalid String value magic".
            if let expected, let range = context.debugDescription.range(of: " from invalid String value ") {
                reason = "Expected \(expected) but found \"\(context.debugDescription[range.upperBound...])\""
            } else { reason = context.debugDescription }
        @unknown default:
            reason = context.debugDescription
        }
        return "\(location): \(reason)"
    }

    /// What the wire schema says the field at `path` under `definition` is:
    /// "one of bundled, user", "a string", "an object", "the constant 2".
    static func expectation(definition: String, path: [CodingKey]) -> String? {
        guard let schema = try? GizmoWireSchemaV2.value(), let definitions = schema["$defs"]?.objectValue else { return nil }
        func resolve(_ node: GizmoValueV2) -> GizmoValueV2 {
            guard let reference = node["$ref"]?.stringValue, let name = reference.split(separator: "/").last,
                  let target = definitions[String(name)] else { return node }
            return target
        }
        var node = definitions[definition]
        for key in path {
            guard let current = node else { return nil }
            if key.intValue != nil { node = current["items"].map(resolve) }
            else { node = (current["properties"]?[key.stringValue] ?? current["additionalProperties"]).map(resolve) }
        }
        guard let node else { return nil }
        if let values = node["enum"]?.arrayValue { return "one of " + values.compactMap(\.stringValue).joined(separator: ", ") }
        if let constant = node["const"] { return "the constant \(constant.numberValue.map { String(Int($0)) } ?? constant.stringValue ?? "")" }
        return node["type"]?.stringValue.flatMap { kind(named: $0) }
    }

    private static func kind(of type: Any.Type) -> String {
        let name = String(describing: type)
        if name.hasPrefix("Dictionary") { return "an object" }
        if name.hasPrefix("Array") { return "an array" }
        return kind(named: name.lowercased()) ?? "another type"
    }

    private static func kind(named type: String) -> String? {
        switch type {
        case "string": return "a string"
        case "integer", "int": return "an integer"
        case "number", "double", "float": return "a number"
        case "boolean", "bool": return "a boolean"
        case "array": return "an array"
        case "object": return "an object"
        default: return nil
        }
    }
}
