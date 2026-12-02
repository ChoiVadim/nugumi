import SwiftUI

// MARK: - Settings pages
//
// One page per sidebar row. Each is a `DetailContainer` around a body that
// used to be a tab under a single "Settings" entry; the bodies are unchanged,
// only the chrome around them is.

/// How Gizmate shows up while you work.
struct GeneralPage: View {
    var body: some View {
        DetailContainer("General", subtitle: "How Gizmate shows up while you work.") {
            GeneralTab()
        }
    }
}

/// Which model does the thinking, per scope.
struct ModelsPage: View {
    var body: some View {
        DetailContainer("Models", subtitle: "Which model does the thinking - and how hard.") {
            ModelsTab()
        }
    }
}

/// Where the models come from. Every programmatic "set up a provider" jump
/// lands here — see `presentEngineSetup()`.
struct ProvidersPage: View {
    var body: some View {
        DetailContainer("Providers", subtitle: "Where those models come from. Stored locally on this Mac.") {
            ProvidersTab()
        }
    }
}

/// App-level hotkeys. The reset disc belongs to this page alone, which is why
/// it is not part of the shared page chrome.
struct ShortcutsPage: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge

    var body: some View {
        DetailContainer(
            "Shortcuts",
            subtitle: "Global hotkeys that work from any app.",
            accessory: ResetDiscButton(accessibilityTitle: "Reset shortcuts to defaults") {
                bridge.perform(.resetShortcuts)
            }
        ) {
            ShortcutsTab()
        }
    }
}

// MARK: - Shortcuts

struct ShortcutsTab: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge
    @ObservedObject private var library = WebGizmos.shared

    /// The app's own keys: the ring, the writing language, invisibility.
    private var appActions: [GlobalShortcutAction] {
        GlobalShortcutAction.allCases.filter { $0.group == .app }
    }

    /// Every gizmo, by name. A shipped one that had a key as a built-in keeps it.
    private var gizmos: [WebGizmo] { library.gizmos.values.sorted { $0.name < $1.name } }

    var body: some View {
        let _ = library.revision
        SubCard {
            VStack(spacing: 18) {
                ForEach(Array(appActions.enumerated()), id: \.element) { index, action in
                    if index > 0 { Divider().background(FlowTheme.hairline) }
                    actionRow(action, title: action.menuTitle)
                }
            }
        }
        SubCard {
            VStack(spacing: 18) {
                ForEach(Array(gizmos.enumerated()), id: \.element.id) { index, gizmo in
                    if index > 0 { Divider().background(FlowTheme.hairline) }
                    if let action = GlobalShortcutAction.forGizmo(gizmo.id) {
                        actionRow(action, title: gizmo.name)
                    } else {
                        gizmoRow(gizmo)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func actionRow(_ action: GlobalShortcutAction, title: String) -> some View {
        SettingRow(title) {
            HStack(spacing: 8) {
                KeyCap(text: bridge.settings.shortcut(for: action).displayString)
                SecondaryButton(title: "Change") { bridge.perform(.recordShortcut(action)) }
                    .padding(.leading, 4)
            }
        }
    }

    @ViewBuilder
    private func gizmoRow(_ gizmo: WebGizmo) -> some View {
        SettingRow(gizmo.name) {
            HStack(spacing: 8) {
                if let key = bridge.settings.gizmoShortcuts[gizmo.id] {
                    KeyCap(text: key.displayString)
                    SecondaryButton(title: "Clear") { bridge.perform(.clearGizmoShortcut(gizmo.id)) }
                } else {
                    Text("None").font(.system(size: 12)).foregroundStyle(FlowTheme.inkTertiary)
                }
                SecondaryButton(title: "Set") { bridge.perform(.recordGizmoShortcut(gizmo.id)) }
                    .padding(.leading, 4)
            }
        }
    }
}

// MARK: - General behaviour

struct GeneralTab: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge

    var body: some View {
        Group {
            SubCard {
                VStack(spacing: 18) {
                    SettingRow("Show button on selection",
                               subtitle: "Off means the ring only opens from the shortcut.") {
                        Toggle("", isOn: Binding(
                            get: { bridge.settings.selectionDisplayMode == .floatingBar },
                            set: { bridge.perform(.setSelectionDisplayMode($0 ? .floatingBar : .off)) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(FlowTheme.accent)
                    }
                }
            }

            SubCard {
                VStack(spacing: 18) {
                    SettingRow("Launch at login",
                               subtitle: "Start Gizmate automatically when you log in to your Mac.") {
                        Toggle("", isOn: bridge.binding(\.launchAtLogin) { .setLaunchAtLogin($0) })
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(FlowTheme.accent)
                    }
                    Divider().background(FlowTheme.hairline)
                    SettingRow("Invisibility mode",
                               subtitle: "Hide Gizmate's windows from screen recording and screenshots.") {
                        Toggle("", isOn: Binding(
                            get: { bridge.settings.invisibilityEnabled },
                            set: { _ in bridge.perform(.toggleInvisibility) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .tint(FlowTheme.accent)
                    }
                    Divider().background(FlowTheme.hairline)
                    SettingRow("Let gizmos read my notes",
                               subtitle: "Gizmos that ask for notes get all of them. Off means none of them do, and neither does Ask.") {
                        Toggle("", isOn: bridge.binding(\.notesAccessEnabled) { .setNotesAccess($0) })
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(FlowTheme.accent)
                    }
                    Divider().background(FlowTheme.hairline)
                    SettingRow("Speak with OpenAI's voice",
                               subtitle: "Off reads results aloud with a macOS voice in the text's own language. On uses OpenAI's voice and needs an OpenAI key.") {
                        Toggle("", isOn: bridge.binding(\.speechUsesOpenAI) { .setSpeechUsesOpenAI($0) })
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .tint(FlowTheme.accent)
                    }
                }
            }
        }
    }

    // No folder-hub card here. It lived on this page only while there was
    // nowhere else to put it — the hub has no `RingActionID`, so it never
    // reached `BuiltInEditor`'s Panel section the way Note, Explain, Reply and
    // Summarize do. Edges owns its placement; the folder list itself lives
    // back in the hub's own panel, beside the folders it shows, and a
    // settings card whose whole content is "go to Edges" is a stop on the way
    // to somewhere rather than a setting. See DESIGN.md §11.
}
