import Foundation

extension GizmoValueV2 {
    public func validate(for port: GizmoPortV2) throws {
        try validate(as: port.type, multiple: port.multiple, schema: port.schema)
    }

    public func validate(as type: GizmoDataTypeV2, multiple: Bool = false, schema: GizmoValueV2? = nil) throws {
        try validate()
        if let schema { try GizmoDataSchemaV2.validateSchema(schema, path: "$.schema") }
        if multiple {
            guard case .array(let values) = self else { throw GizmoProtocolErrorV2("$", "Expected an array for a multiple-value port") }
            for (index, value) in values.enumerated() {
                try value.validateType(type, path: "$[\(index)]")
                if let schema { try GizmoDataSchemaV2.validateValue(value, schema: schema, path: "$[\(index)]") }
            }
        } else {
            try validateType(type, path: "$")
            if let schema { try GizmoDataSchemaV2.validateValue(self, schema: schema, path: "$") }
        }
    }

    private func validateType(_ type: GizmoDataTypeV2, path: String) throws {
        switch (type, self) {
        case (.text, .string), (.markdown, .string), (.number, .number), (.boolean, .bool), (.record, .object): return
        case (.image, .object), (.audio, .object), (.video, .object), (.file, .object):
            let file = try decode(GizmoFileValueV2.self)
            guard !file.path.isEmpty, !file.path.contains("\0"), (file.byteCount ?? 0) >= 0 else {
                throw GizmoProtocolErrorV2(path, "A file requires a nonempty path and a nonnegative size")
            }
            if let mediaType = file.mediaType {
                guard mediaType.contains("/"), !mediaType.contains(where: \.isWhitespace) else { throw GizmoProtocolErrorV2(path, "Invalid media type") }
                if type != .file, !mediaType.hasPrefix(type.rawValue + "/") { throw GizmoProtocolErrorV2(path, "Media type does not match \(type.rawValue)") }
            }
        case (.table, .object):
            let table = try decode(GizmoTableValueV2.self)
            try gizmoUniqueV2(table.columns.map(\.name), path: "\(path).columns")
            try gizmoUniqueV2(table.rows.map(\.id), path: "\(path).rows")
            guard !table.columns.isEmpty else { throw GizmoProtocolErrorV2(path, "A table requires columns") }
            let columns = Set(table.columns.map(\.name))
            for row in table.rows {
                guard Set(row.values.keys) == columns else { throw GizmoProtocolErrorV2(path, "Table rows must supply exactly the declared columns") }
                for column in table.columns { try row.values[column.name]!.validateType(column.type, path: "\(path).rows.\(row.id).\(column.name)") }
            }
        case (.collection, .array):
            let items = try decode([GizmoCollectionItemV2].self)
            try gizmoUniqueV2(items.map(\.id), path: path)
            for item in items { try item.value.validateType(item.type, path: "\(path).\(item.id).value") }
        case (.annotations, .array):
            let annotations = try decode([GizmoAnnotationV2].self)
            try gizmoUniqueV2(annotations.map(\.id), path: path)
            for annotation in annotations {
                try gizmoNonemptyV2(annotation.kind, path: "\(path).kind")
                guard annotation.geometry.objectValue != nil else { throw GizmoProtocolErrorV2(path, "Annotation geometry must be an object") }
            }
        default: throw GizmoProtocolErrorV2(path, "Expected \(type.rawValue) data but found \(kindName)")
        }
    }
}

/// Deliberately bounded JSON Schema subset. Unsupported keywords fail closed in both languages.
enum GizmoDataSchemaV2 {
    static let keywords: Set<String> = ["type", "properties", "required", "additionalProperties", "items", "enum", "minimum", "maximum", "minLength", "maxLength", "minItems", "maxItems"]
    static let types: Set<String> = ["object", "array", "string", "number", "integer", "boolean", "null"]

