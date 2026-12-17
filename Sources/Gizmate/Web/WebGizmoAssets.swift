import AppKit

/// The page-side half of a web gizmo: `window.gizmate`, the console capture,
/// a localStorage of its own, the house style, and the README an agent reads.
enum WebGizmoAssets {
    /// What a coding agent started in `~/Gizmos` reads: AGENTS.md (Codex, and
    /// Claude Code through CLAUDE.md's import), the README it points to, and the
    /// `gizmo` skill both harnesses load when asked to build or change one.
    /// Gizmate owns all of them but CLAUDE.md, which is the person's (and their
    /// agent's) to add to, so it is written once.
    @MainActor
    static func writeAgentFiles(into root: URL) {
        let fm = FileManager.default
        let readme = Self.readme.replacingOccurrences(of: "__BUNDLED__", with: WebGizmoLibrary.bundled?.path ?? "(not in this build)")
            .replacingOccurrences(of: "__COMPONENT_DOCS__", with: WebComponentRegistry.docs)
        try? readme.write(to: root.appending(path: "README.md"), atomically: true, encoding: .utf8)
        try? agents.write(to: root.appending(path: "AGENTS.md"), atomically: true, encoding: .utf8)
        try? design.write(to: root.appending(path: "DESIGN.md"), atomically: true, encoding: .utf8)
        // RULES.md is the maker's remarks, kept as a file in Resources so each one is added the day it is said.
        if let url = GizmateResources.bundle.url(forResource: "RULES", withExtension: "md"),
           let rules = try? String(contentsOf: url, encoding: .utf8) {
            try? rules.write(to: root.appending(path: "RULES.md"), atomically: true, encoding: .utf8)
        }
        let claude = root.appending(path: "CLAUDE.md")
        if !fm.fileExists(atPath: claude.path) {
            try? "@AGENTS.md\n\n## Notes\n\nAnything worth remembering about this person's tools goes here; Gizmate never rewrites this file.\n"
                .write(to: claude, atomically: true, encoding: .utf8)
        }
        for harness in [".claude", ".agents"] {
            let folder = root.appending(path: "\(harness)/skills/gizmo")
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? skill.write(to: folder.appending(path: "SKILL.md"), atomically: true, encoding: .utf8)
        }
    }

    static let agents = #"""
    # This folder is Gizmate's

    You are running in ~/Gizmos, the folder of tools Gizmate runs on this Mac.
    The person opened you from Gizmate to make a tool, or to change one they have.

    - Every folder here is a gizmo: a button on the ring (the menu that opens under
      the pointer over selected text, or with a shortcut), a tab on a screen edge,
      a widget on the desktop, or something running in the background. A gizmo is plain web code over
      `window.gizmate`, which is the Mac: the selection, the screen, the person's
      models, their notes, files, the clipboard. README.md is the whole API, how a
      gizmo is placed and how to check it. Read it before building or changing one.
    - DESIGN.md is how a gizmo looks: macOS's own panels, drawn with Gizmate's kit
      of controls. Read it before writing any HTML or CSS, and follow it.
    - RULES.md is every correction Gizmate's maker gave while building its tools.
      Read it with DESIGN.md and follow it, so the person never has to repeat one.
    - The tools Gizmate ships are gizmos here too, listed with what each shows
      under "Learn from the shipped tools" in README.md.
      They are the best examples of how things are done here; read the one closest
      to what you are asked for before writing anything. They belong to the person:
      "make Explain shorter" means editing explain/index.html.
    - Saving a file reloads its gizmo. After every save, read <gizmo>/.gizmate/log.txt
      and look at <gizmo>/.gizmate/preview.png. Fix every error before saying it works.
    - layout.json is the person's arrangement of the ring and the edges. Change it
      only when asked to move something. To remove a tool, delete its folder.
    - settings.json is every Gizmate setting, the same values the Settings pages
      show: general, edges (style glass/black; displays all/main/builtin, which
      screens have edges), languages, models (slot fast/standard/deep: model and
      thinking; `available` lists the models that work now), providers, shortcuts
      (each gizmo's key by its id, and the app's own `ring`, `invisibility`,
      `writingLanguage`; written like ⌃⌥E, ⌥Space, ⌘⌘ for a double tap, Mouse 4,
      3-finger tap; null for none), style per app category, apps per category
      (bundle IDs), aboutYou, dictionary, snippets. "Use that model", "add this
      about me", "give Explain ⌃E" mean editing it. Saving applies it at once and
      Gizmate rewrites it with what it took; a value it refused goes back, and the
      reason is in .gizmate/settings-error.txt, so read that after every save.
      A provider says "set" or "not set": write an API key in place of the status
      to add one, and the file goes back to "set". Subscriptions (openAICodex,
      anthropicClaudeCode through `claude`, antigravity through `agy`) sign in on
      the Providers page and take no key.
    - `connections` in settings.json are MCP servers gizmos call through
      `gizmate.mcp` (treg, Composio, any server with a URL): add
      "name": {"url": "https://...", "auth": "its key"}, where auth is a bare token
      (sent as Bearer) or a whole header like "x-api-key: abc". The key reads "set"
      afterwards, like a provider's. treg and Composio are on the Providers page,
      where the person pastes their own key: when one is "not set", ask them to.
    - Do not edit README.md, AGENTS.md, DESIGN.md, RULES.md or the skills: Gizmate rewrites them.
      Anything worth remembering goes in CLAUDE.md.
    - Gizmate has no chat of its own and nothing here should add one: you are the chat.
    - When done, say in a sentence or two where the tool lives (the ring, which
      edge) and how to use it.
    """#

    static let skill = #"""
    ---
    name: gizmo
    description: Build a new Gizmate tool (a gizmo on the ring, a screen edge, the desktop or in the background) or change, fix, restyle or check one in ~/Gizmos. Use for any request to make, edit or debug a Mac tool, button, panel, edge or desktop widget here.
    ---

    # Building or changing a gizmo

    1. Find the shipped gizmo closest to the request (README.md lists them by
       pattern) and read its gizmo.json and index.html. Read README.md for the API.
    2. For a new tool, make `~/Gizmos/<id>/` (lowercase-with-dashes) with gizmo.json
       and index.html. For a change, edit the existing folder in place.
    3. Use `window.gizmate` for anything on the Mac and plain HTML, CSS and
       JavaScript for everything else. Build the interface from the kit in
       DESIGN.md (buttons, modules, menus, lists, SF Symbols through `data-symbol`)
       so it looks like macOS, and follow RULES.md. Prompts belong in the gizmo, filled from
       `gizmate.context()`. Scripts go in the folder and run through `gizmate.exec`;
       run them in your own shell first.
    4. Save, wait about two seconds, then read `.gizmate/log.txt` and look at
       `.gizmate/preview.png`. A ring-only gizmo previews with sample inputs
       (choose them in test.json) and nothing reaches the person's apps; a resident
       runs for real. Fix what the log and the picture show and save again.
    5. Stop when the log has no errors and the picture is what the person asked
       for. Say where it lives and how to use it.

    If something cannot be done with window.gizmate, say exactly what is missing
    rather than delivering half of it.
    """#

    /// `~/Gizmos/DESIGN.md`: how a gizmo looks. macOS's own panels (Control
    /// Center, a menu bar extra's menu) are the reference; the kit in `css`
    /// draws them. Written on every launch, like README.md.
    static let design = #"""
    # How a gizmo looks

    A gizmo should look like part of macOS: a Control Center module or a menu
    bar extra's menu, never a web page. Gizmate puts the page on the system's own
    dark glass and gives it a kit of controls drawn to Apple's measurements (the
    Human Interface Guidelines, and AppKit's values in Dark Mode). Use the kit;
    write CSS only for layout.

    ## Rules

