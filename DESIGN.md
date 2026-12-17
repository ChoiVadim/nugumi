# Gizmate Design System

## 1. Atmosphere & Identity

Gizmate looks like macOS itself (Vadim's call, 2026-12-03): the main window is
drawn as System Settings is, and gizmos and docks as Control Center and a menu
bar extra's menu are. Colours, type and controls are the system's own, and the
accent is the person's, from System Settings. Apple's Human Interface Guidelines
are the rulebook; where Apple publishes no number, AppKit's own value on macOS 26
is used.

## 2. Color

### Palette

`FlowTheme` (MainWindowTheme.swift) keeps its old names and now returns AppKit's
semantic colours, so they follow Dark Mode, Increase Contrast and the accent:

| Token                                     | AppKit colour                     | Dark value        |
| ----------------------------------------- | --------------------------------- | ----------------- |
| `ink`, `inkSecondary`, `inkTertiary`      | `labelColor` and its two below    | white .85/.55/.25 |
| `hairline`, `edge`                        | `separatorColor`                  | white .10         |
| `raised`, `subtleFill`, `card`, `recess`  | `systemFill` and its levels below | white .10/.08/.05/.03 |
| `accent`, `selected`, `accentSoft`        | `controlAccentColor` (not SwiftUI's `accentColor`, which is the app's own blue) | the person's |
| `danger`                                  | `systemRed`                       |                   |

Web gizmos are drawn as macOS draws its own panels, not in these values: the
kit in `Web/WebGizmoAssets.swift` (`css`) uses AppKit's Dark Mode label and fill
colours (white at 0.85, 0.55, 0.25; fills 0.10, 0.08, 0.05; separator 0.10) and
the person's own accent from System Settings, which the app passes in as
`--accent` because WebKit's accent keywords stay blue. Control Center and a menu
bar extra's menu are the reference (Vadim's call, 2026-12-03). The guide an
agent builds from is `~/Gizmos/DESIGN.md` (`WebGizmoAssets.design`), written on
every launch; its values come from the HIG and from AppKit measured on macOS 26.
The old names (`--ink`, `--card`, `--hairline`, `--danger`...) stay as aliases.

### Rules

- Keep the accent functional, not decorative.
- Prefer white opacity tokens over extra gray constants for panels and dividers.
- New semantic colors must be added here before use.

## 3. Typography

### Scale

| Level      | Size | Weight         | Line Height | Tracking | Usage                                           |
| ---------- | ---- | -------------- | ----------- | -------- | ----------------------------------------------- |
| Page title | 22px | bold           | system      | 0        | Page headings via `FlowTheme.title(22)`         |
| H2         | 29px | regular        | system      | 0        | Onboarding panel headings                       |
| Card title | 15px | semibold       | system      | 0        | Settings cards and provider groups              |
| Row title  | 14px | medium         | system      | 0        | Setup rows and model rows                       |
| Body       | 13px | regular/medium | system      | 0        | Controls, compact explanatory text              |
| Caption    | 12px | regular        | system      | 0        | Secondary copy and status detail                |
| Micro      | 11px | semibold       | system      | 0        | Monospaced section labels and progress markers  |

### Font Stack

- Primary: Apple system sans via `.system`.
- Headings are bold SF Pro (`FlowTheme.title`), as Apple's are; the serif is gone.
- Display wordmark: bundled Pixelify through `Font.gizmatePixel`.

### Rules

- Main-window copy stays compact; do not use hero-scale type inside settings cards.
- Use medium and semibold for hierarchy instead of larger sizes.
- Letter spacing remains `0` unless an existing monospaced label already defines it.

## 4. Spacing & Layout

### Base Unit

All spacing maps to the 4px grid.

| Token     | Value | Usage                      |
| --------- | ----- | -------------------------- |
| `space-1` | 4px   | Tight label stacks         |
| `space-2` | 8px   | Icon-to-label, row gaps    |
| `space-3` | 12px  | Standard row spacing       |
| `space-4` | 16px  | Setup card internal stacks |
| `space-5` | 20px  | Card padding variant       |
| `space-6` | 24px  | Provider group spacing     |
| `space-8` | 32px  | Major panel separation     |

### Grid

- Main window uses a fixed sidebar plus flexible detail panel.
- The sidebar has two levels — the three places plus a Settings door, and the
  settings pages behind it — in one 212pt column. The 34pt header slot is
  shared: the brand mark on the root, a Back row on the settings level, so the
  rows beneath never move when the level changes.
- Cards are un-nested `SubCard` panels with constrained text and stable row heights.
- Setup rows use glyph, text stack, spacer, then compact secondary buttons.

### Rules

- **A margin is measured against what can be seen, not against a frame.** The
  sidebar's right edge is invisible; the detail card's edge is not, so a nav
  row padded 12 on both sides read as 12 from the window and 22 from the card,
  because `DetailCardMetrics.leadingInset` landed inside the same gap. The
  sidebar subtracts it (`.padding(.trailing, 12 - leadingInset)`). Any view
  that ends where another view's inset begins owes the same subtraction.
- **The sidebar is a macOS sidebar.** Rows are 13pt with the section's symbol
  in the accent; the current row is filled with the accent and drawn in white,
  as Finder's and System Settings' are. It used to be a 5.5% white well with
  the label carrying the selection; that was Gizmate's own idiom, and the
  window now follows the system's.
- **A panel earns a toggle by being big enough to be worth hiding.** The
  navigation sidebar was given one and had it taken away again. Its short
  labels never filled 256pt, and trimming it to 212 reclaims most of what
  hiding it would, for free and without asking anyone to decide anything.
  Where a toggle is warranted it sits in the chrome beside what it hides, never
  within it: a control inside the thing it hides has nowhere to be once it
  works. Its state lives on `GizmateSettingsBridge` rather than in a view,
  because someone who closed a panel meant it, and `@State` brings it back on
  the next rebuild of the tree.
- Do not add a card inside another card unless the existing component already owns the frame.
- Preserve arbitrary-window resizing; no text may clip at narrow widths.
- Setup and provider rows should not shift layout when status text changes.

## 5. Components

### `SubCard`

- **Structure**: One framed panel with vertical content.
- **Variants**: Default padding, compact padding, fill-height.
- **Spacing**: 16-24px internal rhythm.
- **States**: Static container only.
- **Accessibility**: Contains real buttons and labels; no fake interactive badges.
- **Motion**: None.

### `SecondaryButton`

