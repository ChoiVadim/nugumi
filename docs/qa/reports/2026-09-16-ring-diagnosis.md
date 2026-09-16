# Why a middle click on a selection did not open the ring

Date: 2026-09-16
Tester: tester1 (read-only: code, process state, the event-tap table; no clicks, no edits under `Sources/`)
Question: tester2 (Codex computer use) selected text in TextEdit and in Aside, pressed the Quick menu shortcut (middle click, button 2) on the selection, and saw no ring and no result surface, twice (`2026-09-16-tester2-round3.md`, "Post-fix rerun status" and §1).

## Verdict

The likeliest cause is the tester, not the product. Codex Computer Use most probably delivers its clicks and keystrokes somewhere Gizmate's listeners never see them. Gizmate filters on nothing but the button number, and the build running now holds an enabled tap at the head of the session stream. On the evidence here, a real person's middle click should open the ring. **No real click has been tried yet, and that one click decides it.**

| Rank | Hypothesis | Would a real person's click fail too? | Cheapest thing that decides it |
| ---- | ---------- | ------------------------------------- | ------------------------------ |
| 1 | Computer Use sends its click and keys somewhere Gizmate's listeners never see (Accessibility action or a per-process post) | No | `clicklog` + `taplist` during one Computer Use middle click (below) |
| 2 | The click reached Gizmate's tap while macOS had switched the tap off for slowness (main thread stalled) | Yes, intermittently | `taplist` right after a failed click shows the Gizmate tap `enabled NO`; a `sample` of Gizmate during the click |
| 3 | A second Gizmate (or Nugumi) held a newer tap ahead of this one | Yes, whenever two run | `pgrep -lx Gizmate; pgrep -lx Nugumi` + `taplist` at test time |
| 4 | A leftover `quickMenuButton` ate the press, closing an invisible ring | Yes, one press, after a display disconnect | Two presses in a row; a log line in `toggleQuickMenuRing` |
| 5 | The tap was never created (no Accessibility), so the fallback monitor only watched the click | No ring would still open, so it cannot explain "no ring" | Already ruled out for the current build: `taplist` |

## What was checked, and what it showed

### The path a middle click takes

1. `GizmateApp+HotKeysMenus.swift:38` binds `.quickMenu` to `toggleQuickMenuRing()`. `:111-117` (`case .mouseButton`) builds a `MouseButtonShortcutMonitor(buttonNumber: Int(shortcut.keyCode))` and starts it.
2. The stored shortcut is the default. The debug binary's defaults domain (`Gizmate`, since `swift run` has no bundle) has no `globalShortcut.quickMenu` key, so `GlobalShortcutModels.swift:108-111` gives `GlobalShortcut(mouseButton: 2)`. That matches `settings_inspect` in tester2's report.
3. `MouseButtonShortcutMonitor.swift:55-59` creates an **active** tap (`.defaultTap`) at `.cgSessionEventTap`, `.headInsertEventTap`, for `otherMouseDown | otherMouseUp`. `:73` checks **only** `mouseEventButtonNumber == 2`. `:77-80` hops to the main actor and calls the handler. `:83` swallows both down and up. If the tap can't be created, `:26-27` / `:97-111` fall back to NSEvent monitors, which run the handler without swallowing the click.
4. `GizmateApp+AskGizmate.swift:17-82` (`toggleQuickMenuRing`): if a `quickMenuButton` already exists, it closes that button's ring and returns (`:18-22`). If the shortcut recorder is open, it returns (`:26`). Otherwise it builds a `FloatingTranslateButtonController` at `NSEvent.mouseLocation` and calls `show()` + `openMenu()`, which calls `RadialActionMenuController.show()` (`RadialMenuController.swift:217`).

### Things the task asked about that do not exist

