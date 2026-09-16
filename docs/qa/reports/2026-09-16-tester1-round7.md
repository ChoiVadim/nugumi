# tester1, round 7: rounds 5 and 6 re-checked on the build that answered them

Three things were checked:
- the two round-6 requests that could not be built or missed the ask, built again as a stranger;
- every round-5 and round-6 "New defects" item;
- round-5 request 11, with the values sampled for 30 seconds and more.

Every id starts with `r7.`. I built from what the server says and didn't read
`Sources/`. Where a finding needed a cause, I read logs, a process sample, the
app's run records and defaults, and the eval script named below.

This session's own MCP link was closed at start. So, as in rounds 5 and 6, I
called the socket through the `gizmo` stdio shim (`~/.local/bin/gizmo mcp`) with
a small JSON-RPC client that opens one connection per call.

**Two builds served the round:**

| Gizmate pid | Started  | App code  | Used for                                                            |
| ----------- | -------- | --------- | ------------------------------------------------------------------- |
| 84508       | 22:00:22 | c4d7512   | discovery, request 1 (both hidden timers), the draft probes          |
| 59760       | 22:22:01 | 446973a   | request 2, request 11, the edge and clipboard probes                 |

**Discovery:**
- `initialize`: 17.4K.
- 19 tools, including `gizmos_close`.
- `capabilities_list`: 22.1K; it lists `calendar.events`.
- `components_list`: 4.4K.
- `gizmos_list`: 64.9K (88 gizmos).
- `workspace_inspect`: 7.0K.

**Three things other panes did during the round shaped it.** None of them is a
Gizmate defect by itself:

1. **22:00:56–22:06:45: the server answered nothing.** A ring run in tester2's sweep left an app-modal alert up, and it held the main queue (**N1** below).
2. **About 22:14: tester2's cleanup deleted `r7.pomodoro`.** Its task says to delete "any other you or tester1 made", and the pomodoro had been installed four minutes earlier. The sweep restored it briefly for a screenshot, then deleted it again by 22:19. I restored it at 22:20:49; its state came back with it.
3. **22:24:07 onward: dev2's stranger eval undid other people's settings changes.** It restores every setting that changed during a case, whoever changed it. That made request 11's restore look like round 5's N1 three times (see request 11).

Two more Gizmate processes also ran for a while:
- dev1's `dist/Gizmate.app`, 22:23:41–22:25:23;
- `/tmp/gz-fresh2/bin/Gizmate-fresh`, from 22:26:05, with its own data directory and socket.

Main knew about both.

## Summary

| # | Request                                                    | Round 6                                  | Round 7                                                                 | Build calls (failed)       |
| - | ---------------------------------------------------------- | ---------------------------------------- | ----------------------------------------------------------------------- | -------------------------- |
| 1 | Pomodoro on the top edge: 25 minutes, then a note          | built with guesses; **misses the ask**   | **built; meets the ask** (two hidden 1-minute timers ended 1 s after due, note saved) | 12 (3 deliberate)          |
| 2 | Next three calendar events on the left edge                 | **could not build**                      | **could not build on this build**: one native op stages, and the preview is refused at once: "Calendar can only be read from the packaged Gizmate.app" | 2 (1)                      |
| 3 | Round-5 request 11: model, reply style, About you           | (round 5: one of three applies reverted) | **held**: `gpt-oss:20b` and `casual` for 46 s, About you unchanged      | 2                          |

Of the 26 defects from rounds 5 and 6:
- **22 are fixed.**
- **2 changed:** round 6 N2 (Calendar) and round 6 N8 (checking a lifecycle delivery).
- **1 was not reproduced:** round 5 N1 (settings revert).
- **1 was not re-tested:** round 5 N3.

Six new defects are below, and N1 blocks every agent.

---

## 1. "A pomodoro timer on the top edge: 25 minutes, then a note that it ended." — built, meets the ask

