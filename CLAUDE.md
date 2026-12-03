# Gizmate — Maintainer Instructions

This file is loaded as project context by Claude Code. It contains operational instructions that apply to every session working on Gizmate, not user-facing documentation.

## On branch `web-gizmo-prototype`: a gizmo is web code (decided 2026-12-02)

Vadim's call, on the way to a rewrite in a new repo: every tool, the shipped
ones included, is one format, a folder `~/Gizmos/<id>/` with `gizmo.json`
(name, icon, place: ring/left/right/top/background or a list, options, apps)
and `index.html`, run in a WKWebView with `window.gizmate` as the Mac. The V2
manifest, its closed catalog and its kit are what this replaces: a request no
longer fails for a missing enum case, because the page composes what it needs.

- **The app's strength is its components, not its manifests.** Selection,
  capture and drawing, annotate, markup, OCR, the model slots (`llm`, streaming),
  Settings as prompt pieces (`context`), chat and page reading behind the
  one-time cloud consent, notes, dictation, Live's realtime session, Quick Look,
  drag in and out, Finder's file rules and menu: each is a `gizmate.*` call
  (`Sources/Gizmate/Web/`). A capability a request lacks is a new call there.
- **Prompts live in the gizmos.** Explain, Reply, Rewrite, Gen Z, Summarize,
  Ask and Live carry their prompts verbatim in their own index.html, to be
  edited; Settings reaches them through `gizmate.context()`.
- **The shipped tools are the agent's examples.** They live in
  `Sources/Gizmate/WebGizmos/`, are seeded into `~/Gizmos` once (a deleted one
  is not re-seeded) and the README written to `~/Gizmos/README.md` points an
  agent at them by pattern. `~/Gizmos/layout.json` arranges the ring and the
  edges; `"*"` in a ring folder is where an unplaced ring gizmo lands.
- **The agent checks its own work through files.** Every save reloads the
  gizmo and writes `.gizmate/log.txt` (every call, private values by shape
  only) and `.gizmate/preview.png`; a ring-only gizmo previews with stubbed side
  effects. `Scripts/web-gizmo-eval.py` runs stranger-eval requests with only the
  README and the shipped gizmos to learn from.
