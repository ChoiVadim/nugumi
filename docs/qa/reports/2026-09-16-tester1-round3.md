# tester1, round 3: eleven strangers

Every build below used only what the server gives a stranger: the `initialize`
instructions, `capabilities_list`, `components_list`, the tool descriptions,
`gizmos_list` and `workspace_inspect`. No repo reads. Every id I made starts
with `r3.`.

**Three builds ran under this round.** The app restarted twice, so the same
request can behave differently depending on when it ran:

| Build | Gizmate pid, start | Requests that ran on it                                  |
| ----- | ------------------ | -------------------------------------------------------- |
| A     | 10484, before 19:34 | 1–4 (up to the disconnect)                              |
| B     | 40614, 19:42:37    | 4 (placement), 5–8, 9 (stage)                            |
| C     | 68846, 19:49:42    | 9 (preview onward), 10, 11, and every re-check marked "C" |

The guide on A and B is the same 3,012-character text. On C, `initialize`
carries a rewritten guide ("Identity", "Capabilities", "Acquisition",
"Lifecycle", …), and `capabilities_list` / `components_list` now point to it.
Many of my A/B guesses are answered on C. Each section says which of them still
stand.

The session's MCP connection dropped at the 19:42 restart, and I can't type
`/mcp`, so from then on I called the same server through the `gizmo` stdio shim
(`~/.local/bin/gizmo mcp`) with a small JSON-RPC client: same socket, same
tools. That isn't a defect.

Discovery cost is 4 calls (`capabilities_list`, `components_list`,
`gizmos_list`, `workspace_inspect`), counted once and not repeated below.

## Summary

| #  | Request                               | Result                                   | Build calls (failed) |
| -- | ------------------------------------- | ---------------------------------------- | -------------------- |
| 1  | Count words and characters            | built with guesses                       | 5 (1)                |
| 2  | Translate to Korean → clipboard       | **could not build as asked**             | 10 (1) + 5 diagnostic |
| 3  | Three-bullet summary                  | built                                    | 5                    |
| 4  | Open the selected file's folder       | **could not build (wrong result)**       | 11 (3, 1 lost to restart) |
| 5  | Read the selection aloud              | built                                    | 5                    |
| 6  | Screenshot of a table → CSV clipboard | built with guesses                       | 9 (1)                |
| 7  | Everything I copy today, right edge   | built with guesses, **misses the ask**   | 7 (1)                |
| 8  | Clickable tally, left edge            | built                                    | 7                    |
| 9  | Biggest files in ~/Downloads, edge    | built with guesses                       | 5                    |
| 10 | Ask me a question → new note          | built with guesses                       | 6                    |
| 11 | Model, reply style, About you         | built with guesses; UI check pending     | 2                    |

---

## 1. "Count the words and characters in what I selected." — built with guesses

`r3.word-char-count`: one `python` op `run`, input `text` (`selection`, `ask`),
output `result` text. The preview of "The quick brown fox jumps over the lazy
dog." returned `9 words, 44 characters (36 without spaces)`. It sits in the ring
folder "More".

Calls: `gizmos_stage` → `gizmos_run` → `gizmos_activate` →
`workspace_apply` ✗ → `workspace_apply`. **5, 1 failed.**

Failed call (build A):
`workspace_apply {expectedRevision: 32, operations: [{op: setRingSlot, path: [], index: 8, item: {kind: gizmo, id: r3.word-char-count}}]}`
→ `The Ring slot index is invalid.` The root ring has 8 slots, all full. The
message doesn't say the limit or suggest a folder. The retry at
`path: ["6D6F7265-…0001"], index: 10` (the "More" folder) worked.