    1. The page background stays transparent. The glass is Gizmate's; never paint
       a background, a gradient or a shadow of your own, and no glass inside glass.
    2. Colours come from the variables below, never from a hex code. Text is
       `--label`, then `--label-2` for what supports it, `--label-3` for what is
       nearly off. Hierarchy comes from weight and these three, not from new greys.
    3. The accent (`--accent`, the person's own from System Settings) goes on one
       thing per view: the primary button, the selected option, a switch that is
       on. Everything else is monochrome. It is always `--accent`, which follows
       System Settings live: never a colour of your own in its place, Graphite's
       grey included (Vadim, 2026-12-15).
    4. "On" is a shape, not a hue: a white disc with a dark glyph (`.on`), a
       filled switch, a checkmark. Never colour alone.
    5. Type: 13px body (16px line), 15px semibold for a title, 13px bold for a
       headline, 11px for a value under a name, never under 10px. `.stat` (28px)
       is for the one figure a panel is about: a timer, a rate, a result. Weights
       Regular to Bold only. No letter-spacing.
    6. Icons are SF Symbols, always: `<span data-symbol="wifi"></span>`. They take
       the text's size and colour. Outline beside text, `.fill` for a selected or
       on state. No emoji, no icon fonts, no drawn SVG for something SF Symbols has.
    7. One control size per panel: 24px controls (28px with `.large`), rows of 24
       to 28px, never a target under 20px.
    8. Space: the page's own 12px padding is the only gutter, the same in a ring
       window, an edge panel and a widget, so never add an outer margin or wrap
       the page in a card. Inside: 12px in a module, 10px between modules, 8px
       between related controls. Everything starts at the same leading edge; a
       note under a control is not indented. The panel or window already names
       the gizmo: no title heading.
    8b. Corners are concentric, as in macOS 26: a shape that lies along its
       container's edge shares the container corner's centre, so its radius is
       the container's less the gap between them. Gizmate sets
       `--window-radius` to the real corner of the window or panel the page is
       in, and `--concentric` is the right radius wherever you are: the window's
       less 12px at the page's edge, less 24px inside a module or card. Every
       surface you draw along an edge (a card, a preview, a well, a tile) takes
       `border-radius: var(--concentric)`, never a number. What does not lie
       along an edge keeps its own shape: an avatar is round, a thumbnail or
       chip inside a row has a small fixed radius. Buttons, pop-ups and
       segmented controls follow the window too, as AppKit's sizes do: a capsule
       in a window with 24px corners (the ring, a floating edge panel), a 6px
       corner in one of 18px or less and inside a module. The kit does it, so
       never set a control's radius; anything inside `.segmented` (a tab of
       your own) takes the segment's shape from it.
    9. A ring tool's window already has Gizmate's bar (✕, name, pin): no close
       button, title or drag handle of your own.
    10. Every control shows pressed, disabled and focus, and hover where macOS
       shows one (a menu item, a plain button); the kit does.
       An icon-only button has a `title` attribute, its tooltip.
    11. Words: Title Case for buttons, menu items and segments ("Charge to Full
       Now"), sentence case for everything else. "…" on a button or item that asks
       for more before it acts. Never an em dash; never "translate".
    12. A panel is a menu, a grid of modules or a list (below). Choose one and
       keep to it; prefer sliders, switches and pop-ups to typing.
    13. Motion is short and only to show a change. The kit's transitions honour
       Reduce Motion.
    14. Size the gizmo to what it shows. A ring window takes `size` from
       gizmo.json: make it as tall as its usual content, and call
       `gizmate.ui.fit()` once when the script starts: from then on the window
       is as tall as what the page shows and never stands half empty. The top
       panel (596 wide) follows `gizmate.ui.fit()` the same way, so a tool that
       may be put there calls it too; without it the top is `size` tall. A side
       panel is the dock's 360×514: a list scrolls inside it, anything shorter
       sits at the top.
       A list that scrolls takes no room for a scrollbar: the kit draws macOS's
       overlay thumb while it scrolls. Never style `::-webkit-scrollbar`.
    15. Nothing yet is said in words, not drawn as a card: one `.empty` line
       that names the next step ("Nothing copied yet."). No empty module.
       A press answers on its own frame (the tab is selected, the row is
       chosen), and what it loads arrives into the view that already changed,
       never after a pause on the old one. What has a shape (a list, a grid)
       shows `gizmate.ui.skeleton(...)` in that shape until it comes; a
       refresh of what is already shown keeps it, dimmed by
       `gizmate.ui.busy(el)`; a wait inside a button shows a `.spinner` in
       place of its icon. Only a read with no shape says it in the `.empty`
       line ("Reading Homebrew…"), and the content replaces it.
    18. A row in a `.list` starts with its icon: an `<img>` (28px) for a file
       or an app, an SF Symbol (18px in a 28px column) otherwise, so names line
       up down the list whatever the icon. Leave both sizes to the kit.
    16. A button that every row repeats (a delete ✕, a pin) is `.reveal`: it
       shows when the row is pointed at. A row's one real action stays visible.
    17. Numbers that change are `.numeric`; a figure at the end of a row is
       `.value`, so percentages line up down the panel.
    19. A panel of several sections (kinds of output, services) switches them
       with a `.rail` down its leading side, as ChatGPT's sidebar: the rail on
       a lighter ground, and the element right after it becomes a darker area
       that runs to the glass, its two leading corners 8px round. Every panel
       with sections looks the same. Its buttons are a symbol, or a service's
       logo as a 20px `<img>`/`<svg>`, with a `title`; the open one is
       `.selected`. Leave its sizes, gaps, fills and that area to the kit. The
       page sets `body { padding: 0 }`, lays the rail and its content side by
       side, and gives the content its 12px gutter itself.
    20. A field the person writes a message, a question or a follow-up in is
       an `.input-bar`: a capsule holding its tools (attach, screenshot) at its
       start and the send button, a white disc, at its end. Never a button
       beside the field (Vadim, 2026-12-17).

    ## Variables

    `--concentric` the radius of a surface along an edge (8b), `--window-radius` the window's.
    `--label --label-2 --label-3 --label-4` text, `--separator`, `--fill --fill-2
    --fill-3` backgrounds, `--control` a button's face, `--accent`, `--on` and
    `--on-label` (a module that is on), and the system colours `--red --orange
    --yellow --green --blue --purple --pink --teal`, for meaning only (a warning,
    a level), never decoration.

    ## The kit

    ```html
    <!-- Buttons: 24px, their corners concentric with the window (8b); .large is a 28px capsule -->
    <button>Edit Controls</button>
    <button class="primary">Install</button>            <!-- the one accent button -->
    <button class="destructive">Move to Trash</button>  <!-- drawn as any push button, as macOS 26 draws one -->
    <button class="plain" title="Settings"><span data-symbol="gearshape"></span></button>

    <!-- A round button, as in Control Center; .on is a white disc, .on.accent the accent -->
    <button class="circle large on" title="Wi-Fi"><span data-symbol="wifi"></span></button>

    <!-- A module: a Control Center tile. .tile lays out a round button and two lines -->
    <div class="module tile">
      <button class="circle large on"><span data-symbol="wifi"></span></button>
      <div><div class="name">Wi-Fi</div><div class="value">Home</div></div>
    </div>
    <div class="module">
      <div class="headline">Sound</div>
      <div class="row"><span data-symbol="speaker.wave.1"></span><input type="range" class="grow"></div>
    </div>
    <div class="grid">…modules…</div>              <!-- a grid of modules, two or more across -->

    <!-- A menu, as in the battery menu: title row with its value, items, sections -->
    <div class="menu">
      <div class="menu-title">Battery<span class="value">80%</span></div>
      <div class="menu-item">Charge to Full Now</div>
      <hr>
      <div class="menu-section">Energy Mode</div>
      <div class="menu-item"><button class="circle on accent"><span data-symbol="battery.100"></span></button>Automatic</div>
      <div class="menu-item"><button class="circle"><span data-symbol="battery.25"></span></button>Low Power</div>
    </div>

    <!-- A rail: a panel's sections down its leading side (19), its content beside it -->
    <body style="padding: 0"><div style="display: flex; height: 100vh">
      <nav class="rail"><button class="selected" title="Image"><span data-symbol="photo"></span></button>
        <button title="Video"><span data-symbol="film"></span></button></nav>
      <div style="flex: 1; min-width: 0; padding: 12px">…</div>
    </div></body>

    <!-- A list: rows with a separator between them -->
    <div class="list">
      <div class="row"><img src="…"><div class="grow">Name<div class="subheadline secondary">detail</div></div><button>Open</button></div>
    </div>

    <!-- Inputs -->
    <input type="checkbox" switch>                     <!-- a switch, for a setting -->
    <input type="checkbox"> <input type="radio">       <!-- checkbox, radio -->
    <input type="range" min="0" max="100" value="40">  <!-- the fill follows the value, also when code sets it -->
    <select><option>Built-in Display</option></select> <!-- a pop-up button -->
    <input placeholder="Search"> <input type="search"> <textarea></textarea>
    <div class="segmented"><button class="selected">Day</button><button>Week</button></div>  <!-- the selection slides to whichever segment you mark .selected -->
    <progress value="0.6"></progress>

    <!-- A field that holds its own buttons, for a message, a question or a follow-up: a capsule, its tools inside at
         the start (.on when set), the text, and the send disc inside at the end. Never a button beside the field -->
    <div class="input-bar">
      <button title="Attach a screenshot"><span data-symbol="camera"></span></button>
      <textarea rows="1" placeholder="Ask Gizmate"></textarea>
      <button class="send" title="Send"><span data-symbol="arrow.up"></span></button>
    </div>

    <!-- A form: a label and its field a line; .wide takes the whole line (the buttons) -->
    <div class="form">
      <label>Title</label><input value="Lunch with Anna">
      <label>Add to</label><select><option>Calendar</option></select>
      <div class="wide row"><span class="grow"></span><button>Cancel</button><button class="primary">Add Event</button></div>
    </div>

    <!-- Search and its results: the field has its magnifier; the chosen row is .selected -->
    <input type="search" placeholder="Search">
    <div class="menu">
      <div class="menu-section">Apps</div>
      <div class="menu-item selected"><img src="…">Safari<span class="value">/Applications</span></div>
    </div>
    <div class="hints">↩ open · ↑↓ choose · esc close</div>

    <!-- The figure a panel is about, a badge, parts of a whole, a table -->
    <div class="stat">132,677</div><div class="subheadline secondary">KRW for 100 USD</div>
    <span class="badge">5037</span>
    <div class="segments"><i style="width:40%; background:var(--blue)"></i><i style="width:25%; background:var(--orange)"></i></div>
    <table><tr><th>Region</th><th class="numeric">Q1</th></tr><tr><td>North</td><td class="numeric">1,200</td></tr></table>
    ```

    A chart is `gizmate.ui.chart(...)`, which returns markup:
    `chart({type: 'bars', series: [{values, color: 'var(--orange)'}], height: 28, titles})`
    for counts a day, `chart({series: [{values, color}, …], height: 56, slots: 60})`
    for readings over time. It has no axes; put the number beside it.

    Text classes: `.title` `.headline` `.callout` `.subheadline` `.caption`,
    `.secondary` `.tertiary` `.error`, and `.numeric` for numbers that change in
    place (steady digit widths), `.truncate` for one line that may be cut,
    `.empty` for a panel with nothing in it yet. Layout: `.row` (a line of
    things: `.grow` takes the rest, an `<img>` is 28px, `.value` is the figure
    at its end), `.column` (modules one under another), `.grid` (modules side by
    side), `.list` (rows with a separator, 6px above and below), `.tile`,
    `.spread` (a name at one end and its value at the other, as a module's top
    line), `.reveal` (shown when its row or module is pointed at).

    ## The three kinds of panel

    - **A menu** (a status, a few choices, actions): `.menu` with a `.menu-title`,
      `.menu-section` headings, `.menu-item` rows and `<hr>` between groups. Like
      the Battery menu. Items act on a click; a chosen option shows a filled disc.
    - **A grid of modules** (several controls at once): `.grid` of `.module`s, as
      Control Center, or `.column` when each takes the whole width. A module is
      one thing: a toggle tile, a slider, a player. Its top line is a `.spread`
      of a `.headline` and its value. Modules side by side are one height (the
      grid stretches them; never `align-items: start`), and an odd last one
      takes the whole row (`grid-column: 1 / -1`): a grid has no ragged edge.
    - **A list** (files, apps, results): `.list` of `.row`s, each with its icon
      (`gizmate.thumbnail(path)` for files and apps, `data-symbol` otherwise), a name
      and a secondary detail, and at most one or two buttons at the trailing end.
      Never a card a row: a `.module` holds a control, not one of many results.

    Inside any of them: fields to fill in are a `.form`; a search is
    `<input type="search">` over a `.menu` of results, with ↑↓ and Return
    working from the field and a `.hints` line under it for the keys.

    Before any of them, a panel that waits for the person (sign in, connect
    an account, a first setup) is a `.gate`, as macOS's own sign-in sheets
    are: centred in the panel, an SF Symbol, a `.title` saying what it opens,
    one sentence, then the field or QR code (`.qr`) and one primary button,
    each as wide as the gate; any other way in is a plain button under them.
    It is the only centred layout and the only one with a title, because a
    form pinned to the top of an empty panel reads as broken:

    ```html
    <div class="gate">
      <span data-symbol="paperplane"></span>
      <div class="title">Sign in to Telegram</div>
      <div class="subheadline secondary">Your number, with its country code.</div>
      <input type="tel" placeholder="+82 10 1234 5678">
      <button class="primary">Send Code</button>
      <button class="plain">Log In with QR Code</button>
    </div>
    ```

    Connecting through the browser (Composio, an OAuth sign-in) is the same
    gate: its title names the service ("Connect Gmail"), its sentence says
    what the gizmo will do with it, and its button ("Connect Gmail…") opens
    the page. While the browser is out, the gate says so ("Finish signing in
    in your browser") with a button to open the page again, and checks by
    itself until the account is there; the person never reloads anything.
    For Composio that whole screen is `gizmate.ui.connect(toolkit, {name,
    why, into})`: use it, never a connect screen of your own.

    A panel that cannot show what it is for (signed out, a service that did
    not answer, a permission missing) is a gate too, never a red line at the
    top of an empty panel: a symbol for the trouble (`wifi.slash`, `lock`,
    `exclamationmark.triangle`), a title in plain words ("Gmail Is Not
    Connected", "Telegram Did Not Answer"), one sentence on what to do, and
    the button that does it (Connect…, Try Again, Open Settings…). A
    service's raw message, JSON or code is never the message: say it in
    words, and keep the raw text, when it helps, as one `.caption .tertiary`
    line under the button. `gizmate.ui.trouble(into, {title, text, detail})`
    draws it. A failure of one action (a send, a save) is a `toast` or a
    line under that control, and the panel stays as it was.

    A panel that takes files says so while they are over it:
    `gizmate.ui.dropTarget({symbol, title, text})` dims the page and shows a
    well with what a drop does ("Drop to Save to Telegram", and where they
    land). Never only a coloured outline: the person has to see the panel
    is listening and what will happen. A drop onto one item of many (a
    task, a folder in a list) highlights that item instead.

    Look at `.gizmate/preview.png` after every save and compare it with Control
    Center: if it would look out of place there, it is not done.
    """#

    static let sampleSelection = "Gizmate preview: this is sample selected text. Lunch with Sam on Friday at 12:30 costs $42."

    @MainActor
    static func bridgeScript(gizmo: WebGizmo, mode: WebGizmoInstance.Mode, storage: [String: String], option: String?, window: String? = nil,
                             windowRadius: CGFloat = WebGizmoPanel.cornerRadius) -> String {
        let places = WebGizmo.Place.allCases.filter(gizmo.places.contains).map(\.rawValue)
        let info: [String: Any] = ["id": gizmo.id, "name": gizmo.name, "places": places, "folder": gizmo.folder.path,
                                   "home": FileManager.default.homeDirectoryForCurrentUser.path, "edge": gizmo.edge?.rawValue ?? NSNull(),
                                   "mode": mode.rawValue, "preview": mode == .preview, "option": option ?? NSNull(), "window": window ?? NSNull()]
        return script
            .replacingOccurrences(of: "__GIZMO__", with: json(info))
            .replacingOccurrences(of: "__STORAGE__", with: json(storage))
            .replacingOccurrences(of: "__CSS__", with: json(css.replacingOccurrences(of: "__ACCENT__", with: accentHex)
                .replacingOccurrences(of: "__RADIUS__", with: "\(windowRadius)")))
            .replacingOccurrences(of: "__COMPONENTS__", with: WebComponentRegistry.js)
    }

    /// The person's accent colour (System Settings › Appearance), as CSS:
    /// WebKit's own accent keywords stay blue whatever it is.
    @MainActor static var accentHex: String {
        let color = NSColor.controlAccentColor.usingColorSpace(.sRGB) ?? .systemBlue
        return String(format: "#%02X%02X%02X", Int(color.redComponent * 255), Int(color.greenComponent * 255), Int(color.blueComponent * 255))
    }

    private static func json(_ value: Any) -> String {
        if let s = value as? String, let data = try? JSONSerialization.data(withJSONObject: [s]) {
            return String(String(decoding: data, as: UTF8.self).dropFirst().dropLast())
        }
        return (try? JSONSerialization.data(withJSONObject: value)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    private static let script = #"""
    (() => {
      const handlers = window.webkit.messageHandlers;
      const post = (m, a) => handlers.gizmate.postMessage({ m, a: a ?? {} });
      const say = (level, text) => { try { handlers.gizmateLog.postMessage({ level, text }) } catch (_) {} };
      const fmt = (v) => v instanceof Error ? (v.stack ? `${v.message}\n${v.stack}` : String(v))
        : typeof v === 'string' ? v : (() => { try { return JSON.stringify(v) } catch (_) { return String(v) } })();
      for (const level of ['log', 'info', 'warn', 'error', 'debug']) {
        const original = console[level].bind(console);
        console[level] = (...args) => { say(level, args.map(fmt).join(' ')); original(...args) };
      }
      window.addEventListener('error', (e) => say('error', `${e.message} (${(e.filename || '').split('/').pop()}:${e.lineno}:${e.colno})`));
      window.addEventListener('unhandledrejection', (e) => say('error', 'unhandled rejection: ' + fmt(e.reason)));

      // A localStorage of this gizmo's own, kept in .gizmate/storage.json.
      const data = __STORAGE__;
      const save = () => handlers.gizmateStore.postMessage(JSON.stringify(data));
      const has = (k) => Object.prototype.hasOwnProperty.call(data, k);
      const api = {
        getItem: (k) => has(String(k)) ? data[String(k)] : null,
        setItem: (k, v) => { data[String(k)] = String(v); save() },
        removeItem: (k) => { delete data[String(k)]; save() },
        clear: () => { for (const k of Object.keys(data)) delete data[k]; save() },
        key: (i) => Object.keys(data)[i] ?? null,
        get length() { return Object.keys(data).length },
      };
      const storage = new Proxy(api, {
        get: (t, p) => (p in t ? t[p] : (typeof p === 'string' && has(p) ? data[p] : undefined)),
        set: (t, p, v) => { api.setItem(p, v); return true },
        deleteProperty: (t, p) => { api.removeItem(p); return true },
        has: (t, p) => p in t || has(p),
        ownKeys: () => Object.keys(data),
        getOwnPropertyDescriptor: (t, p) => has(p) ? { value: data[p], enumerable: true, configurable: true, writable: true } : undefined,
      });
      try { Object.defineProperty(window, 'localStorage', { get: () => storage, configurable: true }) }
      catch (e) { say('warn', 'localStorage: ' + e) }

      const listeners = {};
      let barPress = [], barHeard = false;
      const sub = (event, fn) => { (listeners[event] ||= []).push(fn); post('subscribe', { event }) };

      // Markdown a model writes, as HTML: headings, emphasis, code, lists, quotes, links.
      const esc = (s) => s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c]);
      const inline = (s) => esc(s)
        .replace(/`([^`]+)`/g, '<code>$1</code>')
        .replace(/\*\*([^*]+)\*\*/g, '<b>$1</b>').replace(/__([^_]+)__/g, '<b>$1</b>')
        .replace(/(^|[^*])\*([^*\s][^*]*)\*/g, '$1<i>$2</i>')
        .replace(/\[([^\]]+)\]\((https?:[^)\s]+)\)/g, '<a href="$2">$1</a>');
      function markdown(text) {
        const out = []; let list = null, para = [];
        const flush = () => { if (para.length) out.push('<p>' + para.map(inline).join('<br>') + '</p>'); para = [] };
        const close = () => { if (list) { out.push(`</${list}>`); list = null } };
        const lines = text.replace(/\r/g, '').split('\n');
        for (let i = 0; i < lines.length; i++) {
          const line = lines[i];
          if (/^\s*```/.test(line)) {
            flush(); close(); const code = [];
            while (++i < lines.length && !/^\s*```/.test(lines[i])) code.push(lines[i]);
            out.push('<pre><code>' + esc(code.join('\n')) + '</code></pre>'); continue;
          }
          let m;
          if ((m = line.match(/^(#{1,6})\s+(.*)/))) { flush(); close(); const n = Math.min(m[1].length, 3); out.push(`<h${n}>${inline(m[2])}</h${n}>`) }
          else if ((m = line.match(/^\s*[-*+]\s+(.*)/)) || (m = line.match(/^\s*\d+[.)]\s+(.*)/))) {
            flush(); const kind = /^\s*\d/.test(line) ? 'ol' : 'ul';
            if (list !== kind) { close(); out.push(`<${kind}>`); list = kind }
            out.push('<li>' + inline(m[1]) + '</li>');
          }
          else if ((m = line.match(/^>\s?(.*)/))) { flush(); close(); out.push('<blockquote>' + inline(m[1]) + '</blockquote>') }
          else if (!line.trim()) { flush(); close() }
          else { close(); para.push(line) }
        }
        flush(); close();
        return out.join('');
      }
      window.gizmate = {
        ...__GIZMO__,
        selection: () => post('selection'),
        finderSelection: (options = {}) => post('finderSelection', options),
        finderFolder: () => post('finderFolder'),
        finderRecentFolders: () => post('finderRecentFolders'),
        frontApp: () => post('frontApp'),
        clipboard: {
          read: () => post('clipboard.read'),
          write: (value) => post('clipboard.write', typeof value === 'string' ? { text: value } : value),
        },
        paste: (value) => post('paste', typeof value === 'object' && value ? value : { text: String(value) }),
        type: (text, options = {}) => post('type', { text: String(text), ...options }),
        openWindow: (page, options = {}) => post('openWindow', { page: String(page), ...options }),
        closeWindow: (name) => post('closeWindow', { name: String(name) }),
        frame: () => post('frame'),
        send: (to, data) => post('send', { to: String(to), data: data ?? null }),
        transcribe: (path, options = {}) => post('transcribe', { path: String(path), ...options }),
        screenshot: (mode = 'area', options = {}) => post('screenshot', { mode, ...options }),
        ask: (prompt = '') => post('ask', { prompt: String(prompt) }),
        confirm: (options = {}) => post('confirm', options),
        dictate: (options = {}) => post('dictate', options),
        pickFiles: (options = {}) => post('pickFiles', options),
        llm: (prompt, options = {}) => {
          const { onText, ...rest } = options;
          if (typeof onText !== 'function') return post('llm', { prompt: String(prompt), ...rest });
          const stream = 'llm:' + Math.random().toString(36).slice(2);
          listeners[stream] = [(d) => onText(d.text)];
          return post('llm', { prompt: String(prompt), ...rest, stream }).finally(() => { delete listeners[stream] });
        },
        markdown: (text) => markdown(String(text ?? '')),
        annotate: (marks, options = {}) => post('annotate', { marks: marks || [], ...options }),
        markup: (path) => post('markup', { path: String(path) }),
        show: (options = {}) => post('show', options),
        // A ring window's own buttons go in Gizmate's bar beside the pin; false where there is no bar.
        bar: (items = []) => {
          barPress = items.map((item) => item.onClick);
          if (!barHeard) { barHeard = true; sub('bar', ({ index }) => barPress[index]?.()) }
          return post('bar', { items: items.map(({ symbol, title }) => ({ symbol, title })) });
        },
        hide: () => post('hide'),
        dragWindow: () => post('dragWindow'),
        live: {
          start: (options = {}) => post('live.start', options),
          pause: () => post('live.pause'),
          resume: () => post('live.resume'),
          stop: () => post('live.stop'),
          setSource: (source) => post('live.setSource', { source }),
          setLanguage: (language) => post('live.setLanguage', { language }),
        },
        toast: (text, options = {}) => post('toast', { text: text == null ? null : String(text), ...options }),
        ocr: (path) => post('ocr', { path: String(path) }),
        symbols: (query = '', limit = 120) => post('symbols', { query: String(query), limit }),
        context: () => post('context'),
        readPage: () => post('readPage'),
        text: {
          clean: (text) => post('text.clean', { text: String(text) }),
          unwrap: (text) => post('text.unwrap', { text: String(text) }),
        },
        setOptions: (options) => post('setOptions', { options }),
        notify: (title, body = '', options = {}) => {
          let click = null;
          if (typeof options.onClick === 'function') { click = 'n' + Math.random().toString(36).slice(2); listeners['notify:' + click] = [() => options.onClick()]; }
          return post('notify', { title: String(title), body: String(body), click });
        },
        speak: (text, options = {}) => post('speak', { text: String(text), ...options }),
        voices: () => post('voices'),
        http: (url, options = {}) => post('http', { url: String(url), ...options }),
        every: (spec, fn) => {
          const units = { s: 1000, m: 60000, h: 3600000, d: 86400000 };
          const match = String(spec).match(/^(\d+(?:\.\d+)?)\s*([smhd])$/);
          const ms = match ? Number(match[1]) * units[match[2]] : Number(spec) * 60000;
          if (!(ms >= 1000)) throw new Error('every: write it like "30m", "1h" or "45s"');
          const key = 'gizmate.every:' + spec;
          const last = () => { try { return Number(localStorage.getItem(key) || 0) } catch (e) { return 0 } };
          if (!last()) { try { localStorage.setItem(key, String(Date.now())) } catch (e) {} }
          const check = () => {
            if (Date.now() - last() < ms) return;
            try { localStorage.setItem(key, String(Date.now())) } catch (e) {}
            try { fn() } catch (e) { console.error('every ' + spec + ': ' + (e.message || e)) }
          };
          setInterval(check, Math.min(ms, 30000));
          sub('system', (e) => { if (e.type === 'wake' || e.type === 'unlock') setTimeout(check, 3000) });
        },
        daily: (time, fn, options = {}) => {
          const [h, m = 0] = String(time).split(':').map(Number);
          const days = options.days ? [].concat(options.days) : null;
          const key = 'gizmate.daily:' + time + ':' + (days || []).join(',');
          // The last time it was due at or before now, on one of its days.
          const latest = (now) => {
            for (let back = 0; back < 8; back++) {
              const at = new Date(now); at.setDate(at.getDate() - back); at.setHours(h, m, 0, 0);
              if (at <= now && (!days || days.includes(at.getDay()))) return at;
            }
            return null;
          };
          const store = (t) => { try { localStorage.setItem(key, String(t)) } catch (e) {} };
          const last = () => { try { return Number(localStorage.getItem(key) || 0) } catch (e) { return 0 } };
          // Set up after today's time has passed: the first run is the next one, not a late one now.
          if (!last()) { const at = latest(new Date()); store(at ? at.getTime() : Date.now()); }
          const check = () => {
            const now = new Date(), at = latest(now);
            if (!at || last() >= at.getTime()) return;
            store(now.getTime());
            if (options.catchUp === false && now - at > 5 * 60 * 1000) return;
            try { fn(at) } catch (e) { console.error('daily ' + time + ': ' + (e.message || e)) }
          };
          setInterval(check, 30 * 1000);
          sub('system', (e) => { if (e.type === 'wake' || e.type === 'unlock') setTimeout(check, 3000) });
          check();
        },
        open: (target, options = {}) => post('open', { target: String(target), ...options }),
        reveal: (path) => post('reveal', { path: String(path) }),
        exec: (command, options = {}) => post('exec', { command: String(command), ...options }),
        fs: {
          read: (path, options = {}) => post('fs.read', { path: String(path), ...options }),
          put: (paths, folder, options = {}) => post('fs.put', { paths: [].concat(paths), folder: String(folder), ...options }),
          move: (path, to) => post('fs.move', { path: String(path), to: String(to) }),
          download: (url, path, options = {}) => post('fs.download', { url: String(url), ...(path == null ? {} : { path: String(path) }), ...options }),
          trash: (paths) => post('fs.trash', { paths: [].concat(paths) }),
          remove: (paths) => post('fs.remove', { paths: [].concat(paths) }),
          mkdir: (path) => post('fs.mkdir', { path: String(path) }),
          temp: () => post('fs.temp'),
          write: (path, data, options = {}) => post('fs.write', { path: String(path), data: String(data), ...options }),
          list: (path, options = {}) => post('fs.list', { path: String(path), ...options }),
          stat: (path, options = {}) => post('fs.stat', { path: String(path), ...options }),
        },
        notes: {
          list: () => post('notes.list'),
          add: (text, title = '', tag) => post('notes.add', typeof text === 'object' ? text : { text: String(text), title: String(title), ...(tag !== undefined ? { tag } : {}) }),
          update: (id, fields) => post('notes.update', { id, ...fields }),
          delete: (id) => post('notes.delete', { id }),
          move: (id, to) => post('notes.move', { id, to }),
          attach: (id, paths) => post('notes.attach', { id, paths }),
          removeImage: (id, image) => post('notes.removeImage', { id, image }),
          addTag: (name, symbol) => post('notes.addTag', { name, symbol }),
          updateTag: (id, fields) => post('notes.updateTag', { id, ...fields }),
          deleteTag: (id) => post('notes.deleteTag', { id }),
        },
        quickLook: (paths, index = 0) => post('quickLook', { paths: [].concat(paths), index }),
        fileMenu: (paths) => post('fileMenu', { paths: [].concat(paths) }),
        menu: (items) => post('menu', { items: items || [] }),
        watch: (path, fn) => {
          const id = Math.random().toString(36).slice(2);
          listeners['watch:' + id] = [fn];
          post('watch', { path: String(path), id });
          return () => { delete listeners['watch:' + id]; post('unwatch', { id }) };
        },
        drag: (what) => post('dragArm', what),
        symbol: (name, { size = 14, weight = 'regular', color = '#ffffff' } = {}) =>
          `sf://${name}?size=${size}&weight=${weight}&color=${encodeURIComponent(color)}`,
        thumbnail: (path, size = 128) => `thumb://${String(path).split('/').map(encodeURIComponent).join('/')}?size=${size}`,
        fileURL: (path) => 'file://' + String(path).split('/').map(encodeURIComponent).join('/'),
        close: () => post('close'),
        resize: (width, height) => post('resize', { width, height }),
        on: (event, fn) => sub(event, fn),
    __COMPONENTS__
        _emit: (event, payload) => { for (const fn of listeners[event] || []) { try { fn(payload) } catch (e) { say('error', fmt(e)) } } },
      };

      // Drag out: an element with data-drag-files (a JSON list of paths), data-drag-text or
      // data-drag-image carries that to Finder or another app. Bubble phase, so the page's
      // own mousedown can set the attribute first (say, to the whole selection).
      document.addEventListener('mousedown', (e) => {
        const el = e.target.closest && e.target.closest('[data-drag-files],[data-drag-text],[data-drag-image]');
        if (!el || e.button !== 0) return;
        post('dragArm', { files: el.dataset.dragFiles ? JSON.parse(el.dataset.dragFiles) : [],
                          text: el.dataset.dragText ?? null, image: el.dataset.dragImage ?? null });
      });

      // A press on an .input-bar's own padding puts the caret in its field, as a click anywhere in a text field does.
      document.addEventListener('mousedown', (e) => {
        if (e.button !== 0 || !e.target.classList || !e.target.classList.contains('input-bar')) return;
        e.preventDefault();
        e.target.querySelector('input, textarea')?.focus();
      });

      // A desktop window moves by its empty space (the page itself, its padding) or by any element
      // with data-move, like a widget; controls, text and the rest stay the page's own.
      if (window.gizmate.places.includes('desktop') && window.gizmate.mode === 'live') {
        document.addEventListener('mousedown', (e) => {
          if (e.button !== 0 || e.defaultPrevented) return;
          const t = e.target;
          if (t === document.documentElement || t === document.body || (t.closest && t.closest('[data-move]'))) post('dragWindow');
        });
      }

      // UI components: the app's own pieces, the same in every gizmo.
      const icons = {
        copy: '<svg viewBox="0 0 16 16" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.4"><rect x="5" y="5" width="8.5" height="8.5" rx="2"/><path d="M3 10.5V4a1.5 1.5 0 0 1 1.5-1.5H10"/></svg>',
        insert: '<svg viewBox="0 0 16 16" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"><path d="M8 2v8m-3-3 3 3 3-3M3 13.5h10"/></svg>',
        send: '<svg viewBox="0 0 16 16" width="14" height="14" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"><path d="M8 13V3m-4 4 4-4 4 4"/></svg>',
        pencil: '<svg viewBox="0 0 16 16" width="13" height="13" fill="none" stroke="currentColor" stroke-width="1.4" stroke-linejoin="round"><path d="m10.5 2.5 3 3L6 13H3v-3z"/></svg>',
      };
      const el = (tag, cls, html) => { const n = document.createElement(tag); if (cls) n.className = cls; if (html != null) n.innerHTML = html; return n };
      const fit = (() => {
        let queued = false, cap = 540, following = false;
        const fit = (options = {}) => {
          if (options.max) cap = options.max;
          // Called once, it follows the page: a draw, a row shown or hidden, a picture loaded.
          // Not `style`, which it changes itself while measuring.
          if (!following) {
            following = true;
            new MutationObserver(() => fit()).observe(document.body, { childList: true, subtree: true, characterData: true,
              attributes: true, attributeFilter: ['class', 'hidden', 'open', 'src', 'value'] });
            document.addEventListener('load', () => fit(), true);
            // A page moved to a panel of another width (a side's, the top's) lays out anew. Width only:
            // the height is the one fit itself asked for.
            let width = window.innerWidth;
            window.addEventListener('resize', () => { if (window.innerWidth !== width) { width = window.innerWidth; fit() } });
          }
          if (queued) return; queued = true;
          // A timer, not requestAnimationFrame: a preview's page is off screen and gets no frames.
          setTimeout(() => {
            queued = false;
            // What the page holds, not what the window is: scrollHeight is never less than the
            // window, so the body is laid out at its content's height for the reading. A list
            // that scrolls counts whole, and the cap is what makes it scroll.
            const body = document.body, was = body.style.height;
            body.style.height = 'max-content';
            const h = Math.ceil(body.getBoundingClientRect().height);
            body.style.height = was;
            gizmate.resize(window.innerWidth, Math.min(cap, Math.max(64, h))).catch(() => {});
          }, 0);
        };
        return fit;
      })();
      // A test render is a window nobody sees, where animations and transitions never advance: what fades in would
      // stay invisible in preview.png. There everything is shown in its end state.
      if (window.gizmate.preview) document.documentElement.classList.add('g-preview');
      window.gizmate.ui = {
        icon: (name) => icons[name] || '',
        fit,
        /** A small chart, as markup to put in the page: 'bars' for counts (one bar a value, a
            zero a faint stub) or 'line' for readings over time (one line a series, the newest
            at the right; `slots` is how many points the width holds). No axes: the figure
            beside it says the number. */
        chart({ type = 'line', series = [], height = 40, slots, min = 0, max, titles = [] } = {}) {
          const all = (Array.isArray(series[0]) || typeof series[0] === 'number' ? [{ values: typeof series[0] === 'number' ? series : series[0] }] : series)
            .map((s) => ({ values: (s.values || []).map(Number), color: s.color || 'var(--label)' }));
          const top = max ?? Math.max(1, ...all.flatMap((s) => s.values));
          const part = (v) => Math.max(0, Math.min(1, (v - min) / ((top - min) || 1)));
          if (type === 'bars') {
            const s = all[0] || { values: [] };
            return `<div class="g-chart g-bars" style="height:${height}px">${s.values.map((v, i) =>
              `<i${v ? '' : ' class="zero"'} style="height:${v ? Math.max(4, part(v) * 100) : 0}%;${v ? `background:${esc(s.color)}` : ''}"${titles[i] ? ` title="${esc(String(titles[i]))}"` : ''}></i>`).join('')}</div>`;
          }
          const w = 300, n = slots || Math.max(2, ...all.map((s) => s.values.length));
          return `<svg class="g-chart" viewBox="0 0 ${w} ${height}" preserveAspectRatio="none" style="height:${height}px">${all.map((s) =>
            `<polyline style="stroke:${esc(s.color)}" vector-effect="non-scaling-stroke" points="${s.values.map((v, i) =>
              `${((i + n - s.values.length) / (n - 1)) * w},${height - 2 - part(v) * (height - 4)}`).join(' ')}"/>`).join('')}</svg>`;
        },
        /** Placeholders shaped like what is coming (DESIGN.md 15), shown on the press that asked for it:
            'rows' for a .list (an icon, a line, a value) or 'tiles' for a grid (a picture, with lines under it
            unless square). Markup for inside the gizmo's own .list or grid. */
        skeleton({ kind = 'rows', count = 6, thumb = 72, square = false, lines = 2 } = {}) {
          const widths = [72, 54, 86, 61, 44, 78, 66, 50];
          return Array.from({ length: count }, (_, i) => kind === 'tiles'
            ? `<div class="g-sk-tile" aria-hidden="true"><span class="g-sk g-sk-pic" style="${square ? 'aspect-ratio: 1' : `height: ${thumb}px`}"></span>${
                square ? '' : Array.from({ length: lines }, (_, j) => `<span class="g-sk g-sk-line" style="width: ${j ? 40 : 70}%"></span>`).join('')}</div>`
            : `<div class="row g-sk-row" aria-hidden="true"><span class="g-sk g-sk-icon"></span><span class="grow"><span class="g-sk g-sk-line" style="width: ${
                widths[i % widths.length]}%"></span></span><span class="g-sk g-sk-line g-sk-value"></span></div>`).join('');
        },
        /** A refresh of what is on screen (a search, Refresh): it stays, dimmed, until busy(el, false). */
        busy(el, on = true) { if (el) on ? el.setAttribute('aria-busy', 'true') : el.removeAttribute('aria-busy') },
        /** What replaced a skeleton fades in, only where someone sees it: a closed panel's page is hidden, its
            animations stand still, and a fade from nothing would leave the content invisible until it opens. */
        reveal(el) {
          if (!el || document.visibilityState !== 'visible' || window.gizmate.preview) return;
          el.classList.remove('g-in'); void el.offsetWidth; el.classList.add('g-in');
          el.addEventListener('animationend', () => el.classList.remove('g-in'), { once: true });
        },
        /** Drag to reorder, as the Dock does: the item lifts under the pointer, the others slide aside, and on release
            it settles into its place. `items` picks what moves (what it leaves out, an All button, stays put); a press
            that does not move stays a click. onMove(elements) gets them in their new order, already moved in the page.
            While a drag runs the container has .g-reordering: do not redraw it then. */
        reorder(container, { items = ':scope > *', onMove } = {}) {
          // ponytail: one step between slots, measured from the first two, so items of one size, as a rail or tabs.
          const ease = 'cubic-bezier(.3,0,0,1)';
          const shift = (n, px, vertical) => { n.style.transform = px ? `translate${vertical ? 'Y' : 'X'}(${px}px)` : '' };
          let d = null;
          container.addEventListener('dragstart', (e) => { if (e.target.closest?.(items)) e.preventDefault() });
          container.addEventListener('pointerdown', (e) => {
            const el = e.button === 0 && !container.classList.contains('g-reordering') && e.target.closest(items);
            d = el && container.contains(el) ? { el, x: e.clientX, y: e.clientY, pointer: e.pointerId } : null;
          });
          container.addEventListener('pointermove', (e) => {
            if (!d || e.pointerId !== d.pointer) return;
            if (!d.all) {
              if (Math.hypot(e.clientX - d.x, e.clientY - d.y) < 4 || !d.el.isConnected) return;
              d.all = [...container.querySelectorAll(items)];
              const r = d.all.map((n) => n.getBoundingClientRect());
              d.vertical = r.length < 2 || Math.abs(r[1].top - r[0].top) >= Math.abs(r[1].left - r[0].left);
              d.at = r.map((q) => d.vertical ? q.top : q.left);
              d.step = r.length < 2 ? 0 : d.at[1] - d.at[0];
              d.from = d.to = d.all.indexOf(d.el);
              container.setPointerCapture(e.pointerId);
              container.classList.add('g-reordering');
              d.all.forEach((n) => { n.style.transition = n === d.el ? `scale .18s ${ease}, filter .18s` : `transform .25s ${ease}` });
              d.el.classList.add('g-lifted');
            }
            const i = d.from, last = d.at.length - 1;
            const px = Math.min(Math.max(d.vertical ? e.clientY - d.y : e.clientX - d.x, d.at[0] - d.at[i]), d.at[last] - d.at[i]);
            d.to = d.step ? Math.max(0, Math.min(last, i + Math.round(px / d.step))) : i;
            d.all.forEach((n, j) => n !== d.el && shift(n, j > i && j <= d.to ? -d.step : j < i && j >= d.to ? d.step : 0, d.vertical));
            shift(d.el, px, d.vertical);
          });
          const end = (e) => {
            if (!d || e.pointerId !== d.pointer) return;
            const { el, all, from, at, vertical } = d, to = e.type === 'pointerup' ? d.to : from;
            d = null;
            if (!all) return;
            // The click this release makes belongs to the drag.
            const eat = (c) => { c.stopPropagation(); c.preventDefault() };
            window.addEventListener('click', eat, true);
            setTimeout(() => window.removeEventListener('click', eat, true));
            el.classList.remove('g-lifted');
            el.style.transition = `transform .25s ${ease}, scale .25s ${ease}, filter .25s`;
            shift(el, at[to] - at[from], vertical);
            if (to === from) all.forEach((n) => n !== el && shift(n, 0, vertical));
            setTimeout(() => {
              all.forEach((n) => { n.style.transition = 'none'; shift(n, 0, vertical) });
              if (to !== from && el.isConnected) to > from ? all[to].after(el) : all[to].before(el);
              void container.offsetWidth;
              all.forEach((n) => { n.style.transition = '' });
              container.classList.remove('g-reordering');
              if (to !== from) onMove?.([...container.querySelectorAll(items)]);
            }, 250);
          };
          container.addEventListener('pointerup', end);
          container.addEventListener('pointercancel', end);
        },
        /** The drop well (DESIGN.md): while files are dragged over the page it dims, and a well in the
            middle says what a drop does. The page's own on('drop') still takes the files. Returns {set}
            to change the words (another folder, another destination) and {off} to stop showing it. */
        dropTarget(options = {}) {
          const g = window.gizmate;
          let o = { symbol: 'arrow.down', title: 'Drop to Add', text: '', ...options }, el = null, enabled = true;
          const paint = () => {
            el.innerHTML = `<div class="g-drop-well"><span class="g-drop-badge"><span data-symbol="${esc(o.symbol)}"></span></span>
              <div class="title">${esc(o.title)}</div>${o.text ? `<div class="subheadline secondary">${esc(o.text)}</div>` : ''}</div>`;
          };
          const show = () => {
            if (!enabled) return;
            if (!el) { el = document.createElement('div'); el.className = 'g-drop'; document.body.append(el); paint() }
            void el.offsetWidth; el.classList.add('on');   // a reflow first, so it fades in; rAF never fires in a hidden window
            document.body.classList.add('g-dropping');
          };
          const hide = () => { if (el) el.classList.remove('on'); document.body.classList.remove('g-dropping') };
          g.on('dragover', ({ x }) => (x === null ? hide() : show()));
          g.on('drop', hide);
          return { set(next) { o = { ...o, ...next }; if (el) paint() }, off(stop = true) { enabled = !stop; if (stop) hide() } };
        },
        /** DESIGN.md's gate, drawn into `into` (the panel's main element): a symbol, a title, one
            sentence, a primary and a plain button, the raw detail small. Returns the two buttons. */
        gate(into, { symbol = 'exclamationmark.triangle', title = '', text = '', button, plain, detail } = {}) {
          into.innerHTML = `<div class="gate"><span data-symbol="${esc(symbol)}"></span><div class="title">${esc(title)}</div>
            ${text ? `<div class="subheadline secondary">${esc(text)}</div>` : ''}
            ${button ? `<button class="primary" data-g="button">${esc(button)}</button>` : ''}
            ${plain ? `<button class="plain" data-g="plain">${esc(plain)}</button>` : ''}
            ${detail ? `<div class="caption tertiary">${esc(String(detail).replace(/^[\w.]+: /, '').slice(0, 240))}</div>` : ''}</div>`;
          return { button: into.querySelector('[data-g="button"]'), plain: into.querySelector('[data-g="plain"]') };
        },
        /** Something stopped the panel: a gate in words with the button that tries again; resolves on its press. */
        trouble(into, { title = 'Something Went Wrong', text = 'Try again in a moment.', detail, button = 'Try Again', symbol } = {}) {
          return new Promise((resolve) => { window.gizmate.ui.gate(into, { symbol, title, text, detail, button }).button.onclick = () => resolve() });
        },
        /** Connects a Composio app the one way every gizmo does (DESIGN.md): a gate with Connect…, the
            browser, then a gate that waits and checks by itself. Resolves with the account once it is
            connected, at once when it already was. */
        async connect(toolkit, { name = toolkit, why, symbol = 'link', into = document.body } = {}) {
          const g = window.gizmate, ui = g.ui;
          const now = async () => (await g.composio.accounts([toolkit]))[toolkit];
          const first = await now().catch(() => null);
          if (first?.connected) return first;
          return new Promise((resolve) => {
            let poll = null, link = null;
            // No Composio key yet: Gizmate's key window, then the app's own sign-in.
            const begin = async (state) => {
              if (state?.connected) return resolve(state);
              if (state?.status === 'nokey') {
                return ui.gate(into, { symbol: 'key', title: 'Add Your Composio Key', button: 'Add Key…',
                  text: `${name} connects through your Composio account. Add its key once, and Gizmate keeps it.` })
                  .button.onclick = async () => { if (await g.mcp.connect('composio')) begin(await now().catch(() => null)) };
              }
              ask(state && state.status !== 'none' ? `Your ${name} account needs signing in again.` : '');
            };
            const ask = (text, detail) => {
              ui.gate(into, { symbol, title: `Connect ${name}`, button: `Connect ${name}…`, detail,
                text: text || why || `${name} is connected once, through your Composio account.` }).button.onclick = go;
            };
            async function go() {
              clearInterval(poll);
              try {
                link = await g.composio.link(toolkit);
                if (!link) return ask('A preview does not open the sign-in page.');
                g.show({ pinned: true }).catch(() => {});   // a ring window stays while the browser has the focus
                await g.open(link);
                ui.gate(into, { symbol: 'safari', title: 'Finish in Your Browser', plain: 'Open the Page Again',
                  text: `Sign in to ${name} on the page that opened. This updates by itself.` }).plain.onclick = () => g.open(link);
                const until = Date.now() + 10 * 60 * 1000;
                poll = setInterval(async () => {
                  if (Date.now() > until) { clearInterval(poll); return ask(`The sign-in was not finished. Connect ${name} again when you are ready.`) }
                  const now_ = await now().catch(() => null);
                  if (now_?.connected) { clearInterval(poll); resolve(now_) }
                }, 3000);
              } catch (e) { ask(`Composio could not start the sign-in. Try again in a moment.`, e.message || String(e)) }
            }
            begin(first);
          });
        },
        /** The result panel Explain, Reply and Summarize share: a header, the answer
            (streamed, then rendered as Markdown and cleaned), Copy, optional Replace,
            and a follow-up field. ⌘C copies and closes; Esc closes. */
        answer(options) {
          const { label = '', loading = 'Thinking', run, followUp, replace = false, empty } = options;
          let text = '', busy = false, source = '';
          document.body.classList.add('g-answer-page');
          // A ring window is a side edge's width, at least half its height and at most all of it (Vadim, 2026-12-17):
          // the follow-up field stays at its foot and a longer answer scrolls above it.
          if (window.gizmate.mode === 'run') document.body.classList.add('g-answer-window');
          const root = el('div', 'g-answer');
          const head = el('div', 'g-head');
          const title = el('span', 'g-label', '');
          // A ring window's bar already names the tool.
          title.textContent = window.gizmate.mode === 'run' ? '' : label;
          const tools = el('span', 'g-tools');
          const copy = el('button', 'g-icon', icons.copy); copy.title = 'Copy';
          tools.append(copy);
          let put;
          if (replace) { put = el('button', 'g-icon', icons.insert); put.title = 'Replace'; tools.append(put) }
          head.append(title, tools);
          // A ring window's bar already has the name and a row of buttons: Copy and Replace go there, beside the pin,
          // not in a row of their own under it (Vadim, 2026-12-17).
          if (window.gizmate.mode === 'run') {
            head.hidden = true;
            gizmate.bar([{ symbol: 'doc.on.doc', title: 'Copy', onClick: () => copy.click() },
              ...(put ? [{ symbol: 'arrow.down.to.line', title: 'Replace', onClick: () => put.click() }] : [])])
              .then((inBar) => { if (!inBar) { head.hidden = false; fit() } }).catch(() => { head.hidden = false });
          }
          const body = el('div', 'g-body');
          root.append(head, body);
          let field, send;
          if (followUp) {
            const foot = el('div', 'g-foot'), bar = el('div', 'input-bar');
            field = el('input'); field.placeholder = 'Revise or ask a follow-up';
            send = el('button', 'send', '<span data-symbol="arrow.up"></span>'); send.title = 'Send';
            bar.append(field, send); foot.append(bar); root.append(foot);
          }
          document.body.append(root);
          const show = (value, final) => {
            if (final) body.innerHTML = gizmate.markdown(value); else body.textContent = value;
            fit();
          };
          const working = (word) => { body.innerHTML = `<span class="g-shimmer">${word}…</span>`; fit() };
          async function go(job, word) {
            busy = true; working(word);
            try {
              const raw = await job((partial) => show(partial, false));
              text = await gizmate.text.clean(raw || '');
              show(text, true);
            } catch (e) {
              body.innerHTML = ''; const err = el('div', 'error'); err.textContent = e.message || String(e); body.append(err); fit();
            } finally { busy = false }
          }
          const finish = async (act) => { if (!text || busy) return; await act(text); gizmate.close() };
          copy.onclick = () => finish(async (t) => { await gizmate.clipboard.write(t); await gizmate.toast('Copied') });
          if (put) put.onclick = () => finish((t) => gizmate.paste(t));
          document.addEventListener('keydown', (e) => {
            // e.code, not e.key: ⌘C on a Russian or Korean layout is still KeyC.
            if (e.metaKey && e.code === 'KeyC' && window.getSelection().isCollapsed && document.activeElement !== field) {
              e.preventDefault(); copy.click();
            }
          });
          const revise = () => {
            if (busy || !field.value.trim() || !text) return;
            const instruction = field.value.trim(); field.value = '';
            const previous = text;
            go((onText) => followUp(instruction, previous, onText), 'Revising');
          };
          if (field) {
            field.addEventListener('keydown', (e) => { if (e.key === 'Enter' && !e.isComposing) revise() });
            send.onclick = revise;
          }
          if (empty) { body.innerHTML = ''; const n = el('div', 'secondary'); n.textContent = empty; body.append(n); fit(); return { root } }
          go(run, loading);
          return { root, get text() { return text } };
        },
      };

