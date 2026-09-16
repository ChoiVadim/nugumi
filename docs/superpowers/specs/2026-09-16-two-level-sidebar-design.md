# Two-level sidebar — three places, then everything else

## The problem

The sidebar table in CLAUDE.md says the main window has three places — Home,
Ring, Edges — one per question a person actually has. The sidebar itself shows
eight rows: those three, plus Notes, Voice, Insights, Settings and Help.

Three things are wrong with the five extras, and they are different things:

**Notes is a resident tool with a page.** Since the dock shipped, the notes list
lives on a screen edge (`DockNotesView`), and CLAUDE.md is explicit that a
shipped gizmo is a seeded gizmo, not a feature, and that one tool never
configures itself in the main window. The Notes page is that rule broken in the
sidebar: a second full window onto the same list, reached by a row that no other
tool gets. The folder hub — the other resident — has no such page, and nobody
misses it.

**Voice and Settings hide nine pages behind two rows.** Each is one
`DetailContainer` with a `FlowTabBar` inside, and which tab is open is an `Int`
on the bridge (`settingsTab`, `voiceTab`) that two deep links poke at by number
(`settingsTab = 2` means Providers). A page you can only reach by finding the
right tab under the right row is the sidebar's job done twice, badly: the tab
bar is a second navigation control drawn inside the first one's detail area.

**Insights and Help are not places.** They answer "how is this thing set up" and
"what happened", the same family as Settings — but they sit in the primary list
beside Ring and Edges as if they were places a gizmo could live.

## What we are building

The sidebar has two levels. The root shows the three places and one door:

```
  [logo] Gizmate β
  Home
  Ring
  Edges
  ──────────
  Settings
```

Pressing Settings swaps the whole sidebar for the second level. The brand header
becomes a back button in the same 34pt slot, so nothing else moves:

```
  ‹ Back
  GIZMATE
  General
  Models
  Providers
  Shortcuts
  VOICE
  Style
  Languages
  About you
  Dictionary
  Snippets
  ──────────
  Insights
  Help
```

Every row is its own page with its own `DetailContainer` title and subtitle.
There are no tabs anywhere in the main window afterwards; `FlowTabBar` loses its
last two users and is deleted.

The Notes page is deleted. Its one capability the edge panel lacked — creating,
renaming and deleting tags — moves into `DockNotesView`, beside the tag chips it
acts on, the way the folder hub's folders are managed beside the folders.

## Navigation model

One enum, still flat, still `String, CaseIterable`:

```swift
enum MainWindowSection: String, CaseIterable, Identifiable, Hashable {
    // The three places.
    case home, ring, edges
    // Settings pages.
    case general, models, providers, shortcuts
    case style, languages, aboutYou, dictionary, snippets
    case insights, help

    static let primary: [MainWindowSection] = [.home, .ring, .edges]
    static let settingsGroups: [SettingsGroup]   // see below
    var isSettingsPage: Bool { !Self.primary.contains(self) }
}
```

`notes`, `voice` and `settings` cases are gone. `settingsTab` and `voiceTab` are
gone from `GizmateSettingsBridge`; `bridge.section` is the only navigation
state. A deep link that used to be "go to `.settings`, then set
`settingsTab = 2`" becomes `presentMainWindow(section: .providers)`.

Why flat rather than `case settings(SettingsPage)`: an associated value costs
`String` raw values, `CaseIterable`, and every `switch` in `DetailRouter` gains
a nested switch — for no gain, since the sidebar mode is a one-line predicate on
the current case. `isSettingsPage` is that predicate.

The settings sidebar is grouped, and the grouping is data on the enum, not
layout in the view:

```swift
struct SettingsGroup { let title: String?; let pages: [MainWindowSection] }
static let settingsGroups: [SettingsGroup] = [
    .init(title: "Gizmate", pages: [.general, .models, .providers, .shortcuts]),
    .init(title: "Voice",   pages: [.style, .languages, .aboutYou, .dictionary, .snippets]),
    .init(title: nil,       pages: [.insights, .help]),   // drawn after a divider
]
```

### Two memories, both on the bridge

- `lastPrimarySection: MainWindowSection` — where Back returns to. Someone who
  opened Settings from Ring goes back to Ring, not to Home. Updated whenever
  `section` is set to a primary case.
- `lastSettingsPage: MainWindowSection` — where the Settings row lands. Starts
  at `.general`; updated whenever `section` is set to a settings page.

Both live in memory only, like `section` itself. Nothing persists across
launches, and this design does not add persistence.

The bridge exposes two intents so the sidebar never computes a destination:
`openSettings()` and `leaveSettings()`.

## Sidebar

`SidebarView` keeps its frame, insets and padding exactly. Its body branches on
`bridge.section.isSettingsPage`:

- **Root**: `brandHeader`, then `NavItem` per `primary`, `Spacer`, `Divider`,
  one `NavItem` for Settings. The Settings row is not a `MainWindowSection` — it
  is a door, not a destination — so it is a `NavItem`-shaped button whose action
  is `bridge.openSettings()` and whose selected state is always false (the root
  sidebar is never shown while a settings page is selected).
- **Settings**: `backHeader` — a button in the same 34pt slot as `brandHeader`,
  `chevron.left` at the icon column plus "Back", styled as an unselected
  `NavItem` so it reads as a row you press. Then for each `SettingsGroup`: a
  small uppercase group label (`FlowTheme.inkTertiary`, 11pt semibold, kerning
  0.6 — the same treatment `TagEditorRow` uses for its heading) when the group
  has a title, a `Divider` when it does not, then `NavItem` per page.

