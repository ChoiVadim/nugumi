# Lessons

- Leave a small 8pt gap between the menu bar/notch and the top edge surface; preserve the content height when adding this external spacing.

- Do not use computer-use Accessibility actions to validate Gizmate's global event tap, Carbon hotkeys, or edge hover monitor. Those actions move a virtual cursor and can change app state without entering the session event stream, so a missing ring/tab is **not observable with computer use**, not a product failure. Post real session-stream input from the shell (`cliclick` for drags/moves/clicks; a CGHID event for unsupported middle-button or key-code events) and reserve computer use or screen capture for observation.

- Before judging Gizmate ring or edge input as unreachable, inspect every display for an app-modal consent card. A modal `Allow <gizmo>?` window can consume all mouse events while leaving the ring and edge surfaces visually absent; record its time, click Allow when the test brief permits it, then repeat the interaction after the modal closes.

- Keep Home agent controls separate from gizmo execution defaults. Settings > Models owns Fast/Standard/Deep defaults for tools; Home chat owns its model, reasoning, permissions, confirmation, commands, and usage as conversation state, so changing one cannot silently retune the other.

- During an agent run, the composer send disc owns cancellation: replace its arrow with a stop square instead of adding a detached `Stop` button above the composer. Keep real runtime activity visible in a compact disclosure so an apparently quiet transcript does not look dead and the user can inspect the full observable work log.

- A unified tool protocol must not replace established built-in presentation. Keep execution and artifacts shared underneath, then deliver Explain, Reply, Capture, and Summarize through the existing compact `TranslationPanelController`; reserve the full `GizmoSurfaceView` for tools whose manifest actually defines that surface.
- Any tool that reads macOS selection must snapshot it before Gizmate shows a key window. A unified runner that opens progress UI first changes the AX/clipboard target to Gizmate, so the run records empty inputs even though text was visibly selected in the source app.
- Treat section-switch reports as lifecycle and observability bugs even when the child PID survives. Agent sessions must be owned outside transient SwiftUI views, and the UI must preserve transcript plus show a compact background status and explicit abnormal exit so users can distinguish continued work from a dead sidecar.
- A Codex-like transcript requires enforcement in the event pipeline, not prompt wording alone. Buffer assistant text and publish only final response messages; keep reasoning, pre-tool narration, and routine tool events out of the visible conversation.
- Agent clarification contracts must encode choices at the protocol boundary. If the product promises option-only questions, require 2–4 options in the tool schema and reuse one choice UI everywhere instead of accepting strings and compensating with free-text fields.

