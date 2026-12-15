# Gizmate — Maintainer Instructions

Loaded as project context by Claude Code: operational instructions for every
session working on Gizmate, not user-facing documentation.

## What Gizmate is (since 2026-12-03, when the web version became `main`)

Gizmate is a macOS menu-bar app where the tools your agent makes for you live:
a ring under the pointer, tabs on the screen edges, and things running in the
background. Vadim chose this version and asked to forget the old one. The
manifests, the MCP server, the Python worker and the closed catalog are gone,
and nothing should be built that brings them back.

- **A gizmo is a folder of web code.** `~/Gizmos/<id>/` holds `gizmo.json`
  (name, icon, place: ring/left/right/top/background/desktop or a list, options, apps)
  and `index.html`. It runs in a WKWebView with `window.gizmate` as the Mac
  (`Sources/Gizmate/Web/`). Every tool is one, the shipped ones included. A
  request never fails for a missing enum case, because the page composes what
  it needs.
- **We build components, and agents reuse them.** The product is the
  `gizmate.*` calls, and their user is the agent, which composes them into a
  gizmo for a person. A call is done when a stranger's agent finds it in the
  README and uses it right (the eval below), so its name, README entry and
  errors are written for that agent. The calls:
  - selection and the clipboard; capture, drawing, annotate, markup and OCR;
  - the model slots (`llm`, streaming) and Settings as prompt pieces (`context`);
  - page reading behind a one-time cloud consent;
  - notes, dictation, and Live's realtime session;
  - Quick Look, dragging in and out, and Finder's file rules and menu;
  - other services' MCP servers (treg, Composio...) through `mcp`, set up as
    `connections` in settings.json with a write-only key;
  - a headless agent (`agent`: the person's Claude Code or Codex with tools and
    those connections, in a folder of its own) for open work like research;
  - the system components in `Web/Components/` (windows, apps, audio,
    displays, media, menu bar, recorder, sensors, power, processes).

  A capability a request lacks becomes a new call there, never a special case in one gizmo.
- **The look is macOS's own** (Vadim, 2026-12-03; Control Center and a menu bar
  extra's menu are the reference). Gizmos are built from the kit in
  `WebGizmoAssets.css` (AppKit's Dark Mode values, the person's accent passed in
  as `--accent`), and `~/Gizmos/DESIGN.md` (`WebGizmoAssets.design`) is the guide
  an agent builds from. The main window follows System Settings through
  `FlowTheme`'s AppKit colours and native controls. DESIGN.md §1-§3 say why.
- **Every remark Vadim makes goes into `Sources/Gizmate/Resources/RULES.md`, the
  same turn** (asked 2026-12-15). A correction or a decision about how a gizmo
  looks, behaves or is worded becomes one dated line in the section it belongs
  to, committed with the change it came with. Gizmate writes the file into
  `~/Gizmos/RULES.md` on every launch, and AGENTS.md and the `gizmo` skill send
  every agent to it, so his remarks ship with the app. A rule the kit draws also
  goes into the shipped DESIGN.md, and its line in RULES.md gives the number.
  Remarks about this repo (releases, commits) stay in this file.
- **Prompts live in the gizmos.** Explain, Reply, Rewrite, Gen Z, Summarize,
  Ask and Live carry their prompts in their own `index.html`, to be edited.
- **The shipped tools are the agent's examples.** They live in
  `Sources/Gizmate/WebGizmos/` and are seeded into `~/Gizmos` once (a deleted
  one is not re-seeded). Gizmate writes `README.md` (the whole API), `AGENTS.md`
  and the `gizmo` skill into the folder on every launch. `CLAUDE.md` there is
  written once and belongs to the person.
- **The agent checks its own work through files.** Every save reloads the
  gizmo and writes `.gizmate/log.txt` (every call, private values by shape
  only) and `.gizmate/preview.png`. A ring-only gizmo previews with stubbed side
  effects; its readings (and an `exec` marked `readOnly`) are real.
  `Scripts/web-gizmo-eval.py` checks whether a stranger's agent builds a request
  from the README and the shipped gizmos alone (cases in `Scripts/web-eval/cases.json`).
  Keep candidate gizmos out of `Sources/Gizmate/WebGizmos/` until they ship: a
  build seeds that folder into ~/Gizmos once, where eval agents would read them.
