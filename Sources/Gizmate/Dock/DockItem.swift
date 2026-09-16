import AppKit
import SwiftUI
import GizmateToolAgentCore

/// One thing a dock can hold.
///
/// A struct with a closure rather than a protocol: `NSView` is the only thing a
/// dock ever needs from its contents, and a protocol with one conformer is a
/// shape waiting for a second. A built-in's surface, a gizmo's run card, and in
/// time a gizmo's own rendered output all arrive through `makeView`, and the
/// dock cannot tell them apart.
struct DockItem {
    /// `ToolRef.storageID` — stable across launches, and what `DockStore` keys on.
    let id: String
    let title: String
    /// The same icon type the ring draws, not an SF Symbol name: five built-ins
    /// wear bundled Phosphor art, and inventing SF Symbol stand-ins for them
    /// would put a different glyph in the dock than on the ring button.
    let icon: RingIconKind
    /// How tall a top dock should be for this resident, asked at the width its
    /// content will get; `nil` takes the dock's default. Only the folder hub
    /// answers: its cards are squares as wide as their column, so "show two
    /// rows" is a height nobody but the hub can work out, and only once the
    /// width is known. A side dock never asks — it runs as tall as the screen
    /// allows, and two rows of cards on a 580pt edge would be a shelf with
    /// its bottom half missing.
    var preferredTopHeight: ((_ contentWidth: CGFloat) -> CGFloat)? = nil
    /// The one value the tab shows under its icon while the panel is closed,
    /// read live from the app's state. Only a gizmo whose manifest binds
    /// `badge` has one; the shipped residents show none.
    var badge: DockBadge? = nil
    let makeView: () -> NSView

    /// Across the strip: the tab's own 34pt, or its badge with a gutter
    /// either side when the badge is wider, read off state now.
    var tabBreadth: CGFloat {
        DockGeometry.tabBreadth(badgeWidth: badge?.read().map(GizmoTabBadge.width(of:)))
    }
}

/// A tab's value, read from an app's state each time the tab draws, and the
/// store the tab observes so it redraws when that state changes.
struct DockBadge {
    let states: GizmoStateStore
    let read: () -> String?
    /// Bound to the key a timer view counts down to, the badge is the time
    /// left, and redraws each second rather than only with state.
    var countsDown = false
}

/// What an edge tab shows of a state value (DESIGN.md §21): a string as
/// written, a number short, up to twelve characters and then an ellipsis,
/// the tab growing to hold it. tester1 round 15, request 3: a weather
/// resident on the top edge showed a tab called Weather until it was
/// opened, and the person wanted the temperature. Round 18, request 4: a
/// word of the day on the right edge showed its first five characters,
/// the most a 34pt tab held, so "ephemeral" read "ephem".
enum GizmoTabBadge {
    static let maximumCharacters = 12
    static let ellipsis = "…"

    static func text(from value: GizmoValueV2?) -> String? {
        face(of: value).map { $0.count > maximumCharacters ? String($0.prefix(maximumCharacters)) + ellipsis : $0 }
    }

    /// The whole value as a tab would word it, before the cut: what the
    /// staging warning measures.
    static func face(of value: GizmoValueV2?) -> String? {
        guard let value else { return nil }
        let text: String
        if let string = value.stringValue { text = string.trimmingCharacters(in: .whitespacesAndNewlines) }
        else if let number = value.numberValue, number.isFinite { text = short(number) }
        else if let flag = value.boolValue { text = flag ? "on" : "off" }
        else { return nil }
        return text.isEmpty ? nil : text
    }

    /// The time left to an instant, as a tab shows a countdown: m:ss, or
    /// h:mm:ss from an hour, whole seconds rounded up so it reads 0:00 at
    /// the end and not a second early.
    static func countdown(to instant: Double, at now: Double = Date().timeIntervalSince1970) -> String {
        let seconds = Int(KitTimer.remaining(at: now, until: instant).rounded(.up))
        let hours = seconds / 3600, minutes = seconds / 60 % 60, rest = seconds % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }

