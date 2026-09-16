import AppKit
import GizmateToolAgentCore

/// The clipboard as an acquisition, beside `selection`.
///
/// tester1 round 10, request 7: "the URL I just copied" had no port, so the
/// script read the clipboard with pbpaste, previewing it meant overwriting
/// the person's clipboard first, and the headless contract (pass every
/// input yourself) could not be followed. A text port gets the copied text;
/// a record port gets `{text, changeCount}`, the same two names a clipboard
/// change fills, with text absent when the pasteboard holds none, so a
/// gizmo can tell one copy from the next.
enum ClipboardAcquisition {
    static let acquisition = "clipboard"
    static let shape = "{text, changeCount}"

    static func value(for port: GizmoPortV2, from pasteboard: NSPasteboard = .general) throws -> GizmoAcquiredInput {
        // A copy marked concealed by a password manager is read as no text:
        // the mark asks every clipboard tool not to keep it (tester1 round 12 N4).
        let text = ClipboardWatcher.isConcealed(pasteboard) ? nil : pasteboard.string(forType: .string)
        if port.type == .record {
            var record: [String: GizmoValueV2] = ["changeCount": .number(Double(pasteboard.changeCount))]
            if let text { record["text"] = .string(text) }
            return .init(value: .object(record))
        }
        guard let text, !text.isEmpty else { throw GizmoPlatformError.missingInput(port.name) }
        return .init(value: .string(text))
    }
}
