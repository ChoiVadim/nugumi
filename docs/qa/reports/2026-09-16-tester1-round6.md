# tester1, round 6: ten new strangers

Ten requests nobody had tried. I built each one using only what the server says:
the `initialize` instructions, `capabilities_list`, `components_list`, the tool
descriptions, `gizmos_list` and `workspace_inspect`. I didn't read the repo.
Every id starts with `r6.`.

This session's own MCP link was closed at start, so I called the socket through
the `gizmo` stdio shim (`~/.local/bin/gizmo mcp`) with a small JSON-RPC client
that opens one connection per call, as in rounds 3 and 5. That isn't a defect.

**Three builds served the round:**

| Gizmate pid | Started  | Commit    | Used for                                     |
| ----------- | -------- | --------- | -------------------------------------------- |
| 43860       | 21:12:41 | 3de0aff   | discovery, requests 1–2                      |
| 61639       | 21:18:21 | af84403   | requests 3–10 and the pomodoro checks         |
| 98995       | 21:32:24 | 7315d50   | the `gizmos_list` re-check and cleanup        |

Drafts staged before a restart were still there after it, as the guide says.

**Discovery cost `initialize` plus 5 calls, counted once:**
- `initialize`: 14.6K.
- `capabilities_list`: 14.4K.
- `components_list`: 3.6K.
- `gizmos_list`: 41.3K (78 gizmos).
- `workspace_inspect`: 3.6K.
- `settings_inspect`: to see whether Fast can see images, for request 10. It's `gemma4`, which can.

## Summary

| #  | Request                                       | Result                                            | Build calls (failed) |
| -- | --------------------------------------------- | ------------------------------------------------- | -------------------- |
| 1  | Fix grammar, replace in place                 | built with guesses; replace can't be previewed    | 4                    |
| 2  | Polite Korean → clipboard                     | built with guesses                                | 5                    |
| 3  | Selected list → Markdown table                | built with guesses                                | 4                    |
| 4  | Explain the selected error                    | built                                             | 4                    |
| 5  | Amount → won at today's rate (network)        | built with guesses                                | 12 (2 deliberate)    |
| 6  | Rename selected file to date + name           | built with guesses                                | 15 (8: 3 shape, 2 deliberate, 3 activation) |
| 7  | Pomodoro on the top edge, note when it ends   | **built with guesses; misses the ask**            | 6                    |
| 8  | Next three calendar events, left edge         | **could not build**                               | 6 (0 failed; 3 drafts, none works) |
| 9  | Dictate a note and save it                    | built with guesses; dictation can't be previewed  | 6 (1 deliberate)     |
| 10 | Chart screenshot → one-sentence trend         | built                                             | 5 (1, my fixture)    |

**Totals:** 67 build calls, 12 failed. Of the 12, 5 were deliberate checks, 1
was my missing fixture, and 6 came from the server's rules (N5, N6).

"Build calls" counts every stage, run, activate and apply, plus any failed call
on the way, as in round 5. It doesn't count checks made only to verify
behaviour: `state_read`, `gizmos_open`, `artifacts_list`, runs of the installed
gizmo, and the `r6.diag-detach` probe.

**Placement needed a decision the request doesn't settle.** The root ring
(8/8) and "More" (16/16) were full, and "Round 3" had 7 free slots for 9 new
gizmos. So I made folder `r6-folder` ("Round 6") at More index 10. That slot
held `r3.word-char-count`, which I moved into the new folder as slot 0 so it
stays reachable. A real agent would have to ask which slot to give up.

**Round 5 findings, re-checked:**
- **Fixed on build 98995:** N5. `gizmos_list` now shows `"delivery": "replace"` on `r6.fix-grammar` and the whole `lifecycle` on `r6.pomodoro`. The guide's preview sentence now mentions reveal (N10).
- **Still open:**
  - N4: draft state can't be read. `state_read` no longer takes `draftID`, and no run reply carries state.
  - N7: `gizmos_open` has no counterpart, and it is worse than reported (N3 below).
- **Not re-tested:** N8, N9, N11 (commits 8402e5c and 2e42a54 landed mid-round).

---

## 1. "Fix the grammar of what I selected and replace it in place." — built with guesses

