# Two-Level Sidebar Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The main window's sidebar shows Home / Ring / Edges / Settings; Settings swaps the sidebar for a grouped list of every settings page behind a Back button; the Notes page is gone and its tag editor lives in the edge panel.

**Architecture:** `MainWindowSection` stays one flat enum but its cases become the three places plus eleven settings pages; `isSettingsPage` decides which sidebar renders. Navigation state moves into a pure `MainWindowNavigationState` struct on the bridge (testable without a host). Each former tab becomes a page wrapping the body struct that already exists. `NotesGrid` and `TagEditorRow` move out of the deleted page into files the dock owns.

**Tech Stack:** Swift 5 / SwiftUI, SwiftPM, XCTest. macOS 14 target.

**Spec:** `docs/superpowers/specs/2026-09-16-two-level-sidebar-design.md`

## Global Constraints

- Sidebar width stays `212`; header slot stays `34pt`; `NavItem` row styling, `DetailCardMetrics`, and sidebar insets are unchanged.
- No navigation state is persisted. All of it is in-memory on `GizmateSettingsBridge`.
- `presentMainWindow(section:)` keeps its signature.
- Every commit builds: `swift build` green, `swift test --filter MainWindowNavigationTests` green.
- Stage by path only. Never `git add -A`. Check `git status` before staging — the user may have WIP in the tree.
- Commit messages end with `Co-Authored-By: Claude Opus 5 <noreply@anthropic.com>`.
- Code motion is code motion: when a struct moves files, its body is copied verbatim, only `private` → `internal` where a use now crosses files.
- File rewrites through Bash heredocs or Python are fine; `Edit` is fine. Do not leave the old and the new version of a struct both compiled.

---

## File map

| File                                                              | Change                                                                                                                        |
| ----------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| `Sources/Gizmate/MainWindow/Sections/SettingsPages.swift`         | **Create.** `GeneralPage`, `ModelsPage`, `ProvidersPage`, `ShortcutsPage`; `GeneralTab`, `ShortcutsTab` moved here            |
| `Sources/Gizmate/MainWindow/Sections/VoicePages.swift`            | **Create.** `StylePage`, `LanguagesPage`, `AboutYouPage`, `DictionaryPage`, `SnippetsPage`; `StyleTab` moved here             |
| `Sources/Gizmate/MainWindow/Sections/SettingsSection.swift`       | **Delete** (`AboutYouTab` moves to `VoicePages.swift` first)                                                                  |
| `Sources/Gizmate/MainWindow/Sections/VoiceSection.swift`          | **Delete**                                                                                                                    |
| `Sources/Gizmate/MainWindow/Core/MainWindowNavigation.swift`      | **Rewrite.** New cases, `SettingsGroup`, `settingsGroups`, `isSettingsPage`, `MainWindowNavigationState`                      |
| `Sources/Gizmate/MainWindow/Core/GizmateSettingsBridge.swift`     | `section` → computed over `@Published var navigation`; `settingsTab`/`voiceTab` removed; `openSettings()` / `leaveSettings()` |
| `Sources/Gizmate/MainWindow/Sections/DetailRouter.swift`          | One case per page                                                                                                             |
| `Sources/Gizmate/MainWindow/Core/MainWindowSidebar.swift`         | Two-mode body, `NavRow`, group labels, back header                                                                            |
| `Sources/Gizmate/App/GizmateApp+HotKeysMenus.swift`               | `presentEngineSetup()` → `.providers`                                                                                         |
| `Sources/Gizmate/App/GizmateApp+Settings.swift`                   | post-sign-in jump → `.models`                                                                                                 |
| `Tests/GizmateTests/MainWindowNavigationTests.swift`              | **Rewrite**                                                                                                                   |
| `Sources/Gizmate/MainWindow/Sections/NotesSection.swift`          | **Delete** after its pieces move                                                                                              |
| `Sources/Gizmate/MainWindow/NotesGrid.swift`                      | **Create** by moving `NotesGrid`, `NoteReorderPayload`, `NoteReorderDrop`, `NoteCard`                                         |
| `Sources/Gizmate/Dock/DockNotesTagEditor.swift`                   | **Create** by moving `TagEditorRow`                                                                                           |
| `Sources/Gizmate/Dock/DockNotesView.swift`                        | `+` tag chip, double-click rename, editor row                                                                                 |
| `Sources/Gizmate/MainWindow/Sections/SharedSectionControls.swift` | Delete `FlowTabBar`                                                                                                           |
| `Sources/Gizmate/MainWindow/Core/MainWindowComponents.swift`      | Delete the two `pinned:` initialisers and `pinned` property of `DetailContainer`                                              |
| `CLAUDE.md`, `DESIGN.md`                                          | Sidebar table + persistence paragraph; §4 note                                                                                |

---

### Task 1: Settings and Voice pages (additive)

Every former tab becomes its own page view. Nothing routes to them yet; `SettingsSection` and `VoiceSection` keep working and keep compiling because the tab bodies they reference become `internal` in their new files.

**Files:**

- Create: `Sources/Gizmate/MainWindow/Sections/SettingsPages.swift`
- Create: `Sources/Gizmate/MainWindow/Sections/VoicePages.swift`
- Modify: `Sources/Gizmate/MainWindow/Sections/SettingsSection.swift` (remove `GeneralTab`, `ShortcutsTab`, `AboutYouTab`; keep `SettingsSection`)
- Modify: `Sources/Gizmate/MainWindow/Sections/VoiceSection.swift` (remove `StyleTab`; keep `VoiceSection`)

**Interfaces:**

