// MARK: - Sections

/// The three ways to power Gizmate, as offered on the onboarding finale. Used
/// to float the picked group to the top of the Providers page.
enum EngineSetupFocus: String, CaseIterable, Hashable {
    case local, subscription, apiKeys
}

/// A run of settings pages under one label in the settings sidebar. `nil`
/// title means "no heading, draw a divider before this group instead".
struct SettingsGroup: Identifiable {
    let title: String?
    let pages: [MainWindowSection]
    var id: String { title ?? "ungrouped" }
}

/// Sidebar destinations, on two levels.
///
/// `primary` is the root sidebar: the three places, one per question a person
/// actually has (see CLAUDE.md "Two kinds of tool, three places"). Every other
/// case is a settings page, reached by the Settings row at the bottom of the
/// root — pressing it swaps the whole sidebar for `settingsGroups`, with a
/// Back button where the brand mark was. There is no `.settings` case: the
/// row is a door, not a destination, and what it opens is whichever page was
/// visited last (`MainWindowNavigationState`).
///
/// Still one flat enum rather than `settings(SettingsPage)`: an associated
/// value would cost the `String` raw values, `CaseIterable`, and a nested
/// switch in `DetailRouter`, for no gain — the sidebar mode is the one-line
/// predicate `isSettingsPage`.
///
/// `home` is the front door, and its row says "Chat": the chat is what the
/// page is for, and the case keeps its raw value because a rename buys
/// nothing but a migration if the selection is ever persisted. `ring` is the
/// radial menu on its own; `edges` is what is on the screen borders.
///
/// Nothing restores the sidebar selection across launches today: it lives
/// only in `GizmateSettingsBridge.navigation`, an in-memory `@Published`
/// struct that starts every launch at `.home`, and nothing in Sources calls
/// `MainWindowSection(rawValue:)` — the window's autosave covers its frame,
/// not this. A rename is currently free. Raw values are still cheap to keep
/// stable, though, and worth not renaming gratuitously — if the selection is
/// ever persisted, that costs a migration only for whichever case moved.
enum MainWindowSection: String, CaseIterable, Identifiable, Hashable {
    // The three places.
    case home, ring, edges
    // Settings pages — Gizmate itself.
    case general, models, providers, agents, shortcuts
    // Settings pages — how it sounds.
    case style, languages, aboutYou, dictionary, snippets
    // Settings pages — what happened, and where to get help.
    case insights, help

    var id: String { rawValue }

    /// The root sidebar, in order. Home stays first: it is the front door.
    static let primary: [MainWindowSection] = [.home, .ring, .edges]

    /// The settings sidebar, in order. Grouping is data here rather than
    /// layout in the view so a test can check that every case is listed
    /// exactly once.
    static let settingsGroups: [SettingsGroup] = [
        SettingsGroup(title: "Gizmate", pages: [.general, .models, .providers, .agents, .shortcuts]),
        SettingsGroup(title: "Voice", pages: [.style, .languages, .aboutYou, .dictionary, .snippets]),
        SettingsGroup(title: nil, pages: [.insights, .help]),
    ]

    /// Which sidebar shows this section. Anything that is not one of the three
    /// places is a settings page.
    var isSettingsPage: Bool { !Self.primary.contains(self) }

    var title: String {
        switch self {
        case .home: return "Chat"
        case .ring: return "Ring"
        case .edges: return "Edges"
        case .general: return "General"
        case .models: return "Models"
        case .providers: return "Providers"
        // Not "Agents": the editor already calls one gizmo kind an Agent.
        case .agents: return "Coding agents"
        case .shortcuts: return "Shortcuts"
        case .style: return "Style"
        case .languages: return "Languages"
        case .aboutYou: return "About you"
        case .dictionary: return "Dictionary"
        case .snippets: return "Snippets"
        case .insights: return "Insights"
        case .help: return "Help"
        }
    }

    var symbol: String {
        switch self {
        case .home: return "bubble.left.and.bubble.right"
        case .ring: return "circle.grid.cross"
        case .edges: return "rectangle.lefthalf.inset.filled"
        case .general: return "slider.horizontal.3"
        case .models: return "cpu"
        case .providers: return "key"
        case .agents: return "terminal"
        case .shortcuts: return "keyboard"
        case .style: return "textformat"
        case .languages: return "globe"
        case .aboutYou: return "person"
        case .dictionary: return "character.book.closed"
        case .snippets: return "text.quote"
        case .insights: return "chart.bar"
        case .help: return "questionmark.circle"
        }
    }
}

// MARK: - Navigation state

/// Where the main window is, and the two things it remembers about where it
/// was. A value type on purpose: the rules for Back and for the Settings row
/// are testable without a bridge, a host, or a window.
///
/// - `lastPrimarySection` is where Back returns to. Someone who opened
///   Settings from Ring goes back to Ring, not to Home.
/// - `lastSettingsPage` is where the Settings row lands: General the first
///   time, then whichever page was open when the user left.
///
/// Both are in-memory only, like `section`. Nothing persists across launches.
struct MainWindowNavigationState: Equatable {
    private(set) var section: MainWindowSection = .home
    private(set) var lastPrimarySection: MainWindowSection = .home
    private(set) var lastSettingsPage: MainWindowSection = .general

    /// The one way `section` moves. A deep link straight to a settings page
    /// goes through here too, so Back works after it.
    mutating func select(_ section: MainWindowSection) {
        self.section = section
        if section.isSettingsPage {
            lastSettingsPage = section
        } else {
            lastPrimarySection = section
        }
    }

    /// The Settings row.
    mutating func openSettings() { select(lastSettingsPage) }

    /// The Back button.
    mutating func leaveSettings() { select(lastPrimarySection) }
}