`r6.fix-grammar` is one prompt op `fix`:
- **Input:** `text` (acquisition `selection` only).
- **Output:** `fixed` (text, `delivery: replace`).
- **Instruction:** return only the corrected text, and keep the language, wording and line breaks.

**Preview (4.4 s):**
- **Input:** `"me and him goes to the store yesterday, and we buyed three apple's.\nIts a nice day"`.
- **Returned:** `"My friend and I went to the store yesterday, and we bought three apples.\nIt's a nice day."`
- **Deliveries:** `[{delivered: false, delivery: replace, reason: "A run over MCP has no selection to type over. From the Ring or a shortcut this output replaces the selection the run started from."}]`

The reason can be acted on and matches the guide. The model (`gemma4`) rewrote
"him" as "My friend" despite the instruction. That's the model, not the server.

Calls: stage → run → activate → apply (upsertFolder `r6-folder` + setRingSlot).
**4, none failed.** My client also sent the same apply a second time by accident.
It was refused with `The workspace is at revision 72, not 71. Call
workspace_inspect and retry…`, so stale revisions still fail with an actionable
error.

**Guesses:**
- **Whether replace works at all:** it's the whole point of the request, and nothing over MCP can preview it. The ring run belongs to a Codex session.
- **What replace does when the selection isn't editable** (a web page, a PDF): the guide doesn't say. So I left out `ask` as a fallback, since text typed into a panel has no selection to replace.
- **Whether a prompt gizmo sees Settings › Languages or About you:** the person "writes in Korean and Russian". Nothing says whether the model is told that, so I wrote "keep the original language" into the instruction.

## 2. "Make the selected text sound more polite, in Korean, and copy it." — built with guesses

`r6.polite-korean` is one prompt op `polish`:
- **Input:** `text` (`selection`, `ask`).
- **Output:** `korean` (text, `delivery: clipboard`).
- **Instruction:** translate into Korean if the text isn't Korean already, and use the 해요체 register (합니다체 if the text is already formal).

**Previews:**

| Input                                        | Returned (and `pbpaste`)                                   | Time  |
| -------------------------------------------- | ---------------------------------------------------------- | ----- |
| "Send me the report by tomorrow. I need it." | 보고서를 내일까지 보내주시면 감사하겠습니다. 제가 필요해서요.     | 7.8 s |
| "내일까지 보고서 보내. 필요해."                   | 내일까지 보고서를 보내주실 수 있으실까요? 저희가 꼭 필요해서요. | 9.0 s |

Both replies had `delivered: true`, and the clipboard held exactly the plain text.

Calls: stage, run ×2, activate, apply. **5.**

**Guesses:**
- **Which polite register:** 해요체 or 합니다체 is the person's call.
- **Whether Settings › Style applies:** the Style page has `emailStyle`, `workMessagesStyle` and `otherStyle` (currently `polite`), which sound like exactly this. Nothing says whether a prompt gizmo gets them, or whether I should read them and write them into the instruction.

## 3. "Turn the selected list into a Markdown table." — built with guesses

`r6.list-to-table` is one prompt op `tabulate`:
- **Input:** `list` (`selection`, `ask`).
- **Output:** `table` (markdown, `delivery: clipboard`).

**Preview (26.2 s):** a four-item grocery list became a three-column table:
`| Item | Size/Details | Price |` with one row per item. `pbpaste` held the raw
Markdown source, not rendered text.

Calls: stage, run, activate, apply. **4.**

**Guesses:**
- **Where the table goes:** the request doesn't say whether to replace the list, copy the table, or show it. I picked the clipboard. A table is only useful as text in a document, and the clipboard is the one delivery a preview can prove.
- **What a `markdown` output looks like in the result window:** rendered, or as source to copy? The guide doesn't say. If it's rendered, "show it" would leave the person with a picture of a table and no Markdown.

## 4. "Explain the selected error message and what to do about it." — built