- Consumes: `DetailContainer(_:subtitle:content:)`, `DetailContainer(_:subtitle:accessory:content:)`, `ResetDiscButton`, `GeneralTab`, `ModelsTab`, `ProvidersTab`, `ShortcutsTab`, `StyleTab`, `LanguagesTab`, `AboutYouTab`, `SnippetsList(store:kind:isAddingNew:)`, `bridge.perform(.resetShortcuts)`.
- Produces: `struct GeneralPage: View`, `ModelsPage`, `ProvidersPage`, `ShortcutsPage`, `StylePage`, `LanguagesPage`, `AboutYouPage`, `DictionaryPage`, `SnippetsPage` — all `internal`, all `@EnvironmentObject var bridge: GizmateSettingsBridge`, no init parameters.

- [ ] **Step 1: Create `SettingsPages.swift`**

Move `GeneralTab` and `ShortcutsTab` out of `SettingsSection.swift` verbatim (drop their `private`), and add the four page wrappers above them:

```swift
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
    // ... verbatim body from SettingsSection.swift, `private` removed ...
}

// MARK: - General behaviour

struct GeneralTab: View {
    // ... verbatim body from SettingsSection.swift, `private` removed,
    // including the "No folder-hub card here" comment ...
}
```

Copy the bodies exactly as they are in `SettingsSection.swift` today (`ShortcutsTab` lines 42–77, `GeneralTab` lines 79–141, `AboutYouTab` lines 143–225). Do not retype them.

- [ ] **Step 2: Create `VoicePages.swift`**

Move `StyleTab` out of `VoiceSection.swift` verbatim (drop `private`) and `AboutYouTab` out of `SettingsSection.swift` verbatim (it is already `internal`), and add the five page wrappers:

```swift
import SwiftUI

// MARK: - Voice pages
//
// How Gizmate sounds: register, languages, background about you, and the
// words it reuses. One page per sidebar row; the bodies are the tabs these
// pages replaced, unchanged.

struct StylePage: View {
    var body: some View {
        DetailContainer("Style", subtitle: "How Gizmate sounds when it writes for you.") {
            StyleTab()
        }
    }
}

struct LanguagesPage: View {
    var body: some View {
        DetailContainer("Languages", subtitle: "The languages Gizmate reads into and writes in.") {
            LanguagesTab()
        }
    }
}

struct AboutYouPage: View {
    var body: some View {
        DetailContainer("About you", subtitle: "A few lines about you that every answer is written with.") {
            AboutYouTab()
        }
    }
}

/// Words and names kept exactly as written. `isAddingNew` is owned by the page
/// because the "Add" disc that flips it lives in the page header, not in the
/// list. Leaving the page tears the view down, which abandons a half-written
/// entry the same way switching tabs used to.
struct DictionaryPage: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge
    @State private var isAddingNew = false

    var body: some View {
        DetailContainer(
            "Dictionary",
            subtitle: "Words and names Gizmate keeps exactly as written.",
            accessory: ResetDiscButton(symbol: "plus", label: "Add word", accessibilityTitle: "Add word") {
                isAddingNew = true
            }
        ) {
            SnippetsList(store: bridge.snippets, kind: .dictionaryTerm, isAddingNew: $isAddingNew)
        }
    }
}

/// Short phrases expanded before rewriting. Same shape as `DictionaryPage`
/// over the other `SnippetKind`.
struct SnippetsPage: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge
    @State private var isAddingNew = false

    var body: some View {
        DetailContainer(
            "Snippets",
            subtitle: "Short phrases Gizmate expands before rewriting.",
            accessory: ResetDiscButton(symbol: "plus", label: "Add snippet", accessibilityTitle: "Add snippet") {
                isAddingNew = true
            }
        ) {
            SnippetsList(store: bridge.snippets, kind: .snippet, isAddingNew: $isAddingNew)
        }
    }
}

// MARK: - Style

struct StyleTab: View {
    // ... verbatim body from VoiceSection.swift, `private` removed ...
}

// MARK: - About you

/// Free-text background about the user, appended to every prompt so answers
/// pick the meaning most relevant to them (e.g. "RLS" → Row-Level Security for
/// a developer). Written straight to UserDefaults — prompts read it at request
/// time, so no bridge state is involved.
struct AboutYouTab: View {
    // ... verbatim body from SettingsSection.swift ...
}
```

- [ ] **Step 3: Trim `SettingsSection.swift` and `VoiceSection.swift`**

`SettingsSection.swift` keeps only `SettingsSection` (lines 1–40). `VoiceSection.swift` keeps only `VoiceSection` (lines 1–66). Both still compile: they reference `GeneralTab`, `ShortcutsTab`, `AboutYouTab`, `StyleTab`, which are now `internal` elsewhere.

Also update the doc comment on `SnippetsList` in `VoiceLibraryTabs.swift` — it says `isAddingNew` "is owned by `VoiceSection`". Change that sentence to: `` `isAddingNew` is owned by the page (`DictionaryPage` / `SnippetsPage`) because the "Add" disc that flips it lives in the page header. ``

- [ ] **Step 4: Build**

Run: `swift build 2>&1 | tail -5`
Expected: `Compiling` … `Build complete!` with no errors. If `GeneralTab`/`ShortcutsTab`/`StyleTab` are reported as duplicate declarations, the old copies were not removed from their section files.

- [ ] **Step 5: Commit**

```bash
git status --short
git add Sources/Gizmate/MainWindow/Sections/SettingsPages.swift \
        Sources/Gizmate/MainWindow/Sections/VoicePages.swift \
        Sources/Gizmate/MainWindow/Sections/SettingsSection.swift \
        Sources/Gizmate/MainWindow/Sections/VoiceSection.swift \
        Sources/Gizmate/MainWindow/Sections/VoiceLibraryTabs.swift
git diff --cached --stat
git commit -m "Give every settings and voice tab a page of its own

Additive: nothing routes to the pages yet. Tab bodies move to the page
files unchanged so the tabbed sections keep compiling until the sidebar
flips.

Co-Authored-By: Claude Opus 5 <noreply@anthropic.com>"
```

