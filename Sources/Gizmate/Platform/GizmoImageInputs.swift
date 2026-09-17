import Foundation
import GizmateToolAgentCore

/// Extract only explicitly typed images. A path inside arbitrary record/text
/// data never grants file access or silently becomes a provider attachment.
enum GizmoImageInputs {
    struct Attachment {
        let name: String
        let input: ImageInput
    }

    /// The most a picture may weigh to be sent to a model or read off the
    /// clipboard: 32 MiB, past which nothing here is looking at it anyway.
    static let maximumBytes = 32 * 1024 * 1024

    static func collect(inputs: [String: GizmoValueV2], ports: [GizmoPortV2], roots: [URL]) throws -> [Attachment] {
        var attachments: [Attachment] = []
        func visit(_ value: GizmoValueV2, type: GizmoDataTypeV2, name: String) throws {
            switch type {
            case .image:
                let image = try value.decode(GizmoFileValueV2.self)
                let file = try GizmoDisk.regularFile(URL(fileURLWithPath: image.path), within: roots, maximumBytes: maximumBytes)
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

extension GizmoImageInputs {
    /// The formats an image input takes, as a refusal names them.
    static let formatNames = "PNG, JPEG, GIF, HEIC, HEIF, AVIF, WebP, TIFF or BMP"

    /// The ftyp brands of a HEIF image, HEIC and AVIF included; a video's
    /// (isom, mp41, qt) are not among them.
    private static let heifBrands: Set<String> = ["heic", "heix", "hevc", "hevx", "heim", "heis", "hevm", "hevs", "mif1", "msf1", "avif", "avis"]

    /// Whether a file's first bytes are one of `formatNames`, whatever its
    /// name says, or nil when it cannot be read: the checks around this one
    /// say that. A notes.txt went into an image port and reached the script
    /// as one of its images (tester1 round 15 N4).
    static func holdsImage(_ url: URL) -> Bool? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        // An empty file reads nil, and holds no image either.
        guard let data = try? handle.read(upToCount: 64) ?? Data() else { return nil }
        let head = [UInt8](data)
        func has(_ bytes: [UInt8], at offset: Int = 0) -> Bool {
            head.count >= offset + bytes.count && Array(head[offset..<offset + bytes.count]) == bytes
        }
        func has(_ text: String, at offset: Int = 0) -> Bool { has(Array(text.utf8), at: offset) }
        func word(at offset: Int, bigEndian: Bool) -> Int {
            guard head.count >= offset + 4 else { return 0 }
            let bytes = head[offset..<offset + 4].map(Int.init)
            return bigEndian ? bytes.reduce(0) { $0 << 8 | $1 } : bytes.reversed().reduce(0) { $0 << 8 | $1 }
        }
        if has([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) || has([0xFF, 0xD8, 0xFF]) || has("GIF87a") || has("GIF89a") { return true }
        if has("RIFF"), has("WEBP", at: 8) { return true }
        // TIFF, and the camera raw formats built on it (DNG, CR2, NEF, ARW).
        if has([0x49, 0x49, 0x2A, 0x00]) || has([0x4D, 0x4D, 0x00, 0x2A]) { return true }
        // "BM" alone begins plenty of text; the header size after it does not.
        if has("BM"), [12, 16, 40, 52, 56, 64, 108, 124].contains(word(at: 14, bigEndian: false)) { return true }
        if has("ftyp", at: 4) {
            let end = min(word(at: 0, bigEndian: true), head.count)
            // The major brand, then the compatible ones after the minor version.
            let brands = ([8] + stride(from: 16, to: end - 3, by: 4)).filter { $0 + 4 <= end }.map { String(decoding: head[$0..<$0 + 4], as: UTF8.self) }
            if brands.contains(where: heifBrands.contains) { return true }
        }
        return false
    }
}