- **Home is the person's own agent, in the folder.** Home is a chat window
  over the person's own Claude Code or Codex in `~/Gizmos`, copied from Orca's
  native chat and T3 Code (both MIT), not a harness of ours
  (`MainWindow/Sections/AgentChat.swift`, `AgentChatView.swift`).
  - Claude speaks the Agent SDK's stdio protocol (`--input-format stream-json
    --permission-prompt-tool stdio`); Codex is `codex app-server` JSON-RPC.
    Their login, settings, skills and MCP servers apply.
  - A missing CLI is installed with the vendor's own script (T3's
    `vendorCliInstall.ts`), then signed in through the CLI's own login.
  - Live check: `GIZMATE_LIVE_CLI=1 swift test --filter AgentChatLiveTests`.
- **Placement is `~/Gizmos/layout.json`.**
  - It holds the ring slots, with folders and `"*"` for unplaced ring gizmos;
    each edge's tabs; and `off`.
  - The Ring and Edges pages (`RingPage.swift`, `EdgesPage.swift`, the ring and
    screen figures Vadim prefers) write it, and so does the agent.
  - Emptying a ring slot puts the gizmo in `off`, or `"*"` would bring it
    straight back.
  - A gizmo in `off` that no edge names does not run, background ones included.
    Shipped edge and background gizmos ship in `off`, and seeding a new one into
    an existing folder carries that into the person's layout.
  - Gizmos can be dragged into, out of and along a folder's fan.
  - `WebGizmoLayoutTests` covers the moves.
- **The agent has every setting, through `~/Gizmos/settings.json`**
  (`App/SettingsFile.swift`). Gizmate rewrites the file on any change and
  applies it when someone else saves it, through `performSettingsIntent`.
  - A refused value goes back, and the reason goes to `.gizmate/settings-error.txt`.
  - Keys are write-only: "set" or "not set".
  - A new setting is a field there, or the agent cannot reach it.
- **Subscriptions run through the person's own CLI, speed first** (Leviosa's
  runtimes, `~/vadim/factory/leviosa-crew/.claude/rules/runtimes.md`).
  - **Claude** is one `claude --print` per call (`LLM/ClaudeCLI.swift`, 1.3 to
    1.8 s), signed in through `claude auth login`, the same login as Home.
    Gizmate holds no Claude token. `--bare` cannot read a subscription login.
  - **Antigravity** is `agy acp` kept alive (`LLM/AntigravityCLI.swift`). It is
    text only and takes about a minute an answer on Google's side, so it is never
    put in a slot automatically.
  - **Codex** keeps its own login and direct HTTP, because that is 2x faster
    than `codex app-server` (1.3 s vs ~3 s).
  - API keys (OpenAI, Anthropic, Gemini, OpenRouter) and Ollama sit under
    "Advanced".
  - Live checks: `GIZMATE_LIVE_CLI=1 swift test --filter CLIProviderLiveTests`.

## Project at a glance

- macOS menu-bar app, Swift Package Manager, deployment target macOS 14, Swift 6 tools in Swift 5 mode.
- Bundle ID `com.gizmate.app`. GitHub repo `ChoiVadim/nugumi` (`origin`); the repo name is load-bearing, see "Two lines" below.
- GitHub as `ChoiVadim`: `GH_TOKEN=$(gh auth token -u ChoiVadim) gh …`. Never `gh auth switch`.
- Sources under `Sources/Gizmate/`, one subsystem per file:
  - `App/`: the `@main` delegate in `GizmateApp.swift`, domain extensions in `GizmateApp+*.swift`, `SettingsFile.swift`, shortcuts.
  - `Web/`: the gizmo runtime: `WebGizmos` (library, layout, docks), `WebGizmoInstance`/`WebGizmoBridge` (the page and `window.gizmate`), `WebGizmoAssets` (bridge JS, CSS, README, AGENTS.md, skill), `Components/`, `Support/`.
  - `WebGizmos/`: the shipped gizmos and the default `layout.json`.
  - `LLM/`: model clients, the CLI runtimes and model discovery.
  - `Ring/`: the radial menu and its geometry.
  - `Dock/`: the edge docks.
  - `MainWindow/`: Home, Ring, Edges, Tools and the settings pages.
  - `Selection/`, `Panels/`, `Ask/`, `Live/`, `Archive/`: the selection reader, the floating button and Voice, Ask's overlays, the realtime session, and the chat readers.
- Distribution: signed `.app` and universal DMG from `Scripts/build-app-bundle.sh`; in-app updates through Sparkle 2.9.1.
- Renamed twice ("Yaku", then "Nugumi", then "Gizmate"), and Gizmate took a new bundle ID, so it installs beside Nugumi rather than updating it.
- Read `DESIGN.md` before UI work. Never use em dashes in UI copy, and avoid "translate/translation" in visible strings.
- Match keys by keyCode, never by characters: Vadim types in Russian and Korean layouts.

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

## Cutting a release

The release flow is fully scripted. Do **not** run individual steps manually unless debugging.

```sh
# One-shot: bumps Info.plist, builds, signs, updates appcast, renames dmg.
# Universal (arm64 + x86_64) by default; UNIVERSAL=0 builds for this Mac only.
export SPARKLE_BIN="$PWD/.build/artifacts/sparkle/Sparkle/bin"
bash Scripts/release.sh 0.2.0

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
2. Runs `Scripts/build-app-bundle.sh` to produce `dist/Gizmate.app` and `dist/Gizmate.dmg` (universal, ad-hoc signed, Sparkle.framework bundled and signed).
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
- Designated requirement is pinned to `identifier "com.gizmate.app"` so accessibility/screen-recording permissions persist across rebuilds.
- The bundle must carry `GizmateResources.bundle` with `WebGizmos/` (the shipped gizmos; the script asserts `WebGizmos/explain/index.html`). Never `Bundle.module`: it cannot resolve inside a shipped `.app`.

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
bash Scripts/release.sh 0.2.0
git add Resources/Info.plist appcast-gizmate.xml
git commit -m "Release Gizmate 0.2.0"
git tag gizmate-v0.2.0 && git push origin main --tags
gh release create gizmate-v0.2.0 dist/Gizmate-0.2.0.dmg --prerelease --title "Gizmate 0.2.0" --notes "..."
```

Notarization adds 2–5 minutes per release; `xcrun notarytool submit --wait` blocks until Apple finishes. The DMG is sent twice (once for the bundled `.app`, once for the DMG container itself) so Gatekeeper can verify offline at every stage.

### Sharing the build with users

Just send the GitHub Release URL: `https://github.com/ChoiVadim/nugumi/releases/latest`. Users click "Gizmate-X.Y.Z.dmg", mount, drag to Applications. Repeat for the link itself if convenient. After install, the in-app updater takes over.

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