    /// The badge's face on the tab: the Micro level, 11pt semibold with
    /// monospaced digits (§3).
    static let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold)

    /// How wide `text` draws in that face, so the tab and the strip can
    /// make room for it.
    static func width(of text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }

    /// 12 stays 12, 12.34 is 12.3, 12345 stays, 123456 is 123k, 1.2M above.
    private static func short(_ number: Double) -> String {
        let magnitude = abs(number)
        if magnitude >= 1_000_000 { return trimmed(number / 1_000_000, 1) + "M" }
        if magnitude >= 100_000 { return trimmed(number / 1_000, 0) + "k" }
        if number == number.rounded() { return String(Int(number)) }
        return trimmed(number, 1)
    }

    private static func trimmed(_ number: Double, _ decimals: Int) -> String {
        let text = String(format: "%.\(decimals)f", number)
        return decimals == 0 ? text : text.replacingOccurrences(of: #"\.?0+$"#, with: "", options: .regularExpression)
    }
}

/// Everything dockable: the shipped actions, then every usable gizmo.
///
/// Built against `SettingsHost` rather than `GizmateSettingsBridge` — the bridge
/// belongs to `MainWindowController` and dies with the main window, while a dock
/// has to work when no window is open at all.
@MainActor
enum DockCatalog {
    /// Built-ins whose surface can already be placed on an edge.
    ///
    /// A screen edge is an alternative *panel*, not a second Ring: the choice
    /// only means something for a tool that shows something. Today that is Note
    /// alone, because the notes list is the one surface that already exists as a
    /// view — Ask, Live and the result panel still create their own windows, so
    /// there is nothing to hand a dock.
    ///
    /// Live is still missing: it builds its own window, so there is nothing to
    /// hand a dock yet. Rewrite and Dictate never join — they write into the app
    /// you were in and show no panel at all.
    /// See `docs/superpowers/specs/2026-08-03-one-tool-model-design.md`, phase 3.
    static let dockableBuiltIns: [RingActionID] = [.saveNote, .ask, .explain, .reply, .summarize]

    /// Only ring actions whose surface can sit on an edge *waiting*. A result
    /// panel is not one: it exists after a run, and until then there is
    /// nothing to show, so it must not put a tab there implying otherwise.
    /// `gizmos(host:)` below applies the same rule to user-built tools — a
    /// `.surface` gizmo is resident for the same reason Note is: both have
    /// something to draw before any run starts. The folder hub is resident
    /// for that same reason again, but it is not a ring action at all, so it
    /// cannot live in this array — `builtIns(host:)` appends it directly.
    ///
    /// Ask joined once its chat became a view rather than a window. It passes
    /// the same test Note does and for the same reason: `AskGizmateHistoryStore`
    /// already holds the conversation, so the tab has a transcript to draw
    /// before anything runs. The capsule at the cursor is the same conversation
    /// with the transcript not shown.
    static let residentBuiltIns: [RingActionID] = [.saveNote, .ask]

    /// Which gizmo outputs `gizmos(host:)` is willing to list. `.surface` is
    /// the only member today, for the same reason `residentBuiltIns` above is
    /// just Note — but this is its own named set, not an inline filter,
    /// because `PanelPlacement.outputsWithPlacementControl` has to be
    /// checked against it: an output added here without a matching entry
    /// there is a gizmo the dock will list and no control can ever dock.
    static let dockableGizmoOutputs: Set<ToolOutput> = [.surface]