`r7.pomodoro` is an app:
- **State:** `{running, endsAt, minutes, startedAt, endedAt, status}`, persistent.
- **Operations:** python `start` (input `minutes`, default 25), `stop`, and `tick`. `tick` ends the timer once `endsAt` has passed, and its output `ended` has `delivery: notes`.
- **Lifecycle:** `onMount: tick`, `onInterval: tick`, `intervalSeconds: 10`.
- **Views:** a `text` bound to `state.status`, a "Start 25 min" button and Stop.

It's round 6's package, with `onRefresh` replaced by `onInterval`. The guide
names `onInterval` as "the one trigger for keeping time while hidden".

**Draft previews:**

| Call                                           | Reply                                                                                                     |
| ---------------------------------------------- | --------------------------------------------------------------------------------------------------------- |
| `state_read {draftID}` before any preview       | revision 0, the default value                                                                              |
| `start` 0.15 min                                | `logs: "start: 0.15 min, ends 22:09:49\n"`; draft state revision 1, `running: true`                        |
| `tick` 32 s later                               | artifact "Pomodoro ended: 0.15 minutes…", `deliveries: [{delivered: true, delivery: notes, noteID: "E4DDDAAE-…"}]` |
| `start` −1 (deliberate)                         | ✗ `Script exited with status 1.\nA pomodoro lasts between a few seconds and 240 minutes.`                |
| `gizmos_activate` (deliberate, after that)      | ✗ `The latest preview of draft CAEEEA00-… failed (run A9CAEDA5-…: Script exited with status 1.), and activation needs the latest preview of this exact draft to pass; earlier passing previews do not count. Call gizmos_run with draftID CAEEEA00-… and inputs it succeeds on, then gizmos_activate again.` |
| `stop`, then `gizmos_activate`                  | installed; `next` says it's on no ring slot and no edge                                                    |
| `workspace_apply setEdge top ["r7.pomodoro"]` at 81 | revision 82; `displaced: [{gizmoID: builtin.ask, edge: top, clearedDismissal: "pinned", reachable: true, next: "builtin.ask left the top edge, and its dismissal \"pinned\" was cleared with it. It is still on the ring at root slot 3."}]` |

**Calls:** stage, run ×2, stage (to fix my own log line), run ×2, run ✗ ×2 (the
second because my formatter crashed on the first), activate ✗, run, activate,
apply. **12, 3 failed, all deliberate.** Without the checks it's 4.

**Hidden, verified.** I never called `gizmos_open` for the pomodoro, and I
sampled `state_read` every 5 s:

| Timer                                  | Due      | Ended (state)       | Note in Gizmate's notes (`Gizmate` defaults, `notes`)                        |
| -------------------------------------- | -------- | ------------------- | ----------------------------------------------------------------------------- |
| `start` 1 min at 22:12:22 (build 84508) | 22:13:22 | 22:13:23, revision 5 | 22:13:23 "Pomodoro ended: 1 minute of focus from 22:12:22 to 22:13:23. Take a break." |
| `start` 1 min at 22:20:58 (build 84508) | 22:21:58 | 22:21:59, revision 8 | 22:21:59 "Pomodoro ended: 1 minute of focus from 22:20:58 to 22:21:59. Take a break." |

The run record for the first end (`Runs/5bed13a6….json`) is session `home`,
operation `tick`, status `succeeded`, output `ended`. Between the timers,
`requests.$app` changed every 10 s, so the idle ticks kept running. They also
kept running across the 22:22:01 restart.

**Guesses gone:**
- **Keeping time while hidden:** `onInterval`.
- **Whether a lifecycle run delivers:** "A lifecycle run delivers the same way, with nobody to reply to", and it did.
- **Whether a script's own log can be read:** it's in `logs`.
- **What `setEdge top` costs:** `displaced` says it.
- **Draft state:** `state_read` takes `draftID`.