- **Structure**: macOS's own push button (`.buttonStyle(.bordered)`, regular size).
- **Variants**: Normal and destructive (the `.destructive` role, the system's red).
- **Spacing**: Minimum width only where repeated rows need alignment.
- **States**: Hover/press handled by platform button behavior and existing style.
- **Accessibility**: Visible text labels only.
- **Motion**: None.

### `SetupStepRow`

- **Structure**: Status glyph, title/status copy, flexible spacer, optional secondary and primary actions.
- **Variants**: Unknown, checking, ok, needs action, working, failed.
- **Spacing**: 12px horizontal gap, 2px text gap.
- **States**: Status copy appears only when meaningful; action buttons hide when terminal OK.
- **Accessibility**: Status is textual as well as visual.
- **Motion**: Progress spinner only for checking/working.

## 6. Motion & Interaction

### A press lands on the frame it happened

The control's own state — the selected chip, the opened panel, the pressed tab
— changes on the same frame as the click. Whatever the press _loads_ arrives
after, into a container that has already switched.

Never gate a selection on the work it triggers, and watch for the version of
this that hides inside a chain of `.onChange`: one change setting the
selection and a second clearing the old content let the first frame after a
click carry the new highlight beside the content it was replacing. Do the
whole switch in the tap (select, clear, then load), and let what the press
loads run off the main thread and land after, dropped if the person has
pressed past it meanwhile.

The failure mode is not "it feels slow", it is "the button is broken". A person
who sees no change assumes the click missed and clicks again, which is also what
a developer watching them concludes.

**An `ObservableObject` read through a computed property is observed by
nobody.** It compiles, reads correctly, and subscribes to nothing: every
`@Published` change fires `objectWillChange` into an empty room, so the view
updates only when something unrelated forces a redraw, a click or leaving the
section and coming back. The state was right the whole time. Hold it as
`@ObservedObject`, which means passing it in, which means the view that has
the owner does the reaching. The tell is a symptom that sounds like
performance and is not: "it updates when I click something else".

**State that describes one row must not be reachable from the code drawing the
others.** A flag that belongs to the container, read by the one function that
draws every row, turns every finished row back into the in-flight state the
moment a new one starts. Draw finished rows and the live one with two
functions, and keep the container's state in scope only inside the second. The
shape is the fix, not the condition: a flag that can be read from the wrong row
eventually is.

**Selection state does not belong in the environment.** An environment value
invalidates every view that reads it, so carrying the lit ids there rebuilds
every row on one click, and a row that owns an AppKit view under the pointer
is torn down between the two presses of a double-click. What goes in the
environment is how to _act_ (closures that read the host's live state, so they
never count as changed); which rows are _lit_ is a plain value handed down the
tree, so only the rows whose state actually changed re-render.

**In the ring, selection is a direction, not a rectangle.** Which button is
picked comes from the angle between the cursor and the ring's centre; the
distance only says which orbit is being read. The ring is a radial menu, and
asking someone to land inside a 46pt disc at radius 78 spends its one advantage
— that the target's size is the whole sector, not the glyph. `angularPick`
takes the nearest button by angle rather than a fixed 45° sector, because an
empty slot deliberately leaves a gap in the eight-way grid and a sector scheme
would hand that gap to nobody. A click anywhere in the band runs what is being
pointed at; the dead zone under the ✕ and everything outside the panel are
the two places where a click still means "put this away".

**The outermost live layer owns the band out to the panel's edge.** The wall
used to sit half a ring-gap past whichever layer was outermost, which made it
move: with only the ring up it stood at 115pt, so pointing at a button from
further out than that selected nothing at all and a click there dismissed. That
is the opposite of what a direction-based pick promises. The bands still split
at the midpoints between neighbouring live rings, but the last one runs to the
panel wall, and there is nothing past the panel to get wrong — the cursor is
over another app, whose click the global monitor turns into a dismiss anyway.
Two things fall out of it. Reaching for a far-out orbit no longer has a gap in
the middle where nothing is selected. And because a layer opening puts a new
band under a cursor that has not moved, `refreshPick` re-resolves in a loop
rather than once: pointing at a folder from out where its orbit is about to
appear lands the selection inside that orbit on the same gesture, and again in
the third if what it lands on is another folder. The loop is bounded by the
layer count, not by a guess — opening an orbit strictly grows `liveLayers` and
there are only three.

**An open orbit waits for the pointer to rest before it gives way.** Pointing
at a ring button that is not its folder, or at the center, used to close the
fan on the spot. A fan nearly a full circle wide (More) is reached across the
ring and past the center, so it closed on the way to its own far buttons, and a
pointer drifting a little inward lost it too. Now the change waits 0.3 s
(`RadialActionMenuController.orbitDwell`) and is called off the moment the
pointer is back in the orbit. Opening an orbit when none is open stays
instant: that is pointing, not passing.

**The ring moves by transforms, never by frames.** The fly-out, a fan leaving
its folder, the collapse back and the swell of a picked disc are each one Core
Animation transform (with opacity) on a layer whose view stays where it was
built (`RingMotion`, `RadialMenuButtonView.fly`). `animator().frame` draws the
same thing and is not the same thing: AppKit steps a frame animation on the main
thread once per refresh and lays out the whole window on every step (439 of the
533 samples under `NSAnimationManager performAnimations:`, in a window of 523
views), so every motion cost the app 13 to 18% of a core and stuttered whenever
the main thread had anything else to do, a web gizmo or a timer. A transform is
handed to the render server once. Three things follow from it:

- The layer's own `transform` is never written, because AppKit owns it. A motion
  is an explicit animation from where the layer is on screen now, so a new one
  takes over an old one mid-flight; a state that lasts (the swell) is an
  animation left on the layer at its end value.
- The discs are standalone glass, not children of one
  `NSGlassEffectContainerView`. A container draws each disc where its view's
  frame is and ignores layer transforms: the glass stood at the end of the
  flight while the glyph flew out to it. The swell goes on a plain view around
  the glass, never on the glass.
- Only what the first frame shows is built before it. The ring builds its eight
  discs, shows them, and builds each folder's fan in the turns after (or the
  moment one is pointed at); the first ring of a session is warmed a moment
  after launch (`FloatingTranslateButtonController.warmUp`). Press to first
  frame went from 62 to 73 ms (220 to 300 ms the first time) to about 25 to 37.

`GIZMATE_RING_DEBUG=1` prints these numbers and takes `notifyutil` orders to
open, point and sweep without real input (`RingDebug.swift`).

The corollary is stronger than the feature: **one input decides, and every
highlight is derived from it.** The discs used to carry a hover tint of their
own beside the controller's `setHighlighted`, with a `suppressHoverTint` flag
switching between them, and every highlight defect in that file came from the
two disagreeing about what was selected. `RadialMenuButtonView` tracks no mouse
now. Never add a second mechanism whose job is to have an opinion about what
the first one meant.

### Timing

| Type     | Duration  | Easing      | Usage                                                |
| -------- | --------- | ----------- | ---------------------------------------------------- |
| Platform | system    | system      | Native buttons, menus, focus                         |
| Micro    | 100-150ms | ease-out    | Hover treatments already present in onboarding cards |
| Standard | 200-300ms | ease-in-out | Tab and panel transitions (dock switch: §12)         |

### Rules