      // The house style, at zero specificity: any rule the page writes wins.
      // A slider's fill and a [data-symbol] icon need a value CSS cannot read,
      // so they are kept here: on every change, and for markup added later.
      const fill = (r) => {
        const min = r.min === '' ? 0 : +r.min, max = r.max === '' ? 100 : +r.max;
        r.style.setProperty('--value', `${((+r.value - min) / ((max - min) || 1)) * 100}%`);
      };
      const kit = () => {
        for (const r of document.querySelectorAll('input[type=range]')) fill(r);
        for (const el of document.querySelectorAll('[data-symbol]')) {
          const key = el.dataset.symbol + '/' + (el.dataset.weight || '');
          if (el.dataset.sf === key) continue;
          el.dataset.sf = key;
          el.style.setProperty('--sf', `url("${gizmate.symbol(el.dataset.symbol, { size: 32, weight: el.dataset.weight || 'medium' })}")`);
        }
      };
      const value = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value');
      Object.defineProperty(HTMLInputElement.prototype, 'value', { ...value,
        set(v) { value.set.call(this, v); if (this.type === 'range') fill(this) } });
      document.addEventListener('input', (e) => { if (e.target.type === 'range') fill(e.target) }, true);
      // macOS's overlay scroller: the page's scrollbars take no room (the gutters stay even), and a
      // thumb shows over the edge of whatever is scrolling, fades out a moment after, and can be dragged.
      (() => {
        const bar = document.createElement('div');
        bar.className = 'g-scroller';
        let target = null, timer = 0, drag = null;
        const metrics = () => {
          const root = target === document.scrollingElement;
          const r = root ? { top: 0, height: innerHeight, right: innerWidth } : target.getBoundingClientRect();
          const track = r.height - 6, span = target.scrollHeight - target.clientHeight;
          const h = Math.max(24, track * target.clientHeight / target.scrollHeight);
          return { r, track, span, h };
        };
        const place = () => {
          const { r, track, span, h } = metrics();
          bar.style.height = h + 'px';
          bar.style.top = r.top + 3 + (track - h) * target.scrollTop / span + 'px';
          bar.style.left = r.right - 10 + 'px';
        };
        const show = (el) => {
          target = el;
          if (!bar.isConnected) document.documentElement.append(bar);
          place();
          bar.classList.add('on');
          clearTimeout(timer);
          timer = setTimeout(() => drag || bar.classList.remove('on'), 900);
        };
        addEventListener('scroll', (e) => {
          const el = e.target === document ? document.scrollingElement : e.target;
          if (el && el.nodeType === 1 && el.scrollHeight > el.clientHeight + 1) show(el);
        }, true);
        bar.addEventListener('pointerdown', (e) => {
          e.preventDefault();
          bar.setPointerCapture(e.pointerId);
          drag = { y: e.clientY, top: target.scrollTop };
          bar.classList.add('drag');
        });
        bar.addEventListener('pointermove', (e) => {
          if (!drag) return;
          const { track, span, h } = metrics();
          target.scrollTop = drag.top + (e.clientY - drag.y) * span / (track - h);
        });
        bar.addEventListener('pointerup', () => { drag = null; bar.classList.remove('drag'); show(target) });
      })();
      document.addEventListener('DOMContentLoaded', () => {
        const style = document.createElement('style');
        style.textContent = __CSS__;
        document.head.prepend(style);
        kit();
        new MutationObserver(kit).observe(document.documentElement,
          { childList: true, subtree: true, attributes: true, attributeFilter: ['data-symbol', 'data-weight', 'value', 'min', 'max'] });
      });
      // After the kit's CSS is in. A segmented control's selection slides to the segment the page marks .selected (or aria-selected),
      // however it marks it: a class flip, a re-render of the segments, a new control.
      (() => {
        const seen = new WeakSet();
        const sizes = new ResizeObserver((es) => es.forEach((e) => place(e.target)));
        const place = (seg) => {
          if (!seen.has(seg)) { seen.add(seg); sizes.observe(seg) }   // a control shown later, a window resized
          const on = seg.querySelector(':scope > .selected, :scope > [aria-selected="true"]');
          seg.classList.toggle('g-slide', !!on?.offsetWidth);
          if (!on?.offsetWidth) return;
          // A closed panel's page stands still: a slide started there would play out when it opens.
          seg.classList.toggle('g-still', document.visibilityState !== 'visible');
          seg.style.setProperty('--seg-x', on.offsetLeft + 'px');
          seg.style.setProperty('--seg-w', on.offsetWidth + 'px');
        };
        // A control re-rendered whole (`box.innerHTML = '<div class="segmented">...'`) is a new element with no
        // pill yet: it starts where the one it replaced had its pill, so the slide still plays.
        const from = (seg, gone) => {
          const box = [...gone.keys()].find((b) => b.contains(seg));
          const was = box && gone.get(box).shift();
          if (!was) return;
          seg.style.setProperty('--seg-x', was[0]);
          seg.style.setProperty('--seg-w', was[1]);
          seg.classList.add('g-slide', 'g-still');
          void seg.offsetWidth;   // the pill is laid out there before it moves (a hidden page has no frames to wait for)
          seg.classList.remove('g-still');
        };
        document.addEventListener('DOMContentLoaded', () => {
          document.querySelectorAll('.segmented').forEach(place);
          new MutationObserver((ms) => {
            const segs = new Set(), gone = new Map();
            for (const m of ms) {
              const seg = m.target.closest?.('.segmented');
              if (seg) segs.add(seg);
              for (const n of m.removedNodes) if (n.nodeType === 1) {
                const old = n.matches('.segmented.g-slide') ? [n] : [...n.querySelectorAll('.segmented.g-slide')];
                for (const o of old) {
                  if (!gone.has(m.target)) gone.set(m.target, []);
                  gone.get(m.target).push([o.style.getPropertyValue('--seg-x'), o.style.getPropertyValue('--seg-w')]);
                }
              }
              for (const n of m.addedNodes) if (n.nodeType === 1) {
                if (n.matches('.segmented')) segs.add(n);
                n.querySelectorAll('.segmented').forEach((x) => segs.add(x));
              }
            }
            segs.forEach((seg) => { if (!seen.has(seg) && seg.isConnected) from(seg, gone); place(seg); });
          }).observe(document.documentElement, { childList: true, subtree: true, attributes: true, attributeFilter: ['class', 'aria-selected'] });
        });
      })();
    })();
    """#

    /// The gizmo kit: macOS's own controls and colours as CSS, at zero
    /// specificity so any rule a page writes wins. Values are AppKit's in Dark
    /// Mode (measured on macOS 26 with `Scripts/kit-compare.swift`, which draws the
    /// kit beside AppKit's own controls on the same glass) and the HIG's; `~/Gizmos/DESIGN.md` is the
    /// guide an agent builds from. `__ACCENT__` is the person's accent colour,
    /// which WebKit does not know.
    private static let css = """
    [hidden] { display: none !important; }
    :root { color-scheme: dark; --accent: __ACCENT__; --window-radius: __RADIUS__px;
      --concentric: max(8px, calc(var(--window-radius) - 12px));
      /* A push button, pop-up or segmented control is concentric too (8b): AppKit's 6px corner in a
         window of 18px or less, a capsule (AppKit's large shape) 12px in from a 24px corner. */
      --control-radius: clamp(6px, calc(var(--window-radius) - 12px), 12px);
      --label: rgba(255,255,255,.897); --label-2: rgba(255,255,255,.55); --label-3: rgba(255,255,255,.25);
      --label-4: rgba(255,255,255,.10); --separator: rgba(255,255,255,.10);
      --fill: rgba(255,255,255,.10); --fill-2: rgba(255,255,255,.08); --fill-3: rgba(255,255,255,.05);
      --control: rgba(255,255,255,.102); --lift: brightness(1.114);
      --corner-6: url("data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' width='22' height='22'><path d='M9.172 0L12.828 0C15.469 0 16.79 0 18.211 0.449C19.763 1.014 20.986 2.237 21.551 3.789C22 5.21 22 6.531 22 9.172L22 12.828C22 15.469 22 16.79 21.551 18.211C20.986 19.763 19.763 20.986 18.211 21.551C16.79 22 15.469 22 12.828 22L9.172 22C6.531 22 5.21 22 3.789 21.551C2.237 20.986 1.014 19.763 0.449 18.211C0 16.79 0 15.469 0 12.828L0 9.172C0 6.531 0 5.21 0.449 3.789C1.014 2.237 2.237 1.014 3.789 0.449C5.21 0 6.531 0 9.172 0Z'/></svg>") 10 / 10px; --accent-on: color-mix(in srgb, var(--accent) 93%, #fff); --rim: rgba(255,255,255,.12); --on: #fff; --on-label: rgba(0,0,0,.85);
      --red: rgb(255,66,69); --orange: rgb(255,146,48); --yellow: rgb(255,214,0); --green: rgb(48,209,88);
      --blue: rgb(0,145,255); --purple: rgb(219,52,242); --pink: rgb(255,55,95); --teal: rgb(0,210,224);
      --ink: var(--label); --ink-2: var(--label-2); --ink-3: var(--label-3); --card: var(--fill-2);
      --hairline: var(--separator); --danger: var(--red); --accent-soft: var(--fill); }
    :where(html, body) { margin: 0; background: transparent; color: var(--label);
      font: 13px/16px system-ui, -apple-system, sans-serif; }
    :where(body) { padding: 12px; box-sizing: border-box; cursor: default; }
    :where(*, *::before, *::after) { box-sizing: border-box; }
    :where(h1, .title) { font-size: 15px; line-height: 20px; font-weight: 600; margin: 0 0 8px; }
    :where(h2, h3, .headline) { font-size: 13px; line-height: 16px; font-weight: 700; margin: 0 0 6px; }
    :where(p) { margin: 0 0 8px; }
    :where(.callout) { font-size: 12px; line-height: 15px; }
    :where(small, .subheadline) { font-size: 11px; line-height: 14px; }
    :where(.caption) { font-size: 10px; line-height: 13px; }
    :where(small, .secondary) { color: var(--label-2); }
    :where(.tertiary) { color: var(--label-3); }
    :where(.numeric) { font-variant-numeric: tabular-nums; }
    :where(.error, .destructive-text) { color: var(--red); }
    :where(a) { color: var(--accent); text-decoration: none; }
    :where(a:hover) { text-decoration: underline; }
    :where(code, pre, kbd) { font: 12px/15px ui-monospace, SFMono-Regular, Menlo, monospace; }
    :where(pre) { white-space: pre-wrap; background: var(--fill-3); padding: 8px 10px; border-radius: var(--concentric); margin: 0 0 8px; }
    :where(kbd) { padding: 1px 5px; border-radius: 4px; background: var(--fill); }
    :where(blockquote) { margin: 0 0 8px; padding-left: 10px; border-left: 2px solid var(--separator); color: var(--label-2); }
    :where(ul, ol) { margin: 0 0 8px; padding-left: 20px; }
    :where(li) { margin: 2px 0; }
    :where(hr, .separator) { border: 0; height: 1px; background: var(--separator); margin: 5px 0; }
    :where([data-symbol]) { display: inline-block; width: 1em; height: 1em; flex: none; vertical-align: -0.15em;
      background: currentColor; -webkit-mask: var(--sf) center / contain no-repeat; }

    :where(button, .button) { font: 13px/16px system-ui, -apple-system, sans-serif; color: var(--label); min-height: 24px;
      padding: 0 12.25px; border: 0; border-radius: var(--control-radius); background: var(--control); -webkit-backdrop-filter: var(--lift); backdrop-filter: var(--lift);
      display: inline-flex; align-items: center; justify-content: center; gap: 6px; white-space: nowrap; }
    :where(button:not(.circle), .button, select) { -webkit-mask-box-image: var(--corner-6); }
    :where(button:active, .button:active) { background: rgba(255,255,255,.18); }
    :where(button:disabled) { color: rgba(255,255,255,.345); background: rgba(255,255,255,.051); -webkit-backdrop-filter: brightness(1.054); backdrop-filter: brightness(1.054); }
    :where(button:focus-visible, select:focus-visible, input:focus-visible, textarea:focus-visible) {
      outline: 3px solid color-mix(in srgb, var(--accent) 50%, transparent); outline-offset: 1px; }
    /* A text field's ring sits on its edge, as macOS draws it: a gap shows the panel as a second border. */
    :where(input:focus-visible, textarea:focus-visible) { outline-offset: 0; }
    :where(button.primary) { background: var(--accent); color: #fff; box-shadow: none; -webkit-backdrop-filter: none; backdrop-filter: none;
      -webkit-mask-box-image: none; border-radius: calc(var(--control-radius) - .25px); }
    :where(button.primary:hover) { background: color-mix(in srgb, var(--accent) 85%, #fff); }
    :where(button.primary:disabled, button.circle:disabled) { background: var(--fill-3); color: var(--label-3); }
    :where(button.plain) { background: transparent; box-shadow: none; padding: 0 6px; -webkit-backdrop-filter: none; backdrop-filter: none; }
    :where(button.plain:hover) { background: var(--fill); }
    :where(button.large:not(.circle)) { min-height: 28px; padding: 0 14px; border-radius: 14px; -webkit-mask-box-image: url("data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' width='48' height='28'><path d='M21.4 0L26.6 0C33.6 0 38.3.15 41.5 2.18A14 14 0 0 1 41.5 25.82C38.3 27.85 33.6 28 26.6 28L21.4 28C14.4 28 9.7 27.85 6.5 25.82A14 14 0 0 1 6.5 2.18C9.7.15 14.4 0 21.4 0Z'/></svg>") 14 22 / 14px 22px; }
    /* The corner masks draw the corners; a border-radius under them would cut the first pixels twice,
       so there is one only where the control is rounder than the mask: 0 at 6px, a capsule at 12px. */
    :where(button:not(.circle, .primary, .segmented > *, :focus-visible), .button:not(:focus-visible), select:not(:focus-visible)) {
      border-radius: calc((var(--control-radius) - 6px) * 2); }
    :where(button.circle) { width: 28px; height: 28px; min-height: 0; padding: 0; border-radius: 50%; font-size: 13px;
      background: var(--fill); box-shadow: none; -webkit-backdrop-filter: none; backdrop-filter: none; }
    :where(button.circle.large) { width: 38px; height: 38px; font-size: 17px; }
    :where(button.circle:hover) { background: rgba(255,255,255,.18); }
    /* A rail (DESIGN.md 19), as ChatGPT's and Arc's sidebars (Vadim 2026-12-15): the rail on a lighter ground, what it
       switches on a darker area that runs to the glass, its leading corners 8px round, the kit's smallest
       surface corner (Vadim 2026-12-15; the window's 24 was too much). Its other corners are the window's, so the radii inside it stay the window's. 32px buttons 4px apart,
       12px off the glass; the open one on DockPick's quiet fill at full ink, the rest at secondary ink. */
    :where(:has(> .rail:not([hidden]))) { background: rgba(255,255,255,.05); border-radius: var(--window-radius); }
    :where(.rail) { position: relative; flex: none; display: flex; flex-direction: column; gap: 4px; padding: 12px; }
    :where(.rail:not([hidden]) + *) { background: rgba(0,0,0,.24); overflow: hidden;
      border-radius: 8px var(--window-radius) var(--window-radius) 8px; }
    :where(.rail > button) { position: relative; width: 32px; height: 32px; min-height: 0; padding: 0; display: grid; place-items: center;
      border-radius: var(--concentric); background: transparent; box-shadow: none; -webkit-backdrop-filter: none; backdrop-filter: none;
      -webkit-mask-box-image: none; color: var(--label-2); font-size: 15px; }
    :where(.rail > button:hover) { background: rgba(255,255,255,.07); color: var(--label); }
    :where(.rail > button.selected) { background: rgba(255,255,255,.15); color: var(--label); }
    :where(.rail > button:active) { background: rgba(255,255,255,.18); }
    :where(.rail > button > img, .rail > button > svg) { width: 20px; height: 20px; }
    :where(.on, [aria-pressed="true"]) { background: var(--on); color: var(--on-label); }
    :where(.on.accent, [aria-pressed="true"].accent) { background: var(--accent); color: #fff; }

    :where(input:not([type]), input[type=text], input[type=search], input[type=email], input[type=url],
      input[type=number], input[type=password], input[type=tel], textarea) { font: 13px/16px system-ui, -apple-system, sans-serif;
      color: var(--label); background: #202021; border: 0; box-shadow: 0 0 0 1px rgba(255,255,255,.043);
      border-radius: 6px; padding: 4px 6px; min-height: 24px; }
    :where(input[type=search]) { border-radius: 12px; padding: 4px 10px 4px 24px;
      background: #202021 url("sf://magnifyingglass?size=13&weight=regular&color=%239b9b9b") 6px center no-repeat; }
    :where(input, textarea)::placeholder { color: rgba(255,255,255,.5); }
    :where(select) { -webkit-appearance: none; appearance: none; font: 13px/16px system-ui, -apple-system, sans-serif;
      color: var(--label); min-height: 24px; padding: 0 36px 0 12px; border: 0; border-radius: var(--control-radius);
      background: var(--control) url("sf://chevron.up.chevron.down?size=10.5&weight=semibold&color=%23ecedef") right 8px center no-repeat;
      -webkit-backdrop-filter: var(--lift); backdrop-filter: var(--lift); }
    :where(input[type=checkbox]:not([switch]):not(.switch), input[type=radio]) { -webkit-appearance: none; appearance: none;
      width: 16px; height: 16px; margin: 0; flex: none; background: rgba(255,255,255,.137); -webkit-backdrop-filter: brightness(1.159); backdrop-filter: brightness(1.159);
      border-radius: 5.25px; vertical-align: -3px; }
    :where(input[type=checkbox]:not([switch]):not(.switch):not(:focus-visible)) { border-radius: 0; -webkit-mask: url("data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' width='16' height='16'><path d='M7.873 0L8.127 0C10.394 0 11.528 0 12.748 0.386C14.08 0.871 15.129 1.92 15.614 3.252C16 4.472 16 5.606 16 7.873L16 8.127C16 10.394 16 11.528 15.614 12.748C15.129 14.08 14.08 15.129 12.748 15.614C11.528 16 10.394 16 8.127 16L7.873 16C5.606 16 4.472 16 3.252 15.614C1.92 15.129 0.871 14.08 0.386 12.748C0 11.528 0 10.394 0 8.127L0 7.873C0 5.606 0 4.472 0.386 3.252C0.871 1.92 1.92 0.871 3.252 0.386C4.472 0 5.606 0 7.873 0Z'/></svg>") center / 100% 100%; }
    :where(input[type=radio]) { border-radius: 50%; }
    :where(input[type=checkbox]:not([switch]):not(.switch):checked) { background: var(--accent-on)
      url("sf://checkmark?size=10.5&weight=heavy&color=%23ffffff") center no-repeat; }
    :where(input[type=radio]:checked) { background: url("data:image/svg+xml,<svg xmlns='http://www.w3.org/2000/svg' width='6' height='6'><circle cx='3' cy='3' r='2.5' fill='white'/></svg>") center no-repeat, var(--accent-on); }
    :where(input[type=checkbox][switch], input.switch) { -webkit-appearance: none; appearance: none; width: 54px; height: 24px;
      margin: 0; flex: none; border-radius: 12px; vertical-align: middle; --x: 2px; --k: #e5e6e9;
      background: rgba(255,255,255,.137); -webkit-backdrop-filter: brightness(1.159); backdrop-filter: brightness(1.159); }
    :where(input[type=checkbox][switch], input.switch)::before { content: ""; display: block; width: 32px; height: 20px;
      margin: 2px 0 0 var(--x); border-radius: 10px; background: var(--k); filter: drop-shadow(0 1px 3.5px rgba(0,0,0,.13)) drop-shadow(0 0 18px rgba(0,0,0,.08)); }
    :where(input[type=checkbox][switch]:checked, input.switch:checked) { --x: 20px; --k: #efefef; background: var(--accent-on); }
    :where(input[type=range]) { -webkit-appearance: none; appearance: none; width: 100%; height: 18px; margin: 0;
      background: transparent; --value: 50%; }
    :where(input[type=range])::-webkit-slider-runnable-track { height: 6px; border-radius: 3px;
      background: linear-gradient(to right, var(--accent-on) var(--value), rgba(255,255,255,.137) var(--value));
      -webkit-backdrop-filter: brightness(1.159); backdrop-filter: brightness(1.159); }
    :where(input[type=range])::-webkit-slider-thumb { -webkit-appearance: none; width: 20px; height: 16px; margin-top: -5px;
      border-radius: 8px; background: #e0e1e3; box-shadow: 0 0 1.5px rgba(0,0,0,.1), 0 3px 12px rgba(0,0,0,.11), 0 2px 24px rgba(0,0,0,.04); }
    :where(progress) { -webkit-appearance: none; appearance: none; width: 100%; height: 8px; border: 0; }
    :where(progress)::-webkit-progress-bar { background: rgba(255,255,255,.079); border-radius: 4px; padding-right: 1.9px; box-shadow: inset 0 0 0 .5px rgba(255,255,255,.04); }
    :where(progress)::-webkit-progress-value { background: var(--accent); border-radius: 4px; }

    /* A corner mask would hide the focus ring, which is drawn outside the box. */
    :where(button:focus-visible, select:focus-visible) { -webkit-mask-box-image: none; }

    :where(.segmented) { display: inline-flex; border-radius: calc(var(--control-radius) - .25px); background: var(--control); -webkit-backdrop-filter: var(--lift); backdrop-filter: var(--lift); }
    :where(.segmented > *) { border-radius: calc(var(--control-radius) - .25px); }
    :where(.segmented > button) { position: relative; flex: 1; padding: 0 10.25px 0 11.25px; background: transparent; -webkit-backdrop-filter: none; backdrop-filter: none;
      -webkit-mask-box-image: none; }
    :where(.segmented > button:first-child) { padding: 0 10.5px 0 10px; }
    /* The divider is its own box: as a background, a capsule segment's round end would clip it. */
    :where(.segmented > :not(.selected, [aria-selected="true"]) + button:not(.selected, [aria-selected="true"]))::before {
      content: ""; position: absolute; left: 0; top: calc(50% - 7px); width: 1px; height: 14px; background: rgba(255,255,255,.2); }
    :where(.segmented > .selected, .segmented > [aria-selected="true"]) { background: var(--accent-on); color: #fff; }
    /* The selection slides, as AppKit's does: the bridge sets --seg-x/--seg-w from .selected, and one pill under
       the segments moves there. Isolated so the pill stays above the control's own background. */
    :where(.segmented) { position: relative; isolation: isolate; }
    :where(.segmented.g-slide)::before { content: ""; position: absolute; z-index: -1; top: 0; bottom: 0; left: var(--seg-x); width: var(--seg-w);
      border-radius: calc(var(--control-radius) - .25px); background: var(--accent-on); transition: left .22s cubic-bezier(.3,0,0,1), width .22s cubic-bezier(.3,0,0,1); }
    :where(.segmented.g-still)::before { transition: none; }
    :where(.segmented.g-slide > .selected, .segmented.g-slide > [aria-selected="true"]) { background: transparent; }

    /* Concentric corners: a shape along its container's edge takes var(--concentric), the container's
       radius less the gap between them. The page's gutter is 12px and so is a module's, so inside a
       module (or a card) it is the window's radius less 24px. */
    :where(.module *, .card *) { --concentric: max(4px, calc(var(--window-radius) - 24px));
      --control-radius: clamp(6px, calc(var(--window-radius) - 24px), 12px); }
    :where(.module, .card) { background: var(--fill-2); border-radius: var(--concentric); padding: 12px; box-shadow: inset 0 0 0 .5px rgba(255,255,255,.16); }
    :where(.tile) { display: flex; align-items: center; gap: 10px; }
    :where(.module.tile) { border-radius: 999px; padding: 8px 14px 8px 8px; align-self: start; }
    :where(.tile .name) { font-weight: 600; }
    :where(.tile .value) { font-size: 11px; line-height: 14px; color: var(--label-2); }
    :where(.grid) { display: grid; grid-template-columns: repeat(auto-fill, minmax(140px, 1fr)); gap: 10px; }
    :where(.row) { display: flex; align-items: center; gap: 10px; min-height: 28px; }
    :where(.row > .grow, .row > .fill) { flex: 1; min-width: 0; }
    :where(.row > img) { width: 28px; height: 28px; flex: none; object-fit: contain; }
    :where(.list > .row > [data-symbol]:first-child) { font-size: 18px; width: 28px; }
    :where(.menu-item > img) { width: 20px; height: 20px; flex: none; object-fit: contain; }
    :where(.row > .value) { min-width: 44px; text-align: right; color: var(--label-2); font-variant-numeric: tabular-nums; }
    :where(.list > * + *) { border-top: 1px solid var(--separator); }
    :where(.list > .row) { padding: 6px 0; }
    :where(.column) { display: grid; gap: 10px; }
    :where(.spread) { display: flex; justify-content: space-between; align-items: baseline; gap: 8px; }
    :where(.spread > *) { margin: 0; }
    :where(.truncate) { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
    :where(.empty) { padding: 24px 12px; text-align: center; color: var(--label-2); }
    :where(.gate) { min-height: 100%; box-sizing: border-box; display: flex; flex-direction: column; align-items: center;
      justify-content: center; gap: 10px; padding: 12px 8px; text-align: center; }
    :where(.gate > [data-symbol]:first-child) { font-size: 36px; color: var(--label-2); margin-bottom: 2px; }
    :where(.gate > .subheadline) { max-width: 280px; margin-top: -4px; }
    :where(.gate > input, .gate > textarea, .gate > button.primary) { width: 100%; max-width: 260px; box-sizing: border-box; }
    :where(.gate > input) { min-height: 28px; text-align: center; }
    :where(.gate > button.primary) { min-height: 28px; border-radius: 14px; }
    :where(.qr) { width: 176px; height: 176px; border-radius: var(--concentric); image-rendering: pixelated; }
    /* ui.reorder: the item being dragged, lifted above the others. */
    .g-lifted { scale: 1.1; filter: drop-shadow(0 6px 12px rgba(0,0,0,.4)); z-index: 2; }
    /* ui.dropTarget: while files are dragged over the panel it dims under a well that says what a drop does. */
    .g-drop { position: fixed; inset: 0; z-index: 1000; pointer-events: none; display: grid; padding: 8px; opacity: 0;
      background: rgba(0,0,0,.3); transition: opacity .14s ease-out; }
    .g-drop.on { opacity: 1; }
    /* The page under it steps back: blurred and dimmed, so the well is the one thing to read. */
    :where(body > :not(.g-drop)) { transition: filter .14s ease-out, opacity .14s ease-out; }   /* zero weight: a page's own transition wins */
    body.g-dropping > :not(.g-drop) { filter: blur(3px) saturate(.6); opacity: .3; }
    .g-drop-well { display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 6px; padding: 16px;
      text-align: center; color: var(--label); border: 2px dashed color-mix(in srgb, var(--accent) 75%, transparent);
      border-radius: max(6px, calc(var(--window-radius) - 8px)); background: color-mix(in srgb, var(--accent) 10%, transparent);
      transform: scale(.97); transition: transform .18s cubic-bezier(.2,.9,.3,1.2); }
    .g-drop.on .g-drop-well { transform: none; }
    .g-drop-badge { width: 52px; height: 52px; border-radius: 50%; display: grid; place-items: center; margin-bottom: 6px;
      background: var(--accent); color: #fff; font-size: 24px; box-shadow: 0 6px 18px rgba(0,0,0,.25); }
    .g-drop-well .subheadline { max-width: 240px; }
    @media (prefers-reduced-motion: reduce) { .g-drop, .g-drop-well, :where(body > :not(.g-drop)) { transition: none; } .g-drop-well { transform: none; } }
    /* Loading (DESIGN.md 15): skeletons shaped like what is coming, busy for a refresh, a spinner inside a control. */
    .g-sk { display: block; border-radius: 4px; background: linear-gradient(90deg, var(--fill-2) 35%, var(--fill) 50%, var(--fill-2) 65%)
      var(--fill-2); background-size: 300% 100%; animation: g-shine 1.5s ease-in-out infinite; }
    .g-sk-row { pointer-events: none; }
    .g-sk-icon { width: 28px; height: 28px; flex: none; border-radius: 6px; }
    .g-sk-line { height: 9px; border-radius: 4.5px; }
    .g-sk-value { width: 40px; flex: none; }
    .g-sk-tile { pointer-events: none; min-width: 0; }
    .g-sk-pic { border-radius: var(--concentric); }
    .g-sk-tile .g-sk-line { margin: 8px auto 0; }
    @keyframes g-shine { from { background-position: 100% 0; } to { background-position: 0 0; } }
    [aria-busy="true"] { opacity: .45; pointer-events: none; transition: opacity .2s ease-out .1s; }   /* a fast answer never flashes */
    .g-in { animation: g-in .2s ease-out; }
    @keyframes g-in { from { opacity: 0; } }
    .spinner { display: inline-block; flex: none; width: 1.15em; height: 1.15em; vertical-align: -0.2em; color: var(--label-2);
      background: conic-gradient(transparent 8%, currentColor);
      -webkit-mask: repeating-conic-gradient(from -6deg, #000 0 12deg, transparent 12deg 30deg), radial-gradient(farthest-side, transparent 45%, #000 47%);
      -webkit-mask-composite: source-in; mask-composite: intersect; animation: g-spin .9s steps(12) infinite; }
    @keyframes g-spin { to { transform: rotate(360deg); } }
    @media (prefers-reduced-motion: reduce) { .g-sk, .g-in { animation: none; } }
    .g-preview *, .g-preview *::before, .g-preview *::after { animation: none !important; transition: none !important; }
    :where(.form) { display: grid; grid-template-columns: auto 1fr; gap: 8px 10px; align-items: center; }
    :where(.form > label) { color: var(--label-2); }
    :where(.form > input, .form > select, .form > textarea) { width: 100%; min-width: 0; }
    :where(.form > .wide) { grid-column: 1 / -1; }
    :where(.stat) { font-size: 28px; line-height: 32px; font-weight: 600; font-variant-numeric: tabular-nums; }
    :where(.badge) { display: inline-flex; align-items: center; padding: 1px 6px; border-radius: 5px; background: var(--fill);
      color: var(--label-2); font-size: 11px; line-height: 14px; white-space: nowrap; }
    :where(.hints) { margin-top: 8px; padding-top: 6px; border-top: 1px solid var(--separator); color: var(--label-2);
      font-size: 11px; line-height: 14px; }
    :where(table) { width: 100%; border-collapse: collapse; font: inherit; color: inherit; }
    :where(th, td) { padding: 4px 10px 4px 0; text-align: left; border-bottom: 1px solid var(--separator); }
    :where(th) { font-size: 11px; line-height: 14px; font-weight: 400; color: var(--label-2); }
    :where(tr:last-child > td) { border-bottom: 0; }
    :where(td.numeric, th.numeric) { text-align: right; padding-right: 0; }
    :where(.segments) { display: flex; height: 6px; border-radius: 3px; overflow: hidden; background: rgba(255,255,255,.18); }
    :where(.segments > *) { display: block; height: 100%; background: var(--label); }
    :where(.g-chart) { display: block; width: 100%; }
    :where(.g-bars) { display: flex; align-items: flex-end; gap: 1px; }
    :where(.g-bars > i) { flex: 1; min-height: 1px; border-radius: 1px; background: var(--label); }
    :where(.g-bars > i.zero) { background: var(--fill); }
    :where(.g-chart polyline) { fill: none; stroke: var(--label); stroke-width: 1.5; }
    :where(.reveal) { opacity: 0; transition: opacity .12s; }
    :where(.row:hover, .module:hover, .menu-item:hover) :where(.reveal), :where(.reveal:focus-within) { opacity: 1; }
    :where(.menu) { display: flex; flex-direction: column; margin: 0 -8px; }
    :where(.menu-title) { display: flex; justify-content: space-between; align-items: baseline; gap: 12px;
      font-weight: 700; padding: 4px 8px; }
    :where(.menu-title .value, .menu-item .value) { font-weight: 400; color: var(--label-2); margin-left: auto; }
    :where(.menu-section) { font-weight: 700; color: var(--label-2); padding: 6px 8px 2px; }
    :where(.menu-item) { display: flex; align-items: center; gap: 8px; min-height: 24px; padding: 2px 8px;
      border-radius: max(6px, calc(var(--window-radius) - 4px)); color: var(--label); }
    :where(.menu-item:hover) { background: var(--fill); }
    :where(.menu-item.selected, .menu-item[aria-selected="true"]) { background: var(--accent); color: #fff; }
    :where(.menu-item.selected .value, .menu-item[aria-selected="true"] .value) { color: inherit; opacity: .75; }
    :where(.menu-item.disabled) { color: var(--label-3); background: transparent; }
    :where(.menu-item > button.circle) { pointer-events: none; }
    :where(.menu > hr, .menu > .separator) { margin: 5px 8px; }

    .g-answer-page { padding: 0; }
    .g-answer { display: flex; flex-direction: column; }
    .g-head { display: flex; align-items: center; justify-content: space-between; padding: 10px 12px 4px 14px; }
    .g-label { font-size: 12px; font-weight: 600; color: var(--label-2); }
    .g-tools { display: flex; gap: 2px; }
    .g-icon { background: transparent; box-shadow: none; padding: 5px; min-height: 0; border-radius: 7px; color: var(--label-2); display: grid; place-items: center; }
    .g-icon:hover { background: var(--fill); color: var(--label); }
    .g-head[hidden] + .g-body { padding-top: 12px; }
    .g-body { padding: 2px 14px 12px; font-size: 13px; line-height: 18px; user-select: text; -webkit-user-select: text; }
    .g-body > :last-child { margin-bottom: 0; }
    .g-foot { padding: 0 12px 12px; }
    /* A side edge's glass is 514 tall; the bar takes 36 of a ring window's: the page is 221 (half the glass) to 478.
       In px, not vh: ui.fit measures the page, and a height in vh would hold the window at whatever it is. */
    .g-answer-window .g-answer { min-height: 221px; max-height: 478px; }
    .g-answer-window .g-body { flex: 1; min-height: 0; overflow: auto; }
    /* A field that holds its own buttons (Vadim, 2026-12-17, after ChatGPT's): a 36px capsule on a faint fill, the
       text in it, tools inside at its start bare until pointed at or .on (the edges' quiet fill), and the send
       button inside at its end, a white disc with a dark arrow. 24px buttons 6px in: concentric with the capsule.
       Focus rings the capsule, not the text inside it. */
    :where(.input-bar) { display: flex; align-items: flex-end; gap: 2px; min-height: 36px; padding: 6px; border-radius: 18px;
      background: rgba(255,255,255,.06); box-shadow: inset 0 0 0 1px rgba(255,255,255,.12); cursor: text; }
    :where(.input-bar:focus-within) { box-shadow: inset 0 0 0 1px rgba(255,255,255,.24); }
    :where(.input-bar > input, .input-bar > textarea) { flex: 1; min-width: 0; min-height: 24px; padding: 4px 6px; resize: none;
      background: transparent; box-shadow: none; border-radius: 0; outline: none; }
    :where(.input-bar > button) { flex: none; width: 24px; height: 24px; min-height: 0; padding: 0; border-radius: 50%;
      -webkit-mask-box-image: none; background: transparent; box-shadow: none; -webkit-backdrop-filter: none; backdrop-filter: none;
      color: var(--label-2); display: grid; place-items: center; cursor: default; }
    :where(.input-bar > button:hover) { background: rgba(255,255,255,.08); color: var(--label); }
    :where(.input-bar > button.on) { background: rgba(255,255,255,.18); color: var(--label); }
    :where(.input-bar > button.send) { background: var(--on); color: var(--on-label); }
    :where(.input-bar > button.send:disabled) { background: rgba(255,255,255,.12); color: var(--label-3); }
    .g-shimmer { color: var(--label-3); animation: g-pulse 1.2s ease-in-out infinite; }
    :where(*) { scrollbar-width: none; }
    ::-webkit-scrollbar { display: none; }
    .g-scroller { position: fixed; z-index: 2147483647; width: 7px; border-radius: 4px; background: rgba(255,255,255,.45);
      box-shadow: 0 0 0 .5px rgba(0,0,0,.25); opacity: 0; pointer-events: none; transition: opacity .3s .1s, width .12s, margin .12s; }
    .g-scroller.on { opacity: 1; pointer-events: auto; transition: opacity .1s, width .12s, margin .12s; }
    .g-scroller:hover, .g-scroller.drag { width: 11px; margin-left: -4px; background: rgba(255,255,255,.6); }
    @keyframes g-pulse { 50% { opacity: .45; } }
    @media (prefers-reduced-motion: reduce) { :where(*), :where(.segmented)::before { transition: none !important; } }
    """

    static let readme = #"""
    # Gizmate gizmos

    Every folder here is a tool on this Mac, and that includes the ones Gizmate
    ships (Explain, Ask, Note, Clipboard, Live...): they are ordinary gizmos the
    person may change like any other. Gizmate watches this folder: create or save
    a file and the gizmo (re)loads within a second. Nothing to register or install.

    ```
    ~/Gizmos/<id>/        the id is the folder name: lowercase-with-dashes
      gizmo.json          what it is and where it lives (below)
      index.html          the whole tool: HTML, CSS, JavaScript, any library from a CDN
      ...                 anything else: scripts, images, a main.py
      test.json           optional: the inputs a preview uses (below)
      .gizmate/           written by Gizmate: log.txt, preview.png, storage.json, data/
    ~/Gizmos/layout.json  the person's arrangement of the ring and the edges
    ~/Gizmos/settings.json  every Gizmate setting, two-way (AGENTS.md says how)
    ```

    ## Learn from the shipped tools

    Read them before writing one of your own; each is short and shows a pattern:

    - `explain`, `reply`: a ring button that answers about the selection in a panel at the pointer (`gizmate.ui.answer`).
    - `rewrite`, `gen-z`: a ring button with no window that replaces the selection (`paste`, a held `toast`).
    - `summarize-page`: a ring button only in certain apps (`apps`), with a fan of choices (`options`), wearing the app's icon.
    - `screenshot`, `capture`, `capture-extract`: screen capture, its modes as a fan (`options`), a model looking at a picture, on-device OCR with boxes.
    - `screenshots`: an edge of the Mac's screenshots that takes new ones (`hide` first), and a picture editor in a window of its
      own (`openWindow`, a canvas: arrows, text, pixelate, crop) that saves into the file. Another gizmo opens one in it with
      `send('screenshots', { edit: path })` while it is on an edge.
    - `note`: an edge list that is also a ring button (`place` with two places, the `press` event), tags as ring choices (`setOptions`), Gizmate's notes.
    - `clipboard`: an edge that hears every copy, keeps pictures in its data folder, drags cards out, pastes into the app in front.
    - `folder-hub`: a file grid with Quick Look thumbnails, drag out, drop in, Finder's context menu, a watched folder.
    - `ask`: a chat on an edge that sends the screen and draws its answer on it (`screenshot`, `annotate`).
    - `live`: a floating window of its own, streaming audio translation, a window you drag by its header.
    - `todo`: a desktop widget: a list on glass that takes files dropped on it.
    - `place-lookup`, `generate`: treg through `mcp.call`: a catalog id with a price cap, a long render polled to the end and saved with `fs.download`, a cache so a second look costs nothing. `generate` offers every image, video, music and voice model from `catalog_search`'s call templates, the Mac's own voices (`speak`), and `transcribe` beside Gemini on treg for speech to text; a picture dropped (`ui.dropTarget`) or pasted (⌘V, `clipboard.read`) is shrunk with `sips` through `exec` and sent inline as base64 to the models whose schema takes one (Gemini's parts, `frame_images`).
    - `add-to-calendar`: Composio through `mcp.call`, and the app's own sign-in when Calendar is not connected yet. It says `"needs"` in gizmo.json.
    - `inbox`: several services' conversations, read and unread, in one list paged as it scrolls (each source's next page read where the merged list would run out; earlier messages as a conversation scrolls up) (Telegram through `telegram.send` and its updates, Messages through `imessage`, Slack, Instagram, Gmail and Outlook through Composio in batched calls, each offered with `ui.connect` when missing), read and answered in place; a rail of the services with their waiting counts, put in order by dragging (`ui.reorder`), a reply drafted with `llm` and `context`; files opened with `quickLook` and dragged out (`data-drag-files`), attached by `pickFiles`, a drop (`ui.dropTarget`) or ⌘V (`clipboard.read`), sent as files or as `share.link` links; link cards read with `http`.
    - `company-research`: `gizmate.agent` for open work: readOnly, steps shown as they come, Stop, a window pinned while it runs.
    - `drive-drop`: an edge and a Finder Quick Action that put dropped files and folders in Google Drive with `share.link`, one at a time.
    - `telegram-saved`: the person's own Telegram (`telegram.send`, TDLib's requests), signing in by QR code (`image.qr`) on a `.gate`; Saved Messages by folder, files dragged in and out.
    - `screenshare-hide`: reacting to the Mac's state (`system.on('screenCapture')`, `focus.set`), and covers over an area
      as click-through windows of its own (`screenshot('area')`, `openWindow` with `clickThrough`).
    - `image-batch`, `dictate`: files picked in a panel and processed with `exec`; dictation typed into the app.
    - `window-layout`, `paste-plain`: a ring button with no window that acts on the app in front, its fan picking how (`windows.snap`, `paste`).
    - `keep-awake`, `mic-mute`, `screen-recorder`: a ring button whose effect outlives the press (ring and background, the `press` event), with a menu bar item while it is on.
    - `system-monitor`, `network`: live readings on an edge (`sensors`, `power.battery`, `system.usage`), taken only while someone looks;
      System Monitor's switches add a menu bar readout, alerts and a CPU hog warning that run while the panel is closed.
    - `clean-url`, `dmg-installer`: background gizmos that act when something happens (`system.on`, the `clipboard` event, `volumes`), with `notify` or a window of their own.
    - `sound`, `displays`, `now-playing`: sliders and buttons over devices that follow changes made elsewhere (`audio`, `display`, `media` and their events).
    - `quick-toggles`: a grid of switches over the Mac; anything that cannot be undone asks for a second press.
    - `command-bar`: one search field over apps, files and the front app's menu commands (`apps.installed`, `spotlight.search`, `menus`).
    - `color-picker`, `qr-from-screen`: picking from the screen (`pickColor`, `screenshot('area')` with `barcodes`), with a picture in test.json for the preview.
    - `task-manager`: every app and process with its CPU, memory, energy, disk and network, as Activity Monitor's tabs
      (`system.processes` with `network`, an app's helpers counted with it through `apps.running`), a live chart of each
      from `ui.chart`, read only while seen; an app opens to its processes, and either is quit or stopped after one confirmation.
    - `port-manager`, `homebrew`, `app-updates`, `uninstaller`, `cleaner`: the Mac's own programs from a panel: readings through `exec` with `readOnly`, live output through `spawn`, a look before anything is removed.
    - `shelf`, `scratchpad`: an edge that keeps things: files and text dropped in and dragged out (another gizmo shelves files with
      `send('shelf', { add: paths })` while the Shelf is on); tabs of Markdown saved as you type
      (another gizmo adds text to the open tab with `send('scratchpad', { text })` while the Scratchpad is on).
    - `ai-usage`, `app-updates`: a Python script run from the page (`uv run`, dependencies in the script), its results cached in the data folder.

    The prompts they use are in their index.html, verbatim, to be edited.
    The originals as shipped stay inside the app: `__BUNDLED__`.

    ## gizmo.json

    ```json
    { "name": "Title Case", "description": "Changes the selected text to Title Case, in place.", "icon": "textformat", "place": "ring" }
    ```

    - `name`: what the person sees.
    - `description`: what it does, in one or two plain sentences for someone who has never seen it: what they
      press or drop, and what they get. Gizmate's Tools page shows it under the tool's picture. Always write one.
    - `icon`: an SF Symbol name, a .svg/.png file in the folder, or `"frontApp"` (the icon of the app the person is in).
    - `place`: one of these, or a list such as `["left", "ring"]`:
      - `"ring"`: a button on the ring the person opens over selected text or
        with a shortcut. A gizmo that lives only on the ring loads index.html fresh
        on every press, in a small window at the pointer, with the selection
        captured at the press. `"window": false` runs it with no window (it can
        still `gizmate.show()` one); call `gizmate.close()` when done.
        `"size": [w, h]` sets the window (default 360×280); `gizmate.resize` changes it.
        Gizmate draws the window's bar (✕, the tool's name, a pin): a click elsewhere
        closes the window unless it is pinned, and ✕, Esc and ⌘W always do, also for
        a window `show()` opens. Draw no close button or title of your own;
        `show({pinned: true})` opens it pinned.
      - `"left"`, `"right"`, `"top"`: a tab on that screen edge; hovering the
        edge opens the page as a panel: a side is 360×514, the top 596 wide and as
        tall as `ui.fit()` measures, or `size` says (320 otherwise). `size` cannot change those widths.
      - `"background"`: no tab; it may open a window of its own (`show`).
      - `"desktop"`: a widget on the desktop, under every window and above the icons,
        on every Space, staying through Show Desktop. It shows itself when Gizmate
        starts, at `size` (default 360×514), centred the first time. The person moves
        it by its empty space, or by any element with `data-move` (give a character
        `data-move` on itself); Gizmate remembers where (layout.json's `desktop`).
        Its right-click menu has Keep on Top (over every window, full-screen apps
        too) and Remove from Desktop. `"glass": false` in gizmo.json drops the glass
        behind it: only what the page draws is seen, for a character or a sticker.
        Esc does not close it. Windows it opens with `openWindow` live on the desktop
        too and are remembered by name. Not together with an edge.
      A gizmo with an edge, background or desktop is **resident**: its page is loaded once,
      when Gizmate starts and on every save, and keeps running while closed
      (timers, listeners, fetches). If it is also on the ring, a press does not
      load a new page: the resident page hears a `press` event.
    - `options`: a fan of choices around the ring button, `["Today", "Week"]` or
      `[{ "label": "Work", "icon": "briefcase" }]`; the pick is `gizmate.option`
      (or the press event's `option`). Pressing the button itself gives null.
      `gizmate.setOptions([...])` replaces them from the page.
    - `apps`: bundle IDs the ring button shows in (`["com.apple.Safari"]`); left out, everywhere.
    - `finder`: `true`, or file extensions (`["pdf", "heic"]`): Gizmate puts the gizmo in Finder's
      right-click menu (Quick Actions) for those files; picking it presses the gizmo, and
      `finderSelection()` (a resident: the press event's `files`) gives the files. Never write a
      Quick Action or anything in ~/Library/Services yourself.
    - `sites`: web pages the ring button shows on, in any browser `browser.tabs` reads: a host
      (`"github.com"`, its subdomains too) or a host and path with `*` (`"github.com/*/pull/*"`).
    - `needs`: the connections it calls through `gizmate.mcp` (`["treg"]`, `["composio"]`).
      Switching it on in Tools asks for a missing one's key and says where to get it;
      in the page, `mcp.connect(server)` does the same from a "Connect…" button.

    `layout.json` says which ring slot holds what (`null` a gap, `{ "folder": "Work",
    "icon": "briefcase", "items": [...] }` a folder, `"*"` every ring gizmo not named
    anywhere), the order of each edge's tabs, and `off`: gizmos taken off the ring
    and the edges, which then do not run at all, background and desktop ones included,
    and `desktop`: each desktop window's `{x, y, width, height, onTop?}` by gizmo id
    (`"todo"`) or id and window name (`"pets/rex"`), in points from the top-left of the main
    display; write one to move a widget, `onTop: true` keeps it over every window. Leave it alone unless asked:
    a new ring gizmo lands in the folder holding `"*"` while its fan has room
    (a fan holds 16), a new edge gizmo at the end of its edge.

    ## The page

    It sits on the system's dark glass. `body` is transparent with 12px padding
    and 13px system text, and every control is already drawn as macOS draws it:
    DESIGN.md is the kit (buttons, round buttons, modules, menus, lists, switches,
    sliders, pop-ups, segments, SF Symbols through `data-symbol`) and the rules
    for using it. Read it before writing HTML. Your own CSS overrides any of it;
    write CSS for layout, not for the look. Keep it compact: the window or the tab
    already shows the gizmo's name.

    - Persist with `localStorage`: it is this gizmo's own and survives restarts.
      Bigger things (pictures) go in `${gizmate.folder}/.gizmate/data/`.
    - `fetch()` works against any site (no CORS from here). It is still a browser's request (Origin: null), which
      some services refuse with 403: `gizmate.http()` sends the same request from the Mac, as curl does.
    - The camera and the microphone are the web's own: `navigator.mediaDevices.getUserMedia`
      into a `<video>` (macOS asks the person once). Open them only when the person asks, never on load.
    - `<img src>` takes any local file through `gizmate.fileURL(path)`, any file's
      Quick Look thumbnail through `gizmate.thumbnail(path, size)`, and any SF
      Symbol through `gizmate.symbol(name, {size, weight, color})`.
    - A link opens in the browser. Pages are UTF-8.
    - `document.hidden` is true while an edge panel is closed: stop work only a
      viewer needs (`visibilitychange`, `gizmate.on('show', ...)`), and never add
      a refresh button; a resident keeps itself current.

    ## window.gizmate

    Every method returns a Promise and rejects with a readable message.

    ```ts
    gizmate.id; gizmate.name; gizmate.places; gizmate.edge; gizmate.folder; gizmate.home
    gizmate.preview            // true in a test render
    gizmate.option             // the ring choice this press was made with, or null

    // What the person has
    selection(): Promise<string>                  // selected text ("" if none). Ring: captured at the press
    finderSelection({clipboard?: false}?): Promise<string[]>   // paths selected in Finder, or files on the clipboard when none are;
        // clipboard: false gives only Finder's selection, empty when nothing is selected
    finderFolder(): Promise<string | null>        // the folder of Finder's front window, the Desktop when none is open: where a new file goes
    finderRecentFolders(): Promise<{name, path}[]>   // Finder's Go › Recent Folders, newest first
    frontApp(): Promise<{name, bundleID, pid} | null>
    clipboard.read(): Promise<{text?, image?, file?, files?}>   // image: path of a PNG; file: a copied file's path; files: all of them when several
    screenshot(mode?: 'area' | 'text' | 'screen' | 'window' | 'draw' | 'drawArea', {id}?): Promise<{path, text?, rect?} | null>
        // area: the person drags a rectangle; text: same, plus the text in it (OCR); rect: where the drag was
        //   (points from the top-left of the main display; missing when they picked a window with Space);
        // screen: the display under the pointer, no interaction;
        // window: one window (id from windows.list, default the front one), whole even if covered, no shadow, with its rect;
        // draw: the person draws on the whole screen; drawArea: drags an area, then draws. null if cancelled
    ask(prompt?): Promise<string | null>          // a one-line text box at the pointer
    confirm({title, text?, button, destructive?}): Promise<boolean>   // macOS's alert before what cannot be undone ("Delete 3
        // Messages?", "You can't undo this.", button 'Delete', destructive: true makes it red); false on Cancel and in a preview.
        // Only for the irreversible: what goes to a trash just goes, and says so
    dictate(): Promise<string | null>             // speech to text, returned
    pickFiles({multiple?, folders?, files?, types?: ['png'], message?, prompt?}?): Promise<string[]>
    readPage(): Promise<{app, title, url, text}>  // the page open in the browser in front
        // asks the person once before page contents go to a cloud model
    context(): Promise<{language: {id, name}, draftLanguage, app: {name, bundleID, category},
        style: {id, directive, resultsDirective}, glossary, aboutYou, notes}>
        // Settings as prompt-ready text: append glossary, notes and aboutYou ("" when empty) to a system prompt
    ocr(path): Promise<{text, lines: [{text, x, y, width, height}], width, height}>   // on this Mac; boxes are 0–1 from top-left
    notes.list(): Promise<{notes: [{id, title, text, tag, images: [{id, path, thumb}], created, updated}], tags: [{id, name, symbol}]}>

    // Doing things for the person
    paste(text | {image: path}): Promise<true>    // into the app they were in, replacing its selection
    type(text, {backspaces?}?): Promise<true>     // types it into that app key by key, in any keyboard layout: for a field that
        // refuses paste or an app that reads keys; paste is faster for anything else. backspaces: deletes that many
        // characters before the caret first (a snippet replacing its trigger, heard with keys.on)
    clipboard.write(text | {text} | {image: path | dataURL} | {file: path | paths}): Promise<true>   // file: the file itself, as Finder copies it
    toast(text, {held?}?): Promise<true>          // a word at the pointer ("Copied"); toast(null) ends a held one
    notify(title, body?, {onClick?}?): Promise<true>   // a banner; onClick runs when the person clicks it (the installed app; a development build cannot hear clicks)
    speak(text, {language?: 'ko-KR', rate?: 'slow' | 'normal' | 'fast', voice?, file?}?): Promise<true | string>
        // voice: a macOS voice's name or id from voices(); file: write it there (.m4a, .wav, .aiff) instead of playing, returns the path
    voices(): Promise<[{id, name, language, quality: 'premium' | 'enhanced' | 'default'}]>   // installed voices, best first
    open(urlOrPath, {app?: bundleID | path, args?}?): Promise<boolean>; reveal(path): Promise<true>; quickLook(paths, index?): Promise<true>
    // args: launch arguments, which start a new copy of the app as `open -na` does, urlOrPath going last:
    // open(url, {app: 'com.google.Chrome', args: ['--profile-directory=Profile 1']}) opens it in that Chrome profile
    fileMenu(paths): Promise<boolean>             // Finder's menu: Open With, Get Info, Rename, Trash...
    menu(items): Promise<id | null>              // a right-click menu drawn by macOS at the pointer: items are {title, id?, symbol?,
        // enabled?, checked?, items?: [...] (a submenu)}, {separator: true} or {section: 'Title'}; resolves with the chosen id
        // (its title when it has none), null when dismissed. Use it, never a menu drawn in HTML
    annotate(marks, {screenshot}): Promise<number> // draws over the real screen a screenshot('screen'|'draw'|'drawArea') came from;
        // marks: {type: 'ellipse'|'rect', cx, cy, w, h} | {type: 'arrow', fromX, fromY, toX, toY} | {type: 'label', x, y, text},
        // 0–1 over the screenshot, optional color: green red blue yellow orange purple pink cyan. annotate([]) clears
    markup(path): Promise<{path} | null>          // the person draws on a picture in red; a new file, never the original
    dictate({into: 'app'}): Promise<true>         // types what is said into the app with the caret; again to stop
    notes.add({text, title?, tag?}): Promise<id>; notes.update(id, {title?, text?, tag?}); notes.delete(id)
    notes.move(id, beforeId); notes.attach(id, paths); notes.removeImage(id, imageId)
    notes.addTag(name, symbol?); notes.updateTag(id, {name?, symbol?}); notes.deleteTag(id)

    // Thinking
    llm(prompt, {system?, images?: string[], model?: 'fast' | 'standard' | 'deep', onText?: (soFar) => void}?): Promise<string>
        // the person's own model from Settings; images: paths or data URLs; onText streams the answer so far
    transcribe(path, {language?: 'ko', timestamps?: true}?): Promise<{text, seconds, segments?: [{start, end, text}]}>
        // any audio or video file, any length, sent to OpenAI with the person's key; start and end in seconds (for subtitles)
    text.clean(answer): Promise<string>           // the cleanup every Gizmate answer gets (no em dashes...)
    text.unwrap(selection): Promise<string>       // joins hard-wrapped lines of selected prose
    markdown(text): string                        // model Markdown as HTML, synchronous
    ui.answer({label?, loading?, run: (onText) => Promise<string>, followUp?: (instruction, previous, onText) => Promise<string>,
               replace?, empty?})                 // the result panel Explain uses: streams, Copy, ⌘C, Replace, follow-up field
    ui.chart({type?: 'line' | 'bars', series: [{values, color?}], height?, slots?, min?, max?, titles?}): string
                                                  // a small chart as markup: bars for counts, lines over time (DESIGN.md)
    ui.connect(toolkit, {name, why?, symbol?, into}): Promise<{connected, account}>   // the connect screen for a Composio app
        // ('gmail', 'instagram', 'twitter'...): resolves at once when it is connected, else draws DESIGN.md's gate in `into`
        // (Connect Name…, then "Finish in Your Browser") and resolves once the account is there. Draw the panel again after it
    ui.trouble(into, {title, text, detail?, button?, symbol?}): Promise   // a panel that cannot go on: the gate in words, the raw
        // error as detail; resolves when its button (Try Again) is pressed
    ui.gate(into, {symbol, title, text?, button?, plain?, detail?}): {button, plain}   // any other gate (sign-in steps)
    ui.dropTarget({symbol?, title, text?}): {set(options), off(stop?)}   // a page that takes files: while they are dragged over it,
        // it dims under a well saying what a drop does ('Drop to Put in Drive', where they go). on('drop') still takes the
        // files; set() changes the words, off() stops it (before sign-in). Not for drops onto one item of many (todo)
    ui.skeleton({kind?: 'rows' | 'tiles', count?, thumb?, square?, lines?}): string   // placeholders shaped like what is coming:
        // put them in your .list or grid on the press that asked (a tab, a folder, the first read), so no press waits on the old view
    ui.busy(el, on?)                              // a refresh of what is shown (search, Refresh): it stays, dimmed, until busy(el, false)
        // <span class="spinner"></span> is macOS's spinner, for a wait inside a control (in place of a Refresh button's icon)
    ui.reveal(el)                                 // fades in what replaced a skeleton, only while the page is seen
    ui.reorder(container, {items?, onMove(elements)})   // drag to reorder, as the Dock: the item lifts, the others slide aside,
        // it settles in place, a press that does not move stays a click. `items` is a selector for what moves (leave out
        // what stays put, an All button); onMove gets them in their new order, already moved: save it. Call once, on a
        // container you refill; skip refilling it while it has .g-reordering. Items of one size (a rail, tabs)
    ui.fit({max?}?)                               // makes the window (or the top panel) as tall as the page's content, up to max (540), and keeps
                                                  // it so as the page changes: call it once; past max a `flex: 1; overflow: auto` list scrolls

    // Anything else
    exec(command, {args?, cwd?, stdin?, env?, timeout?, readOnly?}?): Promise<{code, stdout, stderr}>
        // zsh -c command, args as "$1" "$2"...; env: extra environment variables (hand a script a secret here);
        // cwd defaults to the gizmo folder; timeout seconds (120);
        // readOnly: true promises it changes nothing, and then it runs in a ring preview too
    fs.read(path, {encoding?: 'utf8' | 'base64'}?): Promise<string>
    fs.write(path, data, {encoding?, append?}?): Promise<true>    // creates folders
    fs.list(path, {hidden?}?): Promise<{name, path, isDirectory, size, modified, created, added}[]>   // ms timestamps; added: Finder's Date Added
    fs.stat(path, {deep?}?): Promise<{name, path, isDirectory, size, modified, created, added} | null>   // null if nothing is there;
        // a folder's size is 0, or with deep: true all it holds, as Get Info counts it (seconds for a big folder)
    fs.put(paths, folder, {copy?}?): Promise<string[]>   // Finder's rules: same disk moves, else copies; never overwrites
    fs.move(path, to): Promise<string>            // moves or renames a file to the path to, making its folder; never overwrites ("a 2.mov"); returns where it went
    http(url, {method?, headers?, body?: string | object, file?: path, timeout?}?): Promise<{status, headers, text}>   // a request from the Mac,
        // not the page: no Origin or browser headers, for a service that refuses fetch(); an object body is sent as JSON
        // file: that file is the body, sent from disk (an upload to Drive, S3, a resumable session)
    daily('09:00', (due) => {...}, {days?: [1,2,3,4,5], catchUp?: true}?)   // runs fn every day at that local time (days: 0 Sunday);
        // a time missed while the Mac slept or Gizmate was closed runs once on wake or launch (catchUp false skips it). Lives as
        // long as the page: a resident gizmo (background or an edge)
    every('1h', fn)                               // every 45s, 30m, 1h or 1d, counted across reloads; a turn missed while the Mac
        // slept runs once on wake. For a resident gizmo
    fs.download(url, path?, {headers?}?): Promise<string>   // a file a service links to (a finished video, a picture) saved straight to disk,
        // to path or .gizmate/data/<its name>; never overwrites; returns where it went. Not through fetch + base64.
        // A path with no extension gets the one the answer's Content-Type names (.mp4, .webp, .mp3)
    fs.trash(paths): Promise<true>
    fs.remove(paths): Promise<true>               // deletes for good, only inside this gizmo's folder or a temporary folder
        // (fs.temp, screenshots, clipboard pictures); anywhere else use fs.trash
    fs.mkdir(path): Promise<path>                 // makes the folder and any missing parents
    fs.temp(): Promise<path>                      // a new empty folder for scratch files, in the Mac's temporary folder
    watch(folder, () => void): () => void         // called when the folder changes; returns unwatch
    symbols(query?, limit?): Promise<string[]>    // SF Symbol names, for an icon picker
    live.start({language?, source?: 'microphone' | 'system'}?); live.pause(); live.resume(); live.stop()
    live.setSource(source); live.setLanguage(id)  // events on 'live': {status, rows: [{source, translation}], translation, seconds, message?}

    __COMPONENT_DOCS__

    // The gizmo itself
    on('press', ({selection, option, app}) => void)   // a resident's ring button or shortcut
    on('show', () => void)                        // its panel or window opened
    on('clipboard', ({text?, image?, file?}) => void) // every copy the person makes
    on('notes', ({notes, tags}) => void)          // Gizmate's notes changed, by anyone
    on('drop', ({paths, x, y, option, tab?}) => void); on('dragover', ({x, y}) => void)  // files dropped on the page;
        // an edge tool also gets the files dropped on its button (tab: true), from Finder or from another tool on the edge
    on('live', (event) => void)
    show(options?): Promise<true>                 // an edge panel opens; a background gizmo, or a ring press, gets a window of its own:
        // at: 'pointer' (default) 'bottomRight' 'center' 'top' 'bottom', on the screen under the pointer or on screen: id (windows.screens);
        // frame: {x?, y?, width?, height?} in points from the top-left of the main display, or 'screen' to cover the whole screen;
        // level: 'top' (default: over other apps, full-screen ones too) 'overlay' (over the menu bar and the Dock too)
        //   'desktop' (on the desktop, under every window) 'wallpaper' (the desktop picture itself, under the icons:
        //   it gets no clicks, so hear them with pointer.on) 'normal' (an ordinary window);
        // clickThrough: true passes clicks to what is under it; glass: false draws only the page, for a transparent overlay;
        // private: true keeps it out of screen sharing, recordings and screenshots, so only the person sees it.
        // It is on every Space. show() again with a place moves it
    bar([{symbol, title, onClick}]): Promise<boolean>   // a ring window's own buttons (Copy, Save) in Gizmate's bar, before
        // the pin, drawn as the bar's: never a row of them under it. false where there is no bar (an edge, a preview):
        // show them in the page then. Call again to change them; ⌘C and the like stay the page's keydown
    openWindow(page, {name?, ...show's options}?): Promise<name>   // another window of this gizmo: page is an .html in its folder
        // ('note.html?id=3'), with every gizmate call; again with the same name moves it. A sticky per note, a cover per screen.
        // It keeps no localStorage (the main page does: send it what it needs). gizmate.window is its name, null on the main page
    closeWindow(name)                             // the windows go too when the page that opened them closes or reloads
    send(to, data): Promise<true>                 // to: 'main', a window's name, or another gizmo's id (an edge or background one,
        // which has a page running); it hears on('message', ({from: {gizmo, window}, data}) => ...)
    frame(): Promise<{x, y, width, height} | null>   // its own window, where it is now; on('frame', ...) hears it moved or resized
    hide(); close(); resize(width, height); dragWindow()   // dragWindow on mousedown moves its window;
        // hide on an edge puts its panel away at once: await it before screenshot('screen') or the panel is in the picture
    setOptions(options); fileURL(path); thumbnail(path, size); symbol(name, opts)
    ```

    Drag out: give an element `data-drag-files='["/path"]'`, `data-drag-text="..."` or
    `data-drag-image="/path.png"` and dragging it carries that to Finder or any app
    (a picture goes as its file, shown as the picture). The file has to still exist.

    From outside: `open "gizmate://run/<id>?text=hello&option=Week"` (Terminal, a
    Shortcuts "Open URLs" action, a Stream Deck, a launcher, a Finder Quick Action)
    presses a gizmo as its ring button would: text is the selection, option the
    fan choice, and a resident's press event also has `url` and `query` (every
    parameter). `gizmate://show/<id>` opens its edge panel or its window; another
    gizmo does it with `gizmate.open('gizmate://show/scratchpad')`.

    Python, or any other program: write the script into the folder and run it
    with `exec`, e.g. `gizmate.exec('uv run main.py "$1"', {args: [path]})`
    (`uv` reads PEP 723 dependencies from the script itself). Run it yourself in
    your own shell before wiring it in.

    A command-line tool the person has (git, gh, op, ffmpeg, a vendor's CLI): `exec` it. That is the way,
    not a gap: Gizmate has no call of its own for each tool.

    Another app: `apps.script(source)` for apps with a scripting dictionary
    (Music, Finder, Safari, Mail, Calendar, Reminders, System Events'
    appearance). macOS asks the person once per app. To act in an app with no
    dictionary, press its controls with `ax.find` and `ax.press`, type with
    `type` and send shortcuts with `keys.press`; never click at screen
    coordinates or send keystrokes through System Events.

    ## Check your work: read .gizmate after every save

    About a second after each save Gizmate writes:

    - `.gizmate/log.txt`: the load, every console line and uncaught error, and
      every gizmate call with its arguments, result and time (what the person
      had, such as the selection or the clipboard, only by its size).
      "Not loaded: ..." means gizmo.json or index.html is wrong. A call that
      fails is "rejected: ..." and the page gets the reason; "error: ..." is
      what the page left unhandled (an exception, a rejection, console.error).
    - `.gizmate/preview.png`: the page as rendered, once it has loaded and its
      gizmate calls (llm, fetch...) have settled.

    A gizmo that lives only on the ring renders a preview with sample inputs, and
    nothing reaches the person's apps: paste, clipboard.write, notify, speak, open,
    reveal, exec (unless `readOnly`), mcp.call (unless the tool is readOnlyHint), agent, fs.write, fs.download, toast and notes changes are logged as
    "not performed" instead, and `gizmate.preview` is true. llm, fetch, fs.read and
    every reading (windows, audio, apps...) are real, so a preview shows real data:
    never put made-up samples in a gizmo for its picture. Choose
    the sample inputs with test.json:

    ```json
    { "selection": "text", "clipboard": "text", "ask": "typed answer", "files": ["/path"], "folder": "/path", "screenshot": "sample.png", "screenshotText": "text", "page": "text", "chat": "Sam: hi" }
    ```

    `screenshot` is a picture in the folder that `screenshot()` returns in the preview.

    A resident runs for real on every save; its preview.png is the panel as the
    person will see it. So its load only reads: anything that deletes, quits,
    installs, toggles, moves a window or changes a volume waits for the person
    to press for it. Read both files, fix every error, look at the picture,
    and save again until it is right.

    To change a gizmo, edit its files. To remove one, delete its folder.
    """#
}
