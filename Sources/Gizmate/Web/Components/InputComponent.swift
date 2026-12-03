import AppKit
import Carbon

/// `gizmate.input`: the keyboard layouts and input methods the person has
/// turned on, which one is in use, switching, and hearing a switch.
enum InputComponent: WebGizmoComponent {
    static let namespace = "input"

    static let js = """
        input: {
          sources: () => post('input.sources'),
          current: () => post('input.current'),
          select: (id) => post('input.select', { id: String(id) }),
          on: (fn) => { sub('input', fn); post('input.listen').catch(() => {}); },
        },
    """

    static let docs = """
    // Keyboard layouts and input methods (the ones turned on in System Settings)
    input.sources(): Promise<{id, name, languages: string[], selected}[]>   // id like 'com.apple.keylayout.Russian'
    input.current(): Promise<{id, name, languages}>; input.select(id)
    input.on((source) => void)                    // the layout in use changed, from anywhere: {id, name, languages}
    """

    private static var listening = false

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "sources":
            return sources().map(json)
        case "current":
            return json(TISCopyCurrentKeyboardInputSource().takeRetainedValue())
        case "select":
            guard let source = sources().first(where: { property($0, kTISPropertyInputSourceID) as String? == call.string("id") }) else {
                throw WebGizmo.Problem("input.select: no layout \(call.string("id")) is turned on; take ids from input.sources()")
            }
            guard call.acts("switch the keyboard to \(call.string("id"))") else { return true }
            let status = TISSelectInputSource(source)
            if status != noErr { throw WebGizmo.Problem("input.select: macOS refused (\(status))") }
            return true
        case "listen":
            guard !listening else { return true }
            listening = true
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    WebGizmos.shared.broadcast("input", json(TISCopyCurrentKeyboardInputSource().takeRetainedValue()))
                }
            }
            return true
        default:
            throw call.unknown()
        }
    }

    private static func sources() -> [TISInputSource] {
        let filter = [kTISPropertyInputSourceCategory: kTISCategoryKeyboardInputSource,
                      kTISPropertyInputSourceIsSelectCapable: true] as CFDictionary
        return TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] ?? []
    }

    private static func property<T>(_ source: TISInputSource, _ key: CFString) -> T? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<AnyObject>.fromOpaque(pointer).takeUnretainedValue() as? T
    }

    private static func json(_ source: TISInputSource) -> [String: Any] {
        ["id": property(source, kTISPropertyInputSourceID) as String? ?? "",
         "name": property(source, kTISPropertyLocalizedName) as String? ?? "",
         "languages": property(source, kTISPropertyInputSourceLanguages) as [String]? ?? [],
         "selected": (property(source, kTISPropertyInputSourceIsSelected) as NSNumber?)?.boolValue ?? false]
    }
}