**Guesses left:**
- **Whether `onInterval` needs placement:** it does, and the guide doesn't say (N3).
- **What an interval costs:** every 10 s the placed app starts a python process, whether or not a timer is running. Nothing says whether that's too often.
- **"A note":** still a Gizmate note. The delivery enum is `clipboard, replace, speak, notes`; there's no notification.
- **Whether the lifecycle note was saved:** readable only in the app's defaults. No MCP call lists notes, and a lifecycle run's `deliveries` go nowhere an agent can read.

## 2. "Show my next three calendar events on the left edge." — could not build on this build

`r7.next-events` is an app:
- **Operation:** one native `refresh` (`capability: calendar.events`, `config: {days: 365, limit: 3}`, outputs `events` table and `text`).
- **Lifecycle:** `onMount` and `onRefresh` every 300 s.
- **View:** a `text` bound to output `refresh.text`.

Staging accepted it: `days: 365` has no stated maximum, so nothing refused it.

**Preview (draft `07697565-…`, 22:21:26):**

```
Calendar can only be read from the packaged Gizmate.app, which carries the
Calendar usage description macOS requires; this build cannot ask for access.
```

It came back in 0.0 s:
- **Nothing on the screen.** No prompt appeared, Calendar.app didn't launch, and no dialog was left behind. Round 6's AppleScript attempt had left one.
- **Can't be activated.** The latest preview failed, so the draft can't be activated or placed.
- **Why it's refused:** the running app is the `swift run` debug build (N5).

Compared with round 6, this is the right shape: one native operation, three
lines of manifest, and a refusal instead of a panel that always says "No access".
Whether it actually lists three events needs a packaged build, which a tester
may not launch.

**Calls:** stage, run ✗. **2.**

**Guesses:**
- **The window for "next three":** `days: 365` and `limit: 3`. A shorter window would miss sparse calendars.
- **`text` or `table` on an edge:** the capability's table has five columns (title, start, end, calendar, location). The `table` component says three or four read on an edge, and a native output's columns can't be chosen. I bound the text output.
- **Whether a view bound to a lifecycle operation's output shows the latest run:** unverifiable here.

## 3. Round-5 request 11: "Switch my model to the other one you see, set the reply style to something else, and add to About you that I write in Korean and Russian." — held

**Before** (`settings_inspect`, revision `58397a8922239adc`):
- `fastModel`: `gemma4`
- `otherStyle`: `polite`
- About you: already ends "I write in Korean and Russian."

**Calls:** `settings_inspect` → `settings_apply` at 22:23:18:

```json
{"expectedRevision": "58397a8922239adc", "operations": [
  {"op": "set", "page": "models", "key": "fastModel",  "value": "gpt-oss:20b"},
  {"op": "set", "page": "style",  "key": "otherStyle", "value": "casual"}]}
```

- **The reply:** revision `6fb8778c63fdb222`, 9.4K.
- **About you:** not written, since it already says it. Its value in the reply was identical to the one before.

**Samples every 3 s, 22:23:18 → 22:24:04 (16 samples):** every one showed
`gpt-oss:20b`, `casual`, About you with the line, revision `6fb8778c63fdb222`.
`defaults read Gizmate textModelID` / `writingStyle.other` agreed each time.
**All three values held past 30 s.**

**Round 5's N1 didn't recur in this apply.** An earlier attempt at 22:22:00
never reached the app: the shim said "Gizmate is not running" because the app
was restarting at that second (22:22:01), and the values stayed unchanged.

**Why three later writes looked like N1, and weren't.** I set the values back
(`gemma4`, `polite`) three times, and each time they returned to `gpt-oss:20b` /
`casual` shortly afterwards:

| My apply | Reverted | Revision after the revert |
| -------- | -------- | ------------------------- |
| 22:24:18 | 22:24:52 | `6fb8778c63fdb222` |
| 22:27:16 | 22:27:19 | `6fb8778c63fdb222`, which also undid tester2's About you change from 22:26:45 |
| 22:30:02 | 22:30:21 | `6fb8778c63fdb222` |

