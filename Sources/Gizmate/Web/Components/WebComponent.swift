import Foundation

/// One call from a page into a component: `windows.snap` arrives as
/// namespace "windows", name "snap".
@MainActor
struct WebGizmoCall {
    let name: String
    let args: [String: Any]
    let instance: WebGizmoInstance
    let app: GizmateApp

    var preview: Bool { instance.mode == .preview }
    func string(_ key: String) -> String { args[key] as? String ?? "" }
    func number(_ key: String) -> Double? { (args[key] as? NSNumber)?.doubleValue }
    func bool(_ key: String) -> Bool? { args[key] as? Bool }

    /// A preview changes nothing on the Mac: false, and the log says what would have happened.
    func acts(_ what: String) -> Bool {
        if preview { instance.log("[preview] not performed: \(what)") }
        return !preview
    }

    func unknown() -> WebGizmo.Problem {
        WebGizmo.Problem("gizmate has no method \(name). README.md in ~/Gizmos lists them.")
    }
}

/// The app's hard parts, one namespace of `window.gizmate` each. A component
/// carries all three halves of itself: the native code, the JavaScript a
/// page calls it with, and the lines the README teaches an agent from, so a
/// capability cannot reach pages without reaching the guide.
@MainActor
protocol WebGizmoComponent {
    static var namespace: String { get }
    /// Members spliced into the `window.gizmate` object literal, each ending in
    /// a comma. `post(method, args)`, `sub(event, fn)` and `listeners` are in scope.
    static var js: String { get }
    /// Lines for the README's API block.
    static var docs: String { get }
    static func call(_ call: WebGizmoCall) async throws -> Any?
}

@MainActor
enum WebComponentRegistry {
    static let all: [any WebGizmoComponent.Type] = [
        WindowsComponent.self, SystemComponent.self, ProcessComponent.self, PowerComponent.self, SensorsComponent.self,
        AudioComponent.self, MenubarComponent.self, PickComponent.self, CalendarComponent.self, RemindersComponent.self,
        ContactsComponent.self, AppsComponent.self, MenusComponent.self, SpotlightComponent.self, DisplayComponent.self,
        MediaComponent.self, RecorderComponent.self, VolumesComponent.self, SecretsComponent.self, MCPComponent.self, AgentComponent.self, ShortcutsComponent.self, NetworkComponent.self, LinksComponent.self, MailComponent.self, ShareComponent.self, BrowserComponent.self, InputComponent.self, AXComponent.self, ImageComponent.self, PDFComponent.self, PointerComponent.self, KeysComponent.self, TelegramComponent.self, ComposioComponent.self, IMessageComponent.self,
    ]

    private static let byNamespace = Dictionary(uniqueKeysWithValues: all.map { ($0.namespace, $0) })

    /// The component a method belongs to, and the method's name inside it.
    static func component(for method: String) -> (any WebGizmoComponent.Type, String)? {
        guard let dot = method.firstIndex(of: "."), let component = byNamespace[String(method[..<dot])] else { return nil }
        return (component, String(method[method.index(after: dot)...]))
    }

    static var js: String { all.map { $0.js }.joined(separator: "\n") }
    static var docs: String { all.map { $0.docs }.joined(separator: "\n") }
}
