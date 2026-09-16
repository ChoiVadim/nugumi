# tester1, round 9: rounds 7 and 8 re-checked, MCP only

The screen was locked for the night. I made no pointer events, took no
screenshots, called no `gizmos_open`, and played no speech. Every id starts
with `r9.`. I built from what the server says and read no `Sources/` to build.
Where a finding needed a cause, I read run records, logs and one commit
message; each place says so.

This session's own MCP link was closed at start. As in rounds 5–8, I called the
socket through the `gizmo` stdio shim (`~/.local/bin/gizmo mcp`), one
connection per call. That shim is older than the app (see r7 N2 and "Notes for
main").

**One build served the round:** Gizmate pid 35502, started 00:03:02, binary
linked 00:03:09 on `be32ed1`.

**Discovery:**
- `initialize`: 20.8K (17.1K in round 8).
- 19 tools.
- `capabilities_list`: 16.2K. Every native capability carries `available`, and `calendar.events` is `available: false` with its reason.
- `components_list`: 4.3K.
- `gizmos_list`: 69.9K (119 gizmos), now with `reachable` and `next`.
- `workspace_inspect`: 1.9K.
- Settings: `fastModel` is `gpt-oss:20b`, and `general.speechUsesOpenAI` is `false`.

**A stranger eval ran for the whole round** (started 00:06:32). It filled More's
slots 0–12 and both side edges with `eval.*` gizmos, and it used the clipboard.
I held my clipboard probes until its `eval.copied-today` case had ended. When I
added `r9.load` to the left edge I kept its `eval.tally` there.

**Total:** 88 tool calls through the shim, 10 failed, all on purpose.

## Summary

**Task 1, the 16 defects from rounds 7 and 8:**

| Outcome                                              | Items                                                          |
| ---------------------------------------------------- | -------------------------------------------------------------- |
| **Fixed**                                            | r7 N3, r7 N5, r7 N6, r8 N5, r8 N6, r8 N8, r8 N9, r8 N10          |
| **Fixed over MCP; the on-screen half needs a screen** | r8 N1 (disk), r8 N2 (request 4 builds)                          |
| **Fixed in source; the shim agents use here is stale** | r7 N2                                                          |
| **Still there**                                      | r7 N4 (fast copies are skipped)                                  |
| **Changed, not verified**                            | r8 N7 (speak's voice: guide and setting changed, nothing played) |
| **Needs a screen, not re-tested**                    | r7 N1, r8 N3, r8 N4                                              |

**Task 2:** round 8's request 4 ("copy the selection as a Markdown quote with a
link to this page") could not be built then. **It builds now**, through
`frontWindow`, in 6 calls (1 deliberate failure), with 3 guesses left.

**Task 3, guesses on round 8's requests 1, 2, 5 and 7:** 18 in round 8, 15 now.

| #  | Request                              | Round 8 guesses | Round 9 guesses | Round 8 calls | Round 9 calls (failed) |
| -- | ------------------------------------ | --------------- | --------------- | ------------- | ---------------------- |
| 1  | Shorten the selection to half         | 3               | 3 (one narrower) | 8            | 5 (0)                  |
| 2  | A polite no to the selected email     | 5               | 5               | 7             | 8 (0)                  |
| 5  | CPU and memory on the left edge, live | 5               | **4**           | 10            | 6 (0)                  |
| 7  | Flight countdown on the top edge      | 5               | **3**           | 13            | 9 (1 deliberate)       |

- **Removed by the guide:** both requests' "where does a live value show", which is now "On an edge a resident is a tab showing its name, never a value".
- **Removed by circumstance:** request 7's "move the pomodoro off the top edge", because the top edge was empty this time.
- **Not reduced at all:** the guesses in requests 1 and 2.

Round 9's call counts leave out `gizmos_open` and `gizmos_close`, which a
locked screen rules out.

**Two new defects:**
- **N1:** two lifecycle runs of one app that overlap drop the state of whichever finishes second, and the message says it was kept.
- **N2:** a staging refusal suggests a fix no single run can perform.

---

## Rounds 7 and 8 defects, re-checked

| Item   | Was                                                                   | Now | Evidence (this round) |
| ------ | --------------------------------------------------------------------- | --- | --------------------- |
| r7 N1  | an error alert from a ring run holds the main queue: MCP and the ring stop | **needs a screen** | Reproducing it takes a ring or shortcut run with nothing selected, which means a posted click. Not re-tested. MCP answered in 0.0–0.1 s all round. |
| r7 N2  | a stalled server made the shim say "not running (no socket …)"         | **fixed in source; the installed shim is stale** | I compiled HEAD's `Sources/GizmoCLI` with `swiftc` into my scratchpad and pointed `--socket` at test sockets (details below the table). The shim every agent on this Mac runs, `~/.local/bin/gizmo` → `.build/arm64-apple-macosx/debug/gizmo`, was built at 18:35, before `2876d5d` (23:40). For a stale socket it still prints `Gizmate is not running (no socket at /tmp/r9-stale.sock)` and exits 1 with nothing on stdout. |
| r7 N3  | `onInterval` doesn't run until placed; the guide didn't say so         | **fixed** | The guide now says "while the app is installed and placed … the first run comes one interval after it is placed, and a draft never runs it". `r9.probe-watch` (`onInterval` every 5 s) behaved exactly so. Draft: one preview tick, then nothing for 12 s. Installed and unplaced: `ticks: 0`, revision 0, at 00:10:35, :40 and :45. Placed at 00:11:01: first tick 00:11:06, then 00:11:12. |
| r7 N4  | copies closer than about 100 ms are skipped by `onClipboardChange`     | **still there** | Marked `pbcopy` bursts, matched to run records by the `sha256` of `text` and `changeCount` (table below). The guide still says "runs once per change of the clipboard". |
| r7 N5  | `calendar.events` offered on a build that can't run it                  | **fixed** | `capabilities_list`: `available: false`, reason "Calendar can only be read from the packaged Gizmate.app…". Staging `r9.probe-calendar` → ✗ `Operation "refresh" uses calendar.events, which is not available on this copy of Gizmate: … capabilities_list says available: false for it; build without it.` |
| r7 N6  | `state_read` on a deleted gizmo points at an old draft                  | **fixed** | `state_read {gizmoID: r8.url-title}` → `r8.url-title was deleted. gizmos_restore with revision "1" (retained: "1"), at the revision workspace_inspect returns, brings it back with its state; then call state_read again.` For `r8.scratchpad` it named revision "2" and retained "1", "2". |
| r8 N1  | a clipboard watcher writes every copy to disk and shows the last one    | **fixed on disk; window needs a screen** | All 1,761 run records scanned. Every inline text or number input is `{notKept: {bytes, sha256}}` (158 records), including `r8.url-title`'s records that held "hello, not a link" and the eval's Korean sentence. No record holds either string. My watcher's new runs wrote `notKept` for both `text` and `changeCount`. File inputs (36 records) keep their copy, as the guide says. The Korean sentence survives only as `eval.polite-korean`'s output artifact, which is an output. |
| r8 N2  | "link to this page" needs AppleScript and an Automation prompt          | **fixed over MCP** | There's now a `frontWindow` acquisition, and the guide: "Never drive another application from the script with AppleScript or osascript … read what the front application shows through the selection or the frontWindow acquisition instead". Request 4 builds (below). What the Ring actually fills in needs a screen. |
| r8 N3  | a resident draws its first operation's inputs as an empty field         | **needs a screen** | The guide now says which inputs are drawn and how to avoid it: "no control, action input or lifecycle trigger supplies … bind every such input with a control or an action's inputs, and no field is drawn". Not seen. |
| r8 N4  | "Forms submit explicitly", but typing saved on every keystroke          | **needs a screen** | The guide and `form`'s summary now agree with each other: a form holds edits until its button, a form of state-bound controls with no action gets a Save button, a control in a stack or card writes state as the person edits, and a textarea shows up to five lines. Confirming it takes typing. |
| r8 N5  | a prompt's non-text output failed without naming output or shape        | **fixed** | **Staging:** a `collection` output → ✗ `output "dates" of prompt operation "run" is a collection, and a prompt answers in text: … Declare "dates" as text or markdown, or as a record with its fields spelled in the instruction; or keep the prompt's text and add a python operation…` (see N2). **Run:** a `record` output with an instruction that spelled no object → ✗ `The prompt was asked for one JSON object with info (record) and did not return one; it returned "[ { "info": "Hannah sent a message…" } ]". Spell that object in the instruction, for example {"info": …}, and run it again.` |
| r8 N6  | a file output outside the workspace: no output, path or fix named       | **fixed** | ✗ `output "report" of operation "run" is a file at /private/tmp/…/outside/r9-probe-out.txt, outside this run's workspace, so Gizmate cannot keep it as the output. Create an output file under GIZMO_WORKSPACE and return that path. A file made for the person somewhere else (their Desktop) stays where the script wrote it; return its path in a text output instead.` |
| r8 N7  | `speak` reads other languages right only with an OpenAI key             | **changed, not heard** | **Guide:** "speak reads the text in its own language, with a macOS voice picked for it (Korean in a Korean voice) or with OpenAI's voice when the person turned that on in Settings › General". **Setting:** `general.speechUsesOpenAI` is `false`. **Log:** the eval's read-aloud case went through macOS speech (`com.apple.ax.MauiTTSSupport`, built-in speakers) at 00:08:45, but it doesn't name the voice. I played nothing at night. |
| r8 N8  | "an app requires at least one view" wasn't in the guide                 | **fixed** | The guide: "An app needs at least one view … a watcher with nothing else to show … declares one text view bound to a state field saying what it did". Staging `views: []` still says only `$.views: An app requires at least one view`. |
| r8 N9  | `removeFolder` left ring gizmos nowhere and said nothing                | **fixed** | `removeFolder r9-tools` at 275 → `unplaced` named all four gizmos, each with `path ["6D6F7265-…", "r9-tools"]`, its index and `next`: "… It is on no ring slot and no edge now, so nobody can reach it; setRingSlot puts it in any free slot." More's slot 15 was emptied with it. |
| r8 N10 | a nested folder's path had to be worked out by hand                     | **fixed** | `setRingSlot path ["r9-tools"]` (deliberate) → ✗ `… "r9-tools" is at path ["6D6F7265-0000-4000-8000-000000000001", "r9-tools"]. Every folder by its path: ["6D6F…"] "More", ["6D6F…", "r9-tools"] "Round 9". path is folder ids from the root, never names.` `workspace_inspect` still lists folders flat, without a path, but the error and `unplaced` both give one. |

**r7 N2, the test sockets.** HEAD's shim answered each case correctly:

| Socket                                  | HEAD shim's answer                                                                                              |
| --------------------------------------- | ---------------------------------------------------------------------------------------------------------------- |
| none                                     | a JSON-RPC error in 0.6 s: `Gizmate is not running (no socket at …). Open Gizmate and try again.`                |
| a file nobody listens on                 | `Gizmate's socket at … exists but refused the connection. Either Gizmate is running and not accepting connections (it is busy, or a dialog on the Mac is waiting for the person: answer it and try again), or Gizmate quit without removing the socket (open Gizmate). Do not start a second copy while one is running.` |
| a listener that accepts and never answers | after 10.7 s: `Gizmate is running (its socket at … took the connection) but has not answered in 10 seconds. It is busy, or a dialog on the Mac is waiting for the person: answer it, then reconnect. Do not start a second copy of Gizmate.` |
| a server that answers `initialize` but takes 25 s over a `tools/call` | the answer arrived at 25.0 s, not cut off                                                         |

**r7 N4, the bursts.** `r9.probe-watch` was placed; copies were marked
`r9burst-<burst><n>`:

| Burst       | Gap   | Copies | Ran                           | Never ran                    |
| ----------- | ----- | ------ | ----------------------------- | ---------------------------- |
| A, 00:15:17 | 50 ms | 6      | A2, A3, A5, A6 (A6 failed, N1) | A1 (2986), A4 (2989)         |
| B, 00:15:21 | 100 ms | 6     | all (2992–2997)               | none                         |
| C, 00:15:26 | 20 ms | 5      | C3, C5                        | C1 (2998), C2 (2999), C4 (3001) |
| D, 00:15:30 | 300 ms | 3     | all                           | none                         |
| E, 00:16:34 | 1 s   | 10     | all (3007–3016)               | none                         |

The numbers in brackets are `changeCount`s. Round 7 lost 1 of 5 and 2 of 6 at
50 ms, so this is the same edge, not a new one.

---

## 2. Round 8 request 4: "Copy the selected text as a Markdown quote with a link to this page." — built

`r9.quote-link` is a python tool.

**Inputs:**
- `text`, type text, acquisition `selection`;
- `page`, type record, acquisition `frontWindow`.

**Output:** `quote`, markdown, `delivery: clipboard`.

**What the script does:**
1. It refuses an empty selection.
2. It refuses a `page` without `url`, naming the app.
3. It strips a trailing ` - <app>` (and anything after it, such as a profile) from the title.
4. It escapes `[` and `]` in the link text, and wraps a URL that holds spaces or parentheses in `<>`.
5. It prefixes every line with `> `, and writes a blank line as `>`.
6. It ends with `>` and `> — [title](url)`.

**Previews** (inline `text` and `page`, since the screen is locked):

| `page`                                                                                            | Result |
| ------------------------------------------------------------------------------------------------- | ------ |
| `{app: Finder, bundleID: com.apple.finder, title: Downloads}` (deliberate)                        | ✗ `Script exited with status 1.\nFinder is not showing a web page, so there is no page to link. Select the text in your browser and try again.` |
| `{app: Google Chrome, title: "Why [agents] make tools - Notes (2026) - Google Chrome - Work", url: https://example.com/notes/why-agents?ref=r9}`, two paragraphs | `> The best interface is no interface.\n>\n> The conversation you already have is the whole interface.\n>\n> — [Why \[agents\] make tools - Notes (2026)](https://example.com/notes/why-agents?ref=r9)`, `deliveries [{delivered: true, delivery: clipboard, bytes: 195}]`; `pbpaste` matched |
| `{app: Safari, title: Example Domain, url: https://example.com/}`                                  | `> Small tools beat big platforms when the person makes them.\n>\n> — [Example Domain](https://example.com/)`, 107 bytes to the clipboard; `pbpaste` matched |

**Activation** replied `reachable` and `next`: "r9.quote-link is installed
but on no ring slot and no edge, so nobody can reach it…". I placed it in the
Round 9 folder inside More.

**Calls:** stage, run ✗, run, run, activate, apply (shared with the other
placements). **6.**

**Guesses gone since round 8:**
- **How to get "this page":** the `frontWindow` acquisition.
- **Which browsers:** the guide lists them.
- **Whether an Automation prompt is acceptable:** the guide forbids scripting another app, and says why.

**Guesses left:**
- **The title's tail:** whether `frontWindow.title` ends with the browser's name. The guide says only "focused window's title". Chrome's window titles do, so I strip it.
- **Off a browser:** refuse, or quote without a link. I refuse, and name the app.
- **Link text:** the page title, falling back to the URL.

**Unverified:** what the Ring fills into `page` over a real browser, and
whether `text` and `page` come from the same app. That needs a screen.

## 3. Round 8 requests 1, 2, 5 and 7, built again

### Request 1, "Shorten the selected paragraph to half its length, keep the meaning." — 3 guesses (3 in round 8)

`r9.shorten` is a prompt tool:
- **Input:** `text`, acquisition `selection`.
- **Output:** `shortened`, text, `delivery: replace`.
- **Instruction:** measure in words for spaced languages and in characters for Korean, Japanese and Chinese; aim for 45–55%.

**Previews:**

| Paragraph           | Result                      |
| ------------------- | --------------------------- |
| English, 91 words    | 51 words (**56%**)           |
| Korean, 266 chars    | 156 chars (**59%**); it dropped "지난 분기 동안" |

Both replies said
`deliveries [{delivered: false, delivery: replace, reason: "A run over MCP has no selection to type over. From the Ring or a shortcut this output replaces the selection the run started from."}]`
and carried the text as the artifact.

**Calls:** stage, run ×2, activate, apply. **5.**

**Guesses:**
1. **Replace or show:** still a choice the request doesn't settle. **Narrower** than round 8, though: the guide now says what the person gets from the Ring (the text typed over the selection, and a brief confirmation for a tool whose every output has a delivery), and the reply names the skip.
2. **What "half" is measured in:** unchanged.
3. **"Half" is approximate:** unchanged. The model lands at 56–59%, and operations don't chain, so nothing can measure the result and try again.

### Request 2, "Turn the selected email into a reply that says no, politely." — 5 guesses (5 in round 8)

`r9.polite-no` is a prompt tool:
- **Input:** `email`, acquisition `selection`.
- **Output:** `reply`, text, `delivery: clipboard`.

**First instruction:**
- **English invitation:** a correct four-sentence reply, signed "Best, Vadim". The email opened "Hi Vadim".
- **Korean meeting request:** the model **invented a reason** ("일정이 이미 충돌하고 있어") and **changed the date** from "다음 주 목요일" to "이번 주 목요일".

**Second instruction** (give no reason, restate no dates or places):
- **English email with no name for the person:** no signature.
- **Korean request:** no reason and no date, but lines end in two spaces: `감사드립니다.  \n`.

Every preview's clipboard delivery was `delivered: true`.

**Calls:** stage, run ×2, stage, run ×2, activate, apply. **8.**

**Guesses (all five still there):**
1. **Clipboard or replace:** a reply shouldn't type over the email it answers.
2. **Length and warmth.**
3. **Language:** the email's.
4. **Signature:** the guide names About you only as a Settings page, and never says whether a prompt gizmo sees it. The probe suggests it doesn't. The reply to Jordan, where nothing named the person, came back unsigned, though About you starts "My name is Vadim".
5. **Trailing spaces:** the Korean reply's Markdown line breaks still reach the clipboard, even with "no trailing spaces" in the instruction. Nothing in one run can strip them.

### Request 5, "Show the current CPU and memory load on the left edge, live." — 4 guesses (5 in round 8)

`r9.load` is an app:
- **Operation:** python `sample`, with `psutil` declared in the PEP 723 header.
- **Output:** `load`, text.
- **Lifecycle:** `onMount`, and `onRefresh` every 3 s.
- **View:** a `text` bound to `sample.load`.

**Previews (3):**
- CPU 27%, 26%, 31%; memory 81–82% (29.3–29.7 of 36 GB). `top` at the same moment said 36% (27.2 user + 9.0 sys).
- The log showed `Installed 1 package in 3ms`.

**Placement:** `setEdge left ["r7.pomodoro", "eval.tally.0917000633", "r9.load"]`.
While it sat hidden on the edge (00:18:29–00:20:12), no `home` run of
`r9.load` started, as `onRefresh` "while shown" says.

**Calls:** stage, run ×3, activate, apply. **6.**

**Guesses:**
- **Gone: where "live" shows.** The guide: "On an edge a resident is a tab showing its name, never a value: its views, and a live number in them, show only while its panel is open."
- **Left: interval.** Each refresh is a python process. Nothing says what 3 s costs, or what's too often.
- **Left: what "memory load" means.**
- **Left: whether a view bound to a lifecycle operation's output shows the latest run.** Round 8 saw it by eye; the guide doesn't say.
- **Left: Mac Usage.** It's in `gizmos_list` (`tool.EA1AADBF-…`, "Shows live CPU, memory, …"). A careful agent would offer to place that first.

### Request 7, "Count down to my next flight: 2026-10-03 09:40, on the top edge." — 3 guesses (5 in round 8)

`r9.flight` is an app:
- **State:** persistent `{departure: "2026-10-03T09:40"}`.
- **Operation:** python `tick`.
- **Lifecycle:** `onMount`, and `onRefresh` every 30 s. The guide calls `onInterval` the trigger for keeping time *while hidden*, and a countdown only needs to be right while shown.
- **View:** `text`.

**Previews:**
1. `16 days 9 h 26 min to your flight\nSat 3 Oct, 09:40` at 00:14, which is correct.
2. **Bad date (deliberate):** `state_update {draftID, expectedRevision: 0, value: {departure: "3 Oct 9:40"}}`, then run → ✗ `Script exited with status 1.\nThe flight time '3 Oct 9:40' is not a date like 2026-10-03T09:40.`
3. **Fixed:** `state_update` at revision 1, then the run passed.

**Placement:** `setEdge top ["r9.flight"]` on an empty top edge. Nothing was
displaced.

**Calls:** stage, run, state_read, state_update, run ✗, state_update, run, activate, apply. **9.**

**Guesses:**
- **Gone: where the countdown shows.** The same guide sentence as request 5.
- **Gone: moving the displaced pomodoro.** The top edge was empty this time, so this went by circumstance, not by the guide.
- **Left: time zone.** This Mac's; a flight time is local to its airport.
- **Left: precision.** Minutes, every 30 s.
- **Left: what shows after departure.** I show "left at" for 12 hours, then "That flight has flown".

### What would remove the most of what's left

1. **Say what a prompt gizmo is given besides its input:** About you, the reply style, the dictionary, today's date. That settles request 2's signature and round 8 request 3's relative dates.
2. **Say that a view bound to an operation's output shows its latest run, and what a refresh costs** (one python process each). That settles request 5's two remaining questions about the view.
3. **Trim a text output before it's delivered,** or say that a model's Markdown line breaks reach the clipboard. That settles request 2's trailing spaces.

---

## New defects

### N1. Two lifecycle runs of one app overlap, and the one that finishes second fails and drops its state; the error says the result was kept (wrong result: silent data loss)

**Setup:** `r9.probe-watch` is an app with persistent state and two triggers:
- `onInterval: tick` every 5 s, which adds to `ticks`;
- `onClipboardChange: capture`, which appends `[changeCount, marker, time]` to `copies`.

Both are python operations that return the whole new state, as the guide says:
"Python receives the current state and may return a replacement".

**Observed, revision 1 (`tick` takes about 0.1 s).** In burst A at 00:15:17, the
`capture` run for A6 (changeCount 2991) failed:

```
This item changed while the operation was running. The result was kept in its run history.
```

That second's `tick` run succeeded. A6 is missing from `copies`.

**Observed, revision 2 (`tick` sleeps 3 s, to widen the window).** I copied once
a second, 00:16:34–00:16:43. All ten `capture` runs succeeded. Both `tick` runs
that overlapped them failed with the same message:

| `tick` run (started → ended) | Overlapping `capture` runs         | Status |
| ---------------------------- | ---------------------------------- | ------ |
| 00:16:33 → 00:16:36           | E1, E2, E3 (00:16:34–36)            | failed |
| 00:16:39 → 00:16:42           | E6–E9 (00:16:39–42)                 | failed |
| 00:17:41 → 00:17:44           | a clipboard delivery from my `r9.polite-no` preview (00:17:44) | failed |
| 00:18:03 → 00:18:06           | two clipboard deliveries from `r9.polite-no` previews (00:18:03, 00:18:04) | failed |

**What `state_read` shows:** `tickTimes` jumps from 00:16:23 to 00:16:44, so the
two ticks during the copies are simply gone. Over 9 minutes, the one app had 5
failures like this: 4 ticks and 1 capture. The last two came from ordinary
copies, not from a test burst.

**The failed run's record** (`Runs/…json`, the A6 capture) has
`"status": "failed"`, that error and `"outputs": {}`, and no state. So "The
result was kept in its run history" isn't true, and no MCP call shows the
dropped state either.

**Why it matters:**
- **The guide's own shapes mix triggers on one state:** a pomodoro's `onInterval` tick and its Start button; a clipboard list with a timer that prunes it; an `onRefresh` and a button.
- **Whichever finishes second loses its write,** and nobody learns of it. A lifecycle run has nobody to reply to.
- **The guide promises a queue** ("copies made during a run queue and run in order", "a run still going at its next due time is not stacked"). Each trigger is queued only with itself, not with the app's other runs.

**Expected:**
- **Serialize:** runs of one app instance that may return state run one at a time, on one queue for every trigger and action.
- **Or re-apply:** a state returned against an older revision is re-run on the current state.
- **Failing both:** the guide says it, and the record keeps the state it dropped, as its message claims.

### N2. Staging's collection refusal suggests "a python operation that turns it into the collection", which no single run can do (confusing; low)

**Observed:** staging a prompt with a `collection` output (r8 N5 row) ends:

```
… or keep the prompt's text and add a python operation that turns it into the collection. Call gizmos_stage again.
```

The guide says the same ("a python operation turns the prompt's text into one").

**The conflict:** the guide also says "one run executes exactly one operation,
and operations never chain: no output feeds another operation's input in the
same run", and "The Ring and a shortcut run a tool's first operation". So for
round 8's request 3, extracting dates from the selection into a list:
- **As a tool:** following the suggestion can't produce the collection from the Ring at all.
- **As an app:** it takes two runs, where a button's action binds the prompt's output into the python operation's input. Nothing says how.

**Expected:** the refusal says how the two operations meet (in an app: an
action whose `inputs` bind `{source: output, operation, name}` of the prompt).
Or it drops the python suggestion for a tool, where text or markdown is the
answer.

---

## Notes for main (not Gizmate defects)

- **The shim on this Mac is stale.**
  - **What:** `~/.local/bin/gizmo` links to `.build/arm64-apple-macosx/debug/gizmo`, built at 18:35. `swift run Gizmate` doesn't rebuild it.
  - **Effect:** every connected agent and the stranger eval (`GIZMO` defaults to `.build/debug/gizmo`) still runs code from before `05794b9` and `2876d5d`, so r7 N2's fix hasn't reached anyone here.
  - **Fix:** one `swift build --product gizmo` after the next restart delivers it.
  - **How I tested:** I compiled HEAD's shim into my scratchpad with `swiftc` and didn't touch `.build`.
- **The eval spoke aloud at night.** Its read-aloud case played speech on the built-in speakers at 00:08:45, while the screen was locked for the night.

## Left behind on this Mac

- **Deleted, revisions retained:**
  - `r9.probe-watch`: revisions 1 and 2.
  - `r9.quote-link`, `r9.shorten`, `r9.polite-no`, `r9.load`, `r9.flight`: revision 1 each.

  `gizmos_inspect` says `deleted: true` for each. No `r9.` run started after 00:20:13.
- **Drafts never activated:**
  - `r9.probe-record` `E1409D1C-…`;
  - `r9.probe-outside` `4A0B43C2-…`;
  - the superseded `r9.polite-no` draft `1F7190C7-…`.

  `r9.probe-calendar`, `r9.probe-dates-collection` and `r9.probe-noview` were refused at staging and have no draft.
- **Workspace (revision 282):**
  - **Round 9 folder:** removed, and More's slot 15 is empty again.
  - **Top edge:** empty.
  - **Left edge:** `r7.pomodoro`, `eval.tally.0917000633`.
  - **Right edge:** `eval.copied-today.0917000633`, `eval.downloads-biggest.0917000633`.

  The eval's gizmos are the eval's to clear.
- **Clipboard:** restored to what it held at 00:15, which is the eval's CSV output, not the person's text.
- **Files:** a 5-byte probe file in my scratchpad. Nothing on the Desktop.
- **Run records:** about 150 `r9.` records, every inline input `notKept`.
- **Not touched:** no notes saved, no settings changed, nothing spoken, no screenshots, no pointer events.