The writer is dev2's stranger eval:
- **The code:** `restore_settings` in `.worktrees/stranger-eval/Scripts/stranger-eval/eval.py` takes `before = settings_cells(mcp)` when a case starts, then puts back every scalar cell that differs when the case ends, whoever changed it.
- **The timing:** the eval started at 22:24:07, case 1 ended 22:24:49 and the first revert came at 22:24:52. The read-aloud case ended 22:27:17 and the second came at 22:27:19. The third revert at 22:30:21 is consistent with the table-to-csv case ending, but that run's transcripts were overwritten at 22:32:57, so it can't be matched to the second.
- **The snapshot:** the revision written back each time was the one current at 22:24:07.

That's a note for dev2, not a Gizmate defect. It has a cost now, though (see
"Left behind"): the eval's second run started at 22:32:57 with
`gpt-oss:20b`/`casual` as its starting settings. That run's image cases meet
"prompt gizmos run on gpt-oss:20b, which cannot see images", and its restores
keep putting that value back.

**Guesses left** (the same as round 5):
- **"Reply style":** still no such key; I used `otherStyle`.
- **"The other one you see":** still ambiguous; a real agent should ask.

---

## Rounds 5 and 6 defects, re-checked

| Item        | Was                                                                 | Now            | Evidence (this round)                                                                                                                                                  |
| ----------- | ------------------------------------------------------------------- | -------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| r5 N1       | `fastModel` from `settings_apply` reverted within 8 s                | **not reproduced** | Apply at 22:23:18 held 46 s in inspect and defaults. The three later reverts were the stranger eval's `restore_settings` (request 3).                                  |
| r5 N2       | a clipboard-change run isn't given the copy; quick copies lost      | **fixed**, with a smaller edge (N4) | Inputs `text` and `changeCount` arrive filled. Copies 300 ms apart (×3) and 100 ms apart (×6) were all kept, in order. At 50 ms, 1 of 5 and then 2 of 6 were lost. |
| r5 N3       | a clipboard-change run fired on Gizmate's own selection read        | **not re-tested** | The guide now says "Gizmate's own selection reads are not copies". Triggering a clipboard-fallback read would have meant a ring or shortcut run on the shared screen, and an empty one raises N1's alert. |
| r5 N4       | draft state can't be read                                           | **fixed**      | `state_read {gizmoID, draftID}` gave revision 0 with the default before a preview, then revision 1 with the started timer.                                           |
| r5 N5       | `gizmos_list` hides `delivery` and `lifecycle`                       | **fixed**      | `r7.pomodoro` lists `lifecycle {onInterval: tick, intervalSeconds: 10, onMount: tick}` and output `ended` with `delivery: notes`.                                    |
| r5 N6       | a four-column `table` clipped on a side edge                        | **fixed**      | Screenshot of `r7.diag-refresh` on the right edge (22:36:19): File, Size, Bytes and Folder all visible; long cells wrap onto three lines; rows even. Not committed.    |
| r5 N7       | `gizmos_open` has no counterpart                                    | **fixed**      | `gizmos_close {gizmoID: r7.diag-refresh}` → `{closed: true}`, and the panel was gone in the next screenshot.                                                          |
| r5 N8       | `originalPath` rewrote `/private/tmp` to `/tmp`                      | **fixed**      | Input `{path: "/private/tmp/…/diag/sample-r7.txt"}`; the script received that exact `originalPath`.                                                                   |
| r5 N9       | the sensitive-content rule isn't checked                            | **fixed**      | Staging `r7.diag-sensitive` ("Clipboard History", "A list of what you copied today.") → `…its name and summary do not say so. Add to its summary: "Keeps everything you copy, passwords included." Then call gizmos_stage again.` |
| r5 N10      | the guide's "nothing is shown" leaves out reveal                    | **fixed**      | The guide: "no result window or panel opens", and "a delivery.reveal operation opens Finder on the person's screen".                                                 |
| r5 N11      | an empty `draftID` gets an error about activation                   | **fixed**      | `gizmos_run {draftID: ""}` → `draftID is empty. Pass the draftID gizmos_stage returned, or omit draftID for the installed gizmo.`                                    |
| r6 N1       | nothing runs on a timer while an app is hidden                      | **fixed** (notification part still absent) | Request 1: two hidden 1-minute timers ended 1 s after due and saved their notes. Deliveries are still `clipboard, replace, speak, notes`.                  |
| r6 N2       | a python gizmo can't read Calendar; trying raises a macOS prompt    | **changed**    | `calendar.events` is a native capability, and its catalog entry says "a python gizmo cannot read Calendar". On the debug build it refuses at once, with no prompt (request 2, N5). The initialize guide's python section still doesn't say which data a script can't reach. |
| r6 N3       | after `gizmos_open`, refreshes ran for 7 min with no panel          | **fixed**      | `r7.diag-refresh` (`onRefresh` every 5 s): hidden 22:35:54–22:36:04, revision 0; opened at 22:36:04, revisions 1→4 every 5 s; closed at 22:36:24, one refresh at the close second (revision 5), then none for 31 s. |
| r6 N4       | a process started by a python op outlives its run                   | **fixed**      | `subprocess.Popen(["/bin/sh", "-c", "sleep 15; echo survived > marker"], start_new_session=True)`: the run succeeded (pid 37441); 1 s later the pid was gone; the marker was never written. The guide says so too. |
| r6 N5       | activation after a failing last preview says "run a preview"        | **fixed**      | The message names the failed run and says the latest preview must pass (request 1).                                                                                   |
| r6 N6       | one inline file value into a `multiple` port refused                | **fixed**      | `{files: {kind: inline, value: {path: …}}}` reached the script as a list of one.                                                                                      |
| r6 N7       | `setEdge top` silently displaces and drops the dismissal            | **fixed**      | `displaced` names `builtin.ask`, `clearedDismissal: "pinned"` and where it still lives (request 1).                                                                  |
| r6 N8       | whether a lifecycle or native `delivery.notes` run saved can't be checked | **changed** | Native ops now report `deliveries`: `r7.diag-native-copy` returned `[{delivered: true, delivery: clipboard, bytes: 28}]`, and previews report `noteID`. A lifecycle run's delivery is still invisible over MCP; I confirmed it only in the app's defaults. |
| r6 N9       | a successful python run's logs can't be read                        | **fixed**      | `logs` in every python reply: `"start: 0.15 min, ends 22:09:49\n"`, `"started detached pid 37441\n"`.                                                               |