    static func validateSchema(_ schema: GizmoValueV2, path: String) throws {
        guard let fields = schema.objectValue else { throw GizmoProtocolErrorV2(path, "Data schema must be an object") }
        guard Set(fields.keys).isSubset(of: keywords) else { throw GizmoProtocolErrorV2(path, "Unsupported data-schema keyword") }
        if let type = fields["type"] {
            guard let name = type.stringValue, types.contains(name) else { throw GizmoProtocolErrorV2(path, "Unsupported schema type") }
        }
        if let properties = fields["properties"] {
            guard let props = properties.objectValue else { throw GizmoProtocolErrorV2(path, "properties must be an object") }
            for (name, child) in props { try validateSchema(child, path: "\(path).properties.\(name)") }
        }
        if let required = fields["required"] {
            guard let values = required.arrayValue, values.allSatisfy({ $0.stringValue != nil }) else { throw GizmoProtocolErrorV2(path, "required must be an array of field names") }
            try gizmoUniqueV2(values.compactMap(\.stringValue), path: "\(path).required")
        }
        if let additional = fields["additionalProperties"], additional.boolValue == nil { try validateSchema(additional, path: "\(path).additionalProperties") }
        if let items = fields["items"] { try validateSchema(items, path: "\(path).items") }
        if let choices = fields["enum"] {
            guard let values = choices.arrayValue, !values.isEmpty else { throw GizmoProtocolErrorV2(path, "enum must be a nonempty array") }
        }
        for key in ["minimum", "maximum", "minLength", "maxLength", "minItems", "maxItems"] {
            if let value = fields[key] {
                guard let number = value.numberValue, number.isFinite else { throw GizmoProtocolErrorV2(path, "\(key) must be a finite number") }
                if key != "minimum" && key != "maximum", number < 0 || number.rounded() != number { throw GizmoProtocolErrorV2(path, "\(key) must be a nonnegative integer") }
            }
        }
        for (minimum, maximum) in [("minimum", "maximum"), ("minLength", "maxLength"), ("minItems", "maxItems")] {
            if let low = fields[minimum]?.numberValue, let high = fields[maximum]?.numberValue, low > high { throw GizmoProtocolErrorV2(path, "Schema minimum exceeds maximum") }
        }
    }

    static func validateValue(_ value: GizmoValueV2, schema: GizmoValueV2, path: String) throws {
        guard let fields = schema.objectValue else { throw GizmoProtocolErrorV2(path, "Data schema must be an object") }
        if let type = fields["type"]?.stringValue {
            let matches: Bool
            switch (type, value) {
            case ("object", .object), ("array", .array), ("string", .string), ("number", .number), ("boolean", .bool), ("null", .null): matches = true
            case ("integer", .number(let number)): matches = number.rounded() == number
            default: matches = false
            }
            guard matches else { throw GizmoProtocolErrorV2(path, "Value does not match schema type \(type)") }
        }
        if let choices = fields["enum"]?.arrayValue, !choices.contains(value) { throw GizmoProtocolErrorV2(path, "Value is outside the schema enum") }
        switch value {
        case .object(let object):
            let props = fields["properties"]?.objectValue ?? [:]
            for key in fields["required"]?.arrayValue?.compactMap(\.stringValue) ?? [] {
                guard object[key] != nil else { throw GizmoProtocolErrorV2(path, "Missing required field \(key)") }
            }
            for (key, child) in object {
                if let childSchema = props[key] { try validateValue(child, schema: childSchema, path: "\(path).\(key)") }
                else if fields["additionalProperties"] == .bool(false) { throw GizmoProtocolErrorV2(path, "Unexpected field \(key)") }
                else if let additional = fields["additionalProperties"], additional.objectValue != nil { try validateValue(child, schema: additional, path: "\(path).\(key)") }
            }
        case .array(let array):
            try bounds(Double(array.count), fields, "minItems", "maxItems", path)
            if let items = fields["items"] { for (index, child) in array.enumerated() { try validateValue(child, schema: items, path: "\(path)[\(index)]") } }
        case .string(let string): try bounds(Double(string.unicodeScalars.count), fields, "minLength", "maxLength", path)
        case .number(let number): try bounds(number, fields, "minimum", "maximum", path)
        default: break
        }
    }

    private static func bounds(_ number: Double, _ fields: [String: GizmoValueV2], _ min: String, _ max: String, _ path: String) throws {
        if let lower = fields[min]?.numberValue, number < lower { throw GizmoProtocolErrorV2(path, "Value is below \(min)") }
        if let upper = fields[max]?.numberValue, number > upper { throw GizmoProtocolErrorV2(path, "Value exceeds \(max)") }
    }
}

func gizmoNonemptyV2(_ value: String, path: String) throws {
    guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !value.contains("\0") else { throw GizmoProtocolErrorV2(path, "Expected a nonempty string without NUL characters") }
}

func gizmoUniqueV2(_ values: [String], path: String) throws {
    for value in values { try gizmoNonemptyV2(value, path: path) }
    guard Set(values).count == values.count else { throw GizmoProtocolErrorV2(path, "Duplicate identifiers") }
}