- Prefer native AppKit/SwiftUI interaction behavior.
- Do not animate layout properties.
- Progress should use `ProgressView` for long-running setup work.
- **The pointer names what is under it.** `pointingHand` over anything that
  acts on a click, `openHand` over anything that can be picked up, arrow over
  everything else. This was absent from the whole app for its first two years —
  three `NSCursor` calls in the entire source, all in the live panel — so every
  button, tab and card looked exactly as inert as the background behind it.
  Go through `.cursor(_:)` / `.plainButton()` in `Cursors.swift`, never a bare
  `.onHover { NSCursor.push() }`: the tracking area it installs is
  `.activeAlways`, and Gizmate's panels are non-activating in an app that is
  usually not the active one, where an active-app-only area is silent. It also
  answers `cursorUpdate` rather than pushing a cursor it has to remember to pop
  — a view torn down mid-hover cannot leak the wrong pointer for the rest of
  the session.
- **A list the user keeps is ordered by the user, not by a clock.** Notes
  sorted themselves by `updatedAt`, so the card being typed into jumped to the
  top and the list rearranged itself while it was being read. Newest on top (a
  new note appears under the `+` that made it), then whatever order it was
  dragged into (`NotesStore.move`); editing moves nothing.
- **A key monitor matches the physical key, never the character.**
  `charactersIgnoringModifiers` ignores the modifiers, not the layout: ⌘V is
  "м" on a Russian layout and a jamo on a Korean one. A watcher keyed to `"v"`
  does nothing whatsoever for anyone not typing in English, and it reads as
  "paste is broken" rather than as anything about layouts. Match the key code
  through `Carbon.HIToolbox` (`kVK_ANSI_V`, `kVK_Escape`), the way
  `GlobalShortcutModels` does.