The update badge (`bridge.updateAvailable`) stays in the header in both modes,
trailing.

Switching modes is a plain swap, no transition. The two lists share the header
height and the row style; a slide would animate the one thing that does not
change.

## Detail pages

`DetailRouter` gets one `case` per page. Each page is a thin wrapper — title,
subtitle, optional accessory — around the body struct that already exists:

| Page       | Title       | Subtitle                                                  | Body              | Accessory          |
| ---------- | ----------- | --------------------------------------------------------- | ----------------- | ------------------ |
| general    | General     | How Gizmate shows up while you work.                      | `GeneralTab`      | —                  |
| models     | Models      | Which model does the thinking - and how hard.             | `ModelsTab`       | —                  |
| providers  | Providers   | Where those models come from. Stored locally on this Mac. | `ProvidersTab`    | —                  |
| shortcuts  | Shortcuts   | Global hotkeys that work from any app.                    | `ShortcutsTab`    | Reset disc         |
| style      | Style       | How Gizmate sounds when it writes for you.                | `StyleTab`        | —                  |
| languages  | Languages   | The languages Gizmate reads into and writes in.           | `LanguagesTab`    | —                  |
| aboutYou   | About you   | A few lines about you that every answer is written with.  | `AboutYouTab`     | —                  |
| dictionary | Dictionary  | Words and names Gizmate keeps exactly as written.         | `SnippetsList`    | "Add word" disc    |
| snippets   | Snippets    | Short phrases Gizmate expands before rewriting.           | `SnippetsList`    | "Add snippet" disc |
| insights   | (unchanged) |                                                           | `InsightsSection` |                    |
| help       | (unchanged) |                                                           | `HelpSection`     |                    |

Subtitles are the tab subtitles where a tab had one of its own; Languages and
About you shared Style's and get one each now that they stand alone.

The two `SnippetsList` pages each own their own `isAddingNew` `@State`; leaving
a page abandons a half-written entry the same way switching tabs did, because
the page view is torn down.

`SettingsSection.swift` becomes `SettingsPages.swift` holding the four
`Gizmate`-group wrappers plus `GeneralTab` and `ShortcutsTab` (which live there
today). `VoiceSection.swift` becomes `VoicePages.swift` holding the five
`Voice`-group wrappers plus `StyleTab`. `AboutYouTab` stays where it is. Bodies
move nowhere.

The `DetailContainer` initialisers that take `pinned:` lose their callers and
are deleted with `FlowTabBar`.

## Notes

`NotesSection.swift` is split:

- `NotesSection` (the page) and its tag bar are deleted.
- `NotesGrid`, `NoteReorderPayload`, `NoteReorderDrop`, `NoteCard` move to
  `MainWindow/NotesGrid.swift` beside `Notes.swift`, unchanged. The dock is
  their only remaining user.
- `TagEditorRow` moves to `Dock/DockNotesTagEditor.swift`, made `internal`,
  unchanged.

`DockNotesView` grows what the page had and it did not:

- A `+` chip at the end of the tag chips — `plus` glyph, same capsule, no text,
  `help("New tag")` — opens `TagEditorRow` in adding mode.
- Double-clicking a tag chip opens `TagEditorRow` in renaming mode for that tag.
  The chip becomes the same `.onClick(_:double:)` the page's tabs used, for the
  same reason the page gave: a `Button` beside a count-2 gesture stalls every
  single click by the double-click interval.
- The editor renders between the header and the list, exactly where the page
  put it. Save, delete and cancel do what they did on the page; deleting the
  selected tag falls back to All.

The notes-access toggle in General stays: notes still exist, on an edge.

## What is not changing

- No persistence of any navigation state. The doc comment on
  `MainWindowSection` about raw-value stability stays true and is updated to
  name the new cases.
- `presentMainWindow(section:)` keeps its signature. Callers that pass `.home`,
  `.ring`, `.edges` are untouched. `presentEngineSetup()` passes `.providers`;
  the post-sign-in jump passes `.models`.
- `DetailCardMetrics`, `NavItem`'s styling, sidebar width (212) and insets.
- `InsightsSection` and `HelpSection` are reached from a different list and are
  otherwise untouched.

## Tests

`MainWindowNavigationTests` is rewritten around the new shape:

- `primary` is exactly `[.home, .ring, .edges]`, in that order.
- Every case is in `primary` or in exactly one `settingsGroups` entry — nothing
  is unreachable, nothing is listed twice. This is the parity test CLAUDE.md
  asks for on every "what can be placed" set; the sidebar is one.
- Every case has a non-empty title and symbol.
- `.home.rawValue == "home"` stays pinned.
- `isSettingsPage` is false for every primary case and true for every other.
- A bridge test: `openSettings()` lands on `.general` first and on the last
  visited page afterwards; `leaveSettings()` returns to the last primary
  section, `.home` when none was visited.

No UI test for the dock tag editor: it is the page's editor moved, not new
behaviour, and `NotesStore`'s tag operations are already covered.

## Docs

- CLAUDE.md "Two kinds of tool, three places": the sidebar table gains a fourth
  row, **Settings** — "How is Gizmate set up, and what has it done" — and the
  paragraph on `MainWindowSection` persistence names `lastPrimarySection` /
  `lastSettingsPage` as equally in-memory.
- DESIGN.md §4 Grid: one line that the sidebar has two levels and the header
  slot is shared by the brand and the back button.