- After merging a feature worktree, rebuild every ignored runtime and `.app` from the destination checkout before telling the user to launch it. Git only transfers tracked source; a working preview in another worktree does not prove `main` has current Node/Python runtimes or a current packaged binary. Run the packaging guard and one real AgentCore request from the rebuilt `dist/Gizmate.app`.
- When building onboarding or setup UI, include a repeatable entry point before calling it done. A permission window that only appears on first-run is hard to QA and prevents users from reviewing instructions later.
- Keep first-run setup mode separate from manual review mode. If a setup window can be reopened after everything is complete, its primary CTA must have an explicit complete-state action like closing the window instead of recomputing the setup path.
- Status indicators in onboarding cards must not look like clickable buttons. Use quiet labels or icons for states like done/later; reserve filled capsules for real actions only.
- Permission setup is not enough for onboarding. New users also need a short product tour that explains the core actions, the exact clicks or shortcuts, and shows the same feature media used on the landing page.
- In feature onboarding, teach the primary gesture first. For Gizmate translate/rewrite, left-click and right-click are more important than keyboard shortcuts; shortcuts should be secondary fallback copy.
- In-app UI must load brand assets (logo/icon) from `Bundle.module` resources, not `NSApp.applicationIconImage`. The latter is the generic placeholder under `swift run` (no bundled icon), so the icon looks broken during development. Put a `logo.png` in `Sources/Gizmate/Resources` and load it via `Bundle.module.url(forResource:withExtension:)` so it renders identically in dev and in the packaged `.app`.
- When laying out a fixed-width sidebar header with a wide pixel font (Pixelify) plus a trailing badge, give the badge `.fixedSize()` and size the wordmark to the available width — `minimumScaleFactor` truncates the wordmark to "…" and a too-wide wordmark clips the badge off the column edge.
- For a "liquid glass + solid panel" window look, use a transparent `NSWindow` (`isOpaque=false`, `backgroundColor=.clear`, `appearance=.darkAqua`) with an `NSVisualEffectView` (`.hudWindow`, `.behindWindow`) as `contentView` hosting the SwiftUI view, and lay out content with a custom `HStack` — not `NavigationSplitView`, which imposes its own column backgrounds you can't fully clear. Clear SwiftUI areas show the glass; an opaque near-black `Color` makes the solid container.
- `AXIsProcessTrustedWithOptions(prompt:true)` is a permanent silent no-op once the app is already in the Accessibility list. Our launch-time `requestAccessibilityPermissionIfNeeded()` registers the row via `prompt:false`, so any later point-of-use `prompt:true` will NEVER show macOS's native dialog. For an at-use Accessibility request, open the pane directly (`x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`) — that's the only reliably-visible UI.
- macOS's TCC "Quit & Reopen" (shown when you toggle Screen Recording for a running app) does NOT reliably relaunch `LSUIElement` agent apps — it quits but doesn't reopen; duplicate registered copies of the bundle id make it worse. Don't depend on it. Relaunch from inside the app: detach `sh -c 'sleep 1; open "<Bundle.main.bundlePath>"'` then `NSApp.terminate`, gated on `isRunningFromAppBundle`.
- Selection-to-result has TWO independent entry points and a point-of-use permission fix must cover BOTH: (1) the Carbon global hotkey `startSelectionTranslateOrReply`/`startSelectedTextTranslationForReplacement` (fires without Accessibility) and (2) the global mouse monitor `handleMouseUp` (also fires without AX, but used to `guard accessibilityIsTrusted() else { return }` — silently dead). The mouse drag-select is the PRIMARY UX, so fixing only the hotkey leaves "select text → nothing happens". Gate the at-use prompt on `isLikelySelectionGesture` + a time throttle so you don't reopen System Settings on every click. The Cmd+A path (`handleSelectAll`) does NOT need a fix — its keyboard monitor requires AX to deliver events, so it can't run (or prompt) without AX anyway.
- Screen Recording / Accessibility behavior can only be verified on the packaged `.app` (TCC is keyed to code identity + needs a real bundle). The `swift run`/`.build` dev binary can't be relaunched by macOS and its TCC prompts attach to a throwaway identity — a successful `swift build` only proves it compiles, not that the permission UX works.
- Test inputs must break the symmetry of the transform under test. All five original stroke-compositing test strokes sat on the vertical center of the frame, so a y-axis-flip regression in the coordinate mapping would have passed every test; one asymmetric-y stroke (top vs mirrored bottom pixel) closed the gap. When testing any coordinate mapping, pick sample points that distinguish the mapping from its plausible wrong variants (flip, offset, swap).
- Overriding an NSWindow property setter with an empty `set {}` to "freeze" a value is a trap: the getter lies while the window server keeps whatever state it had (for `sharingType`, the capturable default). Clamp instead by delegating: `set { super.sharingType = .none }` — the super call is what actually pushes the value to the window server.
- Never ask an LLM to put multi-line markdown inside a JSON string field — the two formats fight and you get either flattened text (strict JSON) or broken JSON (good markdown, model "escapes" the envelope and machine data leaks into the visible answer). Separate the channels: human text as plain markdown, machine data as one trailing fenced block with a distinctive info string, stripped deterministically by the parser even when its JSON is broken. Keep the old JSON path as a silent fallback for stubborn models.
- Liquid Glass (`NSGlassEffectView` in an `NSGlassEffectContainerView`) renders its SHAPE from the model frame, not the presentation layer: `animator().frame` teleports the glass to the destination on the first frame while the view's content animates. Consequence: glass-backed views cannot be flown anywhere on close — even flying all discs to one coincident center rect pops a full-opacity disc there instantly (partial travel is worse: a lumpy multi-circle blob). The only clean exit is a dissolve with untouched frames — a window-level alpha fade of the whole panel. Verified frame-by-frame from a screen recording via AVAssetImageGenerator.
- When an animation looks wrong only in one presentation context, diff the CONTEXTS before touching the shared animation (frame-by-frame video via AVAssetImageGenerator beats guessing). The quick-menu "mess" was the center ✕ living inside the ring panel's glass group; the fix was moving it to its own window (like the floating-bar presenter), not retuning the shared collapse — three rounds of animation tweaks were fixing the wrong variable.
- When the user explicitly prioritizes making an agentic feature work before release hardening, do not use incomplete production gates to block the developer-preview implementation. Separate the two tracks clearly: build the smallest feature-flagged agent loop now, keep dangerous capabilities constrained, and retain architecture, signing, cross-platform, and resource-limit gaps as release blockers rather than feature-development blockers.
- When the user gives concrete UI screenshots and asks for direct, local changes, keep planning proportional: confirm only a genuinely ambiguous interaction, then implement. Do not turn a small UI cleanup into a long planning workflow or create heavy planning artifacts unless the user explicitly asks for that process.
- When the user asks to remove a workflow plugin, uninstall it completely and stop invoking its tools, hooks, agents, and generated artifacts.
- For an experimental agent feature, prove one user-visible vertical first: request -> generated script -> sandbox failure -> agent repair -> passing tool. Do not expand into large OMO review trees, packaging, and release hardening before this flow is connected to the real UI; those checks come after the feature works end to end.
- Do not put a one-shot LLM router in front of Gizmate's tool agent. Pi must own the full generation session: choose prompt/native/Python, submit a typed candidate, request type-specific host validation, repair failures, and finish only the attested result. Python uses the sandbox; native actions are checked without executing their side effects.
- When Create moves to an agent loop, audit Edit and Fix in the same pass. Leaving legacy one-shot revise/repair calls produces two different reliability models inside one feature; all three actions must share the same Pi build-test-repair-attest path.
- A tool-building agent needs a real clarification channel, not only better generation prompts. Keep one visible chat transcript, let the same Pi session ask bounded `ask_user` questions, show only safe host-authored activity, and never persist or assign a generated candidate until the user explicitly presses Save.
- Once New Tool becomes a chat, remove leftover form chrome from that path. Put Send inside the composer, use the existing close button instead of a duplicate Cancel, and surface Save contextually inside the agent's ready message rather than in a permanent footer.
- When Create and Edit share an agent chat, delete the old edit form in the same change. Activity, clarification, errors, and the ready-to-save card must use one transcript in both modes; exact fields and script testing belong in Details.
- A strict agent protocol should stay strict at its boundary, but the model bridge may canonicalize one harmless presentation wrapper such as a single JSON code fence before validation. Never loosen candidate keys or accept prose around the action just to hide a format failure.
- Chat composers need explicit keyboard semantics: Return sends, Shift+Return remains with the multiline editor, and no second keyboard shortcut may trigger a duplicate send.
- Never give a chat composer placeholder `maxHeight: .infinity` inside a `ZStack`: it stretches the background while the real editor remains small, so most of the visible box is not clickable. Size the `TextEditor` itself and overlay the placeholder and Send button on that exact hit target.
- Do not call Gizmate's agentic tool builder broadly working while its verifier still rejects the exact high-value class the user is testing: Python tools with network access and dependencies. A friendly `UNSUPPORTED` response is not completion. Prove one real downloader path end to end — declared dependency, controlled network validation, repair loop, candidate Save, and saved-tool execution — before claiming arbitrary script generation.
- Before declaring a tool request unsupported, trace the real runner contract. Native `openURL` already supports an `{input}` template, so a selected link can be opened directly; the agent prompt must describe existing capabilities accurately and must not reward speculative refusal.
- Never match a key with `event.charactersIgnoringModifiers`: it ignores the modifiers, not the layout. Vadim's Mac runs Russian and Korean input sources, so a monitor keyed to `"v"` matched ⌘V for nobody, and the report was "paste doesn't work" with nothing pointing at layouts. Match the physical key (`Int(event.keyCode) == kVK_ANSI_V` via `Carbon.HIToolbox`), as `GlobalShortcutModels` and `GizmateApp+DrawnScreen` already do. Same audit applies to every new NSEvent monitor.
- A closure installed at `onAppear` holds a copy of the SwiftUI view made at that moment; asking it for `@FocusState` later asks the wrong object. Gate a long-lived monitor by when it is installed (install on focus, remove on blur, plus an `onAppear` that covers returning to a still-focused pane), not by what it reads.
- Verify environment assumptions with a probe before theorising. One `swift` script dumping `NSPasteboard.general.types` plus a `defaults read` of `AppleEnabledInputSources` found both real causes of a paste bug in one round; two more rounds of guessing at SwiftUI focus would have found neither.
- When Vadim says "do it" after a design is approved, he means execute directly — no subagent-per-task, no review loops, no ledger. Keep the spec and plan (he wants those written), then implement inline and commit per task. He removed the superpowers ceremony mid-run once; do not reintroduce it without being asked.