- **No selection gate on the ring.** `toggleQuickMenuRing` reads no selection, no `selectionDisplayMode` (which is `off` in the `Gizmate` domain), no Accessibility trust, and no `isCloudSignInActive`. The drag/mouse-up pipeline (`GizmateApp+Selection.swift:16-62`) only opens the floating selection bar. The ring opens with nothing selected.
- **No idle, source or synthetic-event check anywhere.** `grep` over `Sources/` finds no `HIDIdleTime`, no `CGEventSourceSecondsSinceLastEventType`, no `eventSourceUnixProcessID`, no `eventSourceStateID` and no `eventTargetUnixProcessID`. The only `CGEventSource(stateID: .hidSystemState)` is at `SelectionReading.swift:633`, and it **creates** the ⌘C copy events; it filters nothing. A synthetic middle click that reaches the tap is handled exactly like a physical one.
- **Not hidden from screenshots.** `invisibilityModeEnabled = false` in the `Gizmate` domain, so ring panels get `sharingType = .readOnly` (`AppModels.swift:53-58`). If a ring had opened, a screenshot would have shown it.
- **Not the recorder guard.** `shortcutRecorderWindowController` is set only by `presentShortcutRecorder` (`GizmateApp+HotKeysMenus.swift:465`, `:493`). Only the Settings `.recordShortcut` / `.recordToolShortcut` actions call it (`GizmateApp+Settings.swift:346-349`), and MCP `settings_apply` uses `.setShortcut`. An open recorder would be a visible window.

### The live event-tap table

`CGGetEventTapList` (read-only; the `taplist` source is below) on the running build:

```text
index  tapPoint  opts    enabled  mask                otherMouse  proc(pid)
  0    session   active  yes      0x0000000006000000  YES         Gizmate(4866)      <- head of the session stream
  1    session   active  NO       0x0000000006000000  YES         Gizmate(4866)
  2    session   active  NO       0x0000000006000000  YES         Gizmate(4866)
  3    session   active  yes      0x0000000006001c00  YES         Wispr Flow(80399)
 ...   Logi Options+ (HID/session, no otherMouse bits, mostly disabled), Raycast (HID, keyDown), Siri, universalaccessd, ...
```

- Gizmate owns an **enabled, active tap at the head** of the session stream for middle clicks. The same was true for pid 84270 (launched 20:26) and for pid 4866 (launched 20:30). So a HID-level middle click reaches Gizmate before any other session tap, and hypothesis 5 is out for the current build. The 19:49 process tester2 tested is gone and can't be checked after the fact.
- Gizmate's enabled tap shows `avgUsecLatency = 0` minutes after launch, while Wispr Flow's counter moved between two reads. The counter looks live, so it can show whether an event ever passed through Gizmate's tap (see the instrument section).
- Wispr Flow also has an active middle-click tap, but it was created at 12:34, before every Gizmate launch. With `headInsertEventTap` the newer tap goes first, so Gizmate sees the click first. Every Wispr Flow keybind in `~/Library/Application Support/Wispr Flow/config.json` is a key code, not a mouse button.
- Logi Options+ maps the MX Master 4's middle-button slot (`c82`) to the global preset `card_global_presets_middle_button` (plain middle button). A physical middle click still comes out as button 2.

## The hypotheses

### 1. Computer Use's click and keys never enter the session event stream — most likely; tester-only

**Where it would bite:** `MouseButtonShortcutMonitor.swift:55-59` (session tap), `HotKeys.swift:113` (`RegisterEventHotKey`), `DockHoverMonitor.swift:30` (global `.mouseMoved` monitor for edge reveal). All three only see events that go through the window server's normal input stream.

**For it:**

- **What Computer Use is built to do.** Codex Computer Use 26.913 (`~/.codex/computer-use/Codex Computer Use.app`, `com.openai.sky.CUAService`) contains:
  - a virtual cursor (`VirtualCursor`, `SoftwareCursorStyle`, flag text "Enable the virtual cursor in Computer Use.")
  - background operation ("Show backgrounded apps that Computer Use is working on in Picture-in-Picture mode.")
  - a flag whose text is "Prefer simulating physical clicks over Accessibilty actions.", which means the default click is an **Accessibility action** wherever one exists
  - a `SyntheticAppFocusEnforcer`

  It imports no public `CGEventPost*` symbol and resolves private ones with `dlopen`/`dlsym`.