---

### Task 2: Navigation model, bridge, router, sidebar, deep links

The enum flip. Everything that names a removed case changes in this task, because the enum is exhaustive-switched and the build cannot be green in between.

**Files:**

- Rewrite: `Sources/Gizmate/MainWindow/Core/MainWindowNavigation.swift`
- Modify: `Sources/Gizmate/MainWindow/Core/GizmateSettingsBridge.swift:20-26`
- Rewrite: `Sources/Gizmate/MainWindow/Sections/DetailRouter.swift`
- Rewrite: `Sources/Gizmate/MainWindow/Core/MainWindowSidebar.swift`
- Modify: `Sources/Gizmate/App/GizmateApp+HotKeysMenus.swift:336-344`
- Modify: `Sources/Gizmate/App/GizmateApp+Settings.swift:355-360`
- Delete: `Sources/Gizmate/MainWindow/Sections/SettingsSection.swift`, `Sources/Gizmate/MainWindow/Sections/VoiceSection.swift`
- Rewrite: `Tests/GizmateTests/MainWindowNavigationTests.swift`

**Interfaces:**

- Consumes: the nine page views from Task 1; `InsightsSection`, `HelpSection`, `HomeSection`, `RingSection`, `EdgesSection` (existing).
- Produces:
  - `enum MainWindowSection: String, CaseIterable, Identifiable, Hashable` with cases `home, ring, edges, general, models, providers, shortcuts, style, languages, aboutYou, dictionary, snippets, insights, help`; `static let primary: [MainWindowSection]`; `static let settingsGroups: [SettingsGroup]`; `var isSettingsPage: Bool`; `var title: String`; `var symbol: String`.
  - `struct SettingsGroup: Identifiable { let title: String?; let pages: [MainWindowSection] }`.
  - `struct MainWindowNavigationState: Equatable` with `private(set) var section`, `private(set) var lastPrimarySection`, `private(set) var lastSettingsPage`, `mutating func select(_:)`, `mutating func openSettings()`, `mutating func leaveSettings()`.
  - On the bridge: `@Published var navigation: MainWindowNavigationState`; `var section: MainWindowSection { get set }` (computed, setter calls `navigation.select`); `func openSettings()`; `func leaveSettings()`.

- [ ] **Step 1: Write the failing tests**

Replace `Tests/GizmateTests/MainWindowNavigationTests.swift` wholesale:

```swift
import XCTest
@testable import Gizmate

final class MainWindowNavigationTests: XCTestCase {
    /// Nothing restores the sidebar selection across launches today (see the
    /// enum's doc comment) — but raw values are cheap to keep stable, and
    /// free now is not free forever, so pin `.home`'s against a drive-by
    /// rename.
    func testHomeRawValueStaysStable() {
        XCTAssertEqual(MainWindowSection.home.rawValue, "home")
    }

    /// The root sidebar is exactly the three places, in this order. Home stays
    /// first: it is the front door.
    func testPrimaryIsTheThreePlaces() {
        XCTAssertEqual(MainWindowSection.primary, [.home, .ring, .edges])
    }

    /// Every case has to answer both, or the sidebar renders a blank row.
    func testEveryCaseHasATitleAndASymbol() {
        for section in MainWindowSection.allCases {
            XCTAssertFalse(section.title.isEmpty, "\(section.rawValue) has no title")
            XCTAssertFalse(section.symbol.isEmpty, "\(section.rawValue) has no symbol")
        }
    }

    /// Parity: every case is reachable from exactly one sidebar list. A page
    /// that is in neither is a page nobody can open; one in both is listed
    /// twice. `testSettingsGroupsAreTheExpectedPages` below pins the lists'
    /// contents independently, so this one cannot pass by accident.
    func testEveryCaseIsListedExactlyOnce() {
        let listed = MainWindowSection.primary
            + MainWindowSection.settingsGroups.flatMap(\.pages)
        XCTAssertEqual(Set(listed).count, listed.count, "a section is listed twice: \(listed)")
        XCTAssertEqual(Set(listed), Set(MainWindowSection.allCases),
                       "unlisted: \(Set(MainWindowSection.allCases).subtracting(listed))")
    }

    func testSettingsGroupsAreTheExpectedPages() {
        XCTAssertEqual(
            MainWindowSection.settingsGroups.map(\.pages),
            [
                [.general, .models, .providers, .shortcuts],
                [.style, .languages, .aboutYou, .dictionary, .snippets],
                [.insights, .help],
            ]
        )
        XCTAssertEqual(MainWindowSection.settingsGroups.map(\.title), ["Gizmate", "Voice", nil])
    }

    /// `isSettingsPage` is the one predicate the sidebar branches on.
    func testIsSettingsPageSplitsPrimaryFromTheRest() {
        for section in MainWindowSection.primary {
            XCTAssertFalse(section.isSettingsPage, "\(section.rawValue)")
        }
        for section in MainWindowSection.allCases where !MainWindowSection.primary.contains(section) {
            XCTAssertTrue(section.isSettingsPage, "\(section.rawValue)")
        }
    }

    // MARK: - Navigation state

    func testStartsAtHomeAndSettingsOpensOnGeneral() {
        var nav = MainWindowNavigationState()
        XCTAssertEqual(nav.section, .home)
        nav.openSettings()
        XCTAssertEqual(nav.section, .general)
    }

    /// Back returns to where Settings was opened from, not to Home.
    func testLeaveSettingsReturnsToTheLastPlace() {
        var nav = MainWindowNavigationState()
        nav.select(.ring)
        nav.openSettings()
        nav.select(.providers)
        nav.leaveSettings()
        XCTAssertEqual(nav.section, .ring)
    }

    /// Reopening Settings lands on the page last visited, the way System
    /// Settings does.
    func testReopeningSettingsRemembersThePage() {
        var nav = MainWindowNavigationState()
        nav.openSettings()
        nav.select(.snippets)
        nav.leaveSettings()
        nav.openSettings()
        XCTAssertEqual(nav.section, .snippets)
    }

    /// A deep link straight to a settings page (Providers, from the setup
    /// flow) counts as a visit: Back still works, and the memory updates.
    func testSelectingASettingsPageDirectlyUpdatesBothMemories() {
        var nav = MainWindowNavigationState()
        nav.select(.edges)
        nav.select(.providers)
        XCTAssertEqual(nav.lastPrimarySection, .edges)
        XCTAssertEqual(nav.lastSettingsPage, .providers)
        nav.leaveSettings()
        XCTAssertEqual(nav.section, .edges)
    }

    /// Leaving settings while not in them is a no-op that lands on the last
    /// place, which is where you already are.
    func testLeaveSettingsFromAPlaceStaysPut() {
        var nav = MainWindowNavigationState()
        nav.select(.ring)
        nav.leaveSettings()
        XCTAssertEqual(nav.section, .ring)
    }
}
```