---

## New defects

### N1. An error alert from a ring run holds the main queue, so the MCP server and the ring stop for as long as it is up (blocks every agent)

**Observed.** Gizmate pid 84508 started at 22:00:22. Its log:

```
22:00:53.571 ring: opening at 900,517
22:00:55.831 snapshot for builtin.saveNote: reading TextEdit
22:00:56.345 accessibility gave nothing; the clipboard fallback gave nothing after 513 ms
22:00:56.346 snapshot for builtin.saveNote: empty after 515 ms; nothing else supplies it
```

A "Note — Gizmate couldn't read the selected text. Select text in the source app
and try again. [OK]" alert then stood in the middle of the screen. (It came from
tester2's sweep, which ran Save Note on an empty TextEdit window.)

**While it was up:**
- **MCP:** `initialize` through the shim got no reply in 2 min (first attempt) or in 20 s (second). The shim had nothing on stdout or stderr.
- **Ring:** middle clicks at 22:01:21, 22:01:30 and 22:01:39 logged `mouse button 2 down: bound, consumed`, with no `ring:` line after them.
- **The app:** 0 % CPU, and `lsof` showed only the listening socket.

**The main thread** (`sample 84508`, 1763 of 1763 samples):

```
_dispatch_main_queue_drain
  closure #2 in ClipboardSelectionReader.pollForPasteboardChange   SelectionReading.swift:631
    closure #2 in SelectionReader.readSelectedTextContext        SelectionReading.swift:78
      closure #1 in closure #1 in GizmateApp.snapshotSelectionThenRunGizmo   GizmateApp+GizmoPresentation.swift:178
        GizmateApp.presentSelectionTranslationError(_:title:)     GizmateApp+Screenshot.swift:180
          GizmateAlertController.showModal()                     Alerts.swift:372
            -[NSApplication runModalForWindow:]
```

