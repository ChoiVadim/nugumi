import SwiftUI
import GizmateToolAgentCore

/// The front door is one persistent conversation. Gizmo discovery, editing,
/// deletion and placement are model-visible library operations; Ring and Edges
/// remain visual surfaces for inspecting or manually adjusting the result.
struct HomeSection: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge

    var body: some View {
        HomeSectionContent(
            tools: bridge.tools,
            ringLayout: bridge.ringLayout,
            dock: bridge.dock,
            overrides: bridge.builtInOverrides
        )
    }
}

/// Internal because placement parity tests still exercise the renderer-facing
/// caches while the versioned workspace replaces their persistence piecemeal.
struct HomeSectionContent: View {
    @ObservedObject var tools: ToolsStore
    @ObservedObject var ringLayout: RingLayoutStore
    @ObservedObject var dock: DockStore
    @ObservedObject var overrides: BuiltInOverridesStore
    @EnvironmentObject var bridge: GizmateSettingsBridge
    /// Where a built-in's bound key is read from for `location(for:storageID:)`
    /// — the real suite in production, a scratch one in a test that wants to
    /// pin a specific binding without touching every other test's
    /// `UserDefaults.standard`.
    var shortcutDefaults: UserDefaults = .standard

    var body: some View {
        DetailCard {
            Group {
                if let host = bridge.host,
                   let platform = host.gizmoPlatformService,
                   let ui = host.gizmoUIContext {
                    HomeChatPane(
                        tools: tools,
                        conversation: host.homeChat,
                        platform: platform,
                        ui: ui
                    )
                }
            }
            .overlay(alignment: .topTrailing) {
                if let host = bridge.host {
                    ChromeIconButton(
                        symbol: "square.and.pencil",
                        help: "Start a new chat"
                    ) {
                        Task { await host.homeChat.clear() }
                        host.gizmoUIContext?.attachments = []
                        host.gizmoUIContext?.mentions = []
                    }
                    .padding(10)
                }
            }
        }
    }

    /// Where `content` sits, out of every home a tool can have: a slot in the
    /// root ring, a slot in one of its sub-rings, an edge, a built-in's own
    /// global shortcut, or nowhere.
    ///
    /// The ring and `DockStore` never write to each other — `RingLayoutStore
    /// .assign` only vacates other slots in the *same* ring, and the only
    /// `dock.dock(` call site is `EdgesSection` — so a tool can genuinely sit
    /// on both at once, not "never both" the way an earlier version of this
    /// comment claimed. The ordinary way that happens is a `.surface` gizmo:
    /// `SurfaceRefresh` tells an unapproved one to "run it once from the
    /// ring", which needs a slot, for a gizmo whose entire point is the edge
    /// it draws rows on. When both are true for `.surface` content, the edge
    /// is checked first and wins — it is the answer that actually describes
    /// what the gizmo is for, where the ring slot is very possibly a leftover
    /// from approving it once. Everything else still checks the ring first,
    /// purely because it keeps the common case (a freshly-placed built-in)
    /// cheap, not because the two stores are mutually exclusive.
    ///
    /// A built-in with no ring slot and no edge still isn't `.nowhere`: every
    /// `RingActionID` with a `shortcutAction` always resolves a binding, saved
    /// or default — `GlobalShortcutStore.shortcut(for:)` never returns nil —
    /// so the key keeps running it regardless of ring or edge state.
    ///
    /// This is the one place that answers "is this tool reachable" for every
    /// kind of result, dockable or not — a `.clipboard` or `.notify` gizmo has
    /// no edge to ever sit on, so for one of those "reachable" collapses to
    /// "on a ring slot", and this function is what still gets that right.
    /// `.surface` is the only output kind it branches on, and only to prefer
    /// the edge when both homes are true; every other kind falls through the
    /// same ring/edge/shortcut/nowhere checks with no special-casing at all.
    func location(for content: RingSlotContent, storageID: String) -> HomeLocation {
        if case .tool(let id) = content,
           let tool = tools.tool(id: id), tool.output == .surface,
           let edge = dock.edge(of: storageID) {
            return .edge(edge)
        }
        if ringLayout.layout.slots.contains(content) {
            return .ring(folder: nil)
        }
        if let folder = ringLayout.folders.first(where: { $0.layout.slots.contains(content) }) {
            return .ring(folder: folder.name)
        }
        if let edge = dock.edge(of: storageID) {
            return .edge(edge)
        }
        if case .builtIn(let action) = content, let shortcutAction = action.shortcutAction {
            return .shortcut(GlobalShortcutStore.shortcut(for: shortcutAction, defaults: shortcutDefaults))
        }
        // A gizmo's binding, unlike a built-in's, exists only when the user
        // recorded one — but when it does, the key runs the tool from anywhere
        // and "Nowhere" would be a lie.
        if case .tool(let id) = content,
           let bound = ToolShortcutStore.shortcut(for: id, defaults: shortcutDefaults) {
            return .shortcut(bound)
        }
        return .nowhere
    }
}

// MARK: - Placement parity

enum HomeLocation {
    case ring(folder: String?)
    case edge(DockEdge)
    /// A tool with no ring slot or edge that still runs from a key: a built-in
    /// through the binding `GlobalShortcutStore` always resolves, or a gizmo
    /// through the one the user recorded in `ToolShortcutStore`.
    case shortcut(GlobalShortcut)
    /// Saved but unreachable from anywhere a user would think to look — not a
    /// warning, just the plain truth about a tool nothing points at yet.
    case nowhere

    /// A **value**, not a sentence. These used to read "In the ring." / "On the
    /// Right edge." / "Lives nowhere yet.", and with ten built-ins nearly all of
    /// them on the ring, the trailing column printed the same sentence eight
    /// times over. A repeated default drowns the exception it sits next to: the
    /// two rows that genuinely differed had to be *found* inside the repetition
    /// rather than standing out from it. Short tokens make the column scannable
    /// — the eye reads the shape of "Ring" against "⌃⌥Z" without parsing prose —
    /// and the crumb separator is the one the folder hub already uses for a path.
    var label: String {
        switch self {
        case .ring(let folder):
            guard let folder else { return "Ring" }
            return "Ring \u{203A} \(folder)"
        case .edge(let edge):
            return "\(edge.displayName) edge"
        case .shortcut(let shortcut):
            return shortcut.displayString
        case .nowhere:
            return "Nowhere"
        }
    }

    /// Whether this row's location gets a shape rather than a shade — DESIGN.md
    /// §11's rule, applied to the one state on this screen that is worth
    /// noticing. It is still not a warning (§11: "just the plain truth about a
    /// tool nothing points at yet"), so it takes no `danger` tint; a capsule is
    /// present or absent, which is what a tertiary grey sentence among nine
    /// other tertiary grey values could never be.
    var needsAttention: Bool {
        if case .nowhere = self { return true }
        return false
    }
}
