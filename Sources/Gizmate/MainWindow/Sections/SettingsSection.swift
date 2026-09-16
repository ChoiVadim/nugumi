import SwiftUI

// MARK: - Settings

/// How Gizmate behaves while you work, the hotkeys that reach it, and the engine
/// behind it. All answer "how is this thing set up", so they share one sidebar
/// entry.
struct SettingsSection: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge

    var body: some View {
        DetailContainer(
            "Settings",
            subtitle: subtitle,
            pinned: FlowTabBar(
                tabs: ["General", "Models", "Providers", "Shortcuts"],
                selection: $bridge.settingsTab
            ),
            accessory: bridge.settingsTab == 3
                ? AnyView(ResetDiscButton(accessibilityTitle: "Reset shortcuts to defaults") { bridge.perform(.resetShortcuts) })
                : nil
        ) {
            switch bridge.settingsTab {
            case 0: GeneralTab()
            case 1: ModelsTab()
            case 2: ProvidersTab()
            default: ShortcutsTab()
            }
        }
    }

    private var subtitle: String {
        switch bridge.settingsTab {
        case 0: return "How Gizmate shows up while you work."
        case 1: return "Which model does the thinking - and how hard."
        case 2: return "Where those models come from. Stored locally on this Mac."
        default: return "Global hotkeys that work from any app."
        }
    }
}