- [ ] **Step 2: Run the tests to see them fail**

Run: `swift build --build-tests 2>&1 | grep -E "error:" | head -20`
Expected: errors such as `type 'MainWindowSection' has no member 'general'`, `cannot find 'MainWindowNavigationState' in scope`, `has no member 'settingsGroups'`.

- [ ] **Step 3: Rewrite `MainWindowNavigation.swift`**

```swift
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
/// `home` is the front door: chat, and every gizmo in one list. `ring` is the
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
    case general, models, providers, shortcuts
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
        SettingsGroup(title: "Gizmate", pages: [.general, .models, .providers, .shortcuts]),
        SettingsGroup(title: "Voice", pages: [.style, .languages, .aboutYou, .dictionary, .snippets]),
        SettingsGroup(title: nil, pages: [.insights, .help]),
    ]

    /// Which sidebar shows this section. Anything that is not one of the three
    /// places is a settings page.
    var isSettingsPage: Bool { !Self.primary.contains(self) }

    var title: String {
        switch self {
        case .home: return "Home"
        case .ring: return "Ring"
        case .edges: return "Edges"
        case .general: return "General"
        case .models: return "Models"
        case .providers: return "Providers"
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
        case .home: return "house"
        case .ring: return "circle.grid.cross"
        case .edges: return "rectangle.lefthalf.inset.filled"
        case .general: return "slider.horizontal.3"
        case .models: return "cpu"
        case .providers: return "key"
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
```

- [ ] **Step 4: Update the bridge**

In `Sources/Gizmate/MainWindow/Core/GizmateSettingsBridge.swift`, replace lines 20–26 (the `section`, `voiceTab`, `settingsTab` declarations and their comments) with:

```swift
    /// Where the window is. One published struct rather than three published
    /// vars: the sidebar level, the current page and the two memories move
    /// together, and a view that observes one of them observes all of them.
    @Published var navigation = MainWindowNavigationState()

    /// The current section. Setting it goes through `navigation.select`, so
    /// every caller — the sidebar, a deep link, a "Choose a Ring slot" button —
    /// updates the memories Back and the Settings row depend on.
    var section: MainWindowSection {
        get { navigation.section }
        set { navigation.select(newValue) }
    }

    /// The Settings row in the root sidebar.
    func openSettings() { navigation.openSettings() }

    /// The Back button in the settings sidebar.
    func leaveSettings() { navigation.leaveSettings() }
```

Keep `engineSetupFocus` and everything after it exactly as is.

- [ ] **Step 5: Rewrite `DetailRouter.swift`**

```swift
import SwiftUI

struct DetailRouter: View {
    let section: MainWindowSection

    var body: some View {
        switch section {
        case .home: HomeSection()
        case .ring: RingSection()
        case .edges: EdgesSection()
        case .general: GeneralPage()
        case .models: ModelsPage()
        case .providers: ProvidersPage()
        case .shortcuts: ShortcutsPage()
        case .style: StylePage()
        case .languages: LanguagesPage()
        case .aboutYou: AboutYouPage()
        case .dictionary: DictionaryPage()
        case .snippets: SnippetsPage()
        case .insights: InsightsSection()
        case .help: HelpSection()
        }
    }
}
```

- [ ] **Step 6: Rewrite `MainWindowSidebar.swift`**