## Restart the app after changes (use `swift run Gizmate`)

After any code change the user wants to see, restart the app — otherwise the user is looking at stale UI. **For testing, use `swift run Gizmate`, not a full bundle rebuild.** Kill the previous instance first and relaunch:

```sh
# `-x` matches the process name exactly. `pkill -f 'Gizmate'` matches whole
# command lines — including this one's own shell — so it kills the shell
# before `swift run` ever starts, and the launch dies with exit 143.
pkill -x Gizmate ; swift run Gizmate   # quick debug run — this is the default test step
```

- `swift run Gizmate` is the fast dev loop for UI/behavior iteration (a debug build, Sparkle inert). Do NOT run `bash Scripts/build-app-bundle.sh` just to see a change — that full universal signed bundle is only for release, Sparkle/update testing, or when a feature needs TCC permissions correctly attributed to `com.gizmate.app` rather than the shell (the "TCC launch trap").
- Run it in the background so it doesn't block, and re-run (kill + `swift run`) after each subsequent change.
- The app is shared with the person and with other sessions. Say so whenever you restart it.
- A `swift run` from inside Claude Code inherits `ANTHROPIC_*` / `CLAUDE_*`; `CLITools.environment` strips them before any CLI starts, and a manual probe of `claude` must too, or it measures somebody else's endpoint.

## History

History has to stay something you can roll back to at any commit, so:

- One task, one commit, on `main`, with an imperative subject that names the
  change (`feat(web):`, `fix(llm):`, `docs(web):` like the rest of the log).
  No "wip", no "fixes", no half-built state.
- A worktree branch lands by `git rebase main` inside the worktree, then
  `git merge --ff-only <task>` on `main`, then `git worktree remove
  .worktrees/<task>` and `git branch -d <task>`, in that order and in the same
  sitting. No merge commits. A merged branch is deleted the day it merges.
- A locked screen stays dark: while it is locked nobody moves the pointer,
  clicks or takes screenshots. Pointer checks run only while input has been
  idle 15 s, and the pointer goes back where it was.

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
