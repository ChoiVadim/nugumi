import Foundation
import GizmateToolAgentCore

/// Extract only explicitly typed images. A path inside arbitrary record/text
/// data never grants file access or silently becomes a provider attachment.
enum GizmoImageInputs {
    struct Attachment {
        let name: String
        let input: ImageInput
    }

    static func collect(inputs: [String: GizmoValueV2], ports: [GizmoPortV2], roots: [URL]) throws -> [Attachment] {
        var attachments: [Attachment] = []
        func visit(_ value: GizmoValueV2, type: GizmoDataTypeV2, name: String) throws {
            switch type {
            case .image:
                let image = try value.decode(GizmoFileValueV2.self)
                let file = try GizmoDisk.regularFile(URL(fileURLWithPath: image.path), within: roots, maximumBytes: 32 * 1024 * 1024)
                guard let picture = ChatImage(contentsOf: file) else { throw GizmoPlatformError.incompatibleInput(name) }
                attachments.append(Attachment(name: image.name ?? name, input: picture.input))
            case .collection:
                for item in try value.decode([GizmoCollectionItemV2].self) {
                    try visit(item.value, type: item.type, name: item.label ?? name + "/" + item.id)
                }
            case .table:
                let table = try value.decode(GizmoTableValueV2.self)
                for row in table.rows {
                    for column in table.columns {
                        if let cell = row.values[column.name] {
                            try visit(cell, type: column.type, name: name + "/" + row.id + "/" + column.name)
                        }
                    }
                }
            default: break
            }
        }
        for port in ports {
            guard let value = inputs[port.name] else { continue }
            try value.validate(for: port)
            let name = port.label ?? port.name
            if port.multiple {
                for (index, child) in (value.arrayValue ?? []).enumerated() {
                    try visit(child, type: port.type, name: name + " " + String(index + 1))
                }
            } else { try visit(value, type: port.type, name: name) }
        }
        return attachments
    }
}