`r6.explain-error` is one prompt op `explain`:
- **Input:** `error` (`selection`, then `screenshotText` for errors in dialogs that can't be selected).
- **Output:** `explanation` (markdown).
- **Instruction:** answer in two sections, "What it means" and "What to do".

**Preview (7.9 s):** a `ModuleNotFoundError: No module named 'requests'`
traceback came back as a correct two-section answer: the cause, the file named,
and `pip install requests` first.

Calls: stage, run, activate, apply. **4.**

**One small guess:** the answer language, for the same reason as request 1.
Settings says `targetLanguage: en`, and About you says Korean and Russian.

## 5. "Convert the selected amount to won at today's rate." — built with guesses

`r6.to-won` is one python op `convert`:
- **Inputs:** `amount` (`selection`, `ask`), and `currency` (text, optional, default `USD`) for amounts that name no currency.
- **Output:** `won` (text).
- **Script:** reads symbols, codes and words (`$`, `€`, `₽`, `JPY`, `рублей`…), parses both `1,234.50` and `1.234,50`, and fetches `https://open.er-api.com/v6/latest/<CUR>` with `urllib`.
- **Config:** `timeoutSeconds: 30`. `capabilities: ["network.http"]` is informational.

**Previews (0.2–0.3 s each; the network worked from the worker):**

| Input           | Returned                                                                   |
| --------------- | -------------------------------------------------------------------------- |
| `$25.99`        | `25.99 USD = ₩35,356` / `1 USD = ₩1,360.36, rate of 2026-09-16`             |
| `€1.234,50`     | `1,234.50 EUR = ₩1,936,737`                                                 |
| `19,99 рублей`  | `19.99 RUB = ₩323`                                                          |
| `1500 JPY`      | `1,500.00 JPY = ₩13,154`                                                    |
| `42`            | `42.00 USD = ₩57,135 … (USD assumed: the selection names no currency)`      |
| `Total: $1,299.00` | `1,299.00 USD = ₩1,767,110`                                              |

**Calls:** stage, run ×5, run ✗, stage, run ✗, run, activate, apply. **12, with 2
failures, both deliberate.**
- **First ✗:** "about a hundred bucks". The reply was the script's whole Python traceback.
- **Second ✗:** after I restaged to `raise SystemExit(message)`, it came back as `Script exited with status 1.\nNo amount found in “about a hundred bucks”.`

**Guesses:**
- **The currency when none is named:** a bare "42", or "$" (USD, CAD or AUD). That's the person's call; I made it an input with default USD and said so in the output.
- **How a script reports a failure the person reads:** the result contract has only `outputs` and `state`. Exiting non-zero with a message works over MCP, but nothing says what the Ring shows. It could be the message, the "Script exited with status 1." line, or a traceback.
- **Which rate source:** there's no guidance, and none is needed. Any key-free source works.

## 6. "Rename the selected file to today's date plus its name." — built with guesses

`r6.date-rename` is one python op `rename`:
- **Input:** `files` (file, `multiple`, `finderSelection`, `files`).
- **Output:** `summary` (text).
- **Script:** renames each `originalPath` to `YYYY-MM-DD <name>`. It skips a name that already starts with a date or would collide, and exits non-zero when the only file was skipped.

**Previews:**

| Input                                                  | Result                                                  |
| ------------------------------------------------------ | ------------------------------------------------------- |
| two scratchpad files (array)                           | both renamed on disk, 0.1 s                              |
| `{path: ~/Desktop/r6-rename-probe.txt}` (one object)   | ✗ `expects an array of file values; got an object … Call gizmos_run again with a file value.` (N6) |
| the same for ~/Downloads and a scratchpad file         | ✗ ×2, same                                               |
| the first array again (files already renamed)          | ✗ deliberate: `… is not a readable file. Pass an existing file's absolute path, or an artifact from artifacts_list.` |
| `[{path: ~/Desktop/…}]`, `[{path: ~/Downloads/…}]`     | both renamed; the worker can rename in Desktop and Downloads |
| `[2026-09-16 notes.md]`                                | ✗ deliberate: `Script exited with status 1.\nSkipped 2026-09-16 notes.md: it already starts with a date.` |
| `gizmos_activate`                                      | ✗ `Run a successful preview before activating: call gizmos_run with draftID 31C65B04-… first.` (N5) |
| `workspace_apply` (my script chained it)               | ✗ `No gizmo r6.date-rename exists.`                     |
| `gizmos_activate` again, to read the message           | ✗ same                                                   |
| `[invoice.pdf]`, then activate, apply                  | renamed; activated; placed                              |

Calls: **15, 8 failed.** The Desktop and Downloads probes were deleted afterwards.

**Guesses:**
- **Date format and separator:** `2026-09-16 report.pdf`, `2026-09-16_report.pdf` or `20260916-report.pdf` is the person's call.
- **Whether one file can go into a `multiple` port without an array:** the guide says "one artifact into a multiple port becomes a list of one", and an inline value isn't wrapped the same way (N6).
- **Whether the worker can rename in TCC-guarded folders:** it can, in Desktop and Downloads. The guide says "the user's own file … access", which turned out true here.
- **Whether to return the renamed file as a `file` output** so the result shows it with Reveal: the guide says output files are made under `GIZMO_WORKSPACE` and "a file a gizmo made has only path". A renamed original is neither, so I returned text. I didn't test what Gizmate does with an output path outside the workspace.

## 7. "A pomodoro timer on the top edge: 25 minutes, then a note that it ended." — built with guesses; misses the ask

`r6.pomodoro` is an app:
- **State:** `{running, endsAt, minutes, startedAt, status}`, persistent.
- **Operations:** python `start` (input `minutes`, default 25), `stop`, and `tick`. `tick` ends the timer once `endsAt` has passed and returns output `ended` (text, `delivery: notes`).
- **Lifecycle:** `onMount: tick`, `onRefresh: tick`, `refreshIntervalSeconds: 10`.
- **Views:** a stack holding a `text` bound to `state.status` ("Focus until 21:47 · 12 min left"), a "Start 25 min" button (constant `minutes: 25`) and Stop.

**Draft preview:** `start` with `minutes: 0.1`, then `tick` 6 s later. The reply
had output `ended` and `deliveries: [{delivered: true, delivery: notes}]`.

**Placement:** `setEdge top ["r6.pomodoro"]` at revision 77 → 78. The top edge
had held `builtin.ask`, pinned. The reply didn't say it had been displaced, and
its `pinned` dismissal was gone too (N7).

Calls: stage, run ×3, activate, apply. **6.**

**Does it do what was asked? Only if the panel is showing.**

| Test (installed gizmo)                                                        | Result |
| ----------------------------------------------------------------------------- | ------ |
| `start` with `minutes: 0.5` at 21:24:04, panel never opened; `state_read` every 10 s to 21:25:12 | Due 21:24:35; still `running: true`, revision 1, at 21:25:12. **No tick ran and no note was saved.** |
| `gizmos_open` at 21:25:29                                                      | The `onMount` tick ended it: "Pomodoro ended at 21:25", **54 s late**, and only because someone opened it. |
| `gizmos_open`, then `start` with `minutes: 0.4` at 21:30:31; sampled every 5 s | Due about 21:30:55; ended by 21:31:01 (the tick at 21:31:00). |

The guide is accurate: `onRefresh` runs "while shown". But a timer the person has
to watch isn't a timer. Nothing in the model runs at a time while an app is
hidden, and no delivery reaches the person as a notification (N1).

**The workaround exists, and a stranger will find it.** A python op can start a
detached `sh -c 'sleep …; …'`. The `r6.diag-detach` probe showed that process
outliving its run (N4). I didn't ship it: Gizmate can't see, stop or clean up
that process, and it can't save a Gizmate note.

**Guesses:**
- **What "a note" means:** a Gizmate note (`delivery: notes`) or a macOS notification. Only the first exists, so I used it.
- **How to end the timer while hidden:** it can't be done inside the model (N1).
- **Whether a lifecycle run's output delivery fires at all:** the guide doesn't say, and I couldn't confirm it over MCP (N8). The `onMount` tick did produce the `ended` artifact.
- **Whether to take the top edge from Ask:** the request names the top edge, and the top edge holds one gizmo. A real agent should say what it displaces; the server didn't tell me (N7).
- **How often a tick may run:** each tick starts a python process. There's no guidance on cost, and no view that counts down by itself, so the status shows "until HH:MM" and ticks every 10 s.

**Found while verifying:** after `gizmos_open` at 21:25:29, the tick ran every
~10 s, 40 runs, until the restart at 21:32:24. Screenshots at 21:28 and 21:31
showed no pomodoro panel anywhere on the screen (N3).

## 8. "Show my next three calendar events on the left edge." — could not build

The app I wrote:
- **State:** `{events, message, updatedAt}`.
- **Lifecycle:** `onMount` and `onRefresh` (300 s) run python `refresh`.
- **Views:** a stack titled by `state.message`, holding a `list` of `state.events` (`titleKey: title`, `subtitleKey: when`, `emptyText`).

Staging accepted every version. None of them can read the calendar:

1. **EventKit via `pyobjc-framework-EventKit`.**
   - **First preview (2.3 s):** `authorizationStatusForEntityType` was `notDetermined`.
   - **Restaged to report the request:** `requestFullAccessToEventsWithCompletion_` answered `granted: False, error: None` at once. No prompt appeared, and the status stayed `notDetermined`.
   - **Result:** the worker can never get Calendar access, and the person has nothing to allow. My own message ("Allow it in System Settings › Privacy & Security › Calendars") would have sent them looking for a switch that doesn't exist.
2. **AppleScript** (`osascript`, `tell application "Calendar"` … `every event whose start date …`).
   - **Preview:** hung until my 40 s timeout, and returned "Could not read Calendar: Calendar did not answer within 40 seconds."
   - **Side effects:** the preview **launched Calendar.app**, and it left a macOS dialog in the middle of the person's screen: **"“cmux” wants access to control “Calendar”. … A program running within cmux would like to use AppleScript."** It was still there at 21:31, on top of another session's work in Gizmate's Settings window. It names cmux because this debug build was started from cmux; the shipped app would presumably name Gizmate.
   - **Even if allowed:** `whose start date` doesn't expand repeating events, so a weekly meeting would be missing.
3. **Reading the database directly:** `~/Library/Group Containers/group.com.apple.calendar/` is `Operation not permitted`.

Calls: stage, run, stage, run, stage, run. **6, none failed** (every run
"succeeded" with an error message in its output). I didn't activate any of them.
A panel that always says "No access" is the half-built thing the product
statement says is worse than a refusal.

**What a stranger's agent should say:** "Gizmate can't read your calendar yet."
Nothing in the guide says so. It took three builds and a prompt on the person's
screen to find out (N2).

**Script logs didn't help:** in attempt 1, I printed the request result, but a
successful run's stdout goes nowhere I can read over MCP. I had to restage and
put the diagnostic into the output (N9).

## 9. "Dictate a note and save it." — built with guesses

`r6.dictate-note` is one native op `save`:
- **Capability:** `delivery.notes`.
- **Input:** `text` (acquisition `dictation`, label "Say your note").
- **Output:** `text`.

Before building, I checked that `builtin.dictate` ("Dictate text with your
voice") and `builtin.saveNote` ("Keep the selected text as a note") don't already
do this. Neither does both.

- **Empty-input run (deliberate):** refused at once with `needs input "text" (text; on the Mac it comes from dictation), and a run over MCP acquires nothing…`. Nothing opened on the Mac.
- **Two previews** with inline text: both succeeded in 0.0 s.

Calls: stage, run, run ✗ (deliberate), run, activate, apply. **6.**

**Guesses:**
- **How dictation ends:** silence, a key, or a click, and in which language. The guide says only "dictation = the microphone". It can't be previewed.
- **The note's title:** it is "the gizmo's name", so every dictated note is titled "Dictated Note". I named the gizmo for that. A title taken from the note's first line isn't possible.
- **Whether the note was saved:** a native `delivery.notes` run's reply has no `deliveries` entry, only `status: succeeded`, and nothing over MCP lists notes (N8).

## 10. "Take a screenshot of a chart and describe the trend in one sentence." — built

`r6.chart-trend` is one prompt op `describe`:
- **Input:** `chart` (image, acquisition `screenshot`).
- **Output:** `trend` (text).

Fast is `gemma4`, which can see images, so staging accepted it. The fixture was a
matplotlib line chart ("Weekly active users, 2026", Jan–Aug, 1200 → 2600, with a
dip in May).

- **First run ✗:** `… is not a readable file.` My fixture didn't exist yet. The error was clear.
- **Preview (10.7 s):** `Weekly active users from January to August show a strong overall increase, rising from approximately 1200 users to 2600 users, with the most notable exception being the slight dip in May to around 1500 users.` All correct.

Calls: stage, run ✗, run, activate, apply. **5.** No guesses. The guide
answered the vision question before the first stage.

---

## The three changes that would remove the most guesses

1. **Time and notification in the model.**
   - **Trigger:** a lifecycle trigger that runs while the app is hidden, at a time the app sets. For example, a run returns `wakeAt` in state and `onWake` runs then. Or `onSchedule` with a cron-like interval that doesn't depend on being shown.
   - **Delivery:** `notify` (a macOS notification) beside clipboard, replace, speak and notes.
   - **What it fixes:** request 7 (missed the ask; two guesses), and it removes the reason for the detached-process workaround (N4). It also serves "remind me at 5", "tell me when the download folder grows", and every timer-shaped request.
2. **Calendar as a native read capability, and one sentence on protected data.**
   - **Capability:** a closed-catalog capability, e.g. `calendar.events`, with inputs `days` and `limit` and a collection output. It would run EventKit inside Gizmate, which can hold the Calendars grant and ask once with its own usage description. By the product rule, the catalog grows when a request fails for lack of something, and request 8 did.
   - **Guide sentence:** "a python script cannot read Calendars, Contacts, Reminders or Photos, and AppleScript to another app asks the person on their screen."
   - **What it fixes:** request 8's three builds, and the prompt left on the person's screen.
3. **Make the run reply say what happened.** For drafts and installed gizmos alike, add:
   - **The state after the run:** round 5 N4, and requests 7 and 8 here.
   - **The tail of a script's stdout/stderr:** N9, request 8.
   - **A `deliveries` entry for native `delivery.*` operations:** request 9.
   - **Whether lifecycle runs deliver:** N8.

   Also say in the guide what the person sees when a python operation exits
   non-zero (request 5). Every "did it work?" guess this round was really "I
   can't see it".

**Runners-up:**
- **Which Settings a prompt gizmo receives** (Languages, About you, Style): guessed in requests 1, 2 and 4.
- **What a markdown output looks like in the result window:** request 3.
- **How dictation ends:** request 9.

---

## New defects

### N1. Nothing runs on a timer while an app is hidden, so a pomodoro can't end on its own (blocks a build)

**Request:** 7.
**Guide:** "onRefresh every refreshIntervalSeconds (1…86400) while shown". The
only trigger that runs while hidden is `onClipboardChange`.

**Observed:** `r6.pomodoro` `start` at 21:24:04 with 30 s. With the panel never
opened, `state_read` still showed `running: true` at 21:25:12. The end was only
noticed when `gizmos_open` ran `onMount` at 21:25:29, 54 s late.

**Expected:** "25 minutes, then a note" works without the person watching the
panel. See change 1 above. There's also no notification delivery; "a note" had to
be read as a Gizmate note.

### N2. A python gizmo can't read Calendar, and trying puts a macOS prompt on the person's screen (blocks a build)

**Request:** 8.

- **EventKit, draft `B2FE635F…`, then `0B6B9A43…`:** a full-access request answers `granted: False, error: None` at once with no prompt. The status stays `notDetermined`, and nothing appears for the person to allow.
- **AppleScript, draft `FE35575E…`:** the preview at 21:27:28 launched Calendar.app and raised "“cmux” wants access to control “Calendar”" in the middle of the screen. It hung for 40 s. The dialog was still up at 21:31, over another session's Settings window.

**Why it matters:**
- **Headless promise:** the guide says "A run over MCP is headless: nothing is acquired and no result window or panel opens". A system prompt isn't Gizmate's window, but the person meets it all the same, from a preview they never started.
- **No warning:** the guide says python runs "with the user's own file and network access", which reads as if Calendar data is reachable.

**Expected:** a native capability (change 2), or at least the guide saying these
stores can't be reached, so an agent refuses instead of trying.

### N3. After `gizmos_open`, an app kept refreshing every 10 seconds for 7 minutes with no panel on screen (wrong result)

**Call:** `gizmos_open {gizmoID: "r6.pomodoro"}` at 21:25:29 returned `{"opened": true}`.

**Observed:**
- **Runs:** from 21:25:29 to 21:32:15, `r6.pomodoro`'s `tick` ran every 10–11 s in session `home`. That's 40 runs, 40 python processes, visible as a new `requests.$app` id at every `state_read` and in the run records on disk.
- **Screen:** captures of the whole display at 21:28 and 21:31 showed no pomodoro panel and no top-edge panel at all. It's the only display.
- **End:** the ticks stopped only when Gizmate restarted at 21:32:24.

**Expected:** "while shown" means visible. Either the panel `gizmos_open` opens is
on screen and has a way to close (round 5 N7), or the refresh stops when it isn't
visible.

**Cost:** for round 5's `r5.downloads-biggest`, the same thing would be a
38,000-file walk every minute that nobody sees.

### N4. A process started by a python operation outlives its run, untracked (confusing)

**Probe:** draft `r6.diag-detach` ran `subprocess.Popen(["/bin/sh", "-c", "sleep 15; echo survived > <marker>"], start_new_session=True)`.

**Observed:**
- **21:23:16:** the run succeeded in 0.2 s. `pgrep` showed pid 76267 still alive.
- **21:23:34:** the marker file said `survived`.

**Why it matters:**
- **Workaround:** it's the obvious workaround for N1, so a stranger's agent will ship it.
- **Invisible to Gizmate:** the process has the user's full access and outlives `timeoutSeconds`. Gizmate doesn't know about it, so deleting the gizmo doesn't stop it, and anything it does happens outside every delivery and record.

**Expected:** the worker ends the run's process group when the run ends, or the
guide says background processes aren't supported. A real time trigger (N1) would
remove the reason to try.

### N5. Activation is refused after a deliberate failing preview, and the message tells you to preview, which you did (confusing)

**Sequence on draft `31C65B04…`:**
1. Three successful previews at 21:21:17 and 21:21:36.
2. One preview where the script refused an already-dated file, on purpose (`Script exited with status 1`).
3. `gizmos_activate` → `Run a successful preview before activating: call gizmos_run with draftID 31C65B04-… first.`
4. After one more successful preview, activation passed.

**So the rule is "the latest preview must succeed".** The guide says only "A
successful preview is required before activation".

**Why it matters:** the brief asks testers, and a careful agent, to check that a
gizmo refuses bad input. Doing that last locks the draft, and the message points
at something that was already done.

**Expected:** accept a draft with any successful preview of that fingerprint, or
say `the latest preview of this draft failed (<error>); activation needs the most
recent preview to succeed`.

### N6. One file value into a `multiple` port is refused, and the refusal asks for "a file value" (confusing)

**Call:** `gizmos_run {gizmoID: "r6.date-rename", draftID: …, inputs: {files: {kind: "inline", value: {path: "/Users/…/Desktop/r6-rename-probe.txt"}}}}`

**Returned:** `input "files" of operation "rename" expects an array of file values; got an object {"path":…}. Call gizmos_run again with a file value.`

**Two problems:**
- **The guide:** "Multiple ports take arrays; one artifact into a multiple port becomes a list of one". That reads as if one value is accepted, and an inline value isn't wrapped the way an artifact is.
- **The last sentence:** it asks for exactly what was sent.

**Expected:** wrap a single inline value as the artifact case does, or end with
`Call gizmos_run again with an array: [{"path": …}]`. This cost 3 failed calls.

### N7. `setEdge top` silently displaces what was there and drops its dismissal (confusing)

**Call:** `workspace_apply {expectedRevision: 77, operations: [{op: setEdge, edge: top, gizmoIDs: ["r6.pomodoro"]}]}`

**Returned:** revision 78, `top: ["r6.pomodoro"]`. `dismissalByGizmo` no longer had
`"builtin.ask": "pinned"`, and nothing in the reply said Ask had left the top
edge.

**Restore:** it took `setEdge top ["builtin.ask"]` plus `setDismissal builtin.ask
pinned` at revision 80 → 81, and I only knew the dismissal was needed because I
had kept the earlier inspect.

**Expected:** since the top edge holds one gizmo, the reply names what it
replaced and what setting went with it: `builtin.ask left the top edge (it is still
on the ring at slot 3); its dismissal "pinned" was cleared`. The guide already says
`setEdge` replaces the list. What an agent can't see is what the replacement cost.

### N8. Whether a lifecycle run or a native `delivery.notes` run saved its note can't be checked over MCP (confusing)

- **Lifecycle runs:** the `onMount` tick at 21:25:29 and the `onRefresh` tick at 21:31:00 each produced an `ended` artifact. `artifacts_list {gizmoID: "r6.pomodoro"}` shows only the draft preview's, because a lifecycle run is session `home` and the list is "this session's". Nothing says whether its `delivery: notes` ran.
- **Native ops:** `r6.dictate-note` previews reply with `status: succeeded` and no `deliveries` array. Prompt and python outputs with a delivery do get one.
- **Notes:** no MCP call lists notes.

**Expected:** runs that deliver say so in the same shape everywhere, and the
guide says whether lifecycle runs deliver.

### N9. A successful python run's logs can't be read over MCP (confusing)

**Guide:** "stdout/stderr are logs, never results."

**Observed:** a failed run's error carries stderr (request 5's traceback). A
successful run's output goes nowhere an agent can read. In request 8, the
EventKit request result I printed was invisible, so I restaged to put it into an
output.

**Expected:** the run reply carries the last few KB of stdout/stderr, or the guide
says where logs go.

## What worked

- **Build flow:** every tool that could be built took stage → run → activate → apply, 4 to 6 calls when nothing forced a detour.
- **Deliveries** reported themselves for prompt and python outputs: clipboard ×3 verified with `pbpaste`, notes from a draft tick, and replace skipped with a clear reason.
- **Missing inputs** over MCP were refused at once, naming the port and its acquisition. Nothing opened on the Mac.
- **Python:**
  - **Network:** the worker reached open.er-api.com in 0.2 s.
  - **Files:** it renamed files in ~/Desktop and ~/Downloads by `originalPath`.
  - **pyobjc:** it installed from a PEP 723 header with no prompt.
- **The vision check** was answered by the guide, and request 10 staged first time.
- **Stale revisions and unreadable file paths** failed with errors I could act on.
- **No consent card** appeared for any run or activation.

## Left behind on this Mac

- **Installed, all `reachable: true`, in ring folder "Round 6"** (`r6-folder`, More index 10):
  - Slot 0 holds `r3.word-char-count`, which used to sit at More index 10.
  - Then `r6.fix-grammar`, `r6.polite-korean`, `r6.list-to-table`, `r6.explain-error`, `r6.to-won`, `r6.date-rename`, `r6.dictate-note`, `r6.chart-trend` and `r6.pomodoro` (state: stopped).
  - Workspace revision 81.
- **Top edge:** `builtin.ask` restored and pinned again at 21:34:08. `r6.pomodoro` held the top edge from 21:23:34 to 21:34:08 and now lives in the ring folder only.
- **Drafts never activated:** `r6.next-events` (3 drafts) and `r6.diag-detach`.
- **On screen, for the person to answer:** the macOS dialog **"“cmux” wants access to control “Calendar”"**, if nobody has answered it yet. "Don't Allow" grants nothing. My osascript was killed at its timeout, so either answer changes nothing now. Calendar.app, which the preview launched, was quit at about 21:34.
- **Notes:**
  - Two dictated probes: "tester1 round 6: call the dentist on Friday and move the standup to ten." and "tester1 round 6: second dictated probe."
  - Up to three "Pomodoro ended: 0 minutes of focus from …" notes (21:23, 21:25, 21:31). Only the first is confirmed delivered (N8).
- **Clipboard:** restored to its pre-round contents. Previews copied two Korean sentences and the grocery table first. Clipboard residents such as `r5.copied-today` and `t2r4.clipboard-today` will have recorded them and the restore.
- **Files:** probe files only in my scratchpad. The Desktop and Downloads probes were created, renamed and deleted.
- **Network:** 7 GET requests to open.er-api.com.
- **uv cache:** `pyobjc-framework-EventKit`.
- **Processes:** the detached probe sleeper finished; none left.
- **Settings:** not changed.
- **Screenshots:** three taken for N2 and N3, deleted after reading, not committed.