```swift
import AppKit
import SwiftUI

// MARK: - Sidebar

/// Two levels in one column. The root is the three places and a Settings row;
/// pressing Settings swaps the whole list for every settings page, grouped,
/// with a Back button standing where the brand mark was. Same width, same
/// insets, same 34pt header slot in both — a swap, not a transition, because
/// the header height and the row style are the one thing that does not change.
struct SidebarView: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            header
                // The same inset a row's own content sits at (the row adds 10
                // inside its capsule), so the wordmark and the section icons
                // stand on one line. At 6 the logo sat four points left of
                // every icon under it, which is the kind of misalignment you
                // see without being able to name.
                .padding(.horizontal, 10)
                .padding(.bottom, 20)

            if bridge.section.isSettingsPage {
                settingsRows
            } else {
                rootRows
            }
        }
        // A row's margin is measured against what the eye can see, and on the
        // right that is the detail card's edge, not this view's frame. Padding
        // both sides by 12 put the row 12 from the window and 22 from the card,
        // because the card's own leading inset lands in the same gap. Subtract
        // it and both margins read as 12.
        .padding(.leading, 12)
        .padding(.trailing, 12 - DetailCardMetrics.leadingInset)
        .padding(.top, 30)   // clear the traffic lights
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: Root

    private var rootRows: some View {
        Group {
            ForEach(MainWindowSection.primary) { NavItem(section: $0) }

            Spacer(minLength: 16)

            Divider().background(FlowTheme.hairline).padding(.vertical, 6)
            // A door, not a destination: there is no `.settings` case, so this
            // is never the selected row — the moment it is pressed, the root
            // list is gone.
            NavRow(symbol: "gearshape", title: "Settings", isSelected: false) {
                bridge.openSettings()
            }
        }
    }

    // MARK: Settings

    private var settingsRows: some View {
        ForEach(MainWindowSection.settingsGroups) { group in
            if let title = group.title {
                groupLabel(title)
            } else {
                Divider().background(FlowTheme.hairline).padding(.vertical, 6)
            }
            ForEach(group.pages) { NavItem(section: $0) }
        }
    }

    /// The same small-caps treatment `TagEditorRow` gives its heading, so a
    /// label reads as a label and never as a row you could press.
    private func groupLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(FlowTheme.inkTertiary)
            .textCase(.uppercase)
            .kerning(0.6)
            .padding(.horizontal, 10)
            .padding(.top, 14)
            .padding(.bottom, 4)
    }

    // MARK: Header

    /// Brand mark on the root, Back on the settings level — the same slot, so
    /// the rows under it do not move. The update badge stays trailing in both.
    private var header: some View {
        HStack(alignment: .center, spacing: 11) {
            if bridge.section.isSettingsPage {
                backButton
            } else {
                brandMark
            }
            Spacer(minLength: 0)
            if bridge.updateAvailable {
                Button(action: { bridge.installUpdate() }) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(FlowTheme.accent)
                }
                .plainButton()
                .help("Update available - click to install")
            }
        }
        .frame(height: 34)
    }

    private var brandMark: some View {
        HStack(alignment: .center, spacing: 11) {
            Image(nsImage: Self.brandIcon)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 32, height: 32)
            // "Gizmate" with a small round β badge raised like a superscript.
            HStack(alignment: .top, spacing: 1) {
                Text("Gizmate")
                    .font(.gizmatePixel(18))
                    .foregroundStyle(.white)
                    .fixedSize()
                Text("β")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(FlowTheme.accent)
                    .offset(y: -2)
            }
        }
    }

    /// Styled as an unselected row so it reads as something you press. Drawn
    /// at the header's own inset (`padding(.horizontal, -10)` undoes the
    /// header's, then the row adds its own 10 back), so the chevron lands in
    /// the icon column the rows below use.
    private var backButton: some View {
        NavRow(symbol: "chevron.left", title: "Back", isSelected: false) {
            bridge.leaveSettings()
        }
        .padding(.horizontal, -10)
    }

    private static let brandIcon: NSImage = BrandMark.trimmedIcon ?? NSApp.applicationIconImage
}

// MARK: - Rows

/// A row for a `MainWindowSection`: selected when it is the current one.
struct NavItem: View {
    let section: MainWindowSection
    @EnvironmentObject var bridge: GizmateSettingsBridge

    var body: some View {
        NavRow(symbol: section.symbol, title: section.title, isSelected: bridge.section == section) {
            bridge.section = section
        }
    }
}

/// The row itself, with no opinion about what pressing it means. `NavItem`
/// is the common case; the Settings door and the Back button are the two
/// rows that are not a section.
struct NavRow: View {
    let symbol: String
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .font(.system(size: 14))
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 14, weight: isSelected ? .semibold : .regular))
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? Color.white : Color(white: 0.82))
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isSelected ? FlowTheme.selected : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .plainButton()
    }
}
```

- [ ] **Step 7: Update the deep links**

`Sources/Gizmate/App/GizmateApp+HotKeysMenus.swift` — replace `presentEngineSetup()`:

```swift
    /// The entry point for "setup" — the Providers page hosts the full backend
    /// setup flow that used to live in a standalone window. Every programmatic
    /// jump there means "set up a provider", so it lands on Providers rather
    /// than the General page a bare "open settings" would show.
    @MainActor
    func presentEngineSetup() {
        presentMainWindow(section: .providers)
    }
```

`Sources/Gizmate/App/GizmateApp+Settings.swift` — in `case .signInCloud`, replace
`if saved { self.mainWindowController?.bridge.settingsTab = 1 }` with
`if saved { self.mainWindowController?.bridge.section = .models }`.
Keep the comment above it; change "take the user to Models" wording only if it names a tab.

- [ ] **Step 8: Delete the tabbed sections**

```bash
git rm -q Sources/Gizmate/MainWindow/Sections/SettingsSection.swift \
          Sources/Gizmate/MainWindow/Sections/VoiceSection.swift
```

- [ ] **Step 9: Build and run the tests**

Run: `swift build 2>&1 | grep -E "error:|Build complete" | head`
Expected: `Build complete!`. Any `error:` naming `.notes`, `.voice`, `.settings`, `settingsTab`, `voiceTab`, `secondary`, `NotesSection` means a reference was missed — `grep -rn` for the name and fix it. (`NotesSection` is still a compiled struct after this task; it is simply unreferenced until Task 3 deletes it.)

Run: `swift test --filter MainWindowNavigationTests 2>&1 | tail -15`
Expected: `Executed 11 tests, with 0 failures`.