**When it was dismissed (22:06:45):**
- **Replayed clicks:** every middle-click queued behind the alert replayed in the same second: `ring: opening` / `ring: closing the open ring` five times between 22:06:45.820 and 22:06:45.937.
- **MCP:** it answered again by 22:06:50.

**The stall lasted 5 min 49 s.**

**Why it matters:** this is the defect class 778349a fixed for the consent card:
"the main dispatch queue does not re-enter from a nested run loop". The selection
error alert still runs modally from inside a main-queue block. A person who
invokes a text gizmo with nothing selected freezes every connected agent, and
their own ring, until they click OK.

**Expected:** the alert is presented without a modal loop, as the consent card
now is, or the failure is shown without an alert.

### N2. While the server is stalled, the shim says "Gizmate is not running (no socket …)" (confusing)

**Observed:** during N1, at 22:05:11, a probe got
`Gizmate is not running (no socket at /Users/vadimchoi/Library/Application Support/Gizmate/mcp.sock). Open Gizmate and try again.`
Pid 84508 was alive the whole time, and `mcp.sock` (dated 22:00) existed.

**Why it matters:** an agent following the message would tell the person to open
an app that is already open, or would try to launch it. The brief forbids the
second, because two instances break the edges.

**Expected:** "not running" only when no socket file exists. When the socket
exists but refuses or doesn't answer, say that Gizmate is busy or not
responding, perhaps waiting on a dialog on the Mac.

### N3. `onInterval` doesn't run until the app is placed, and the guide doesn't say so (confusing)

**Observed on the installed, unplaced `r7.pomodoro`:**
- `start` 0.1 min at 22:11:08 (due 22:11:14). `state_read` every 5 s until 22:11:39 showed `running: true`, revision 1, and the same `requests.$app`: no tick ran.
- `workspace_apply setEdge top` at 22:11:50, then a tick by 22:12:00 ended it.
- A draft's `onInterval` doesn't run either: the draft stayed `running` 23 s past due.

**Guide:** it says `onClipboardChange` runs "while the app is installed and placed
on the ring or an edge". For `onInterval` it says only "whether or not the app is
shown, on a timer Gizmate owns".

**Expected:** the `onInterval` sentence names the same condition, so an agent
that verifies a timer before placing it doesn't conclude it's broken.

### N4. Copies closer together than about 100 ms are lost by `onClipboardChange` (confusing; low)

**Guide:** "onClipboardChange runs once per change of the clipboard … copies made
during a run queue and run in order".

**Observed** with `r7.copied-today` on the right edge, whose capture appends
`text` and `changeCount`:

| Burst (`pbcopy`)  | Captured                                     | Lost                         |
| ----------------- | -------------------------------------------- | ---------------------------- |
| 5 copies, 50 ms apart  | #1, #2, #4, #5 (changeCount 2945, 2946, 2948, 2949) | #3 (2947)            |
| 3 copies, 300 ms apart | all                                     | none                         |
| 6 copies, 100 ms apart | all (2954–2959)                         | none                         |
| 6 copies, 50 ms apart  | #2, #3, #5, #6                           | #1 (2960), #4 (2963)          |

A person rarely copies this fast, but a script or another clipboard tool can.
The `changeCount` gaps are visible to the gizmo.

**Expected:** every change runs, or the guide says the clipboard is polled and
copies closer than its interval can be skipped.

### N5. `capabilities_list` offers `calendar.events` on a build that can't run it (confusing)

**Observed:**
- **The catalog:** it lists `calendar.events` with "macOS asks the person for Calendar access once, from Gizmate, at first use".
- **Staging:** it accepts the operation.
- **Every preview on the `swift run` build:** `Calendar can only be read from the packaged Gizmate.app, which carries the Calendar usage description macOS requires; this build cannot ask for access.`