    /// Note's surface, every ring action in `residentBuiltIns`, and the
    /// folder hub. The folder hub is the odd one out: a folder listing needs
    /// no run to exist, so unlike every ring action it is not something a
    /// user opts into — it has no `RingActionID` behind it (see
    /// `ToolRef.folderHub`) and so no entry in `dockableBuiltIns`. That is a
    /// missing identity, not a missing place to choose its edge: every
    /// resident's placement is written from `EdgesSection` now, keyed by
    /// `EdgesSection.residentWithoutARingSlot` for this one — see
    /// `DESIGN.md` §11.
    ///
    /// This catalog only ever answers "does this resident have an edge" — a
    /// built-in that isn't in `residentBuiltIns` at all, or a gizmo whose
    /// output isn't in `dockableGizmoOutputs`, simply never appears here,
    /// which says nothing about whether it has a ring slot instead. A ring
    /// slot needs no dock entry to work, so this file has no way to ask that
    /// question and never tries to. `HomeSectionContent.location` is where
    /// the two answers — an edge from this catalog, a slot from
    /// `RingLayoutStore` — combine into the one thing a person actually
    /// needs: where does this thing live, full stop, or does it live nowhere
    /// at all. See `DESIGN.md` §11.
    static func builtIns(host: any SettingsHost) -> [DockItem] {
        let overrides = host.builtInOverrides
        let installed = (host.gizmoPlatformService?.packages.packages ?? [])
            .filter { isBuiltInAlias($0.manifest.id) }
        let installedIDs = Set(installed.map { placementID(for: $0.manifest) })
        let ringResidents = residentBuiltIns
            .filter { !installedIDs.contains(ToolRef.builtIn($0).storageID) }
            .map { action in
                DockItem(
                    id: ToolRef.builtIn(action).storageID,
                    title: overrides.displayName(for: action),
                    icon: overrides.icon(for: action)
                ) { [weak host] in
                    hosted(surface(for: action, host: host))
                }
            }
        let folderHub = installedIDs.contains(ToolRef.folderHub.storageID) ? [] : [folderHubItem(host: host)]
        let replacements = installed.filter { $0.manifest.experience == .app }
            .map { nativeItem(manifest: $0.manifest, host: host) }
        return ringResidents + folderHub + replacements
    }

    private static func folderHubItem(host: any SettingsHost) -> DockItem {
        DockItem(
            id: ToolRef.folderHub.storageID,
            title: "Folder hub",
            icon: .symbol("folder"),
            preferredTopHeight: FolderHubView.preferredTopHeight(forWidth:)
        ) { [weak host] in
            guard let host else { return NSView() }
            return hosted(AnyView(FolderHubView(store: host.folderHub)))
        }
    }

    /// Every usable `.surface` gizmo. A surface is the one result that exists
    /// while nothing is running — its script already printed rows the last
    /// time it ran, and the dock can draw those before it ever calls the
    /// script again (`SurfaceHostView`). Every other result — `.panel`,
    /// `.clipboard`, `.notes`, and the rest — is still something you summon:
    /// there is nothing to show until a run finishes, so a tab for one of
    /// those on an edge would either sit empty or imply a run that never
    /// happened. A run button on an edge is a second launcher, which is what
    /// this replaced.
    static func gizmos(host: any SettingsHost) -> [DockItem] {
        let packages = host.gizmoPlatformService?.packages.packages ?? []
        let installedIDs = Set(packages.map { placementID(for: $0.manifest) })
        let legacy = host.tools.usableTools()
            .filter { dockableGizmoOutputs.contains($0.output) && !installedIDs.contains(ToolRef.generated($0.id).storageID) }
            .map { tool in
                DockItem(id: ToolRef.generated(tool.id).storageID, title: tool.name,
                         icon: .symbol(tool.resolvedSymbolName)) { [weak host] in
                    guard let host else { return NSView() }
                    return hosted(AnyView(SurfaceHostView(tool: tool, host: host)))
                }
            }
        let native = packages
            .filter { $0.manifest.experience == .app && !isBuiltInAlias($0.manifest.id) }
            .map { nativeItem(manifest: $0.manifest, host: host) }
        // An unavailable gizmo keeps its tab, and the tab is the reason
        // (tester1 F39): a tab that vanished was a placement lost in silence.
        let unavailable = (host.gizmoPlatformService?.packages.unavailable ?? []).map { stranded in
            DockItem(id: GizmoPresentation.placementRef(stranded.id).storageID, title: stranded.name, icon: .symbol("nosign")) {
                hosted(AnyView(KitEmptyState(text: "\(stranded.name) is unavailable.", detail: stranded.reason)))
            }
        }
        return legacy + native + unavailable
    }