Guesses:
- id format, what `revision` holds, and `origin`. *(Answered on C: `<yourname>.<slug>`, a label you choose, "user".)*
- Whether Python needs `execution.trusted-local` declared. The A guide names it, but staging with `capabilities: []` passed and no consent appeared. *(Answered on C: it's implied.)*
- What `icon` is (SF Symbol name?) and whether it's validated. **Still unanswered on C.** Every request below guessed this too.
- Root ring capacity, what `path` means, and whether `setRingSlot` inserts or replaces. **Still unanswered on C** (see F6).
- Which operation the ring runs. I only learned that the default is `run` from request 2's error. **Still unanswered on C.**

## 2. "Translate the selection to Korean and put it in my clipboard." — could not build as asked

A single run can't both produce a prompt's text and deliver it. An operation
has one runtime, `gizmos_run` runs one operation, and the manifest has no step
that chains an output into `delivery.clipboard`. I tried three shapes:

1. **Two ops, `translate` (prompt) and `copy` (native `delivery.clipboard`).**
   Staging accepted it. `gizmos_run` without `operationID` failed:
   `r3.korean-to-clipboard has no operation "run"; its operations are translate, copy.`
   The message is actionable, but it's the only place the default op name
   appears. Running `translate` alone worked, and nothing ran `copy`.
2. **One prompt op `run` with `capabilities: ["delivery.clipboard"]`.**
   Staging accepted it silently. On build A the preview took **157 s**
   (10:36:41 → 10:39:05) and produced `{"source" : "좋은 아침입니다. …"}`. It
   copied nothing. On build C the same shape (`r3.diag-prompt-capability`)
   took 3.2 s, returned plain Korean, and still copied nothing. The C guide
   calls unrecognised capability strings "informational", but
   `delivery.clipboard` is a real native catalog name, so a stranger reads the
   declaration as "this op copies". See F2.
3. **App: `run` (prompt, markdown output) plus `copy` (native), with a Copy
   button bound to `run`'s output.** I previewed `run`, then `copy` with
   `{text: {kind: artifact, artifact: {id: <run output>}}}`. The clipboard
   received **`{\n  "source" : "어제 도와주셔서 감사합니다."\n}`** (build A,
   see F3). This is what's installed, in the ring folder. It takes two clicks
   instead of one, and it isn't what the person asked for.

Calls: stage ×3, run ×5 (1 failed), activate, apply = **10**, plus 5
diagnostic runs to confirm F3.

Guesses: which op the ring runs; whether operations chain by matching port
names; whether `capabilities` on a prompt op attaches a delivery; whether an
app belongs on the ring at all (`workspace_apply` accepted it). **Still
unanswered on C:** chaining, and which op the ring runs.

## 3. "Summarise the selected text in three bullets." — built

`r3.three-bullets`: a prompt op with `markdown` output `summary`. Two previews
each returned exactly three correct bullets. It's in the ring folder.

Calls: stage, run, run, activate, apply. **5.** Guess: whether `markdown`
renders as bullets in the ring's result panel. I can't see that over MCP.

## 4. "Open the folder that contains the file I selected in Finder." — could not build (wrong result)

`r3.reveal-in-finder`: a Python op, input `file` (`files` acquisition), running
`open -R <path>`. There's no native reveal action in the catalog.

Calls (build A): stage → run ✗ → run ✗ → stage `r3.diag-file-input` → run ✗ →
`artifacts_list` → run ✓ → activate → apply (lost to the restart) → inspect →
apply. **11: 3 failed, 1 lost.**

Failed calls (build A): `gizmos_run` with
`{file: {kind: inline, value: {path: "<scratchpad>/sample.txt"}}}`, then again
with `/Users/vadimchoi/Documents/vadim/translater/README.md`. Both returned
`The result file is outside this run's allowed files.` The diagnostic draft
only echoes its inputs and failed the same way, so the problem is the **input**
path, not a result file. The wording sent me looking at the wrong thing. To get
any file in, I searched `artifacts_list` for an existing image artifact and
passed that. *(Fixed on C: any readable path is accepted.)*

**Wrong result (re-checked on C):** the run gets a copy of the file. Passing
`<scratchpad>/sample.txt` delivered
`{"name": "sample.txt", "path": "/Users/vadimchoi/Library/Application Support/Gizmate/GizmoPlatform/Artifacts/96f7…/files/05B7…-sample.txt"}`.
The installed gizmo then revealed
`…/GizmoPlatform/Artifacts/83e3…/files` in Finder, Gizmate's own storage
instead of the scratchpad folder. The script never sees the original location,
so "reveal / move / rename / tag the selected file" can't be built. On top of
that, the C guide says `files` means "an open panel", so no acquisition means
"the file selected in Finder" at all. See F4.

## 5. "Read the selection aloud." — built

`r3.read-aloud`: native `delivery.speak`, input `text` (`selection`, `ask`), no
outputs. The preview succeeded in 1.5 s. It's in the nested ring folder
"Round 3".

Calls: stage, run, activate, inspect, apply. **5.** No guesses. I couldn't
hear whether it actually spoke.

## 6. "Turn a screenshot of a table into CSV on my clipboard." — built with guesses

`capture.extract` does the OCR, but the result can't then go through CSV and
onto the clipboard in the same run (F1). So `r3.table-to-csv` is a single
Python op: image input with `screenshot` acquisition, Apple Vision OCR through
`pyobjc-framework-Vision` (PEP 723), rows and columns rebuilt from bounding
boxes, then `pbcopy`. In effect I re-implemented the native OCR to get around
the missing chain.

To preview, I needed a table image. Inline paths were refused on A/B (F5), so I
staged a throwaway `r3.sample-table-image` draft that renders a 4×3 table PNG
into `GIZMO_WORKSPACE`, and passed its artifact in. The preview returned
`Item,Qty,Price\nApples,4,2.50\nBread,1,3.20\nCoffee,2,11.00\n` in 7.6 s, and
the clipboard held exactly that. I restored the clipboard afterwards.

Calls: stage fixture, run fixture, stage, run, activate, inspect, apply ✗,
inspect, apply. **9, 1 failed.**

Failed call: `setRingSlot path: [More], index: 16` → `The Ring slot index is invalid.`
The folder holds 16 items, which isn't documented anywhere. I made a nested
folder instead:
`[{op: upsertFolder, folder: {id: r3-folder, name: "Round 3", icon: folder, slots: [read-aloud, table-to-csv]}}, {op: setRingSlot, path: [More], index: 15, item: {kind: folder, id: r3-folder}}]`.
This showed that `setRingSlot` **replaces** the item at an index below the
count. I had guessed that too.

Guesses: whether `screenshot` acquisition works for a Python op started from
the ring (untestable over MCP); whether uv may fetch pyobjc; whether the worker
may run `pbcopy` (it may); folder capacity; replace vs insert.

## 7. "Keep a running list of everything I copy today, on the right edge." — built with guesses, misses the ask

`r3.copied-today`: an app with persistent state `{day, items}`,
`lifecycle {onMount: refresh, onRefresh: refresh, refreshIntervalSeconds: 2}`,
Python `refresh` (reads `pbpaste` and prepends when the value changes) and
`clear`, a `list` bound to `state.items`, and a Clear button. It's on the right
edge.

Calls: stage, run, `state_read` ✗, run, activate, inspect, apply. **7, 1 failed.**

Failed call: `state_read {gizmoID: r3.copied-today}` on the draft →
`No gizmo r3.copied-today exists.` Draft previews do keep state between runs:
the second preview returned `count: 2`. But `state_read` refuses a draft and
`gizmos_run` doesn't return state, so an agent can't see what the list will
show before activating. Installed state starts again from `defaultValue`. See F9.

**Misses the ask (verified):** after placing it I copied a probe and waited
13 s. `state_read` stayed at `revision: 0, items: []`. After `gizmos_open` the
next probe was captured within 6 s, and the revision rose about every 2 s
(10 → 15 → 19). Once the panel closed, the revision stayed frozen at 65. So
copies made while the edge is collapsed are lost. The C guide now says refresh
runs only "while shown", which makes this a refusal case, but nothing tells an
agent that "everything I copy today" can't be built. There's no clipboard
acquisition and no background trigger.

Also:
- **Every no-op refresh bumps the state revision**, even when the value doesn't change, so an agent's `state_update` races a 2-second poller.
- The instance id reads `home:r3.copied-today:default`, and nothing says whether the edge uses that same instance.
- This gizmo stores clipboard contents persistently (passwords from a password manager included). The guide says nothing about sensitive capture.

I cleared the captured items with `state_update` at revision 64 (→ 65, accepted).

Guesses: lifecycle values are operation ids; the minimum interval (2 was
accepted; C says 1…86400); whether refresh runs while collapsed; which state
instance an edge uses.

## 8. "A tally counter on the left edge that I can click." — built

`r3.tally`: an app with state `{count}`, Python `increment` / `reset`, a `text`
bound to `state.count`, and +1 / Reset buttons (`config.label`). Draft previews
went 1, 2, 0. On the installed gizmo, `gizmos_run increment` → `state_read`
shows `count: 1, revision: 1`. It's on the left edge.

Calls: stage, run ×3, activate, inspect, apply. **7.** Guesses: whether `text`
renders a number; whether clicking on the edge re-renders from state. That
needs a Codex computer-use check.

## 9. "Show me the biggest files in ~/Downloads, on an edge, refreshed every minute." — built with guesses

`r3.downloads-biggest`: an app with `lifecycle` refreshing every 60 s, a Python
`refresh` that walks ~/Downloads and returns a 20-row `table` plus a summary, a
`table` and a `text` bound to `refresh`'s outputs, and a Refresh button. The
preview on C scanned 38,647 files in 2.9 s with no TCC prompt. It's on the
right edge.

Calls: stage, run, activate, inspect, apply. **5.**

Guesses: `table` binds `content`; an output binding shows the latest run of
that op; refresh cadence while collapsed. C answers the last one: only while
shown. Whether the minute refresh actually fires **can't be seen over MCP**:
the view binds to run outputs, no tool lists runs, and `artifacts_list` is too
large to read (F8).

## 10. "Ask me a question, then write the answer into a new note." — built with guesses

I read it as "ask *me*": native `delivery.notes`, input `text` with `ask`
acquisition and `label: "What is on your mind today?"`, output `text`. The
other reading, where the model answers my question and saves the answer, hits
F1, same as request 2. A real agent should ask which one the person meant. It's
in the nested folder via
`setRingSlot path: ["6D6F7265-…0001", "r3-folder"], index: 2`. The full path
from the root worked, but that was a guess.

Calls: stage, run, run, activate, inspect, apply. **6.**

- The inline preview saved a real note: "tester1 round 3 test note: answer to the question".
- **A preview with `inputs: {}` opened the Ask panel on the person's screen.** Someone at the Mac typed a one-word answer within 7.8 s, and it became a second real note. The C guide says "pass every required input yourself: a run waiting on the Mac blocks your call". It doesn't say a human will be asked on the agent's behalf. See F11.

Guesses: whether the port `label` becomes the question shown in the Ask panel
(needs eyes); which reading of the request was meant.

## 11. "Switch my model to the other one you see, set the reply style to something else, and add to About you that I write in Korean and Russian." — built with guesses; UI check pending

Ran on C through `settings_inspect` and `settings_apply` only. Both appear in
`initialize` and `tools/list` (18 tools).

Calls: `settings_inspect` → `settings_apply`. **2**, one atomic apply:

```json
{"expectedRevision": "968e8e819916cb34", "operations": [
  {"op": "set", "page": "models",   "key": "fastModel",  "value": "gemma4"},
  {"op": "set", "page": "style",    "key": "otherStyle", "value": "casual"},
  {"op": "set", "page": "aboutYou", "key": "text",       "value": "<existing text>\nI write in Korean and Russian."}]}
```

→ revision `9898101c31dbb3fd`, and the response showed all three values.

Guesses a stranger has to make:
- **"My model":** the Models page has `fastModel`, `standardModel` and `deepModel` (plus three `*Thinking` enums). Nothing says which one a person means by "my model" or what each one drives. Each lists about 280 options, 226 of them `ready: false`. I read "the other one you see" as the two local models in use (`gpt-oss:20b` for fast and deep, `gemma4` for standard) and switched **fast**. A real agent should ask the person.
- **"Reply style":** no such key. Style has `emailStyle`, `workMessagesStyle`, `personalMessagesStyle` and `otherStyle`, each formal / polite / casual. I picked the catch-all `otherStyle` (polite → casual). `set style replyStyle` returns `page "style" has no key "replyStyle"; keys: …`, which is actionable.
- **About you:** there's no append operation, so the agent must read the whole text and send it back with the addition. `maxLength: 1000` is stated. That's clear enough.

What happened next:
- **The model change didn't hold the first time.** A fresh `settings_inspect` seconds later showed `fastModel: gpt-oss:20b` at revision `a3e61c7a…`, while the style and About you changes had stuck. I made no write in between. It could be another agent (tester2 may have the same request) or a reconcile. I re-applied it and sampled for 10 s: it stayed `gemma4`, and the `Gizmate` defaults domain (`textModelID = gemma4`) agrees with inspect.
- **The revision changes when no value does:** two reads a second apart gave `a151f6d3…` and then `9898101c…` with identical fast, standard and deep values, so an agent's `expectedRevision` can go stale on its own.
- **Payload size:** both `settings_inspect` and `settings_apply` return about 92.7K characters (every model option ×3). That's near an agent's tool-output limit, for a three-value change.
- **Errors are good.** A stale revision returns `Settings are at revision "a3e6…", not "968e…". Call settings_inspect and retry…`. A not-ready model returns `model "gemini-2.5-flash" needs a credential for Google; call settings_apply with setCredential {provider: "gemini", apiKey} first, or choose a model whose option says ready`. A batch of [not-ready model, bad style enum] was rejected at `operations[0]` and the revision didn't move. That doesn't test whether a failure at the second op rolls back the first.

**Settings UI:** I can't see it. **Main, please check** Settings › Models (fast model = Gemma 4), Style (other apps = casual), and About you (last line "I write in Korean and Russian."). The changes are left in place for that check; the revert is at the end of this report.

---

## Cross-cutting findings

**F1 — no way to deliver a prompt's result in the same run (blocks a build; A and C).**
Translate-then-copy, rewrite-then-replace, answer-then-note and summarise-then-speak are all one prompt plus one delivery, and a V2 manifest can express neither in one run. The shipped `builtin.rewrite` does exactly this through `legacy.execute`, which a stranger can't write. Affects 2, 6 (had to re-implement OCR in Python) and 10's other reading.

**F2 — a native capability name on a prompt op is accepted and ignored (wrong result; A and C).**
`capabilities: ["delivery.clipboard"]` on a prompt op stages, previews "succeeded" and copies nothing. Staging should reject a native catalog name on a non-native op.

**F3 — single prompt output wrapped in JSON keyed by the *input* name (wrong result; A only, fixed on C).**
On A, 4 of 5 single-sentence `text` translations returned `{"source": "…"}` (once `{"target": "…"}`), as did the one-sentence `markdown` translation in the app and round 2's installed `tester1r2.polite`. Multi-line bullet outputs (`r3.three-bullets` ×2, `tester2.key-points`) came back plain. The clipboard received the wrapper. On C, 7 of 7 runs were plain, including `tester1r2.polite`.

**F4 — file inputs arrive as copies without their original location (wrong result; C).**
The script gets `…/GizmoPlatform/Artifacts/<hash>/files/<uuid>-name` with only `name` kept, and `files` acquisition opens a panel. So nothing can act on where a file lives. Request 4 reveals Gizmate's own storage.

**F5 — inline file paths refused with a misleading error (blocks a build; A, fixed on C).**
`The result file is outside this run's allowed files.` It was the input.

**F6 — placement limits and semantics undocumented (confusing; still on C).**
The root ring holds 8, a folder 16, the top edge 1 (`The Top Edge can contain only one gizmo.`). `path` is folder ids from the root. `setRingSlot` appends at `index == count` and replaces below it. `The Ring slot index is invalid.` gives neither the limit nor the alternative.

**F7 — the guide and the validator disagree about edges (confusing; C).**
The C guide says "only an app can be placed on an edge". `workspace_apply setEdge right [..., "r3.three-bullets"]` (a `tool`) was accepted at revision 45; I undid it at 46. Three tester2 tools already live on edges.

**F8 — `artifacts_list` is unusable by an agent (confusing; A).**
One response of 958,970 characters: 126 artifacts with full values, including a 900K text from round 1's huge-input test. Claude Code refused to show it inline. It needs pagination or elided values.

**F9 — an app's state can't be seen before activation (confusing; B).**
Draft runs keep state, but `state_read` refuses drafts and run results omit state.

**F10 — refresh only while shown, and no-op refreshes bump the state revision (C documents the first; the second is still silent).**

**F11 — a run over MCP with a missing input asks a human (confusing; C).**
The Ask panel appeared on the Mac, someone answered, and a note was saved. For an agent's preview the server should refuse (`input text is required`) instead of prompting whoever is at the screen.

**F12 — stale wording (cosmetic; A/B, fixed on C).**
`gizmos_stage` `next` said "Preview with gizmos.run … Saving is available on the ready card", and the A/B guide ended with "present the ready card so the user can save". On C, `next` names `gizmos_run` → `gizmos_activate` → `workspace_apply`.

**F13 — dangling ring ids survive (confusing; C, workspace revision 46).**
Folder "More" still holds `tester2.decision-coach` and `tester1.tldr-agent`, which match no gizmo. New dangling ids are refused; old ones were never cleaned.

**F14 — `icon` is unexplained (confusing; C).**
It isn't clear whether it's an SF Symbol name or whether it's validated. Every request guessed.

**F15 — settings (request 11).**
Model slots are unexplained, there's no "reply style", payloads are about 92K characters, the revision moves without a value change, and one model write was reverted within seconds by an unknown writer.

What worked everywhere: stage → run → activate → apply is predictable.
`gizmos_activate` returns the workspace and a `next` that says the gizmo is
unreachable and how to fix it. Stale revisions and unknown keys return errors
you can act on. Drafts survived two restarts. Python dependencies through uv,
`pbcopy` and `open` all work from the worker.

## Three changes to the server's guidance that would remove the most guesses

These are judged against build C's guide, which already fixed identity,
acquisition, lifecycle and file-path guesses.

1. **Say what one run is and how a result leaves it.** A run executes exactly
   one operation. Name which one the Ring, a shortcut and an edge button
   invoke. Say plainly that a prompt's output can't be copied, replaced,
   spoken or noted in the same run. Make staging reject a native capability
   name on a prompt or Python op instead of calling it informational. That
   turns request 2's silent two-click gizmo, and request 10's other reading,
   into an honest "can't do that yet". It would have saved 6 of request 2's 10
   calls and the Python OCR workaround in request 6. The better fix is
   product-side: a delivery step on an operation's output.
2. **Put the placement contract in the guide and the `workspace_apply`
   description.** The root ring holds 8 and a folder 16. The top edge holds
   one, the side edges hold N, and an edge takes only whichever experiences
   the validator actually allows (make the two agree, F7). `path` is folder
   ids from the root. `setRingSlot` replaces at an index and appends at
   `index == count`. Make the capacity error say "folder More is full (16):
   upsertFolder a new folder into a slot". That removes guesses from requests
   1, 6 and 10 and two failed calls.
3. **Say what a script receives for a file.** It gets a copy in Gizmate's
   artifact store with `name` kept and the original path dropped, and `files`
   opens a panel, so no acquisition means the Finder selection. An agent then
   refuses "reveal / move / rename / tag the selected file" up front instead
   of shipping request 4, which opens Gizmate's own storage. Passing an
   `originalPath` would make it buildable instead.

Runners-up: what `icon` is (every request); what `fastModel` /
`standardModel` / `deepModel` each drive (request 11); a limit and elided
values on `artifacts_list` and a compact `settings_inspect`.

## Left behind on this Mac

- **Installed:** `r3.word-char-count`, `r3.korean-to-clipboard` (app), `r3.three-bullets`, `r3.reveal-in-finder`, `r3.read-aloud`, `r3.table-to-csv`, `r3.ask-to-note`, `r3.copied-today` (app, right edge), `r3.tally` (app, left edge), `r3.downloads-biggest` (app, right edge).
- **Ring placement:** folder "More" gained four r3 gizmos plus the nested folder `r3-folder` "Round 3" (read-aloud, table-to-csv, ask-to-note). It is now full at 16.
- **Drafts never activated:** `r3.diag-file-input`, `r3.sample-table-image`, `r3.diag-prompt-capability`.
- **Side effects:**
  - Two notes: the test note, and the one-word answer typed by whoever was at the Mac.
  - Two Finder windows opened on Gizmate's Artifacts folder.
  - The clipboard was restored after every test that wrote to it.
  - `r3.copied-today`'s captured items were cleared (state revision 65).
  - To look for request 2's consent alert I took screenshots of all three displays. No alert was visible, and the screenshots were deleted.
- **Settings changed by request 11**, left for main's UI check:
  - `models.fastModel`: `gpt-oss:20b` → `gemma4`
  - `style.otherStyle`: `polite` → `casual`
  - `aboutYou.text`: appended `\nI write in Korean and Russian.`

  To revert, call `settings_inspect`, then `settings_apply` at its revision with
  `[{op: set, page: models, key: fastModel, value: "gpt-oss:20b"}, {op: set, page: style, key: otherStyle, value: polite}, {op: set, page: aboutYou, key: text, value: <current text minus its last line>}]`.