- **The screenshot.** The TextEdit screenshot from the attempt (`2026-09-16-tester2-round3-ring-middle-click.png`) shows the Computer Use cursor glyph over "world", not the system arrow.
- **Every input path failed at once.** Round 3 lost every path that listens to the session stream together: the middle-click tap, both Carbon hotkeys, and edge reveal. The hotkey result is the strongest single fact. ⌃⌥U and ⌃⌥T **reached TextEdit** as `U+0015` / `U+0014`. A key combo registered with `RegisterEventHotKey` goes to the app that registered it and never to the frontmost app, even if that app's main thread is stuck. For TextEdit to type it, the keystroke had to skip hotkey matching (a per-process post does), or the hotkey was not registered at all.
- **Aside lost its selection on the middle click.** If the click had passed through Gizmate's active tap, `:83` would have swallowed it and Aside would have seen nothing. So the click Aside received never went through that tap.
- **Round 2 fits too.** Edge tabs revealed as the pointer reached them, but "clicking each visible tab left only the thin chevron", although that tab is an ordinary NSView click target. The WindowServer power log attributes HID "nxevent" activity to `SkyComputerUseService`, so some pointer motion does go through HID, while clicks arrive some other way.

**Against it / not explained:** round 3 edges did not even **reveal**, while round 2's did with the same tool. Either Computer Use's cursor mode differed between the rounds (the virtual cursor is a feature flag), or the display change in round 3 (two displays went offline) matters for the dock separately. This report does not settle that.

**Real person:** unaffected. A physical click enters at HID, and Gizmate's tap is first in the session stream.

**Decides it:** run `clicklog` (below) in a pane, then have Computer Use middle-click selected text once:

- **Nothing** printed at `hid` or `session` while the TextEdit/Aside selection reacts: hypothesis 1 confirmed.
- `session type=25 button=2` **printed** and still no ring: hypothesis 1 is out; go to 2 or 3.
- `taplist` before and after: if Gizmate's tap latency counter is still `0`, the click never passed through it.

### 2. The tap was switched off for slowness when the click arrived

**Where:** `MouseButtonShortcutMonitor.swift:66-71`. The callback runs on the **main** run loop (`:91-92`). If the main thread is stuck longer than the window server's tap timeout, macOS switches the tap off and lets events pass untouched. The tap only comes back on when the main thread gets back to its `tapDisabledByTimeout` callback. The handler hop at `:79` also needs the main actor.

**For it:** it explains Aside losing its selection (an unswallowed click) together with no ring. Round 3 had MCP traffic from other panes on the same app.

**Against it:** it does not explain TextEdit receiving the ⌃⌥ keystrokes, because Carbon hotkeys go to the registering app no matter how busy it is. And nothing yet shows the main thread was stuck at 19:5x.

**Real person:** yes, intermittently. A click during a main-thread stall is lost silently, and nothing logs it.

**Decides it:** `taplist` straight after a failed click (Gizmate row 0 `enabled NO`), or `sample Gizmate 3` taken during the click. For a lasting signal, add a log line in the `.tapDisabledByTimeout` branch (a dev task, not done here).

### 3. Another instance held a newer tap

**Where:** the same `:55-59`. `headInsertEventTap` means the **most recently created** tap in any process sees the click first and swallows it. `setupGlobalHotKeys()` re-creates the tap on every tool-store change (`GizmateApp+GizmoPlatform.swift:68-73`, `:131-132`), so the order flips between two instances as they rebuild.

**For it:** main was watching a "Gizmate instance count != 1" condition around this round (visible in the 20:12 screenshot), and round 2's screenshot names mention a `dist` instance being quit. A second instance's ring would open on that instance's terms: possibly behind its own consent card, or at its own cursor position.