    /// An edited built-in keeps the placement its original Ring action uses.
    /// New user package IDs receive the same UUID projection as the Ring.
    private static func placementID(for manifest: GizmoManifestV2) -> String {
        GizmoPresentation.placementRef(manifest.id).storageID
    }

    private static func isBuiltInAlias(_ id: String) -> Bool {
        GizmoPresentation.legacyPlacementRef(id) != nil
    }

    private static func nativeItem(manifest: GizmoManifestV2, host: any SettingsHost) -> DockItem {
        DockItem(id: placementID(for: manifest), title: manifest.name,
                 icon: .symbol(manifest.icon ?? "sparkles"),
                 badge: badge(for: manifest, platform: host.gizmoPlatformService)) { [weak host] in
            guard let platform = host?.gizmoPlatformService, let ui = host?.gizmoUIContext else { return NSView() }
            return hosted(AnyView(GizmoSurfaceView(platform: platform, manifest: manifest, ui: ui)))
        }
    }

    /// The tab's value: the manifest's badge binding read off the installed
    /// instance's state, the same instance the edge shows and state_read
    /// answers with. Bound to the key a timer view counts down to, it is
    /// the time left (DESIGN.md §21).
    static func badge(for manifest: GizmoManifestV2, platform: GizmoPlatform?) -> DockBadge? {
        guard let binding = manifest.badge, let platform else { return nil }
        let instanceID = GizmoPlatform.installedInstanceID(gizmoID: manifest.id)
        let states = platform.states
        let countsDown = GizmoComponentCatalog.countdownBinding(manifest)?.path == binding.path
        return DockBadge(states: states, read: {
            guard let state = try? states.state(instanceID: instanceID, definition: manifest.state) else { return nil }
            let value = GizmoValuePath.read(state.value, path: binding.path)
            if countsDown, let instant = KitTimer.instant(from: value) { return GizmoTabBadge.countdown(to: instant) }
            return GizmoTabBadge.text(from: value)
        }, countsDown: countsDown)
    }

    static func all(host: any SettingsHost) -> [DockItem] {
        builtIns(host: host) + gizmos(host: host)
    }

    static func item(id: String, host: any SettingsHost) -> DockItem? {
        all(host: host).first { $0.id == id }
    }

    static func knownIDs(host: any SettingsHost) -> Set<String> {
        Set(all(host: host).map(\.id))
    }

    /// Everything a placement may name — resident surfaces *and* the tools whose
    /// result panel can open on an edge. `prune` keys off this, not `knownIDs`:
    /// a docked Explain has no waiting tab, and dropping its placement for that
    /// reason would silently undo the user's choice.
    static func placeableIDs(host: any SettingsHost) -> Set<String> {
        knownIDs(host: host)
            .union(dockableBuiltIns.map { ToolRef.builtIn($0).storageID })
            .union(host.tools.usableTools().map { ToolRef.generated($0.id).storageID })
            .union((host.gizmoPlatformService?.packages.packages ?? []).map { placementID(for: $0.manifest) })
    }

    // MARK: - Surfaces

    /// Note's surface is the notes list — which is what "keep this" is *for*.
    /// Nothing else is in `dockableBuiltIns` yet, so nothing else reaches here.
    private static func surface(for action: RingActionID, host: (any SettingsHost)?) -> AnyView {
        guard let host else { return AnyView(EmptyView()) }
        switch action {
        case .saveNote: return AnyView(DockNotesView(notes: host.notes))
        case .ask: return AnyView(AskChatView(conversation: host.askConversation))
        // Nothing else is in `residentBuiltIns`, so nothing else reaches here.
        default: return AnyView(EmptyView())
        }
    }

    private static func hosted(_ view: AnyView) -> NSView {
        let hosting = FirstMouseHostingView(rootView: view)
        hosting.translatesAutoresizingMaskIntoConstraints = false
        return hosting
    }
}