- [ ] **Step 10: Smoke-run the app**

Run in background: `pkill -x Gizmate ; swift run Gizmate`
Open the main window. Check: root shows Home / Ring / Edges / Settings; Settings swaps to the grouped list with `‹ Back` in the header; each page renders with its own title; Back returns to the place you came from; the reset disc is only on Shortcuts; `+` discs are on Dictionary and Snippets. Then `pkill -x Gizmate`.

- [ ] **Step 11: Commit**

```bash
git status --short
git add Sources/Gizmate/MainWindow/Core/MainWindowNavigation.swift \
        Sources/Gizmate/MainWindow/Core/GizmateSettingsBridge.swift \
        Sources/Gizmate/MainWindow/Sections/DetailRouter.swift \
        Sources/Gizmate/MainWindow/Core/MainWindowSidebar.swift \
        Sources/Gizmate/App/GizmateApp+HotKeysMenus.swift \
        Sources/Gizmate/App/GizmateApp+Settings.swift \
        Sources/Gizmate/MainWindow/Sections/SettingsSection.swift \
        Sources/Gizmate/MainWindow/Sections/VoiceSection.swift \
        Tests/GizmateTests/MainWindowNavigationTests.swift
git diff --cached --stat
git commit -m "Two-level sidebar: three places, then every settings page

MainWindowSection is the three places plus one case per settings page;
isSettingsPage picks which sidebar renders. Navigation state is a value
type on the bridge so Back and the Settings row are testable without a
host. settingsTab/voiceTab are gone; deep links name the page.

Co-Authored-By: Claude Opus 5 <noreply@anthropic.com>"
```

---

### Task 3: Remove the Notes page; move what the dock still uses

Pure code motion plus deletion. After this task the only remaining users of `NotesGrid` and `TagEditorRow` are in `Dock/`, and `FlowTabBar` and `DetailContainer`'s `pinned:` initialisers have no users at all.

**Files:**

- Create: `Sources/Gizmate/MainWindow/NotesGrid.swift` (from `NotesSection.swift` lines 289–end)
- Create: `Sources/Gizmate/Dock/DockNotesTagEditor.swift` (from `NotesSection.swift` lines 179–286)
- Delete: `Sources/Gizmate/MainWindow/Sections/NotesSection.swift`
- Modify: `Sources/Gizmate/MainWindow/Sections/SharedSectionControls.swift` (delete `FlowTabBar`, lines 75–108: its doc comment through the closing brace before `/// Reset, kept to a disc`)
- Modify: `Sources/Gizmate/MainWindow/Core/MainWindowComponents.swift` (delete `pinned` property, the two `pinned:` inits, and the `if let pinned` block in `body`)
- Modify: `Sources/Gizmate/Dock/DockNotesView.swift` doc comment (it references `NotesSection`)

**Interfaces:**

- Produces: `struct TagEditorRow: View` (internal) with `init(initialName:initialSymbol:onSave:onDelete:onCancel:)` exactly as today; `struct NotesGrid` unchanged.

- [ ] **Step 1: Create `NotesGrid.swift`**

```bash
cd /Users/vadimchoi/Documents/vadim/translater
{ printf 'import SwiftUI\nimport UniformTypeIdentifiers\n\n'; sed -n '289,$p' Sources/Gizmate/MainWindow/Sections/NotesSection.swift; } > Sources/Gizmate/MainWindow/NotesGrid.swift
head -12 Sources/Gizmate/MainWindow/NotesGrid.swift
```

The file must begin with the `/// A responsive grid of note cards.` doc comment followed by `struct NotesGrid: View {`. Adjust the line number if the doc comment starts elsewhere — `grep -n 'A responsive grid of note cards' Sources/Gizmate/MainWindow/Sections/NotesSection.swift` gives it.

- [ ] **Step 2: Create `DockNotesTagEditor.swift`**

```bash
{ printf 'import SwiftUI\n\n'; sed -n '179,286p' Sources/Gizmate/MainWindow/Sections/NotesSection.swift; } > Sources/Gizmate/Dock/DockNotesTagEditor.swift
sed -i '' 's/^private struct TagEditorRow: View {/struct TagEditorRow: View {/' Sources/Gizmate/Dock/DockNotesTagEditor.swift
head -8 Sources/Gizmate/Dock/DockNotesTagEditor.swift; tail -6 Sources/Gizmate/Dock/DockNotesTagEditor.swift
```

The file must begin with the `/// One text field for adding or renaming a tag.` doc comment and end with `TagEditorRow`'s closing brace. `grep -n 'One text field for adding or renaming' Sources/Gizmate/MainWindow/Sections/NotesSection.swift` gives the start; the end is the line before the `NotesGrid` doc comment, minus blank lines.

Prepend, under the import, this file comment:

```swift
/// The notes edge panel's tag editor. It was the Notes page's, and moved here
/// when that page went: an edge owns its contents and a tool manages its own
/// tags beside the tags, the same way the folder hub manages folders beside
/// the folders. Same draft-then-commit contract as the note editor.
```

- [ ] **Step 3: Delete the page and the dead chrome**

```bash
git rm -q Sources/Gizmate/MainWindow/Sections/NotesSection.swift
```

In `SharedSectionControls.swift`, delete the `FlowTabBar` struct and its doc comment (`/// Flow-style underlined text tabs …` through the closing brace before `/// Reset, kept to a disc …`).

In `MainWindowComponents.swift`, in `DetailContainer`:

- delete the `pinned` property and its comment (`/// Optional control pinned below the header …` / `var pinned: AnyView? = nil`);
- delete the two initialisers that take `pinned:` (the `init<Pinned: View>(_:subtitle:pinned:content:)` and the `init<Pinned: View>(_:subtitle:pinned:accessory:content:)` with its "Tabbed section" doc comment);
- delete the `if let pinned { … }` block in `body`.