- **A text field takes typing and pasting, never a drop.** A text view
  registers for file drops and inserts the path, and being the deepest
  registered view it takes the drop before any target around it is asked.
  `PlainTextView` registers for no dragged type at all, in an override of
  `updateDragTypeRegistration()` rather than a call after init: AppKit
  re-registers on every editability or window change, and a one-time
  `unregisterDraggedTypes` was undone before the first drop landed. The shared
  field editor an `NSTextField` edits through is a text view too, and a field
  editor of our own is not an option (SwiftUI's `TextField` force-casts the
  window's editor to a private class and aborts on anything else), so
  `PlainTextView.trimFieldEditorDrops` trims whichever editor goes live,
  app-wide from launch.

## 7. Depth & Surface

### Strategy

Mixed, but constrained: real `NSVisualEffectView` glass at the window layer, translucent tonal card fills inside it, and one-pixel hairlines for structure.

| Level           | Value                                   | Usage                   |
| --------------- | --------------------------------------- | ----------------------- |
| Sidebar         | `NSVisualEffectView.Material.sidebar`   | Behind the sidebar      |
| Content         | `FlowTheme.pane` (black 28% dark, 4% light) + 8% hairline over the glass, 16pt corners, 10pt inset | The page beside it (`DetailCard`): darker than the sidebar, so the sidebar reads lighter |
| Group           | `tertiarySystemFill`, 10pt corners      | `SubCard`, a group of rows |
| Hairline        | `separatorColor`                        | Separators              |

### Rules

- Do not introduce generic drop shadows.
- Use tonal fills and hairlines for hierarchy.
- Keep card radius aligned with existing component radius unless changing a whole component family.
- **Corners are concentric** (Vadim, 2026-12-11: "the radius depends on where the centre is").
  A shape that lies along its container's edge shares the container corner's centre, so its
  radius is the container's radius less the gap between them, as in macOS 26. One fixed radius
  for every card is the first thing that gives a panel away: an 18pt module in a 14pt window is
  rounder than the window it sits in.
  - Native: the content pane's 16pt is a 26pt toolbar window less its 10pt inset. A group inside
    a pane takes the pane's radius less the pane's padding.
  - Gizmos: Gizmate sets `--window-radius` to the real corner of the ring window (24pt,
    `WebGizmoPanel.cornerRadius`) or edge panel (`WebGizmoView.windowRadius`, set by the dock).
    The kit's `--concentric` is the window's radius less 12pt at the page's edge, less 24pt
    inside a module or card; modules, cards, code blocks and any surface a gizmo draws along an
    edge use it, never a number. A menu highlight, 4pt from the edge, is the radius less 4pt.
  - What does not lie along an edge keeps its own shape: an avatar is round, a thumbnail or
    chip inside a row has a small fixed radius.
  - When a host's corner changes, change it in one place and pass it on; do not retune the
    shapes inside.

## 8. Scrollers

**Thin, overlay, auto-hiding, light knob. Everywhere, no exceptions.** A scroller
that holds a track open while nothing is scrolling is the loudest thing in a
small panel, and macOS's "Show scroll bars: Always" turns that on for a large
share of users regardless of what looks right.

**Vertical only. Nothing ever scrolls sideways.** A panel lays its content out
at exactly its own width, so a long link or title wraps instead of widening
the page. Content wider than its panel is a layout bug, never a scroll.

| Context                           | How                                                                                   |
| --------------------------------- | ------------------------------------------------------------------------------------- |
| SwiftUI `ScrollView`, main window | `.background(ScrollerConfigurator())` inside the content                              |
| An `NSScrollView` you own         | `scrollerStyle = .overlay`, `autohidesScrollers = true`, `scrollerKnobStyle = .light` |
| A gizmo page (WKWebView)          | Nothing to do: the kit hides WebKit's scrollbars and draws its own overlay thumb (`.g-scroller`). WKWebView keeps a track open even when macOS prefers overlay, and a styled `::-webkit-scrollbar` always takes room, so never style one |

- **A scroll view nested in a list must pass the wheel through.** An
  `NSScrollView` swallows `scrollWheel` even with nothing to scroll, so a text
  editor inside a card stops the list dead wherever the pointer rests. Forward to
  `nextResponder` unless the editor is first responder — being edited is the one
  case with a real claim on it. `PassthroughScrollView` does this and
  `PlainTextEditor` uses it.
- SwiftUI's `TextEditor` re-applies its own scroller config on every update, so
  nothing set on it sticks. Use `PlainTextEditor`, which owns its
  `NSScrollView` — and which also avoids the bug where dismissing a panel
  containing a SwiftUI `TextEditor` leaves the main window swallowing clicks.

## 9. Glass surfaces

- **Never animate a glass view's frame on close.** Glass takes its shape from the
  model frame and teleports on frame one of a closing animation, popping a disc
  at the panel's centre. Opening may animate a frame; closing fades in place and
  orders out. This cost the ring a rewrite.
- **Glass that moves is moved by an ancestor's transform.** A standalone glass
  view follows the transform and opacity of the layers above it. Inside an
  `NSGlassEffectContainerView` it does not: the container draws from frames.
  The ring's discs are standalone for that reason (§6).
- **No glass inside glass.** A panel is one glass surface; controls on it are
  drawn with tint, not with their own material.
- **Buttons on glass are tint-only — no plate.** A filled rounded rect on glass
  fights the shape it sits in and has to be clipped against the panel's corners.
  Show state with the icon's tint (`ink` active, `inkSecondary` resting).
- **A background is a state, not a shape.** A control rests bare and takes a
  fill only when it has something to say: the pointer is on it, it is the one
  selected, or it is armed to destroy something. A row of chips each in its own
  painted capsule is six pills competing with the content while saying nothing
  the labels don't — and the same disc drawn filled whether or not it is
  hovered is a permanent grey circle. `ResetDiscButton` and `RowIconButton`
  follow this.

## 10. Panels that touch the bezel

- **Square the corners that meet the screen edge, and flare them inward.** A
  rounded corner flush against the bezel reads as a gap.
  `DockGeometry.panelPath` (the top panel) and `DockGeometry.toolbarPath` (a
  side toolbar) build the concave shape and `GlassHostView(cornerPath:)` takes
  it as a mask. `CALayer.cornerRadius` can only round outward, so a concave corner
  needs a path.
- **No window shadow.** macOS pairs a shadow with a thin light rim, and on a
  panel hugging the bezel that rim reads as a border along the screen edge.
- **Slide in from the bezel, and leave the way you came.** Arriving from
  off-screen is what makes a panel read as coming out of the edge rather than
  being placed on top of it; retracting into the same edge — accelerating out,
  the mirror of the decelerating arrival — is what keeps it one thing moving
  instead of two effects sharing an edge. Every dock arrives and leaves that
  way, the top one downward. The top dock once faded in at its final frame
  because translating the whole shelf felt late; Vadim preferred it to come
  down out of its edge the way the sides come out of theirs. What makes the exit safe
  is that it is a pure _translation_: liquid glass takes its shape from the
  model frame and teleports on frame-one of a resizing close, so a shrink still
  pops a disc at the centre, but a window that only moves carries its glass
  along unchanged. The retraction is measured from wherever the panel
  currently is, not from where it opened, so a side dock dragged halfway to its
  bezel by hand carries on in that same direction rather than snapping back to
  finish the trip.
- **A frame animation is for one object resizing, not for one object becoming
  another.** The tab strip is the trigger, not a small version of the panel.
  Morphing the two once stretched a 40pt tab into a 380pt panel, dragging the
  glass the whole distance and laying out squashed content at every frame of
  the trip. The rail stays where it is and only the panel's surface fades in or
  out beside it (§12).

## 11. Dock behaviour

- **A peek closes itself; a window the user opened does not.** The notch and the
  side tab strips come and go with the pointer. An expanded side dock stays until
  dismissed on purpose — dragged shut by its handle, or Escape. Clicking into
  another app is how you _use_ what is on the edge, so it must not dismiss it.
- **How a dock closes is the user's call, per tool.** It was decided by which
  edge it was, then made a per-edge choice, and both were wrong in the same
  direction: an edge holds several tools, and a chat you type into and a file
  shelf you glance at want opposite answers while sitting an inch apart on the
  same bezel. `DockStore.dismissal(of:on:)` is keyed by tool, and the control
  is the pin on the tool's own tile in the Edges figure, on the thing it is
  about. The edge still supplies the _default_, because that part really is
  about the edge's shape: the notch is a glance, the sides are somewhere you
  work. Absent means "whatever this edge does", so a tool dragged to another
  edge picks up that edge's habit rather than carrying a choice it never made.
  `EdgeDockController.staysOpen` reads the tool currently expanded, and the
  pointer-left timer and the outside-click monitor both ask it.
  The tab strip stays a peek whatever it says: it is the thing you aim at to
  open a dock, not the dock.
- **A tab opens by being pulled as well as clicked.** A tab sticking out of the
  bezel looks like something you take hold of. `DockTab` fires the same pick
  once the drag has travelled 16pt off the edge. Simultaneous with the button
  rather than replacing it: a press that never moves stays a press, and a pull
  that ends back inside the tab firing both costs nothing, since `transition`
  refuses a state it is already in.
- **A button is dragged along its column into a new order.** As a messenger's
  sidebar (Vadim, 2026-12-17): the carried button follows the pointer, the
  others step aside, and the drop writes the edge's order to `layout.json`,
  as the Edges figure's rails do. Every look has it (`DockReorder`): the
  Glass orbs move their discs by layer transform and swap frames on the drop
  (§9), the SwiftUI columns by offset. The press that ends a drag is not a
  click.
- **The open tab is the way out.** Clicking the active tab again closes the
  panel, on the sides and on the notch's round buttons, and Escape closes any
  dock. The grab bar on the inner edge (`DockDragHandle`, drag toward the bezel
  to close) was removed on 2026-12-09: Vadim found it unneeded, and a 14pt
  gutter down every pinned panel cost content width for an exit the tab
  already gives.
- **The page holds itself off the glass; the panel adds nothing.** Every
  resident is a gizmo page, and the kit gives its body 12pt of padding, the
  same gutter a ring window and a desktop widget have.
  `DockGeometry.contentMargin` is 0 for that reason: while it was 14, a docked
  page sat 26pt off the glass and the same page sat 12pt off it in a window, so
  one gizmo read as two designs. One gutter, owned by the kit, in every place.
- **A full-bleed subview of an animated panel gets its frame set on every
  resize.** Not an autoresizing mask, and not constraints either — both were
  tried and both failed here, for different reasons. A mask drops its deltas
  when an in-flight `animator().frame` animation is interrupted, which a dock's
  is on every hover cycle; that is why `GlassHostView` heals its own subviews
  in `resizeSubviews`. Constraints against a borderless panel's content view do
  not re-solve, because nothing in that subtree triggers a layout pass when the
  window is resized with `display: false`, which is how a dock arrives.
  `DockContentView` does the one thing that survives both.
  The failure looks exactly like a content-layout bug and is not one: the glass
  sits at whatever size it happened to have when it was installed, and the
  content lays out correctly inside that. Four rounds went into content-layout
  theories before anything was measured, and the measurement took one run —
  `EdgeDockController.debugRevealCycle`, behind `GIZMATE_DOCK_DEBUG`, opens and
  closes each dock and prints every frame that is meant to be full-bleed. It
  read `panel=380x520 glass=380x189` on the first try. Reach for it before the
  fifth theory, not after: a cumulative shrink is precisely the bug a person
  cannot report accurately and a screenshot cannot show.
- **The rail and the resident are laid out with plain constraints.** This broke
  twice, in opposite directions, and both times through `NSStackView`. It
  centres arranged views at their intrinsic size on the cross axis, and an
  `NSHostingView`'s intrinsic size is whatever its SwiftUI content would ideally
  be — so the content took its own height rather than the panel's and sat
  halfway down an empty panel. Pinning each view to the stack's cross axis
  fixed that until the rail's own intrinsic height stopped being flexible, at
  which point the content collapsed to two lines. `expandedView` uses plain
  constraints now: the rail is a fixed breadth on the bezel side, the content
  takes the rest, and nothing negotiates. Reach for a stack when the
  arrangement is genuinely a list; two views whose sizes you already know is
  not that.
- **A top dock comes out of the top edge; what it shows starts below the
  notch.** The panel starts at `screenFrame.maxY`, so it reads as the notch
  growing: black at the bezel, lightening downward. Its first
  menu-bar-height points are physically behind the housing, so
  `EdgeDockController.topContentInset` moves the resident, never the surface,
  below it, and is added to the panel's height so the resident keeps its full
  height. A version that hung the panel 8pt under the menu bar instead was
  rejected the same day: a panel with a gap above it reads as a window placed
  under the notch, not as something coming out of the edge.
- **A top dock is as tall as its resident asks.** `DockItem.preferredTopHeight`
  lets a resident answer at the width its content will get (a web gizmo answers
  with the height of its `size` in `gizmo.json`), and `EdgeDockController` puts
  back around that answer everything `install` takes off the panel: the margins
  and the tab columns. Only a top dock asks: a side dock
  runs as tall as the screen allows.
- **Never auto-close over a text field.** While the panel holds key focus in an
  `NSTextView`, the pointer is parked elsewhere by definition, and closing throws
  away what was typed.
- **Horizontal distance decides a side dock, never vertical.** How far down the
  screen the pointer is says nothing about whether it is heading for an edge.
- **A menu on screen suspends a peek's hover logic.** A context menu is its own
  window, so the pointer moving onto it reads as the pointer leaving the panel,
  and a dock would close underneath the menu the user is still choosing from.
  `EdgeDockController` watches `NSMenu.didBeginTracking` and ignores pointer
  moves until it ends.
- **Say which one is open with a shape, not a shade.** `DockTabStrip` marked
  the active tab by tint alone — `ink` against `inkSecondary` — on the argument
  that the glass is already the surface being pressed and a plate fights the
  flare it sits in. That argument is right about a hover treatment and wrong
  here: two greys 0.25 of alpha apart, at 15pt, on translucent glass, over an
  arbitrary desktop, tell nobody which tool they are looking at. Gizmate has no
  colour accent to reach for (§2), so the rail's active tab carries a filled
  plate. The peek strip does not, and not for consistency's sake: nothing is
  open yet there, so it has nothing to mark.
  Size and position stay identical between the two, and that is the harder
  rule: expanding a dock must not move its icons. The rail briefly used tighter,
  squarer tabs grouped at the top, on the reference of web navigation rails —
  the wrong reference, because those are navigation for a whole app with nothing
  before them to stay continuous with. Here the peek strip is where the tool was
  picked seconds earlier, so repeating its exact rhythm is what makes the two
  read as one control growing rather than two swapping.
- **Opening a dock from anywhere opens it onto its resident.** Every other way
  into a dock is the pointer arriving, so by the time the panel exists the
  pointer is already at the edge. A shortcut, or a page calling
  `gizmate.show()`, comes from anywhere, so `EdgeDockController.reveal(itemID:)`
  has to expand the dock and hand it the keyboard itself.
- **Whatever starts a screen capture is what dates it.** A docked chat (Ask)
  is already open, and a permanently armed full-screen canvas would swallow
  every drag on the desktop. So there are exactly two triggers, and each one
  dates its own shot. The camera captures at send. The pencil captures on
  **press**, and that is not a detail: strokes are composited into a frame
  taken earlier and line up with what is underneath them only while the two are
  moments apart, so a shot taken at send would be of a screen the strokes were
  never drawn on. Arming is what pins the frame.
  It follows that an answer's shapes need a life of their own once the surface
  showing them stops closing. They clear on the next send, on arming the pencil,
  and on Escape.
- **Escape clears the shapes, wherever you are, and it is not a layered
  dismissal.** The layer ignores mouse events by design, so a keystroke is the
  only exit it can own, and it needs a local monitor as well as a global one:
  the edge dock is key while its chat is open, and a global monitor never sees
  that Escape. That was the bug — Escape closed the dock and left the shapes
  standing over the screen with nothing left to explain them. Neither monitor
  consumes the event. One Escape means "clear this answer", and whatever else
  it meant on the way past still happens.
  Dragging the dock shut is the other half of that rule and deliberately does
  **not** clear them: circling the button you have to click is only useful if
  you can then put the chat away and click it.
- **Edges is a picture of a screen, not a list of edge names.** Three cards
  headed "Top", "Left", "Right" made a person translate three words back into a
  picture of their own monitor before they could decide anything.
  `EdgesDiagram` draws one screen with a rail on each edge a dock can hang off,
  and every gizmo that can wait on an edge is on it exactly once: on a rail, or
  in the middle — which _is_ "not on an edge" (`off` in `layout.json`), not a
  fourth place. That is why dropping in the middle is still the only way back
  off an edge: a rail tile carries no picker, because a picker would fight the
  tile's own drag for the same click. The drag is its own `DragGesture`, as the
  ring figure's is, rather than `.draggable`: SwiftUI's drag and drop goes
  through the pasteboard and needs a content type declared in an Info.plist a
  `swift run` build does not have, so every drop silently did nothing.
- **The top holds several, in a column inside its panel.** It has no tab
  strip, so its tools sit as 32pt square buttons in a column on the leading
  side of the open panel's own glass (`DockRoundTabs`), in the order of the
  Edges figure's top rail, and the panel is wider by that column. The open one
  carries the quiet fill a side rail's active tab does; the rest rest bare.
  Hovering the top opens the tool used last; one tool alone wears no column.
  Until 2026-12-09 they were 44pt round buttons floating in a column on each
  side of the panel; Vadim asked for them inside it. The top held exactly one
  until 2026-12-03, and a drop there evicted the occupant.
- **The top is a glance, so it is short.** A gizmo whose own `place` is a side
  and that `layout.json` puts on the top is 320pt tall there
  (`DockGeometry.topDefaultHeight`), not the side's full 514pt; only a gizmo
  that names `top` sets its own height. Homebrew moved up made a panel taller
  than half the screen.
- **Tools shows every gizmo once, as a gallery of its own pictures.** Ring and
  Edges are pictures of places, so a gizmo that is in neither (one switched
  off, and every background one) was on no page at all. Each card is the
  gizmo's `.gizmate/preview.png` (its icon when the preview is one flat colour,
  as a ring tool's is before it runs), its name and its real place ("Ring ›
  More", "Right edge", "Desktop", "Background"), dimmed and marked Off when off.
  The agent's own tools come first, under "Made by your agent", then "Built
  in"; a search and the place filter sit on top. A click opens a sheet with
  everything one tool takes: the switch, its shortcut, Open, Edit with Agent
  (Home, with a request about it in the composer), Show in Finder and Delete
  (to the Trash). The switch is `off` in `layout.json`: off takes the gizmo off
  the ring and every edge, on lets its own `place` bring it back, so the three
  pages and the agent never disagree. It replaced a list on 2026-12-09: 53 tall
  rows of a name and a switch showed seven tools a screen, all alike, with
  nothing to do but a switch the graphite accent made unreadable.
- **One tool never configures itself in the main window.** A tool's own
  settings live in its own panel, beside what they change; a second view onto
  the same settings elsewhere is two places to keep in sync. A settings card
  whose whole content is "go to Edges" is a signpost, not a setting.
- **Dropping files in follows Finder, because a folder on an edge shows
  Finder's folders.** A drop onto a view of a real directory is the same act as
  a drop onto a Finder window and gets the same rule: within a volume it moves,
  across volumes it copies, Option always copies. The same gesture doing two
  different things depending on which window caught it is the thing to avoid,
  not the extra branch. A drop back into the folder something already lives in
  is Finder's no-op too, except under Option, where it is a deliberate
  duplicate.
  Nothing is ever overwritten. A drop has no undo and is aimed by hand, so a
  name already in use takes Finder's suffix — `a.txt` becomes `a 2.txt`, and
  `a.tar.gz` becomes `a.tar 2.gz` because the last extension is the extension.
  `FolderHubDrop` keeps the two decisions that matter — which operation, which
  name — as pure functions, so both are pinned by tests rather than by a
  careful read. The work runs off the main actor, because copying a folder is
  unbounded and the panel that accepted the drop is the one that would freeze.
- **The right-click menu on a file is Finder's subset, not Finder's menu.** No
  API hands over Finder's own menu, so `FileActionMenu` builds its own: Open,
  Open With (from `NSWorkspace.urlsForApplications(toOpen:)`, the list Finder's
  submenu is built from), Get Info, Show in Finder, Copy, Rename…, Move to
  Trash. Get Info is the one item with no framework behind it: it is an Apple
  event to Finder, which is why the filename is escaped on the way into the
  script rather than interpolated. A menu over several files acts on all of
  them, and the item says so ("Open 9 Items") rather than let the user find out
  after.
- **Files can leave a shelf as well as arrive.** Move to Trash was absent while
  the folder hub was only a hand-off shelf: something whose job is passing
  files to other apps should not be one stray click from deleting them. Taking
  drops is what changed that — a place you can put files into and cannot take
  them out of is a one-way drawer. The stray-click objection is answered by
  where it puts them: `NSWorkspace.recycle`, so the file is in the Trash with
  Put Back working, never `removeItem`. The word on the menu says so too.
  The shortcut is ⌘⌫ and never bare ⌫, and it does nothing with an empty
  selection rather than falling back to whatever the pointer is over: a
  destructive key acting on something you did not choose is the one miss the
  Trash does not excuse.
- **Renaming is an alert, one file at a time.** Not a field inside the card:
  the card sits in a panel that closes when the pointer leaves and is not key
  until clicked, and a text field under both of those loses what was typed.
  `FileActionMenu` offers Rename… for a single file only, as Finder's own
  menu does, activates the app for the duration (an alert in an inactive app
  takes no typing) and hands focus back after through `SelfActivationGuard`.
  The alert sits one level above the panel it came from, since a dock floats
  above where an alert opens, and a dock waits while it is up rather than
  closing under it. The stem starts selected, the extension does not: the
  extension is the part people change by accident. A slash is refused, because
  a name with one is a path and "rename" would become a move.
- **An irreversible removal is armed, then confirmed — never revealed on
  hover.** A hover-revealed ✕ on a folder chip sat one stray click away from
  removing a folder the pointer was only reaching past. So a double-click arms
  the chip instead (`danger`, ✕ inserted) and the ✕ is what removes. Arming is
  a state the user asked for and is looking at, which is why the ✕ is inserted
  rather than faded in: the row shifting under a chip that just turned red is
  the feedback. Leaving the chip disarms it, so an armed chip can't be stranded
  red with no way out but deletion. One route to an irreversible action is
  enough.
- **Every window a ring press opens closes the same way.** It wears Gizmate's
  bar, drawn as a macOS panel's: ✕ on the leading side, the tool's name in the
  middle, a pin on the trailing side, and pressing the bar moves the window
  (`WebGizmoWindowBar`). A click anywhere else closes it unless it is pinned;
  ✕, Esc and ⌘W always do. This holds for the window at the pointer and for one
  a gizmo opens with `show()`, which used to stay until Esc and had no ✕, so a
  window that was not key could not be closed at all. ⌘Q is not one of them: on
  a Mac it quits the app.
- **Every hosting view in a non-key panel takes the first click.** A dock is
  a `.nonactivatingPanel` that opens on hover, so its window is not key when
  the first click lands, and AppKit asks the view under it whether it wants
  that click or whether it is only there to make the window key. A plain
  `NSHostingView` says no, and the first press is spent on the window.
  `FirstMouseHostingView` is the hosting view for the tab rail; a new SwiftUI
  surface in any non-activating panel uses it, not `NSHostingView`.
- **A file brought to a tool's button springs it open.** Held over a button
  (round in Glass, a tab in Black) for half a second, the tool opens, as a
  Finder folder or a Dock app does; dropped on the button, the files go to the
  tool as a drop on its page (`tab: true`). That is how a file moves from one
  tool to another on the same edge, Files to Cloud, without leaving it, and how
  a file from Finder reaches a tool whose panel is closed. Only tools whose
  page hears `drop` take files; the others still spring open. The button glows
  in (120 ms) and swells to 1.08 on a spring while a file is over it, blinks
  (1.08, 1.16, 1.0 in 280 ms) as it springs, and the panel cross-fades to the
  new tool (220 ms) rather than cutting: a switch the person did not click
  should not look like a jump. It is AppKit (`DropHostingView`, registered for file
  URLs), not SwiftUI's `.onDrop`: inside the dock's hosting views `.onDrop`
  never fired (2026-12-11). Both looks draw their buttons differently
  (`DockOrbs` for Glass, `DockTabStrip` for Black), so a change to how buttons
  behave goes in both.

## 12. Edge surfaces

Every dock has one of two looks, chosen once for all edges on the Edges page
(`DockStore.style`, `edges.style` in settings.json). Vadim asked for both on
2026-12-09: one look per screen, never mixed, because two shapes of the same
thing side by side read as two apps.

- **Glass, the default.** Apple's own Liquid Glass (`NSGlassEffectView`,
  regular style) with nothing of ours on top, and nothing touching a bezel. A
  side edge has no strip: at the bezel its tools fly out as 40pt round glass
  buttons (`DockOrbs`), top first, 45 ms apart, each on a spring, held 10pt off
  the edge and centred on the screen. A button opens its tool in a rounded
  panel (24pt corners, the ring window's, so a page's shapes are concentric with it) 10pt beside the buttons and centred on them; the buttons
  stay exactly where they flew to, the open one on a quiet fill (the ink at 18%, its icon at full ink). The top
  opens a rounded rectangle 8pt under the menu bar, centred on the notch, with
  its switcher column inside. A floating panel arrives by fading in while it
  drifts 14pt off its edge into place (0.36 s), and leaves by drifting 10pt
  back toward it as it fades, accelerating, in 0.2 s (exits are shorter than
  arrivals), since it was never part of the bezel. On close the buttons fly
  back the way they came, last out first in, while the panel beside them
  leaves toward the same edge; clicking the open tool's button takes the panel
  away the same way, and a press on another button during that brings it back
  from where it is. Every one of these moves is an additive layer animation on
  an ancestor of the glass (§9), never the window's alpha or frame: animating a
  fresh window put the whole top panel on screen in one frame (recorded at
  60 fps), which read as it snapping open, and the top's close stepped the
  window's frame on the main thread until 2026-12-14. A disc's own frame never
  moves.