## 2026-09-16, from main (moved here from docs/lessons.md; one lessons file)

- **The cmux panes are the user's layout, not scratch space.** The first cmux
  skill opened a pane per test and closed it after. The user keeps named panes
  (`main`, `dev1`, `dev2`, `tester1`, `tester2`) and wants them reused. Rule:
  take the first free pane of the role (idle `%` prompt), open a new one only
  when none is free, never close a pane you did not open.
- **`main` orchestrates, it does not work.** Dispatch, watch, route, keep docs
  and history clean. If every pane is busy, wait; do not pick the task up.
- **A dev's commit can sweep in main's edits.** dev1 committed CLAUDE.md and
  the tester brief inside a feature commit because both were modified in the
  same worktree. Rule: main commits its docs the moment they are written, with
  `git commit -- <paths>` so the shared index is left alone, and tells devs to
  stage by path. If it still happens, split the commit with a temp index and a
  compare-and-swap `git update-ref`; never `reset` under a working dev.
- **A transient shared commit is not final proof that your file stayed committed.**
  Main may split a swept commit and restore another pane's path to the index.
  After coordination or history surgery, re-run `git status --short` and
  `git log -1 -- <path>`; if the requested path is staged again, make the exact
  one-path commit with the requested message before reporting completion.
- Every restart of Gizmate from a dev pane is announced in that pane's reply, each time, with what build it carries: main tracks which build is live and the testers lose their MCP socket. A background `swift run Gizmate` that ends with exit 143 was killed by another pane's restart, not by a failure.
- zsh has a `log` builtin that swallows the arguments and prints nothing to the pipe, so the unified log is `/usr/bin/log show` and `/usr/bin/log stream`, never bare `log`. An empty result from bare `log` proves nothing about the app.