In `DockNotesView.swift`, replace the first doc paragraph:

```swift
/// Notes, sized for a dock rather than a settings window.
///
/// This is the notes list — there is no page for it in the main window. An
/// edge owns its contents, and a resident tool manages itself beside what it
/// shows, so tags are added, renamed and deleted here, in the chip row.
/// `NotesGrid` and its cards are shared with nothing else now but were built
/// for a wide page, and at 360pt they collapse to one column on their own.
```

Keep the "No "all notes" link" paragraph.

- [ ] **Step 4: Build and test**

Run: `swift build 2>&1 | grep -E "error:|Build complete" | head`
Expected: `Build complete!`. An `error:` for `pinned` means an initialiser call site survived — `grep -rn 'pinned:' Sources` must return nothing.

Run: `swift test --filter 'MainWindowNavigationTests|NotesStoreTests|DockCatalogSurfaceTests' 2>&1 | tail -5`
Expected: `0 failures`.

- [ ] **Step 5: Commit**

```bash
git status --short
git add Sources/Gizmate/MainWindow/NotesGrid.swift \
        Sources/Gizmate/Dock/DockNotesTagEditor.swift \
        Sources/Gizmate/MainWindow/Sections/NotesSection.swift \
        Sources/Gizmate/MainWindow/Sections/SharedSectionControls.swift \
        Sources/Gizmate/MainWindow/Core/MainWindowComponents.swift \
        Sources/Gizmate/Dock/DockNotesView.swift
git diff --cached --stat
git commit -m "Remove the Notes page; the list lives on an edge

NotesGrid and TagEditorRow move to where the dock can reach them,
unchanged. FlowTabBar and DetailContainer's pinned slot lose their last
users and go with the page.

Co-Authored-By: Claude Opus 5 <noreply@anthropic.com>"
```

---

### Task 4: Tag editing in the notes edge panel

The one capability the page had and the panel did not. Same editor row, same gestures the page used (a `+` for new, double-click to rename), rendered between the chip row and the list.

**Files:**

- Modify: `Sources/Gizmate/Dock/DockNotesView.swift`

**Interfaces:**

- Consumes: `TagEditorRow(initialName:initialSymbol:onSave:onDelete:onCancel:)`; `NotesStore.addTag(named:symbol:)`, `updateTag(_:name:symbol:)`, `deleteTag(_:)`, `tag(_:)`; `View.onClick(_:double:)` from `MainWindowComponents.swift`.

- [ ] **Step 1: Add editor state and the mode enum**

Below `@State private var focusedNoteID: UUID?` add:

```swift
    /// Open when a tag is being added or renamed. `nil` is the normal state.
    @State private var tagEditor: TagEditorMode?

    enum TagEditorMode: Hashable {
        case adding
        case renaming(UUID)
    }
```

- [ ] **Step 2: Render the editor between header and list**

Replace `body`:

```swift
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Divider().background(FlowTheme.hairline)
            if let tagEditor {
                TagEditorRow(
                    initialName: name(for: tagEditor),
                    initialSymbol: symbol(for: tagEditor),
                    onSave: { save(tagEditor, named: $0, symbol: $1) },
                    onDelete: deleteAction(for: tagEditor),
                    onCancel: { self.tagEditor = nil }
                )
                // Fresh identity per mode, so renaming a second tag does not
                // reuse the first one's draft.
                .id(tagEditor)
            }
            noteList
        }
        // No padding of its own: the panel holds every resident off the glass
        // by `DockGeometry.contentMargin`, so one here would be doubled.
        .foregroundStyle(FlowTheme.ink)
    }
```

- [ ] **Step 3: Give the chips a `+` and a double-click**

Replace `tagChips` and `chip(symbol:title:id:)`:

```swift
    /// All, one chip per tag, then a `+` that makes one. Double-clicking a tag
    /// renames it — the gesture the page used, kept because a chip has no room
    /// for a second control.
    private var tagChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                chip(symbol: "tray.full", title: "All", id: nil)
                ForEach(tags) { tag in
                    chip(symbol: tag.ringSymbol, title: tag.name, id: tag.id,
                         onRename: { tagEditor = .renaming(tag.id) })
                }
                newTagChip
            }
            .padding(.horizontal, 1)
        }
        .frame(height: 24)
    }

    /// Not a Button: a Button next to a rival count-2 gesture doesn't fire
    /// until the double-click interval has run out — a visible stall on every
    /// tag switch. `onClick` reads the click count off the event instead.
    private func chip(symbol: String, title: String, id: UUID?, onRename: (() -> Void)? = nil) -> some View {
        let selected = selectedTagID == id
        return HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9))
            Text(title).font(.system(size: 11, weight: .medium))
        }
        .foregroundStyle(selected ? FlowTheme.ink : FlowTheme.inkSecondary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(selected ? FlowTheme.raised : FlowTheme.subtleFill))
        .contentShape(Capsule())
        .onClick({ selectedTagID = id }, double: onRename)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityActions {
            if let onRename { Button("Rename tag", action: onRename) }
        }
    }

    /// The same capsule as a tag, holding only a `+`: it sits in the row of
    /// things it adds to, which is what says what it adds.
    private var newTagChip: some View {
        Button {
            tagEditor = .adding
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(FlowTheme.inkTertiary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(Capsule().fill(FlowTheme.subtleFill))
                .contentShape(Capsule())
        }
        .plainButton()
        .help("New tag")
        .accessibilityLabel("New tag")
    }
```