- **Home is the person's own agent, in the folder.** Decided 2026-12-02: Home
  is a terminal (`MainWindow/Sections/AgentTerminal.swift`, SwiftTerm 1.18) running
  Claude Code or Codex through the person's login shell in `~/Gizmos`, so their
  login, models and aliases apply; one session for the app's lifetime. It is
  still not a chat Gizmate owns: the harness is theirs. What makes it know the
  tools is the folder: Gizmate writes `AGENTS.md` (Codex, and Claude through
  `CLAUDE.md`'s `@AGENTS.md`), `README.md` and the `gizmo` skill in
  `.claude/skills` and `.agents/skills` on every launch; `CLAUDE.md` is written
  once and is the person's.
- The old tool platform is gone (f8e9b18): the ring and the edges show web
  gizmos only. The Ring and Edges pages (`MainWindow/Sections/RingPage.swift`, `EdgesPage.swift`: the old ring and screen figures, kept by Vadim's choice)
  write `~/Gizmos/layout.json`, as the agent does. Emptying a ring slot puts the
  gizmo in `off`, or `"*"` would bring it straight back (`WebGizmoLayoutTests`).
- **The agent has every setting, through a file.** Decided 2026-12-03:
  `~/Gizmos/settings.json` (`App/SettingsFile.swift`) holds every value on every
  settings page. Gizmate rewrites it on any change (UserDefaults, the bridge's
  refresh, the gizmo list) and applies it when someone else saves it, through
  `performSettingsIntent`; a refused value goes back and the reason goes to
  `.gizmate/settings-error.txt`. Keys stay write-only ("set" / "not set"), as
  `settings_apply` had them. A new setting is a field there, or the agent cannot reach it.
- **Subscriptions run through the person's own CLI, speed first.** Decided
  2026-12-03 with Vadim, from Leviosa's runtimes (`~/vadim/factory/leviosa-crew`,
  `.claude/rules/runtimes.md`): Claude is one `claude --print` per call
  (`LLM/ClaudeCLI.swift`, 1.3 to 1.8 s; not `--bare`, which cannot read a
  subscription login; parent `ANTHROPIC_*`/`CLAUDE_*` stripped), Antigravity is
  `agy acp` kept alive (`LLM/AntigravityCLI.swift`, text only, ~1 min an answer
  on Google's side, never auto-assigned to a slot). Gizmate holds no Claude
  token: Anthropic's terms allow a subscription only through Claude Code, and the
  old OAuth impersonation is gone. Codex keeps its own login and direct HTTP
  because it is 2x faster than `codex app-server` (1.3 s vs ~3 s). Live checks:
  `GIZMATE_LIVE_CLI=1 swift test --filter CLIProviderLiveTests`.

## What Gizmate is

**Gizmate is where the things your agent makes for you live.** You already
talk to an agent — Claude Code, Codex, whatever comes next — and you ask it
for a tool: a one-shot action, a script, something that lives on a screen
edge, an agent that works out its own steps. Gizmate is the runtime that makes
those real on this Mac — a ring under the cursor, the screen edges, native
actions from a closed catalog, a sandboxed Python worker, permissions bound to
one bundle — and the MCP server through which the agent builds, previews,
installs and places them. No editor to learn, no runtime to pick, no project
to set up: the conversation you already have is the whole interface.

Two products locate it. **Lovable** builds you software from a chat, but only
ever a web app, and only inside its own chat. **Raycast** gives tools a place
on the Mac, but you install what somebody else wrote. Gizmate is the place on
the Mac for what your own agent writes, and it is not limited to one shape.

That statement is not marketing here. It settles arguments, and these are the
ones it settles:

- **The agent you already run is the chat. Gizmate does not own one.** It did,
  for a while: two builder chats, then one, then a Home chat on a Node sidecar
  with its own model picker, reasoning effort, permission modes, usage meter,
  OAuth brokers for two subscription engines and model discovery for five
  API-key providers. Every one of those is a feature the harnesses already
  have and improve weekly, and the day the chat's model list and Settings'
  model list disagreed was the day it became clear what owning that layer
  costs. The chat was removed on 2026-09-16 and the MCP server took its place
  (`MCP/`, `docs/superpowers/specs/2026-09-16-gizmate-mcp-server-design.md`).
  Do not add a chat back, and never add a model whose job is to talk to the
  user or to decide what another model meant. Home is one line to give your
  agent; everything else it does is a tool call.
- **Runtime and interface, nothing else.** Since 2026-09-16 the app builds
  nothing and decides nothing: the agent on the other end of the MCP socket
  stages, previews, activates and places, and Gizmate runs, shows and keeps
  what arrives. The pi sidecar and the `agent` tool kind that ran through it
  are going the way of the chat (`delete-pi-sidecar-agent-tools`, in
  progress); when that lands nothing in `Sources/` spawns a model harness.
  Anything that needs one belongs in the agent already talking to us, reached
  through a host method.
- **Consent happens once, in the harness.** Decided 2026-09-16. A call that
  arrives through the MCP session has already been approved by the person:
  in the harness's own permission prompt, or by their choice of auto mode
  there. That harness can run the same code with the same access through
  its own shell, so Gizmate's "Allow <gizmo>? Run local code with your Mac
  user's file and network access..." card was asking the same question a
  second time, and asking it for every draft an agent staged; it also sat
  app-modal in front of the edges while it waited. So `gizmos_run` and
  `gizmos_activate` from the `mcp` session record the package's requested
  capabilities as approved before running, in the same
  `GizmoPackagePermission` file the card writes after Allow, and no card is
  shown then or on a later ring or edge run of that gizmo. Every path that
  does not come through the MCP session keeps the card, and the uv install
  prompt stays everywhere: that one is a download, not a consent.
- **One tool surface, every caller.** `GizmoHostTools.handle` is what an
  external agent calls over MCP and what a saved agent gizmo calls at run
  time. A capability that exists for one and not the other is a bug, and
  `MCPToolCatalogTests` fails the build for the external half of it. When you
  add a capability, the first question is which host method carries it.
- **A run over MCP is headless.** Decided 2026-09-16, when every
  `gizmos_run` a tester made opened the gizmo's result window on the
  user's screen and left it "Waiting for input" for a selection no agent
  can make. The result window, the ring and the edges are for a person's
  own invocation; an agent's run answers in the tool reply and shows
  nothing. An MCP run that needs an acquired input fails at once with the
  port name and the bindings that supply it. It never waits for the person.
- **The agent is the person, so it reads what the person's Mac holds.**
  Decided 2026-09-16 after tester1 read a resident's clipboard history over
  `state_read`. A connected agent runs as this user and can already read
  `~/Library`; a consent prompt in front of resident state would be the
  second-consent redundancy again. What changes instead: `state_read`'s
  description and the `initialize` text say that a resident's state holds
  what it collected from the screen and the clipboard; run inputs are not
  kept as artifacts unless the gizmo declares it (an artifact is an
  output); and a bundled gizmo an agent replaces stays replaceable, but
  `gizmos_list` marks it replaced, Insights records it, and
  `gizmos_restore` brings the bundled original back.
- **A stranger's failed request grows the model, never a workaround.**
  On 2026-09-16 tester1 built eleven requests a person would actually
  make; two could not be built and one missed its ask, each for a hole in
  the model rather than in the prose: a prompt's text could not reach the
  clipboard in the same run (so `delivery` on an output port, the V2 form
  of `ToolOutput`), a script got a copy of the selected file and not its
  path (so `originalPath`, and `delivery.reveal` in the closed catalog,
  which grows exactly when a request fails for its absence), and nothing
  fired on a copy (so a pasteboard lifecycle trigger). The night of
  2026-09-17 added, each for one more request a stranger made: `onInterval`
  for a hidden resident, `input.clipboard`, `input.frontWindow` (with
  Finder's folder), `calendar.events` and `calendar.createEvent`,
  `delivery.speak` with a language and a rate, `delivery.notification`,
  `window.place`, `system.appearance`, an image port on a prompt, a
  `sensitive` output, a folder as a file value. The afternoon of 2026-09-17
  added, for a clipboard history the user asked for and then compared to
  Notes: `icon` on an action (the kit's row icon button instead of a
  labelled capsule), an `image` input a clipboard change fills, an image
  value through `delivery.clipboard`, and a row's image drawn as a
  thumbnail; the wide scroller it also showed was a rule DESIGN.md §8
  already had and the surface broke. A Shottr-like tool the same afternoon
  added `screen` (the display under the pointer at native pixels, asking
  nobody, so an interval resident may take it) and `drawnScreenshot` (an
  area the person drags, then draws on, cut to it), and made `drawnScreen`
  hand a gizmo native PNG rather than Ask's vision JPEG. On 2026-09-24 "it
  looks at my screen and shows me step by step where to click" was built as
  text in a panel, since nothing could point: a prompt may now return an
  `annotations` output (Gizmate tells the model the mark format) and
  `delivery.annotate` draws it over the screen the run's `screen` or
  `drawnScreen` input captured, Ask's own overlay. On 2026-10-07 "my
  screenshots in a grid, press one and draw on it in red" had no pen for a
  picture that already exists: `image.markup` shows the image input over
  the screen with the same red pen and saves the drawing beside the
  person's file as "<name> marked", never over it, and a press on a
  resident's card may now pass on the files that card's own record names.
  When a request fails, ask
  which enum case or port is missing before touching the guide; the guide
  only explains what the model can already do.
- **The agent has the person's access, Settings included.** Decided
  2026-09-16: "use that model", "switch the style", "add this about me",
  "add a snippet" are sentences the person says to their agent, so every
  value on every settings page is readable and writable over MCP through
  one inspect/apply pair (`settings_inspect` / `settings_apply`), revisioned
  like the workspace pair. Secrets are write-only: apply can set a key,
  inspect only says whether one is set. A setting the agent cannot reach is
  a request that fails for no reason the person can see.
- **A key the person gives a gizmo is the gizmo's, and nothing reads it
  back.** Decided 2026-09-17, when "build me something that posts this to
  Notion" had nowhere to put the token: state is plain JSON that
  `state_read` serves to every connected agent, and a manifest is what
  `gizmos_inspect` returns, so the whole class of "call this API for me" was
  unbuildable safely. A manifest now declares `secrets`, the environment
  variable names its python operations are handed; the value is stored per
  gizmo under `GizmoPlatform/Secrets/<digest of the id>`, set once through
  `gizmos_secret` and returned by no call, with `gizmos_inspect` saying only
  set or not set. Per gizmo rather than per name, so installing one never
  hands it the key another was given, and deleting one takes its keys with
  it; and keyed by the gizmo id rather than the package bytes its permission
  uses, because the person gave the key to the gizmo, not to a revision of
  it. This is not hiding the value from a connected agent, which runs as
  this user and can read `~/Library`; it keeps a token off the protocol
  surface so an agent does not trip over it and echo it into a transcript. A
  run whose declared secret has no value fails before the script starts and
  names the call that fixes it, since a script handed a missing key fails
  inside a third party's error message and the person reads that instead.
- **Driving another app is a capability, not a ban; UI scripting is the
  ban.** Decided 2026-09-17. "A script may not drive another application"
  read like a hole in the product, and it never was one: the reason is
  identity. `osascript` from a gizmo's python raises macOS's Automation
  prompt in the terminal's name, which no agent can answer, no headless
  preview can pass, and which outlives the run. The same event sent from the
  bundle the person installed raises Gizmate's own prompt, once, visibly,
  and the grant is Gizmate's afterwards. So it belongs behind the closed
  catalog, through `AppleEventBroker`, which is the one place Gizmate sends
  an Apple event for a gizmo. `app.activate` and `music.control` are the
  first two. What does not go in, and is refused rather than approximated,
  is UI scripting: clicking a menu item by title or sending keystrokes
  through System Events. A menu title is localised and moves between
  versions, so a wrong path does nothing at all rather than failing, which
  is the confidently-broken half-gizmo the catalog exists to refuse. Every
  capability built on the broker talks to an application's published
  scripting dictionary, where `play` and `player state` mean the same thing
  in every language and every version. That is also why Slack and Notion
  cannot be driven: they publish no dictionary, and a request needing one
  cannot be built yet rather than being built wrong.
- **Work too long to wait for is started and watched, and it still dies
  with the app.** Decided 2026-09-17. `gizmos_run` answered only once the run
  had finished and a script was capped at 900 seconds, so "download this and
  tell me when it's done" was not a gizmo: there was no way to start
  something and no way to ask after it. A python operation now declares
  `execution.config.background`, `gizmos_run` answers with its runID instead
  of waiting, `runs_inspect` reports status, liveness, progress and, on
  success, artifacts, `runs_cancel` stops it, and the timeout ceiling becomes
  a day, since the 900 seconds only ever existed because a foreground run
  blocks whoever asked. Progress is a file the script writes
  (`GIZMO_PROGRESS_FILE`), not a line on stdout, because stdout is the run's
  log. What did **not** change, and is said in the guide rather than left to
  be discovered: nothing survives Gizmate closing. A run still going then
  ends and the next launch marks it failed. Surviving that needs a launch
  agent this app does not install, which is a product decision nobody has
  asked for; until somebody does, a background gizmo the person should hear
  about declares an output with `delivery.notification` rather than assuming
  somebody is watching.
- **A resident is current on its own; nobody presses refresh.** Decided
  2026-09-23, when the Instagram and Notion gizmos a stranger's agent built
  each came with a refresh disc. The disc was the kit's, drawn for any app
  declaring `onMount` or `onRefresh`, and it asked the person to do the
  app's job. It is gone: an app runs `onMount` (else `onRefresh`) each time
  its panel opens, `onRefresh` every `refreshIntervalSeconds` while shown,
  and `onInterval` while placed if it must stay current hidden. The guide
  says never to add a refresh button or action either, since one in the
  gizmo's own views is the same mistake by another name.
- **An edge tab is its icon, nothing else.** Decided 2026-09-23: the
  `badge` a resident could bind to show a state value under its tab (a
  count, a temperature) is gone from the model, the kit and the guide, with
  the trigger that ran `onMount` at placement to fill it. The person read
  "15" under the Instagram tab as noise. A revision on disk that still binds
  it loads without it (`x-retired` in the schema, `retiredKeys` in the
  generated model), and `gizmos_stage` refuses a new one by name.
- **A new state version carries the old state forward.** Decided
  2026-09-23: a revision that bumped `state.version` was refused at every
  run with "requires a migration", and no host method could run one, so
  an agent's upgrade of the Instagram resident left it empty. Now the saved
  value is reshaped to the new default (same-kind keys kept, the rest
  defaulted, dropped keys gone) and the old snapshot is kept beside it as
  `<key>.v<N>.json`. An agent that wants a different mapping writes it with
  `state_update` after activating.
- **Three kinds of made thing, one model.** `ToolKind` is `prompt` (a system
  prompt over text), `native` (a parameterized macOS action from a closed
  catalog) and `python` (a PEP 723 script through `uv`). A fourth, `agent`,
  was removed on 2026-09-16 with the builder it needed. `ToolInput` says how
  a gizmo starts, `ToolOutput` says where the result goes, and `.surface` is
  the case where there is no run at all. New power is a case in these enums
  plus the places that enumerate them. It is almost never a new bespoke
  feature beside them.
- **Every limit is a product decision, and it is allowed to be one.** Lovable
  does not ask which database you want; it gives you Supabase, and that is why
  the making stays a conversation. Gizmate makes the same call in its own
  places: one Python runtime, one credential store, one sandboxed worker, a
  closed catalog of native actions, and two places a gizmo can live (the ring
  and the edges). Each of those is a choice taken away from the user on
  purpose. Adding a knob needs a reason better than "it is possible", and the
  bar is whether its absence is making somebody's request fail.
- **Breadth that produces a broken thing is worse than a refusal.** The native
  catalog is closed, so a `.native` gizmo needs no new permission and cannot run
  anything arbitrary. A generated Python tool is validated and test-run before
  it is offered. Half a gizmo delivered confidently costs more trust than "I
  cannot do that yet".
- **The measure is whether a stranger's request builds.** That is what
  `Scripts/stranger-eval.sh` is for, and why the standing rule below is that
  the suite must never be made to pass by teaching the guide a specific
  answer. Unit tests grade the protocol; only the eval grades the promise.

Everything Gizmate makes runs on this Mac, for the person who asked for it.
There is no hosting, no publishing, and no shared runtime, and none of that is
an oversight to be corrected.

Gizmate began as a language assistant, and that lineage is still visible in the
source: `TranslationMode`, `translationHistory`, the selection and reply flows.
Those are shipped gizmos now, not the product. Do not extend the app by adding a
sibling to them. Add a gizmo, or add a capability every gizmo can use.

## Project at a glance

- macOS menu bar app, Swift Package Manager, deployment target macOS 14.
- Bundle ID: `com.gizmate.app`. GitHub repo: `ChoiVadim/nugumi` (`origin`) — the repo name is load-bearing and stays, see "Two lines" below.
- GitHub CLI account for this repo: use `ChoiVadim`. If multiple accounts are configured locally, prefer `gh-vadim ...` or run `gh-use-vadim` before release/repo operations.
- Sources are split by subsystem into feature folders under `Sources/Gizmate/` (`App/`, `Selection/`, `Panels/`, `Ask/`, `Ring/`, `Dock/`, `Tools/`, `LLM/`, `Live/`, `Archive/`, `MainWindow/`, `MCP/`) — one subsystem per file. `App/GizmateApp.swift` holds the `@main` app delegate and lifecycle, while `App/GizmateApp+*.swift` owns domain extensions. SwiftPM discovers files recursively; adding a file needs no `Package.swift` change. `App/Bootstrap.swift` covers the Ollama setup wizard.
- `Dock/` is the screen-edge subsystem: `Dock/Surface/` renders a generated gizmo's rows, `Dock/FolderHub/` is the shipped folder shelf. `Tools/` is gizmo storage and execution.
- `MCP/` is the server external agents build through. Gizmate listens on `GizmatePaths.mcpSocket` (`~/Library/Application Support/Gizmate/mcp.sock`); the `gizmo` product (`Sources/GizmoCLI/`, Foundation only, shipped at `Contents/MacOS/gizmo`) is the stdio shim a harness spawns (`claude mcp add --scope user gizmate -- <gizmo> mcp`). Every connection is the shared session `mcp`, which may manage the library like Home. The tool catalog (`MCPToolCatalog`) is the wire face of `GizmoHostTools.handle` and nothing else: `MCPToolCatalogTests` fails when either side gains a method the other lacks, so a new host method needs a catalog entry in the same change. Spec: `docs/superpowers/specs/2026-09-16-gizmate-mcp-server-design.md`.
- Distribution: ad-hoc signed `.app` + universal DMG packaged via `Scripts/build-app-bundle.sh`. In-app updates via Sparkle 2.9.1.
- Renamed twice: "Yaku" → "Nugumi" at v0.6.0, then "Nugumi" → "Gizmate". Neither rename auto-migrated: Yaku 0.5.0 installs had to download the new bundle by hand, and Gizmate went further and took a new bundle ID, so it installs _beside_ an existing Nugumi rather than updating it. Nugumi 0.17.0 is the legacy line's last release and it stays reachable at its own feed forever. See "Two lines, and the split between them" below before touching any identity string.

## Two kinds of tool, three places

A different axis from the three `ToolKind` cases above. That one is how a gizmo
is made; this one is how it behaves once it exists, and the two do not line up:
a Python gizmo can summon or reside.

Gizmate used to have one kind of tool: something you **summon**. Select text,
invoke it, get an answer, done. The ring was the app, and `case .home:
RingSection()` said so literally.

There is now a second kind: something that **resides**. It sits on a screen edge
showing what it has, and you look at it or drag things out of it. The Notes
list, the built-in folder hub, and any gizmo whose result is `.surface` are all
of this kind. Nothing about them is a run.

The sidebar has one place per question a person actually has, and one door:

| Section      | The question it answers                     |
| ------------ | ------------------------------------------- |
| **Home**     | The one line to give your agent             |
| **Ring**     | What is under my cursor                     |
| **Edges**    | What is on my screen borders                |
| **Settings** | How is Gizmate set up, and what has it done |

Settings is not a place: pressing it swaps the sidebar for every settings page
(General, Models, Providers, Shortcuts; Style, Languages, About you,
Dictionary, Snippets; Insights, Help), each its own row and its own page, with
a Back button where the brand mark was. There are no tabs inside a page. The
Notes page that used to sit beside Ring and Edges is gone: the notes list is a
resident tool on an edge, and it manages its own tags there. The Home row is
`MainWindowSection.home` and `HomeSection` in code — the raw value is kept
stable on purpose (see below).

Rules that fall out of this, all of them paid for:

- **An edge owns its contents, not the other way round.** `DockStore` models an
  edge as an ordered list; `EdgesSection` is the one screen that writes to it.
  Placement used to be a property of each tool, edited from three different
  editors, which is why tab order was "the order they were docked" — there was
  nowhere to decide it. The editors now carry a read-only pointer that reads
  back through `bridge.dock.edge(of:)`, so a pointer cannot drift from the store.
- **One tool never configures itself in the main window.** Which folders the
  file hub shows belongs in the hub's own panel, beside the folders. A settings
  card whose whole content is "go to Edges" is a signpost, not a setting —
  both such cards existed and both were deleted.
- **Home is one line, not a form.** It shows `Run ~/.local/bin/gizmo setup`,
  a Copy button and one status line, and nothing else: the line names no
  machine because the app keeps that link pointing at its own shim
  (`MCPShimLink`), and `gizmo setup` prints the registration for every client
  it knows plus where the workflow is. A new harness is a line in that text,
  not a screen; a word on Home is a word somebody has to read before pasting.
  The rail used to carry a `+` for a builder chat; there is no builder to
  open, so there is no `+`.
- **Nothing may live nowhere without saying so.** A tool is usable only if it
  has a ring slot or an edge. Creating one no longer requires picking a slot
  first, so "created" and "reachable" became independent; `HomeSection` states
  a tool's home on its tile, including "Nowhere", and counts them once at the
  group heading ("9 of 11 live nowhere") rather than nine times down a column.
  See DESIGN.md §16 for why that screen is a grid of tiles rather than a list.
- **A shipped gizmo is a seeded gizmo, not a feature.** `DefaultTools.seed`
  installs the bundled tools (Mac Usage, from `Resources/MacUsage.py`) into
  the ordinary `ToolsStore` once per install — stable UUID, pre-approved
  (code that ships inside the app carries the app's own consent), docked so
  it is not born Nowhere — and nothing special-cases them afterwards: the
  user edits, moves, or deletes them like any built gizmo, and a deleted one
  is never re-seeded. Editing the bundled script only changes _fresh_
  installs, on purpose: an existing install's copy belongs to the user.
  `GizmoExamples` seeds the V2 packages in `Resources/Gizmos/` the same way,
  approving what each requests as it seeds. Since 2026-09-17 they are Explain,
  Image Batch, Capture & Extract, the Clipboard history and the four Shots
  (Vadim's own builds over MCP, shipped with his arrangement as the default:
  `RingLayout.default`, `RingFolder.shots`, `DefaultTools.defaultEdges`).
  Reading Inbox left that day; a bundled package a build no longer ships is
  retired at launch (`retireUnshippedBundledGizmos`), placements and all.
- **The workspace hears every edit, whoever made it.** The Ring and Edges
  pages write the legacy stores; since 2026-09-17 each such edit is captured
  into the workspace as a revision (`captureGizmoWorkspaceFromLegacyStores`),
  because a ring arranged in the Ring page reverted at the next launch while
  the agent read the old one. A store edit that does not reach the workspace
  is a bug, not a cache.
- **Every "what can be placed" set needs a parity test.** They live beside
  the thing they hold together rather than in one file: `EdgeKitParityTests`
  diffs `GizmoComponentCatalog.components` against `KitComponent.allCases`,
  `MCPToolCatalogTests` diffs the wire catalog against the methods
  `GizmoHostTools.handle` dispatches, `DockPlacementParityTests` covers the
  edges, and `GizmoLifecycleParityTests` (core) diffs the schema's lifecycle
  keys against `GizmoLifecycleV2.triggers`. The one that used to be named
  here, `ToolProtocolEnumParityTests`, went with the V1 builder in `12c9dfa`.
  This defect class — a thing reaching every layer and missing the one UI
  control that made it reachable — shipped three times in three days before
  they were written. Build them from live sets typed out independently on
  both sides, and assert inside the test that its own fixture discriminates.
- **Removing a case whose raw value is on disk is a migration, and it needs
  a test that loads the old value.** The `agent` kind left on 2026-09-16
  with no such test, and every install that held one found out its own way
  (tester1 F39, N4, N5): a package whose manifest named the removed runtime
  vanished from `gizmos_list` while its ring slot stayed, a migrated legacy
  tool of that kind ran as a prompt and failed a minute later with the wrong
  message, and a retained revision answered `gizmos_restore` with a decode
  trace. No parity test can catch a removal; `GizmoUnavailablePackageTests`
  is the shape that does. The decision, taken once for every place a gizmo
  shows: such a gizmo is unavailable, never gone. `GizmoPackageStore` keeps
  a `GizmoUnavailablePackage` with the reason, the list and inspect say it,
  run, open and restore refuse with it, the ring slot and the edge tab show
  it, and `gizmos_delete` is the one call that acts on it.

Nothing persists the sidebar selection today — `MainWindowSection` is held
only in `GizmateSettingsBridge.navigation`, an in-memory `@Published`
`MainWindowNavigationState` that starts every launch at `.home`. The two
memories beside it (`lastPrimarySection`, where Back returns to;
`lastSettingsPage`, where the Settings row lands) are equally in-memory. A
rename is currently free. Raw values are still cheap to keep stable, though:
if launch-to-launch restoration is ever added, keeping them stable now is
what makes that a no-op instead of a migration.

## Two lines, and the split between them

This section used to argue the opposite, and the reversal is the point. It said
the bundle ID must stay `com.nugumi.app` forever because TCC grants and settings
key off it. That was right while there was one line of the app. It stopped being
right the moment the ask was "let beta users try Gizmate without losing the
Nugumi they already have" — the very fact that macOS keys everything off the
bundle ID is what makes a _different_ one the only way to install beside rather
than on top of.

So there are two, and they never see each other:

| Line            | Bundle ID         | Feed                  | Tags             | State                                |
| --------------- | ----------------- | --------------------- | ---------------- | ------------------------------------ |
| Nugumi (legacy) | `com.nugumi.app`  | `appcast.xml`         | `vX.Y.Z`         | Frozen at 0.17.0. Never append to it |
| Gizmate         | `com.gizmate.app` | `appcast-gizmate.xml` | `gizmate-vX.Y.Z` | Every release from now on goes here  |

Gizmate counts from 0.1.0, which is why the tags carry a prefix. `v0.2.0` through
`v0.17.0` already exist and still serve DMGs people can download, so an unprefixed
Gizmate 0.2.0 would collide with Yaku's on the very next release and forcing it
would destroy a live download. `Scripts/release.sh` builds the tag; do not hand-tag.

`appcast.xml` is append-only history: its 63 existing `<enclosure>` URLs point at
DMGs that really exist on GitHub under those exact names. Never bulk-edit it, and
never add to it — an item there is an update pushed at people who never asked for
a beta. `Scripts/release.sh` writes `appcast-gizmate.xml` and only that.

The feed is named in exactly one place, `SUFeedURL` in `Resources/Info.plist`.
`GizmateApp+Updates.swift` used to also hardcode it in `feedURLString`, which
silently beats the plist — the trap being that changing the plist alone moves
nothing. Keep the conformance empty.

What the split costs, all of it accepted on purpose:

- Beta users re-grant Accessibility / Screen Recording / Microphone. A new bundle
  ID is a new app to TCC and there is no way around it. Onboarding already asks.
- Settings start empty: the UserDefaults domain _is_ the bundle ID. Nothing
  migrates them, deliberately — a beta of a renamed app should exercise the
  first-run path, and the defaults keys got renamed to `com.gizmate.app.*` for
  free precisely because there is no data behind the old ones.
- API keys, OAuth tokens and gizmos _are_ carried over: `GizmatePaths.seed` copies
  everything from `~/Library/Application Support/Nugumi` into `.../Gizmate` once,
  on first launch, skipping the regenerable heavies (`python/`, `cache/`, `bin/`,
  the two run-scratch dirs). A copy, never a move — the Nugumi on their Mac has
  to keep working. Checked by `SupportDirectorySeedTests`.
- Both apps can run at once, and both claim the same global shortcuts. Say so in
  the beta notes; do not try to solve it in code.

Still `nugumi` on purpose, and each for its own reason:

| Stays `nugumi`                         | Where                                                             | Why                                                                                             |
| -------------------------------------- | ----------------------------------------------------------------- | ----------------------------------------------------------------------------------------------- |
| `ChoiVadim/nugumi` repo URLs           | `Info.plist`, `Scripts/release.sh`, README badges                 | Renaming the repo 404s all 63 enclosure URLs. Every installed Nugumi loses updates permanently  |
| `SUPublicEDKey`                        | `Resources/Info.plist`                                            | Both lines are signed by the same private key. Rotating strands whoever hasn't taken the update |
| `~/Library/Application Support/Nugumi` | `App/GizmatePaths.swift`                                          | Read once, by `seed`. It is the legacy install's directory, not ours                            |
| `nugumi-tool-agent`                    | `ToolAgent/package.json`, `Scripts/prepare-tool-agent-runtime.sh` | Internal pnpm workspace name. Renaming means regenerating the lockfile for zero user benefit    |
| `/nugumi/` CloudFront paths            | `App/Onboarding/OnboardingSupport.swift`                          | Real hosted onboarding videos. Renaming the path 404s them                                      |

## Cutting a release

The release flow is fully scripted. Do **not** run individual steps manually unless debugging.

```sh
# One-shot — bumps Info.plist, builds, signs, updates appcast, renames dmg.
# UNIVERSAL=0 is currently mandatory, not optional: build-app-bundle.sh refuses a
# universal build until an x86_64 tool-worker runtime is proven, so the plain
# command below can only fail. It also means the DMG is arm64-only and an Intel
# beta user cannot run it. Say so in the release notes until that gate is lifted.
# It also needs uv 0.11.26 exactly on PATH: prepare-tool-worker-runtime.sh refuses
# any other version, and it runs after the release compile, so a drifted uv is
# found minutes in. Check `uv --version` before starting.
export SPARKLE_BIN="$PWD/.build/artifacts/sparkle/Sparkle/bin"
UNIVERSAL=0 bash Scripts/release.sh 0.2.0

# Then commit + tag + GitHub Release. Tag must be gizmate-vX.Y.Z (the appcast item's
# enclosure URL is built as github.com/ChoiVadim/nugumi/releases/download/gizmate-vX.Y.Z/Gizmate-X.Y.Z.dmg).
# Betas go up as pre-releases (`--prerelease`) so /releases/latest keeps resolving
# to the frozen Nugumi 0.17.0 that the README badge points at.
git add Resources/Info.plist appcast-gizmate.xml
git commit -m "Release Gizmate 0.2.0"
git tag gizmate-v0.2.0 && git push origin main --tags
gh release create gizmate-v0.2.0 dist/Gizmate-0.2.0.dmg --prerelease --title "Gizmate 0.2.0" --notes "Release notes here"
```

What `Scripts/release.sh` does, in order:

1. Bumps `CFBundleShortVersionString` to the supplied version and increments `CFBundleVersion`.
2. Runs `Scripts/build-app-bundle.sh` to produce `dist/Gizmate.app` and `dist/Gizmate.dmg` (arm64-only while `UNIVERSAL=0` is mandatory, ad-hoc signed, Sparkle.framework bundled and signed).
3. Signs the DMG via Sparkle's `sign_update` (uses the EdDSA private key in macOS Keychain).
4. Appends an `<item>` to `appcast-gizmate.xml` with `sparkle:edSignature`, length, version metadata.
5. Renames `dist/Gizmate.dmg` → `dist/Gizmate-<version>.dmg` so the URL in the appcast matches the GitHub Release asset name.

Step 1 goes through `PlistBuddy`, which rewrites `Resources/Info.plist` whole: it
strips every XML comment and re-sorts the keys. So do not explain anything in that
file expecting it to survive. The reasoning for the bundle ID, the feed URL and the
version reset lives here instead, which is why "Two lines" above is as long as it is.

After the GitHub Release is published, all installed copies of Gizmate will see the new version on their next daily Sparkle check (or immediately when the user clicks "Check for Updates...").

## Sparkle keys

- Public key is committed to `Resources/Info.plist` as `SUPublicEDKey`. **Never** rotate this casually — every shipped build (Gizmate, Nugumi, and prior Yaku) has it baked in, and all updates must be signed with the matching private key.
- Private key lives in the maintainer's macOS Keychain (item name `https://sparkle-project.org`). It is **never** committed.
- If the private key is ever lost or compromised: generate a new pair (`./.build/artifacts/sparkle/Sparkle/bin/generate_keys`), update `SUPublicEDKey`, ship a new release manually (existing installs that haven't taken the rotation update will be stuck on the old key).

## Build script invariants

- `Scripts/build-app-bundle.sh` must remain idempotent. Running it twice should produce a clean `dist/Gizmate.app`.
- The script signs Sparkle's inner XPC services and helpers individually (Downloader.xpc, Installer.xpc, Autoupdate, Updater.app) before signing the framework wrapper, then signs the app bundle with `--options runtime`. Hardened runtime is **required** by Sparkle 2.x.
- The Sparkle framework must come from the universal `Sparkle.xcframework/macos-arm64_x86_64` slice. The script falls back to a generic `find` only if the universal slice is missing (e.g. host-arch only build).
- Designated requirement is pinned to `identifier "com.nugumi.app"` so accessibility/screen-recording permissions persist across rebuilds.

## Distribution signing modes

The build script picks the signing identity from `DEVELOPER_ID` env var. Three modes:

| Mode                     | Env vars                            | Outcome for end user                                                                                        |
| ------------------------ | ----------------------------------- | ----------------------------------------------------------------------------------------------------------- |
| Ad-hoc (default)         | none                                | "unidentified developer" warning; right-click → Open required.                                              |
| Developer ID, no notary  | `DEVELOPER_ID`                      | Trusted by Gatekeeper but Apple notary check still pings online; first launch triggers a "verifying…" wait. |
| Developer ID + notarized | `DEVELOPER_ID` + `NOTARIZE_PROFILE` | Stapled ticket. Friend mounts DMG → drags to Applications → launches. Zero prompts, zero terminal.          |

### One-time setup for full notarization

1. Apple Developer Program enrollment ($99/yr): <https://developer.apple.com/programs/enroll/>.
2. Create a **Developer ID Application** certificate in Keychain Access (Xcode → Settings → Accounts → Manage Certificates). Note the full identity name, e.g. `Developer ID Application: Vadim Choi (XXXXXXXXXX)`.
3. Generate an app-specific password at <https://account.apple.com> → Sign-In and Security → App-Specific Passwords.
4. Store credentials in keychain so notarytool can read them non-interactively:
   ```sh
   xcrun notarytool store-credentials nugumi-notarize \
       --apple-id "tsoivadim97@gmail.com" \
       --team-id "XXXXXXXXXX" \
       --password "abcd-efgh-ijkl-mnop"
   ```
5. Save the env vars somewhere (a `.envrc`, shell rc file, or wrapper script — never committed):
   ```sh
   export DEVELOPER_ID='Developer ID Application: Vadim Choi (XXXXXXXXXX)'
   export NOTARIZE_PROFILE='nugumi-notarize'
   ```

### Per-release with full distribution

```sh
export SPARKLE_BIN="$PWD/.build/artifacts/sparkle/Sparkle/bin"
export DEVELOPER_ID='Developer ID Application: Vadim Choi (XXXXXXXXXX)'
export NOTARIZE_PROFILE='nugumi-notarize'
UNIVERSAL=0 bash Scripts/release.sh 0.2.0
git add Resources/Info.plist appcast-gizmate.xml
git commit -m "Release Gizmate 0.2.0"
git tag gizmate-v0.2.0 && git push origin main --tags
gh release create gizmate-v0.2.0 dist/Gizmate-0.2.0.dmg --prerelease --title "Gizmate 0.2.0" --notes "..."
```

Notarization adds 2–5 minutes per release; `xcrun notarytool submit --wait` blocks until Apple finishes. The DMG is sent twice (once for the bundled `.app`, once for the DMG container itself) so Gatekeeper can verify offline at every stage.

### Sharing the build with users

Just send the GitHub Release URL: `https://github.com/ChoiVadim/nugumi/releases/latest`. Users click "Gizmate-X.Y.Z.dmg", mount, drag to Applications. Repeat for the link itself if convenient. After install, the in-app updater takes over.

## Source layout rules

- One subsystem per file, sorted into the feature folders listed above. New code goes into the file that owns its subsystem (or a new file in the right folder — target under ~400 lines; name extensions `Type+Feature.swift`). `App/GizmateApp.swift` owns the `@main` app delegate and lifecycle; domain behavior belongs in the matching `App/GizmateApp+*.swift` file. When extracting or moving code, do it as pure code motion — no behavior change, `swift build` green after every move — and promote `private` → `internal` only when a use crosses files. Never create a file named `main.swift`.
- `TranslationMode` declares per-mode metadata (`resultLabel`, `loadingPlaceholder`, `systemPrompt`). New modes go through this enum, not via callsite branching.
- `OllamaModelOption.all` is the source of truth for which models the menu offers. Update it when adding model variants — do not hardcode model IDs in `OllamaClient` or `OllamaBootstrap`.
- The floating button uses a single `NSButton` whose `title` and `image` swap based on `TranslationMode`. Don't reintroduce overlapping `NSTextField` / `NSImageView` views — they break centering.
- For permissions (Accessibility, Screen Recording), prefer requesting at startup in `applicationDidFinishLaunching`. Don't add silent failure paths.

## App icon

`Resources/AppIcon.icns` is generated from `Scripts/generate-icon.swift`. Regenerate after editing the renderer:

```sh
swift Scripts/generate-icon.swift Resources/AppIcon.icns
```

The README header logo at `docs/screenshots/logo.png` is extracted from the `.icns` (256×256@2x slice). After regenerating the icon, re-extract:

```sh
iconutil --convert iconset Resources/AppIcon.icns -o /tmp/AppIcon.iconset
cp /tmp/AppIcon.iconset/icon_256x256@2x.png docs/screenshots/logo.png
```

## Local development

```sh
swift run Gizmate                  # debug build, no .app bundle, Sparkle inert.
bash Scripts/build-app-bundle.sh  # full universal release bundle + DMG.
```

In `swift run` mode Sparkle is fully inert: `updaterController` is `nil` and the "Check for Updates..." menu item is hidden. Sparkle requires a real `.app` bundle (Frameworks/Sparkle.framework + hardened runtime + Info.plist), so end-to-end update testing must use `bash Scripts/build-app-bundle.sh` and run `dist/Gizmate.app`.

## Tool generation: the validation set

Unit tests grade the protocol. They cannot tell you whether a stranger's agent,
knowing Gizmate only through the MCP server, builds what a person asked for.
The stranger eval can, and a change to the model, a host method, a diagnostic
or the guide is not done until it has run.

```sh
Scripts/stranger-eval.sh                 # every case, through claude -p
Scripts/stranger-eval.sh calendar        # only cases whose id or request contains "calendar"
Scripts/stranger-eval.sh eval.stopwatch eval.fix-spelling   # cases matching any of the words
HARNESS=codex Scripts/stranger-eval.sh   # through codex exec instead
```

It needs a running Gizmate and the `gizmo` shim from `swift build`, and says so
and exits 2 without either, or when Gizmate is running but answers nothing (an
alert left open on the Mac holds the main queue, and every MCP call with it).
`MODEL` picks the harness's model, `TIMEOUT_SECONDS` the wall clock per case
(900), `GIZMO` another shim, which is how a worktree without a build runs it.

`Scripts/stranger-eval/cases.json` holds the requests, `eval.<slug>`, worded the
way a person types them (tester1's rounds 5, 6, 8, 10, 12 and 15), and what
"built" means for each: the experience, and the runtime, acquisition, delivery,
capability, lifecycle, model slot, component or sensitive output the
request implies, and the ring or the edge it names.
Its `built` key documents that vocabulary. A run builds each case under its own
id, `eval.<slug>.<run id>`: a deleted gizmo keeps its revisions and stays
listed, and a second run under the same id met the first one's tombstone. Each
case is one harness run in an
empty directory with only the gizmate server attached and a fixed system prompt
(`SYSTEM_PROMPT` in `eval.py`: act as the person's agent, learn Gizmate only
from the server, build end to end, end with `BUILT <id> ON <place>` or `COULD
NOT BUILD: <reason>`). Then the script reads `gizmos_inspect`,
`workspace_inspect` and, for a Settings request, `settings_inspect` itself. The
harness's reply is kept beside the verdict and never graded.

A case ends built, built but shape differs, could not build, timed out, harness
error (a usage limit or a crash, not a finding), not checked (the server
stopped answering) or skipped. A case is skipped, and no harness runs, when
every capability (or every acquisition, or every delivery) its shape names is
unavailable on this copy, as `capabilities_list` reports; that grades the copy,
not the model. A case whose `skip` names a reason is never run: the Wi-Fi name
is out of the catalog on purpose, and no copy serves it. A case built only on
`window.place` or `system.appearance` is skipped while the screen is locked,
read as the case comes up: both refuse then, so no preview can pass and nothing
can be activated, and that grades the lock. `python3 -m unittest discover -s
Scripts/stranger-eval` tests those skips with the lock stubbed. One
line per case goes to stdout; the exit is 0 only when every case that ran is
built. `.build/stranger-eval/report.json` holds each verdict with
every difference, what the server held (`observed`), the harness's claim, every
MCP call it made and which failed, and the path of its full transcript under
`.build/stranger-eval/<id>/`. Read the transcript, not just the line: "it
failed" is not a finding. A request the model cannot hold (the calendar before
`calendar.events`) is a different finding from a diagnostic that sent the agent
the wrong way, and only the calls tell them apart.

It runs on the person's real library and leaves it as it found it. Settings a
case changed are set back before the next case, since a switched Fast model
decides whether the next image request can be built at all. Every `eval.*`
gizmo is deleted with its placement before and after the run, empty `eval-`
folders go, and whatever of the person's a harness took off the ring or an edge
goes back where it was once that place is free. It prints how many it deleted
and names anything it could not put back. A run killed outright (out of memory,
a closed terminal) leaves `.build/stranger-eval/baseline.json`, and the next run
finishes that cleanup first. A case whose harness lost the socket (another pane
restarted Gizmate) runs once more, since a restart grades nobody.

`eval.next-events`, `eval.selection-event`, `eval.what-to-do-today`,
`eval.remind-me-selection` and `eval.whose-number` need the packaged app:
macOS serves Calendar, Reminders and Contacts only to a bundle carrying the
usage description, so under `swift run Gizmate` the server lists
`calendar.events`, `calendar.createEvent`, `reminders.list`,
`reminders.create` and `contacts.search` as unavailable and all five cases
are skipped. On the packaged app the second writes a real event and the
fourth a real reminder.

A case's shape says what the request implies, never how to build it: "on my
clipboard" is a delivery, "every minute" an interval, "the file I selected in
Finder" an acquisition. A shape that picks an implementation the request does
not settle grades whoever wrote cases.json. When a case fails, ask which enum
case, port or capability is missing before touching any prose (see "A
stranger's failed request grows the model").

**The suite must never be made to pass by teaching the guide a specific
answer.** Not in the `initialize` instructions, the authoring guide, a tool
description or the eval's own system prompt. A recipe proves the prompt can
hold a recipe, not that the agent can build tools; the next request a person
invents fails exactly as before. Fix the generic machinery (the model, the
capabilities, the diagnostics, the validation contract) and let the agent find
the answer.

## Restart the app after changes (use `swift run Gizmate`)

After any code change the user wants to see, restart the app — otherwise the user is looking at stale UI. **For testing, use `swift run Gizmate`, not a full bundle rebuild.** Kill the previous instance first and relaunch:

```sh
# `-x` matches the process name exactly. `pkill -f 'Gizmate'` matches whole
# command lines — including this one's own shell — so it kills the shell
# before `swift run` ever starts, and the launch dies with exit 143.
pkill -x Gizmate ; swift run Gizmate   # quick debug run — this is the default test step
```

- `swift run Gizmate` builds only the app product. The `gizmo` MCP shim beside it needs one `swift build` first, or Settings › Coding agents reports it missing.
- `swift run Gizmate` is the fast dev loop for UI/behavior iteration (a debug build, Sparkle inert). Do NOT run `bash Scripts/build-app-bundle.sh` just to see a change — that full universal signed bundle is only for release, Sparkle/update testing, or when a feature needs TCC permissions correctly attributed to `com.nugumi.app` rather than the shell (the "TCC launch trap").
- Run it in the background so it doesn't block, and re-run (kill + `swift run`) after each subsequent change.

## Test through a real agent: the `cmux` skill

Gizmate is an MCP server, so the only test that grades the product is an
agent building through it. Every Claude session on this Mac is a pane in
cmux, and `.claude/skills/cmux/SKILL.md` is the standing recipe: open a pane
to the right of this one, start `claude-2025` / `claude-2026` / `claude-2027`
(three accounts; move to the next when one hits its limit) or `codex` in it
with the `gizmo` shim attached, type a request, read the screen, close the
pane. Rebuild, restart the app, repeat. Invoke the skill before touching cmux
instead of reading `cmux --help`: the layout rule (this pane stays leftmost,
the user's spare panes are reused and never closed), the alias trap (they exist only in the
pane's zsh) and the `--mcp-config` quoting are all in it.

## Panes and roles: main orchestrates

The cmux workspace for this repo has five named panes, and the names are
jobs: `main`, `dev1`, `dev2`, `tester1`, `tester2`. The session in `main`
dispatches and watches; it does not take a task itself. A `main` that is
building something is a `main` nobody can reach, and the point of the layout
is that there is always someone to hand the next thing to.

- **main** reads every pane, hands out work as a task file plus one line
  ("Read <path> and do it. You are tester1."), routes a tester's finding to
  a free dev, restarts the app whenever `main` is clean and ahead of the
  running build (standing authorization, 2026-09-16), decides the product
  questions testers raise and records each decision in this file the same
  hour, keeps `docs/` current, and deletes merged branches. When every pane
  is busy it waits; it does not start the task in `main`. The goal every
  decision serves: a person says what they want to Claude Code or any other
  agent and gets a working productivity tool on the ring or an edge, on the
  interface and runtime that already exist, without spending time on any
  of it.
- **dev1 / dev2** implement. One of them may work on `main` in this worktree.
  The second, and anyone touching files the first is in, works in a worktree:
  `git worktree add .worktrees/<task> -b <task>`.
- **tester1 / tester2** exercise the product through the MCP server, as a
  stranger's agent would, and write findings to
  `docs/qa/reports/<date>-<pane>.md`. They never edit `Sources/`. A defect is
  a report, not a fix; the fix is a dev's task. A test that needs real clicks
  or eyes (an edge tab, a ring press, a screenshot of what appeared) goes to
  a Codex session: it has computer use and Claude Code does not.
- **A pane's context is a resource main manages.** Tasks reach a pane as a
  file plus a one-line pointer, so nothing worth keeping lives in the
  session. Main sends `/clear` before a task that does not continue the
  previous one, and whenever the status line's `ctx` bar is past about
  70%. A full session stops silently; dev1 did, with a task queued.
- **A locked screen stays dark.** Posted pointer events (computer use,
  `cliclick`, `CGEvent`) count as user activity and wake the display; the
  user locked it once and found it lit. While the screen is locked nobody
  moves the pointer, clicks or screenshots. Main tells the panes when the
  user is back; until then testers work over MCP only and devs verify with
  tests and `read-screen`.
- **The app is shared.** A dev that restarts Gizmate says so in its reply;
  the testers' MCP sessions lose the socket and reconnect with `/mcp`. Main
  does not count that as a finding.

History has to stay something you can roll back to at any commit, so:

- One task, one commit, on `main`, with an imperative subject that names the
  change. No "wip", no "fixes", no half-built state.
- A worktree branch lands by `git rebase main` inside the worktree, then
  `git merge --ff-only <task>` on `main`, then `git worktree remove
.worktrees/<task>` and `git branch -d <task>`, in that order and in the same
  sitting. No merge commits: a merge commit is two histories to read when
  rolling back. A branch left behind is a worktree someone finds a month
  later with a diff nobody remembers.
- A merged branch is deleted the day it merges. `git branch --merged main`
  should print `main` and the Conductor worktree's branch
  (`conductor-local-settings`, the user's own tool) and nothing else.

## Commit when a task is done

Finishing a task means committing it. No need to ask — this file is the standing
authorization. Push and open PRs only when asked.

```sh
git add <the files you touched> && git commit -m "Short imperative summary"
```

- **Stage by path, never `git add -A` / `git add .`.** The user edits this same
  worktree while you work, so it routinely holds unrelated user WIP. Check
  `git status` before staging; sweeping that WIP into your commit buries it under
  a message that doesn't describe it.
- Run `git diff --cached --stat` before committing. The index may already hold
  work the user staged; unstage it (`git restore --staged <path>`), commit, then
  re-stage it so their index comes back exactly as it was.
- When one file mixes your edit with user WIP, stage only your hunks — pipe
  `git diff -- <file>` through `awk '/^@@/{c++; if(c==2) exit} {print}'` (or an
  equivalent slice) into `git apply --cached`. `git add -p` is interactive and
  unavailable here.
- A build broken by that user WIP is not a reason to skip the commit — commit
  your files and say the build is red for an unrelated reason.
- Broken build from _your_ change: fix it first. Don't commit known-broken work.
- One task, one commit. Split only when a task really did two unrelated things.