## 2026-09-16, from dev1 (the first-run rewrite)

- **A fresh first run of Gizmate is a launchd-spawned copy of the debug
  binary, never `swift run`.** `swift run Gizmate` inherits cmux's
  Accessibility and Screen Recording (the TCC launch trap above), so the
  permissions window never fires and the first run cannot be seen. Recipe:
  copy `.build/debug/Gizmate`, `Gizmate_Gizmate.bundle` and
  `Sparkle.framework` to `/tmp/<name>/bin/Gizmate-fresh`, outside
  `~/Documents` (a launchd job reading a TCC-protected folder blocks inside
  dyld's `open()` behind a Documents prompt nobody can answer); `codesign
  -s - -f -i com.gizmate.fresh-test` so TCC sees a new client; then
  `launchctl submit -l gizmate-fresh -- /bin/sh -c
  'GIZMATE_DATA_ROOT=/tmp/<name>/data exec /tmp/<name>/bin/Gizmate-fresh'`.
  The data root has to be that short: the socket path must fit 104 bytes,
  and the scratchpad path does not. The defaults domain is the executable's
  name, so `Gizmate-fresh` is the throwaway: `defaults delete Gizmate-fresh`
  and remove its plist stub after. Leave no `gizmo` beside the copy, or
  `MCPShimLink` re-points `~/.local/bin/gizmo` at it. `tccutil reset` cannot
  remove the copy's rows (no bundle id); the "Gizmate-fresh" row stays in
  System Settings until removed by hand. Quit the copy the moment the
  screenshots are taken: two instances share the edges and the shortcuts.
- **Never `tell application "Gizmate"` from AppleScript.** It launched
  `dist/Gizmate.app`, an old packaged build, beside the running `swift run`
  instance, and that copy re-pointed `~/.local/bin/gizmo` at itself. Reach
  the running instance through its windows: `cliclick` for sidebar rows,
  and for a `SecondaryButton` (no AX name, and it ignores a synthetic click
  when its window is not key) `System Events` → `click button N of scroll
  area 1 of group 1 of window 1` of process "Gizmate".
- **Check the lock before every synthetic input, not once per session.**
  `CGSessionCopyCurrentDictionary()["CGSSessionScreenIsLocked"]` said false
  at 22:20 and true at 23:19; the clicks, the hotkey and the screenshots
  posted in between went to a locked screen (`loginwindow` in front, so no
  app activates, no Carbon hotkey fires, and the reads prove nothing) and
  lit the display the user had locked. The check is one line; run it in
  the same command as the click.
- **Read `git diff --cached --stat` before the commit, never in the same
  chained command.** The shared index held a tester's staged report;
  `git add <mine> && git diff --cached --stat && git commit` printed the
  sweep-in after it was already committed. Unstage what is not yours
  (`git restore --staged <path>`), commit, then `git add` it back so the
  other pane's index is as it was.

## 2026-09-17, from dev1 (round 19)

- **A region read minutes ago may already be someone else's.** Between my
  first read of `GizmoPlatform.swift`'s confirmation block and my edit,
  another pane landed a commit that rewrote it (54e93fc), and my planned
  change was against text that no longer existed. In this shared worktree,
  before editing a region read earlier in the session, run `git log -1 --
  <file>` and re-read the region if the commit is newer than the read; an
  exact-match replace that fails is the cheap way to find out, a plan built
  on the stale text is the expensive one.
- A selection in cmux reaches Gizmate one way only: the copy cmux makes on select, taken by the mouse-up read against the mouse-down pasteboard baseline. Its terminal view answers no AX selected-text read Gizmate makes, and a synthetic ⌘C is swallowed as terminal input whenever Edit ▸ Copy validates false, which it does the moment the selected pane is not the first responder (cmux 0.64.22 `AppDelegate.swift` `consumeUnavailableCopyMenuAction`). So a gesture that carries no selection of its own must use what the bar armed (`GizmateApp.gestureSelection`, 2026-09-17), and "couldn't read the selected text" in cmux after a drag is a re-read, not a missing selection.

- Home redesign: keep one headline and the primary action. Avoid stacking eyebrow labels, slogans, section headings, explanatory copy and feature captions; the user finds this visually cluttered.
- For Home product previews, reuse the real Ring renderer and saved layout instead of inventing a decorative ring. Keep the entire setup block in the left column and the ring in the right column.
- Keep edge toolbar icons centered identically in collapsed and expanded states. Top-aligning the expanded rail causes a visible jump. Preserve the original toolbar styling unless explicitly changing it, and check both states together.
- Restoring toolbar styling does not mean merging its container into the surface. Preserve the separate surface and gap; only revert the toolbar appearance and keep its vertical center stable.
- Edge surface must remain entirely Liquid Glass. The black-to-glass gradient belongs only to the separate toolbar, never to the content panel or a docked result.
- For the edge toolbar reference, use larger crisp icons, nearly full-width active plates, tighter outer padding and restrained rectangular corners; do not bring back the concave flare or pill silhouette.
- Toolbar refinement: use moderate 19pt side icons and visible breathing room around the active button. Only desktop-facing toolbar corners are rounded; corners touching the screen edge stay square.
- Side edge surface starts level with the first toolbar button and extends downward. Anchor the toolbar in screen coordinates to avoid moving it when repositioning content; contain Liquid Glass effects within the rounded surface to avoid rectangular backdrop artifacts.
- Align the side surface top with the toolbar container top, not the first button or its inner padding.
- Side toolbar should stay compact: 40pt button slots with 17pt icons. Preserve breathing room and square bezel corners when reducing its overall size.
- Edge materials deepen inward: clear outer Liquid Glass, darker cards, darkest input fields. Do not stack white fills over a dark outer surface. Scope these tokens to edge content so unrelated settings retain their theme.
- Clear Liquid Glass alone over bright wallpaper creates excessive contrast and focus-dependent changes. Use an always-active dark frosted base beneath the glass and restrained incremental darkness for nested components; verify both focused and unfocused states.
- Keep the edge surface narrower (440pt total panel width) and toolbar glyphs at 15pt; preserve toolbar button spacing when reducing only the icons.
- Latest toolbar preference: restore the original curved bezel transitions while retaining compact sizing and the narrower separate surface.
- Add bezel curves independently of toolbar body radius and content padding. Do not reuse the larger panel path or increase toolbar insets when the user requests only wall-side curves.
- A flared toolbar has a visible body inset from its frame. Align surface with the visible body top, and compute button padding after subtracting the flare; keep flare size independent from content insets.
- Edge Notes tabs and their add button stay unfilled. Use restrained 8pt inner card corners against the 12pt outer surface; avoid rounded pills on every layer.

- Use the actual standard Apple glass material for edge surfaces. Do not suppress its optical effect with a second blur layer, manual tint, forced appearance, or clipping; prior dark-base workaround is superseded.

- For lighter edge components use Apple clear glass without a dark base, and restrained 6/10/14 percent black fills for cards/insets/fields. Keep toolbar styling independent.

- Clear glass was too transparent for this edge surface. Prefer native regular glass with intermediate 10/16/22 percent nested fills; do not equate lighter components with removing the outer material.

- Native glass shadows extend beyond view bounds and can be cut by the transparent NSPanel backing. Reserve drawing margin in the window while keeping visible surface/toolbar geometry unchanged.

- Closing an active edge tool must animate only the content surface. Keep the rail/window fixed during the fade, then resize the transparent host without animation; cancel stale close completions when switching tools.

- Opening or switching a side tool from an already visible toolbar must also animate only the surface. Never send the entire window offscreen or fade its toolbar during this transition. Verify both open and close together.

- Top edge is intentionally different: no toolbar button; hovering the top reveal zone opens its surface directly. Share glass styling without copying side-edge navigation.

- Edge hover throttling must deliver the final pointer position, not discard it. Before delayed dismissal recheck current pointer/trigger containment and pinned state, and cancel stale timers on transitions.

- On built-in notched displays, include a small visible approach band below the camera housing and sample mouse position in common run-loop modes; system menu-bar regions may not deliver mouseMoved events.

- When an edge toolbar narrows with pointer distance, adapt its artwork to the actual available width. Compact rails must show a deliberate marker rather than clip full-size icons or fixed-width badges; check compact, intermediate, and full widths.

- To match an adaptive glass surface, share its native material and reveal it through a transparent gradient endpoint. A fixed color sampled from one screenshot cannot match the surface over other backgrounds.

- Edge approach and retreat must use the same proximity range and initial width. Reject pointer positions outside hidden edges before constructing catalogs, and never revalidate or hash installed packages just to draw toolbar icons.

- Compact edge toolbars must keep their actual icons and scale them uniformly; do not replace them with dots. Preserve the tool identity throughout approach and retreat.

- Peek and expanded toolbar icons must use the same resizable aspect-fit renderer and full-size box. SF Symbol point size is not its intrinsic image bounds; mixing native and normalized rendering makes icons jump on click.

- When a request cannot be built on the current model, do not stop to offer a plan or ask permission to grow it: grow the model (a catalog capability, an acquisition, a port) in the same turn, prove it with a test and a stranger-eval case, then build the request. "We cannot do that yet" is a task, not an answer.