Also show the chip row when there are no tags yet, or the `+` is unreachable on a fresh install: in `header`, change `if !tags.isEmpty { tagChips }` to just `tagChips`.

- [ ] **Step 4: Add the editor's helpers**

After `noteList`, add a `// MARK: - Tag editing` section:

```swift
    // MARK: - Tag editing

    private func name(for mode: TagEditorMode) -> String {
        switch mode {
        case .adding: return ""
        case .renaming(let id): return notes.tag(id)?.name ?? ""
        }
    }

    /// Empty means "no icon of its own" — the ring falls back to a plain tag
    /// glyph rather than the tag's name.
    private func symbol(for mode: TagEditorMode) -> String {
        switch mode {
        case .adding: return ""
        case .renaming(let id): return notes.tag(id)?.symbol ?? ""
        }
    }

    /// Nil while adding: there is nothing to delete yet.
    private func deleteAction(for mode: TagEditorMode) -> (() -> Void)? {
        guard case .renaming(let id) = mode else { return nil }
        return {
            // The notes survive and fall back to untagged — see
            // `NotesStore.deleteTag`.
            notes.deleteTag(id)
            selectedTagID = nil
            tagEditor = nil
        }
    }

    private func save(_ mode: TagEditorMode, named name: String, symbol: String) {
        let symbol: String? = symbol.isEmpty ? nil : symbol
        switch mode {
        case .adding:
            selectedTagID = notes.addTag(named: name, symbol: symbol).id
        case .renaming(let id):
            notes.updateTag(id, name: name, symbol: symbol)
        }
        tagEditor = nil
    }
```

Also, in the add-note disc's action, close an open editor first (the page did the same): `tagEditor = nil` before `focusedNoteID = notes.add(tagID: selectedTagID).id`.

- [ ] **Step 5: Build, then try it**

Run: `swift build 2>&1 | grep -E "error:|Build complete" | head`
Expected: `Build complete!`.

Run in background: `pkill -x Gizmate ; swift run Gizmate`. Hover the edge that holds Notes (Edges page shows which). Check: `+` chip after the tags opens the editor; typing a name and Return adds the tag and selects it; double-clicking a tag opens the editor with its name and icon; "Delete tag" removes it and the chip row falls back to All; Esc closes the editor; a single click on a chip still switches at once (no double-click stall). Then `pkill -x Gizmate`.

- [ ] **Step 6: Commit**

```bash
git status --short
git add Sources/Gizmate/Dock/DockNotesView.swift
git diff --cached --stat
git commit -m "Notes edge panel adds, renames and deletes its own tags

The page that used to do this is gone; a resident tool manages itself
beside what it shows.

Co-Authored-By: Claude Opus 5 <noreply@anthropic.com>"
```

---

### Task 5: Docs and full verification

**Files:**

- Modify: `CLAUDE.md:106-112` (sidebar table) and `CLAUDE.md:154-158` (persistence paragraph)
- Modify: `DESIGN.md` §4 "Grid" bullet list (around line 75)

- [ ] **Step 1: CLAUDE.md sidebar table**

Replace the table at lines 106–112 with:

```markdown
The sidebar has one place per question a person actually has, and one door:

| Section      | The question it answers                      |
| ------------ | -------------------------------------------- |
| **Home**     | Talk to Gizmate, and build or change a gizmo |
| **Ring**     | What is under my cursor                      |
| **Edges**    | What is on my screen borders                 |
| **Settings** | How is Gizmate set up, and what has it done  |

Settings is not a place: pressing it swaps the sidebar for every settings page
(General, Models, Providers, Shortcuts; Style, Languages, About you,
Dictionary, Snippets; Insights, Help), each its own row and its own page, with
a Back button where the brand mark was. There are no tabs inside a page. The
Notes page that used to sit beside Ring and Edges is gone: the notes list is a
resident tool on an edge, and it manages its own tags there.
```

- [ ] **Step 2: CLAUDE.md persistence paragraph**

Replace lines 154–158 with:

```markdown
Nothing persists the sidebar selection today — `MainWindowSection` is held
only in `GizmateSettingsBridge.navigation`, an in-memory `@Published`
`MainWindowNavigationState` that starts every launch at `.home`. The two
memories beside it (`lastPrimarySection`, where Back returns to;
`lastSettingsPage`, where the Settings row lands) are equally in-memory. A
rename is currently free. Raw values are still cheap to keep stable, though:
if launch-to-launch restoration is ever added, keeping them stable now is
what makes that a no-op instead of a migration.
```

- [ ] **Step 3: DESIGN.md §4 Grid**

After the bullet `- Main window uses a fixed sidebar plus flexible detail panel.` add:

```markdown
- The sidebar has two levels — the three places plus a Settings door, and the
  settings pages behind it — in one 212pt column. The 34pt header slot is
  shared: the brand mark on the root, a Back row on the settings level, so the
  rows beneath never move when the level changes.
```

- [ ] **Step 4: Full test run**

Run: `swift test 2>&1 | tail -8`
Expected: `Executed N tests, with 0 failures`. If something unrelated is red, note it in the commit message and the report, and do not fix it here.

- [ ] **Step 5: Final smoke-run**

Run in background: `pkill -x Gizmate ; swift run Gizmate`. Walk the whole thing once more: root → Settings → each group → Back; Providers via the status-bar "set up" entry (`presentEngineSetup`) lands on Providers with Back working; Notes edge panel adds a tag. Then `pkill -x Gizmate`.

- [ ] **Step 6: Commit**

```bash
git status --short
git add CLAUDE.md DESIGN.md
git diff --cached --stat
git commit -m "docs: the sidebar has two levels and Notes is an edge

Co-Authored-By: Claude Opus 5 <noreply@anthropic.com>"
```