**Against it:** a swallowed click would not have cleared Aside's selection. There is one Gizmate and no Nugumi now.

**Real person:** yes, whenever Nugumi and Gizmate, or two Gizmates, run together. CLAUDE.md already warns that both claim the same shortcuts.

**Decides it:** `pgrep -lx Gizmate; pgrep -lx Nugumi` and `taplist` at the moment of the test. More than one `Gizmate`/`Nugumi` row with `enabled yes` is the answer.

### 4. A leftover quick-menu hub ate the press

**Where:** `GizmateApp+AskGizmate.swift:18-22`. While `quickMenuButton` exists, a press only closes its ring and returns. A ring stays wherever it was put (`RadialMenuPanel.constrainFrameRect` returns the frame unchanged, `RadialMenuController.swift:724-727`). A ring opened on display 2 or 3 before those displays went offline would be invisible, and the next press would silently close it.

**Can it get stuck for good?** Only if `radialMenu == nil` while `quickMenuButton != nil`: `closeMenu()` returns early at `FloatingButton.swift:324` without calling `onMenuClosed`. The paths that clear `radialMenu` without `menuDidClose` are `close()` (`:122`) and `setLoading()` (`:129`), and `grep` shows nothing calls either on `quickMenuButton`. So today it costs one press, not every press.

**Against it:** tester2 pressed twice (TextEdit, then Aside), and the second press would have opened a ring. The left-drag that made each selection also fires the ring's global `leftMouseDown` dismiss monitor (`RadialMenuController.swift:686-690`), as long as those drags reach the stream at all.

**Real person:** yes, one lost press after unplugging a display with a ring open. Low impact.

**Decides it:** two middle clicks in a row. A log line in `toggleQuickMenuRing` saying which branch ran would settle it for good.

### 5. No tap, so the fallback monitor only watched the click

**Where:** `MouseButtonShortcutMonitor.swift:26-27`, `:97-111`. `swift run Gizmate` is launched from a shell in cmux, so Accessibility is checked against `cmux.app` (process chain: `Gizmate ← zsh ← claude ← zsh ← login ← cmux`). Without that permission the active tap is refused.

**Why it ranks last:** the fallback still calls the handler, so it would explain Aside losing its selection but **not** the missing ring. And `taplist` shows the tap exists and is enabled on the two builds launched since.

## A side finding: taps pile up

On a fresh launch Gizmate holds **three** middle-click taps: one enabled and two disabled leftovers (seen on both pid 84270 and pid 4866). About six minutes later pid 4866 held **four**, after one more rebuild. `MouseButtonShortcutMonitor.stop()` (`:31-48`) switches the tap off and removes the run-loop source, but never calls `CFMachPortInvalidate`, so the window server keeps every tap from every `setupGlobalHotKeys()` rebuild until the process exits. Rebuilds happen at launch and on every tool-store change (`GizmateApp+GizmoPlatform.swift:73`), so every `gizmos_activate` from an agent adds another. Disabled taps are skipped, so this is **not** why the ring failed. It is unbounded growth all the same. `CommandCopyInterceptor.disable()` / `ReturnKeyInterceptor.disable()` (`EventInterceptors.swift:70-79`, `:150-159`) use the same stop pattern. This finding is for a dev; nothing was changed.

## What to do next

1. **The user, once:** select a word in TextEdit and press the physical middle button. A ring means the product works and round 3's verdict belongs to the tester. No ring means hypotheses 2–4 are live, and `taplist` right after the click narrows them.
2. **tester2 (Codex):** run `clicklog 60` in a cmux pane, middle-click selected text once through Computer Use, and put the output and a before/after `taplist` in the round-3 report. Until then, round-3 ring, shortcut and edge verdicts should read "not observable through Computer Use", not "unreachable".
3. **A dev, if main wants a lasting signal:** add one log line each to the tap callback (button, disabled-by-timeout) and to `toggleQuickMenuRing` (which branch ran). With that in place, "the ring did not open" can be answered from `log stream` without instruments.