- **Switching tools in an open dock changes the page and the selection, nothing
  else** (council, 2026-12-14). The glass, its buttons and the panel stay; a
  rebuild of all of it per switch was a hard cut. On the click's frame the
  selection moves (`DockPick`, observed by every button). The top's buttons
  share one glass, so one quiet fill (the ink at 18%, so light on dark glass
  and grey on glass gone light over a bright desktop, where white vanished;
  the picked icon at full ink, a Tahoe sidebar's selection) slides there, with the bright icons drawn
  through a mask that moves with it. A white plate there was the loudest thing
  in the panel and made its 6pt sides read narrower than the 12pt above it
  (Vadim, 2026-12-14). The buttons sit 12pt off the glass on every side, the
  page's own gutter, with a 12pt radius (24 less 12): concentric with the
  panel's corner and the same shape as the cards beside them. An 8pt radius at
  6pt and 12pt off the corner did not follow it. It takes the panel height's own curve and
  0.22 s, from the click, so the two settle together; a plate on a
  slower-starting curve (the kit segmented control's) stood still for two
  frames while the panel moved. The column sits at the top of the page, level
  with its gutter (Vadim, 2026-12-14): centred on a page whose height changes
  per tool, every switch moved the buttons out from under the pointer. The side discs are separate glass with desktop between them, so the
  plate fills the new disc and empties the old one in place, 0.18 s, as
  Control Center's circles do; a plate crossing bare desktop would be a white
  disc floating loose. The page changes in `DockPageSlot`: the old one fades
  out from the click in 0.12 s, the new one fades in over 0.2 s once it has
  drawn, so two pages never sit half on half. No slide and no scale on a page:
  tools are peers, not a stack, and a page's edge shapes are concentric with
  the glass (`NSTabViewController`'s crossfade, System Settings). A page still
  fading out is faded back where it is, never rebuilt: each tool has one live
  `WKWebView`, and moving it blanks it for a frame. Under Reduce Motion the
  plate jumps and the fades stay.
- **A gizmo's own window is an edge panel off the edge** (Vadim and council,
  2026-12-17). `WebGizmoPanel`, the window a ring press, `show()` or a widget
  gets, is the same `GlassHostView` Liquid Glass as a floating panel, with the
  window's shadow off and the same 64pt margin for the glass's own, so it
  wears Apple's rim and no dark outline (`.hudWindow` with the window's shadow
  drew one). `surface` is the glass: `frame()`, `show({frame})`, `resize` and
  layout.json mean it, and the window takes the pointer only over it. Its bar
  stays, unlike an edge's, because nothing else closes, pins or moves it: 36pt
  on the glass, ✕ and pin 24pt round buttons 12pt off the corners (concentric
  with them), the name 11pt medium between, drawn as §9 says (bare, 8% on
  hover, the 18% quiet fill when pinned, never the accent), in SwiftUI as the
  edges' are: an `NSButton` there drew a hover of its own. A page's own buttons
  (`gizmate.bar`: `ui.answer`'s Copy and Replace) sit before the pin, never in
  a row under the bar. It arrives fading
  in as it settles 8pt (0.24 s) and leaves drifting back as it fades (0.16 s),
  by the glass's layer. A bar of round discs beside it, as a side edge's, was
  the other proposal: heavy beside a 240pt thumbnail at the pointer.
- **Black.** Flat black, no material (`GlassHostView(solidColor:)`), in the
  bezel shapes below: the strip and toolbar flaring into the edge, the top
  flush with it. This is the look the rest of this section describes.

Under Black, the shapes: a flared shape is a mask on `GlassHostView`'s layer. Content and toolbar are separate surfaces with
an 8pt transparent gap. Side panels request 414 × 520pt, clamped to the display
(a 360 × 514pt page, `DockGeometry.sideContentSize`),
with 12pt corners; the top panel is 620pt wide, a 596pt page (and 44pt wider for its
switcher column when it holds several), as tall as its resident asks, flush
with the bezel and rounded below. Keep the original tab treatment and keep its icons at the same
screen coordinates in peek and expanded states. The side surface begins at the
visible body top of the toolbar (6pt below its flare frame) and extends
downward, clamped to the visible screen. Side toolbars use the original curved
bezel flare with compact sizing, 15pt icons, 40pt square buttons, 6pt
horizontal active-plate clearance and 9pt vertical frame insets (6pt visible
clearance after the flare and plate inset), and a light active plate with a
dark icon. Peek and expanded toolbars share these metrics.

A gizmo's `size` is the size its place really gives it. `WebGizmo` sets a
docked gizmo's size to the dock's own (`sideContentSize`, `topContentWidth`),
so `.gizmate/preview.png`, which is drawn at `size`, shows what the panel
shows. Before, a side page was previewed 560pt tall and shown 486pt, and a top
page asked for 720pt and got 568: the agent checked a picture nobody saw.

A docked gizmo page is transparent and sits on that surface. The top edge has
no toolbar: its surface opens directly on hover, onto the tool used last. Side edges keep their toolbar
even with one resident, and only the surface fades when opening or closing from
the toolbar. `GIZMATE_DOCK_DEBUG=right` (or left/top), with optional
`GIZMATE_DOCK_DEBUG_DWELL=30`, allows visual inspection without changing
placements.

## 13. Reuse before variants

Before writing a second version of a component, check whether the first already
adapts. Where a real difference exists, make it a parameter and attach the
reason, rather than shipping a second component that drifts out of step with
the first.

## 14. A settings page states its values; it does not lay out its fields

A panel with more than about four settings shows each one as a **row carrying
its current value**, and opens that row to the control.

The alternative — every field expanded, each under its own heading and
paragraph — fails twice over in a narrow panel. Nothing can be **found**:
seven sections meant roughly a screen and a half of configuration below the
fold with nothing naming what was down there. And nothing can be **read**: a
paragraph per section plus a hint per field is a uniform grey texture, and
uniform is the one thing hierarchy cannot be. Both are structural. Neither is
reachable by adjusting spacing.

- **The closed row must state the real value, never that one exists.** "Not
  set", "12 lines", "120s · network", "Failed" — a row reading "Configured"
  puts the page back where it started, because the only way to check would be
  to open it. This is what makes the collapsed list _be_ the settings rather
  than a table of contents over them.
- **The explanatory sentence belongs inside the row, not above the group.** It
  is what you want while deciding and at no other time. Printed permanently it
  is the texture described above; printed on open it answers the question you
  just asked by opening.
- **One row open at a time.** The closed rows are the only thing keeping the
  whole configuration on one screen, so closing the previous one is the
  mechanism, not a restriction.
- **A warning is not a value and does not collapse.** A row is for something
  the user set; a notice is for something they need to have read, and one
  hidden behind a chevron has not been read.
- **Do not put a disclosure inside a disclosure.** Inside a row that already
  opens, a Change/Done toggle of its own is two clicks to reach one control.
  The row's own expansion is the disclosure.
- **Say each fact once.** A name stated in the header, again in a summary card
  and again in a field is three things to read and to keep in step.
- **A model tier is chosen by the weight of the work, and a tier with no work
  is not a tier.** `ModelUseScope` is `fast` (runs on every selection and wants
  to be cheap), `standard` (the conversation and screen questions) and `deep`
  (hard, unattended work). Vision is a _requirement_ of `standard`, not a tier
  beside it, because the only jobs that are handed a picture are the ones in
  that row. `deep` exists because its absence was a bug: the heaviest job ran
  on `standard`, inherited a vision filter it had no use for, and landed on a
  small local model that could not hold it. The rule the tier encodes: never
  let a constraint that belongs to one job decide another job's model.
  Before adding a fourth row, name the work that would sit in it. A tier whose
  subtitle describes nothing the app does is a setting every user has to read
  and nobody can answer.

## 15. Copy

Never write "translate", "translation" or "translator" in anything the user
reads. Prefer results, replies, output. Code identifiers are exempt.

Never write an em dash in anything the user reads. Split the sentence instead.

## 16. A note keeps its pictures as files, and shows them through Quick Look

- **The plist holds ids, the disk holds pixels.** Notes persist to
  `UserDefaults`, and that plist is rewritten whole on every edit; a picture
  inside it would be re-serialised per character typed. `Note.images` is
  `[UUID]`, each naming two JPEGs under `GizmatePaths.noteImages` that
  `NoteImages` writes at attach: the full one in `ChatImage`'s encoding (fitted
  to 2048px, alpha flattened), and a thumbnail, because a list re-rendered on
  every keystroke cannot decode a 2048px file each time.
- **The full view is the system's.** `gizmate.quickLook` opens
  `QLPreviewPanel` (`NoteImagePreview`), the panel Finder opens on the space
  bar: it zooms, pages through the pictures on the arrow keys and closes on
  Esc. A picture window of Gizmate's own would be a second, worse copy of that.

## 17. The first run is one window, then Home

What a person sees the first time Gizmate launches, in this order and
nothing else: what Gizmate is, in one line; the two permissions and why;
then Home.

- **One line before anything is asked for.** The window's title is the
  sentence "Gizmate is where the things your agent makes for you live.", in
  the H2 serif (§3), above the checklist rather than a heading about the
  checklist. "Give Gizmate the access it needs" was what it said, and it said
  nothing about what Gizmate was. The subtitle joins the line to the grants:
  the things the agent makes act on what is in front of the person, and that
  is what the permissions are for.
- **Two permissions, asked the way macOS asks.** Accessibility and Screen
  Recording, as cards named for the row the person has to find in System
  Settings, each with its reason ("To read the text you select in any app,
  and to put a result back in its place."; "For gizmos that take a
  screenshot, and only the area you capture."). The right column is a drawn
  preview of the dialog and the settings list, never a screenshot: a picture
  of another app's name in a permission prompt is worse than a flat mock that
  says Gizmate. Every other permission a gizmo can need (Calendar,
  Automation, Microphone, Full Disk Access) is asked the first time that gizmo runs and is
  not a step here.
- **The last step is Home itself.** The window closes when both grants land
  or on "Set up later", and the main window opens once, on Home. Onboarding
  draws nothing of Home's; a second copy of Home is a second thing to keep in
  step with it. Nothing else opens at launch.
- **No tour.** The intro clip and the feature videos were the old product's.
  What Gizmate does is what the agent builds.
- **Home is a chat, laid out as Orca's and T3's are** (Vadim, 2026-12-09: "a
  GUI, not a TUI, just an interface like Orca or T3, not our own harness").
  One 736pt column; the person's messages as right-hand bubbles, the agent's
  as plain text; tools as one-line rows (icon, Orca's verb, target, chevron)
  packed together and opening to their detail; approvals as inline cards; an
  AskUserQuestion card in the composer's place; once a chat has started, the composer pinned under the
  column as Orca's is: a 12pt card with the attachments, the message, and one
  toolbar (+ attach and the permission picker, an icon alone, with Orca's four modes on the
  left; the model with its effort and a round Send, Stop while the agent works,
  on the right). The model popover switches the agent too, from a rail of icon buttons down its side (Orca's marks for Claude and Codex), and lists only what
  each CLI reports (Claude's `initialize`, Codex's `model/list`). Thinking starts at Medium for every model that has it, whatever the CLI's own config says. No header:
  only a new-chat button in the corner once a chat has started. An empty chat
  is one group a little above the middle of the pane: "What should we build?" (no agent named: the composer's model
  button says which), the composer right under it, then "Or start from an idea" with three ideas as rows (a grey
  icon tile, no colour: Vadim rejected tinted tiles, a short name, one line on what it does, and an arrow on hover,
  because a press sends) from a pool of twelve that "More ideas" turns over (six was too busy). The first message
  sends the composer down under the transcript. It used to be pinned to the bottom of the empty pane too, under the
  ideas as cards, which left 150 to 300pt of nothing between them and put the one thing to do at the edge
  (2026-12-15). They are picked to be shown to a friend and
  to be buildable from the components Gizmate has; a press sends the idea's
  full request, so the agent starts building at once. Files dragged over the
  chat blur the whole panel under a "Drop files here" label, and a drop adds
  them to the next message. The whole chat is
  an inset panel (10pt from every edge, 16pt corners) over the window's glass,
  a shade darker than the sidebar (`FlowTheme.pane`) with a hairline. Every other page (Ring, Edges, Tools,
  the settings pages) sits on the same panel: it is `DetailCard` itself. A missing or signed-out CLI fills the pane
  with one install or sign-in step. Copy their choices before inventing one.
- **Reopenable.** Help › Permissions opens the same window in review mode:
  it shows status, never closes itself, and Continue closes it. A window
  that only exists on the first run cannot be checked.