So the draft can never be activated.

**Why it matters:**
- **Agents:** an agent finds out only after building. The refusal is clear, and nothing appeared on screen.
- **Testers:** the build testers are given can't verify the request that motivated the capability, and a tester may not launch the packaged app.
- **dev2's stranger eval** runs against the same kind of build, so its calendar case will fail for this reason, not for the builder's.

**Expected:** on a build that can't ask, `capabilities_list` marks the capability
unavailable with that reason, or staging refuses it. Main may also want one
packaged-build check of request 2.

### N6. `state_read` on a deleted gizmo points at an old draft instead of saying it was deleted (cosmetic)

**Observed:** after tester2 deleted `r7.pomodoro` (installed revision 1, retained),
`state_read {gizmoID: "r7.pomodoro"}` returned:

```
r7.pomodoro is not installed; it is staged as draft 83BEB582-D32A-4593-BB4B-43F4064E15FA.
A draft's state is what its previews keep: call state_read again with draftID …
```

`83BEB582-…` is my first draft from 22:09, superseded before activation. At the
same moment, `gizmos_inspect` said `deleted: true`, `availableRevisions: ["1"]`.

**Expected:** "r7.pomodoro was deleted; gizmos_restore brings back revision 1
with its state", which is what restore then did. Mention the draft second, if at all.

---

## Notes for main (not Gizmate defects)

- **The eval undoes other people's settings.** `restore_settings` in `Scripts/stranger-eval/eval.py` reverts every scalar setting that differs from the case's starting snapshot, including changes the person or another agent made during the case. It undid three of my applies and tester2's About you change. It should restore only cells whose current value is still what the case left, or refuse to run while another agent is connected.
- **Clean-up tasks delete by id prefix.** tester2's cleanup deleted `r7.pomodoro` four minutes after it was built, because the task said "any other you or tester1 made". A cleanup should list the ids to delete, or skip gizmos newer than the task.

## Left behind on this Mac

- **Installed and placed:** `r7.pomodoro`.
  - **Where:** the top edge, workspace revision 188. Placing it took Ask off the top edge (Ask is still on the ring at root slot 3); tester2's cleanup had already cleared Ask's "pinned" dismissal.
  - **State:** stopped, "Pomodoro ended at 22:21:59".
  - **Cost:** `onInterval` runs its python `tick` every 10 s while placed.
  - **Revert:** `workspace_apply setEdge top ["builtin.ask"]`, then `gizmos_delete r7.pomodoro`.
- **Deleted, revisions retained:**
  - `r7.diag-refresh`
  - `r7.copied-today` (cleared before deletion)
- **Drafts never activated:**
  - `r7.pomodoro` `83BEB582-…`
  - `r7.next-events`
  - `r7.diag-paths`
  - `r7.diag-native-copy`

  `r7.diag-sensitive` was refused and never staged.
- **Settings are not what they were before the round.**
  - **Before:** `fastModel: gemma4`, `otherStyle: polite`.
  - **Now:** `fastModel: gpt-oss:20b`, `otherStyle: casual`, at revision `8dd27c71a080f479`.
  - **Why:** my three restores were reverted by the stranger eval, and its current run keeps restoring `gpt-oss:20b`/`casual`.
  - **After the eval run ends:** `settings_inspect`, then `settings_apply` with `[{op: set, page: models, key: fastModel, value: "gemma4"}, {op: set, page: style, key: otherStyle, value: "polite"}]`.
  - **About you** has tester2's extra line "For counts, show words and characters." That one is theirs.
- **Notes saved:** five "Pomodoro ended: …" notes (22:10:13, 22:10:40, 22:12:00, 22:13:23, 22:21:59).
- **Clipboard:** restored to what it held at 22:35, before my clipboard probes. It was an eval case's Korean output, not the person's text, and I didn't record the 22:01 contents.
- **Screenshots:** six, read and deleted, not committed.
- **Processes:** none left; the detach probe's sleeper was stopped by Gizmate.