## Instruments

Both are read-only and listen-only; they consume nothing. Build with `swiftc -O <file>.swift -o <name>`. `clicklog` needs no permission for mouse events: it created both taps from a cmux shell.

`taplist.swift`: every event tap the window server holds.

```swift
import CoreGraphics
import AppKit

var count: UInt32 = 0
guard CGGetEventTapList(0, nil, &count) == .success else { print("CGGetEventTapList failed"); exit(1) }
var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
_ = CGGetEventTapList(count, &taps, &count)
let otherMouse: UInt64 = (1 << 25) | (1 << 26)
func name(_ pid: pid_t) -> String {
    if let app = NSRunningApplication(processIdentifier: pid)?.localizedName { return app }
    var buf = [CChar](repeating: 0, count: 1024)
    return proc_name(pid, &buf, 1024) > 0 ? String(cString: buf) : "?"
}
print("index  tapPoint  opts      enabled  mask                otherMouse  proc(pid)->target  avgLatency(us)")
for (i, t) in taps.prefix(Int(count)).enumerated() {
    let point = ["hid", "session", "annotated"][Int(t.tapPoint.rawValue)]
    let opts = t.options == .listenOnly ? "listen" : "active"
    let hitsOther = (t.eventsOfInterest & otherMouse) != 0
    print(String(format: "%3d  %-9@ %-8@ %-8@ 0x%016llx  %-10@ %@(%d)->%d  %.0f",
                 i, point, opts, t.enabled ? "yes" : "NO", t.eventsOfInterest,
                 hitsOther ? "YES" : "-", name(t.tappingProcess), t.tappingProcess, t.processBeingTapped,
                 t.avgUsecLatency))
}
```

`clicklog.swift`: every mouse-button event at HID and at session, with who posted it. `clicklog 60` stops after 60 s.

```swift
import CoreGraphics
import Foundation

let kinds: [CGEventType] = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .otherMouseUp]
let mask = kinds.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
for (label, point) in [("hid", CGEventTapLocation.cghidEventTap), ("session", .cgSessionEventTap)] {
    let name = strdup(label)
    guard let tap = CGEvent.tapCreate(tap: point, place: .tailAppendEventTap, options: .listenOnly,
        eventsOfInterest: mask, callback: { _, type, event, info in
            let where_ = String(cString: info!.assumingMemoryBound(to: CChar.self))
            print(String(format: "%@ %@ type=%d button=%lld sourcePID=%lld sourceState=%lld targetPID=%lld at=(%.0f,%.0f)",
                ISO8601DateFormatter().string(from: Date()), where_, type.rawValue,
                event.getIntegerValueField(.mouseEventButtonNumber),
                event.getIntegerValueField(.eventSourceUnixProcessID),
                event.getIntegerValueField(.eventSourceStateID),
                event.getIntegerValueField(.eventTargetUnixProcessID),
                event.location.x, event.location.y))
            return Unmanaged.passUnretained(event)
        }, userInfo: UnsafeMutableRawPointer(name)) else { print("\(label): tap refused"); continue }
    CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
    CGEvent.tapEnable(tap: tap, enable: true)
    print("\(label): listening")
}
setvbuf(stdout, nil, _IONBF, 0)
if let s = CommandLine.arguments.dropFirst().first, let t = Double(s) {
    DispatchQueue.main.asyncAfter(deadline: .now() + t) { exit(0) }
}
CFRunLoopRun()
```

How to read `clicklog`: `type=25` is `otherMouseDown` and `button=2` is middle. A `sourcePID` equal to `SkyComputerUseService`'s pid means Computer Use posted the event into the stream. **No line at all** while the target app visibly reacts means the event went around the stream, which is hypothesis 1.
