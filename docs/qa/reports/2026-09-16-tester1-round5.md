# tester1, round 5: the eleven strangers again

The same eleven requests as round 3, worded the same way, built only from what
the server says: the `initialize` instructions, `capabilities_list`,
`components_list`, the tool descriptions, `gizmos_list` and
`workspace_inspect`. I didn't read the repo. Every id starts with `r5.`.

One build ran for the whole round: Gizmate pid 81037, started 20:54:51. This
session's own MCP link was closed at start, so I called the same socket
through the `gizmo` stdio shim (`~/.local/bin/gizmo mcp`) with a small JSON-RPC
client, as in round 3. That isn't a defect.

Discovery cost is 4 calls, counted once. The server's answers:

- `initialize` is 13.7K. It carries the guide, which now covers identity, icon,
  runs, delivery, capabilities, acquisition, placement, lifecycle, sensitive
  content, file values with `originalPath`, and what each model slot drives.
- `capabilities_list` is 14.1K, `components_list` 3.6K,
  `workspace_inspect` 3.3K and `gizmos_list` 34.3K (65 gizmos).

Almost every guess round 3 listed is answered in the guide before the first
stage.

## Summary

| #  | Request                               | Round 5 result                                     | Build calls (failed) | Round 3 → round 5                                              |
| -- | ------------------------------------- | -------------------------------------------------- | -------------------- | -------------------------------------------------------------- |
| 1  | Count words and characters            | built                                              | 4                    | built with guesses, 5 (1) → **built**, 4                       |
| 2  | Translate to Korean → clipboard       | built, one operation                               | 4                    | **could not build as asked**, 10 (1) → **built**, 4            |
| 3  | Three-bullet summary                  | built                                              | 4                    | built, 5 → built, 4                                            |
| 4  | Open the selected file's folder       | built, one native operation                        | 4                    | **could not build (wrong result)**, 11 (3) → **built**, 4      |
| 5  | Read the selection aloud              | built                                              | 4                    | built, 5 → built, 4                                            |
| 6  | Screenshot of a table → CSV clipboard | built, one operation, needs a vision Fast model    | 5 (1 refused)        | built with guesses (Python OCR), 9 (1) → **built**, 5          |
| 7  | Everything I copy today, right edge   | built with guesses; captures while collapsed       | 7 (2)                | built with guesses, **misses the ask** → built with guesses, meets the ask |
| 8  | Clickable tally, left edge            | built                                              | 6                    | built, 7 → built, 6                                            |
| 9  | Biggest files in ~/Downloads, edge    | built; minute refresh verified while shown         | 4                    | built with guesses, 5 → **built**, 4                           |
| 10 | Ask me a question → new note          | built, one operation (the "model answers" reading) | 5 (1 deliberate)     | built with guesses → built; the other reading is now buildable |
| 11 | Model, reply style, About you         | built with guesses; **one of three applies was reverted** | 2               | built with guesses, model reverted → same, model reverted once more |

"Build calls" counts stage, run, activate and apply, plus any failed call on the
way. Checks I made only to verify behaviour (`state_read`, `gizmos_open`,
repeated samples) aren't counted.

**Round 3's cross-cutting findings, re-checked:**

- **Fixed:**
  - **F1** (no delivery in the same run): `delivery` on an output.
  - **F2** (native name on a prompt op): refused, with the exact fix.
  - **F4** (file copies without their origin): `originalPath` and `delivery.reveal`.
  - **F6** (placement limits undocumented): stated in the guide and in `workspace_apply`; no placement call failed for a limit this round.
  - **F7** (guide vs. validator on edges): the guide now says a tool on an edge has no tab.
  - **F11** (a missing input asked a human): a run fails at once and names the port.
  - **F14** (`icon` unexplained): now an SF Symbol name.
  - **F10**, second half: neither a run that returns no state (request 7) nor one that returns identical state (`r5.tally` `reset` three times: revision stayed 2) bumps the revision.
- **Still open:**
  - **F9**: draft state can't be seen (N4).
  - **F13**: `tester2.decision-coach` and `tester1.tldr-agent` are still in folder "More" at workspace revision 71.
  - **F15**: in part. "Reply style" is still a guess, and the model revert recurred (N1).
- **Not re-tested:** F8 (`artifacts_list` size; its description now promises pages and previews).

---

## 1. "Count the words and characters in what I selected." — built

`r5.word-char-count`: one `python` op `count`, input `text` (`selection`,
`ask`), output `result`. The preview of "The quick brown fox jumps over the
lazy dog." returned `9 words, 44 characters (36 without spaces)` in 0.2 s.

Calls: `gizmos_stage` → `gizmos_run` → `gizmos_activate` → `workspace_apply`
`setRingSlot path: ["6D6F7265-…0001", "r3-folder"], index: 10`. **4, none
failed.**

**Guesses gone:**
- **Id format:** stated.
- **`icon`:** an SF Symbol name.
- **Ring capacity, `path`, replace vs insert:** the guide gives 8 / 16 / 24 and says `setRingSlot` replaces. The root ring and "More" were full, so the nested "Round 3" folder (10 of 24) was the obvious home.
- **Which op the ring runs:** the first one.

`gizmos_activate` also returns the workspace, so its revision can go straight
into `workspace_apply` without an inspect.

**Headless check:** `gizmos_run` with `inputs: {}` failed in 0.0 s with
`operation "count" of r5.word-char-count needs input "text" (text; on the Mac it
comes from selection, then ask), and a run over MCP acquires nothing. Call
gizmos_run again with inputs {"text": {"kind":"inline","value":<text>}}…`. It
can be acted on as written, and nothing appeared on the Mac.

## 2. "Translate the selection to Korean and put it in my clipboard." — built (was: could not build)

**One operation now.** `r5.korean-to-clipboard` is a single prompt op
`translate` whose output `korean` carries `"delivery": "clipboard"`.

The preview of "Thank you for your help yesterday. See you on Friday." took 1.6 s:
- The artifact held `어제 도와주셔서 감사합니다. 금요일에 뵙겠습니다.`
- The reply carried `deliveries: [{delivered: true, delivery: clipboard, output: korean}]`.
- `pbpaste` gave exactly that plain Korean. No JSON wrapper (round 3's F3 is gone).

Calls: stage, run, activate, apply. **4.** Round 3 needed 10 plus 5 diagnostic
runs and shipped a two-click app.

**Guesses gone:** whether ops chain (the guide says they never do, and names
`delivery`); whether `capabilities` on a prompt op copies (it's refused).

**Break-it checks:**
- Round 3's F2 shape, `capabilities: ["delivery.clipboard"]` on a prompt op, is refused at staging with the fix: `…put it in delivery on the output port: {"name": "korean", "type": "text", "delivery": "clipboard"}, and remove delivery.clipboard from capabilities.`
- `delivery: clipboard` on a `record` output is refused: `$.operations.translate.outputs.korean.delivery: delivery clipboard takes one text or markdown value; output "korean" is record`.

## 3. "Summarise the selected text in three bullets." — built

`r5.three-bullets`: a prompt op with a `markdown` output. One preview on a
five-sentence council note returned exactly three correct bullets in 2.0 s.
Calls: stage, run, activate, apply. **4.**

One thing is still unseen over MCP: whether the ring's result panel renders the
bullets. That's not a server guess.

## 4. "Open the folder that contains the file I selected in Finder." — built (was: wrong result)

**One native operation now.** `r5.reveal-in-finder`: `runtime native`,
`capability delivery.reveal`, input `file` (`finderSelection`, `files`), output
`file`.

The preview with `{file: {kind: inline, value: {path: "<scratchpad>/reveal-probe/sample-r5.txt"}}}`
took 0.1 s:
- The artifact's `path` is Gizmate's copy under `GizmoPlatform/Artifacts/…`.
- Its `originalPath` is the scratchpad file.
- Finder's front window was `…/scratchpad/reveal-probe/` with `sample-r5.txt` selected (read back with AppleScript).

This is the round 3 failure, fixed.

Calls: stage, run, activate, apply. **4.** Round 3 took 11, with 3 failed.

**Guesses gone:**
- **Which acquisition means "the file selected in Finder":** `finderSelection`, with the Automation prompt stated.
- **Whether a script can see the original location:** `originalPath`, and no script is needed.
- **Whether an inline path is accepted:** "over MCP path may be any readable file".

Two nits, both in "New defects" below: `originalPath` came back as `/tmp/…` for
a `/private/tmp/…` input (N8), and the guide's "nothing is shown" doesn't
mention that a reveal preview opens Finder (N10).

## 5. "Read the selection aloud." — built

`r5.read-aloud`: native `delivery.speak`, input `text`. Two previews each
succeeded in 0.0 s. Right after the second, `pmset -g assertions` showed
coreaudiod holding `BuiltInSpeakerDevice` audio-out, which is indirect evidence
that it spoke. I couldn't hear it.

Calls: stage, run, activate, apply. **4.** No guesses.

## 6. "Turn a screenshot of a table into CSV on my clipboard." — built (was: built with guesses)

**One operation now.** `r5.table-to-csv` is a single prompt op `extract`:
- **Input:** `image` (type `image`, acquisition `screenshot`).
- **Instruction:** transcribe the table as CSV.
- **Output:** `csv`, with `delivery: clipboard`.

1. **First stage, refused by name:**
   `operation "extract" sends image input "image" to the model, and prompt gizmos run on gpt-oss:20b, which cannot see images. Choose a vision model for them: settings_inspect lists models under options.models with vision true, and settings_apply sets models.fastModel to one…`
   It can be acted on, and it raises the one real question in this request:
   switching Fast changes the model behind every prompt gizmo and the shipped
   text actions. That's the person's call, and a real agent should ask. Here
   request 11 makes the same switch (Fast → `gemma4`, local, vision, ready),
   so I ran request 11 first and came back.
2. **Second stage, preview:** the draft passed
   `{path: "<scratchpad>/table-r5.png"}`, a 4×3 table rendered locally.
   Gemma 4 returned `Item,Qty,Price\nApples,4,2.50\nBread,1,3.20\nCoffee,2,11.00`
   in 4.4 s, the reply said `delivered: true`, and `pbpaste` held exactly that
   CSV.

Calls: stage ✗ (refused), stage, run, activate, apply. **5, 1 refused**, plus
the settings change the person has to agree to.

**Guesses and workarounds gone:**
- No Python re-implementation of Vision OCR.
- No `pyobjc` download.
- No throwaway gizmo to produce a fixture image, since an inline path works.
- No `pbcopy`.
- No folder-capacity guess.

**At run time on a blind model (verified):** after Fast went back to
`gpt-oss:20b`, `gizmos_run r5.table-to-csv` on the installed gizmo failed in
0.0 s with the same message, ending "Then run it again.". It didn't touch the
clipboard. So if the person later picks a model that can't see, the gizmo
fails honestly.

## 7. "Keep a running list of everything I copy today, on the right edge." — built with guesses (was: misses the ask)

`r5.copied-today` is an app:
- **Name:** "Copied Today (keeps everything you copy, passwords too)", and the summary repeats the warning, as the guide's sensitive-content rule asks.
- **State:** persistent `{day, items}`.
- **Lifecycle:** `onClipboardChange: capture`.
- **Operations:** Python `capture` (reads `pbpaste`, prepends when the text differs from the newest item, starts over on a new day, returns no state when nothing changed) and `clear`.
- **Views:** a `list` bound to `state.items` (titleKey `text`, subtitleKey `time`, emptyText) and a Clear button.

Calls: stage, run, run (`capture`), `state_read` ✗, activate,
`workspace_apply` ✗, `workspace_apply`. **7, 2 failed.**

- `state_read {gizmoID: r5.copied-today}` on the draft, with or without `draftID`, returned `No gizmo r5.copied-today exists. gizmos_list names the installed ones.` That's round 3's F9, still open (N4).
- `workspace_apply` at 65 returned `The workspace is at revision 66, not 65. Call workspace_inspect and retry…`. Someone else had taken `builtin.saveNote` off the left edge between my apply at 65 and my activation. The error was actionable, and the retry at 66 put it on the right edge (revision 67).

**It meets the ask now (verified with the edge collapsed; I never opened it):**

| Copied (pbcopy)                         | State afterwards                                    |
| --------------------------------------- | --------------------------------------------------- |
| "probe A" at 21:01:01                   | 3 s later: revision 1, `[A]`                        |
| "probe B", then "probe C" 0.3 s later   | 4 s later: revision 2, `[C, A]`. **B was lost** (N2) |
| three copies 1.0 s apart                | all three kept                                      |
| three copies 0.6 s apart                | all three kept                                      |
| the same text again                     | revision stayed 8; a no-op run doesn't bump it       |
| installed `gizmos_run operationID: clear` | revision 9, `items: []`                           |

A capture I didn't cause appeared at 21:02:35, after Clear (N3).

**Guesses gone:**
- **Refresh only while shown:** `onClipboardChange` runs while collapsed.
- **Whether sensitive capture must be disclosed:** the rule is stated.
- **The minimum interval:** not needed.

**Guesses left:**
- **What a clipboard-change run receives:** the guide doesn't say, so the script reads the pasteboard itself (N2).
- **Whether `list` renders an array of plain `{id, text, time}` objects:** staging accepted it; I can't see it.
- **How much of the warning must be in the name:** not validated (N9).

## 8. "A tally counter on the left edge that I can click." — built

`r5.tally` is an app:
- **State:** `{count}`.
- **Operations:** Python `increment` and `reset`, both returning the new state.
- **Views:** a `text` bound to `state.count`, and +1 and Reset buttons.

Draft previews went 1, 2, 0. It's on the left edge (revision 68). The installed
`increment` gives `state_read` `count: 1, revision: 1`.

Calls: stage, run ×3, activate, apply. **6.** No guesses.

The click itself can't be tested over MCP. A 21:09 screenshot showed a left-edge
panel titled "TALLY" reading 1, with +1 and Reset. Three apps named Tally live on
that edge (r3, t2r4, r5), so I can't say which one it was. The click test stays
with a Codex session.

## 9. "Show me the biggest files in ~/Downloads, on an edge, refreshed every minute." — built (was: built with guesses)

`r5.downloads-biggest` is an app:
- **Lifecycle:** `onMount` and `onRefresh` both run `refresh`, `refreshIntervalSeconds: 60`.
- **Operation:** Python `refresh` walks ~/Downloads and returns a 20-row `table` and a summary, as outputs and in state.
- **Views:** a `text` and a `table` bound to state.

The preview scanned 38,653 files (104.6 GB) in 0.9 s. It's on the right edge
(revision 69).

Calls: stage, run, activate, apply. **4.**

**Refresh verified.** I put the result in state so `state_read` could show each
refresh. Then I called `gizmos_open` at 21:03:06 and sampled state every 5 s:

| State revision | updatedAt     |
| -------------- | ------------- |
| 1              | 21:03:06 (mount) |
| 2              | 21:04:10      |
| 3              | 21:05:14      |
| 5              | 21:07:22      |
| 6              | 21:08:22      |
| 7              | 21:09:24      |

That's a refresh every 60–64 s while shown, as the guide says.

**Guesses gone:** refresh cadence and "only while shown" are stated.

**Found:**
- **Panel left open (N7).** The panel `gizmos_open` opened was still open six minutes later, refreshing a 38K-file walk every minute. An agent has no way to close it.
- **Clipped table (N6).** A screenshot showed the table's columns clipped on the right edge.

## 10. "Ask me a question, then write the answer into a new note." — built

In round 3 the "the model answers my question and saves it" reading couldn't be
built (F1). It is now one operation, so this round builds that one.

`r5.ask-to-note` is a prompt op `answer`:
- **Input:** `question` (acquisition `ask`, `dictation`; label "What do you want to ask?").
- **Output:** `answer` (markdown), with `delivery: notes`.

The other reading, "ask me and save what I type", was already one native
`delivery.notes` op in round 3. A real agent should still ask which one was
meant.

Calls: stage, run ✗ (deliberate: `inputs: {}`), run, activate, apply. **5, 1
deliberate.**

- **The deliberate empty run:** failed in 0.0 s with `operation "answer" of r5.ask-to-note needs input "question" (text; on the Mac it comes from ask, then dictation), and a run over MCP acquires nothing…`. **No Ask panel appeared**, which fixes round 3's F11, where a person at the Mac typed an answer on the agent's behalf.
- **The real preview:** "tester1 round 5: how many minutes are in a day?" returned `There are 1,440 minutes in a day.` in 1.1 s, with `deliveries: [{delivered: true, delivery: notes, output: answer}]`. I couldn't confirm the note on disk. The Notes store is behind TCC for this shell, and nothing over MCP lists notes.

## 11. "Switch my model to the other one you see, set the reply style to something else, and add to About you that I write in Korean and Russian." — built with guesses; one apply reverted

**Before the round:**

| Setting          | Value                                                                  |
| ---------------- | ---------------------------------------------------------------------- |
| `fastModel`      | `gpt-oss:20b` (round 3's `gemma4` had already reverted, see N1)        |
| `standardModel`  | `gemma4`                                                               |
| `deepModel`      | `gpt-oss:20b`                                                          |
| `otherStyle`     | `casual`, left by round 3                                              |
| About you        | already ends with "I write in Korean and Russian.", left by round 3    |

**Calls:** `settings_inspect` → `settings_apply`. **2.**

```json
{"expectedRevision": "8d50b45a5e7afedd", "operations": [
  {"op": "set", "page": "models", "key": "fastModel",  "value": "gemma4"},
  {"op": "set", "page": "style",  "key": "otherStyle", "value": "polite"}]}
```

→ revision `185f3f56fba77efb`, fast `gemma4`, other `polite`. About you
already says it, so a careful agent doesn't append a duplicate line, and I
didn't write it.

**Guesses gone:**
- **"My model":** the `initialize` text now says Fast runs every prompt gizmo and the shipped text actions, and that "my model" about gizmos means `fastModel`.
- **What Standard and Deep drive:** stated.
- **Payload:** `settings_inspect` is 49.6K (was 92.7K) with the 280 models listed once under `options`, and `settings_apply` answers in 6.7K (was 92.7K).
- **The revision:** it's a fingerprint of the values. `185f3f56…` came back every time the values were gemma4/polite, and `1771519f…` every time they were gpt-oss:20b/polite. It no longer moves on its own.

**Guesses left:**
- **"Reply style":** there's still no such key. Style has four categories (`emailStyle`, `workMessagesStyle`, `personalMessagesStyle`, `otherStyle`); I took the catch-all again.
- **"The other one you see":** still ambiguous. I read it as the other local model in use; a real agent should ask.

**Did the values hold thirty seconds later?**

| Apply (Fast → gemma4) | Samples                                      | Result |
| --------------------- | -------------------------------------------- | ------ |
| 1st, 21:04:38, with the style change | first sample 21:04:46, then 21:04:51 … 21:05:06 (every 5 s) | **Reverted within 8 s.** Inspect showed `fastModel: gpt-oss:20b` at `1771519faff0fdf8`. The app's `Gizmate` defaults said `textModelID = gpt-oss:20b`, so the revert was persisted. `otherStyle: polite` held. **N1.** |
| 2nd, 21:05:41 | every 0.5 s to 21:05:55, then every 3 s from 21:06:11 to 21:08:10 (40 samples) | **Held** in inspect and defaults. |
| 3rd, 21:08:36, after I set Fast back to `gpt-oss:20b` for the blind-model check in request 6 and ran `ollama stop gemma4` so the model was cold | every 1 s to 21:09:24 (45 samples), and again at 21:10:26 | **Held.** Final values: `fastModel gemma4`, `standardModel gemma4`, `deepModel gpt-oss:20b`, `otherStyle polite`, About you unchanged, defaults agree. |

So the answer is **no the first time, yes the next two.** A cold model doesn't
trigger the revert.

---

## New defects

### N1. A `fastModel` written by `settings_apply` was reverted within 8 seconds (wrong result, intermittent)

**Call:** `settings_apply {expectedRevision: "8d50b45a5e7afedd", operations: [set models.fastModel "gemma4", set style.otherStyle "polite"]}` at 21:04:38.

**Returned:** revision `185f3f56fba77efb` with both values.

**Next:** at 21:04:46 and in every sample to 21:05:06, `settings_inspect` gave
`fastModel: gpt-oss:20b` at revision `1771519faff0fdf8`, and
`defaults read Gizmate textModelID` also gave `gpt-oss:20b`. The style change
stayed. I made no settings write in that window.

**Expected:** the chosen model holds, as d0c8a04 promises ("Healing now
replaces a model only once it has been checked and found wanting").

**Not reproduced:**
- The same write at 21:05:41 held for 2.5 minutes.
- At 21:08:36, with `gemma4` unloaded from Ollama first, it held too. So "a cold model fails its check" isn't the trigger.

**For a dev:** correlate 21:04:38–21:04:46 with the app's model-status refresh.
Round 3 saw the same revert, to the same model, while the heal was still in
place.

**Effect:** request 11 fails silently for the person, and request 6's
installed gizmo stops working ("cannot see images") without anyone having
chosen that.

### N2. A clipboard-change run isn't given what was copied, so quick successive copies are lost (confusing)

**Guide:** it says `onClipboardChange` "runs on every change of the clipboard …
and changes during a run coalesce into one more run". It doesn't say what the
run receives: `inputs` was `{}`, so the script has to read the pasteboard
itself, and it reads whatever is there when it runs.

**Observed:** "probe B", copied 0.3 s before "probe C", never reached state.
Copies 0.6 s and 1.0 s apart were all kept.

**Expected:** "everything I copy" keeps every copy. Either:
- pass the copied value to the run (an input the lifecycle fills), or
- say in the guide that the run reads the pasteboard at run time, and that copies closer together than about half a second collapse into one.

### N3. A clipboard-change run fired with the clipboard text unchanged (confusing; cause unconfirmed)

After Clear (state revision 9, about 21:01:46), a capture at **21:02:35**
recorded `r5 gap 0.6 #3`, the text that had already been on the clipboard since
21:01:27. None of my calls between 21:02:11 and 21:02:41 touched the clipboard.
So something wrote the pasteboard and left the same text there.

**Hypothesis for a dev:** a ring or shortcut use in another pane that read a
selection through the copy-and-restore fallback.

**Why it matters:** if that's right, every such selection read changes the
pasteboard twice. A resident then records the restored text, and possibly the
selection, as things the person copied. A naive "append on every change"
script would log the person's selections.

### N4. Draft state still can't be read (confusing; round 3 F9, still open)

**Call:** `state_read {gizmoID: "r5.copied-today"}` and
`state_read {gizmoID: "r5.copied-today", draftID: "E2AFD03E-…"}` on a
previewed draft.

**Returned:** both gave `No gizmo r5.copied-today exists. gizmos_list names the installed ones.`
The `draftID` argument is silently ignored. `gizmos_run` replies carry no state.

**Expected:** read a draft's state, or return the state in the run reply. At
least the error should say drafts have no readable state. I worked around it in
requests 8 and 9 by also returning the value as an output.

### N5. `gizmos_list` hides an output's `delivery` and an app's `lifecycle` (cosmetic)

**Returned:** `gizmos_list` shows `r5.korean-to-clipboard`'s output as
`{"name": "korean", "required": true, "type": "text"}`. From the list it looks
like it only returns text, and `r5.copied-today` shows no sign that it runs on
every copy. `gizmos_inspect` does show `"delivery": "clipboard"`.

**Expected:** the description promises "each operation's runtime, capability
and ports", and delivery is what the gizmo does with its output, so a summary
should show it. The same goes for `onClipboardChange`, which is how a gizmo
reads everything the person copies.

### N6. A four-column `table` on a side edge is clipped (cosmetic)

**Observed:** in a screenshot of the main display at 21:09 (deleted, not
committed), the right-edge panel for `r5.downloads-biggest` showed File and
Size. The Bytes header was cut to "By", and Folder wasn't visible, with no
horizontal scroll.

**Why an agent can't fix it:** the kit rule allows no width or column config,
so its only choice is to guess how many columns fit. Either the component fits
or scrolls its columns, or the guide says how many fit on a side edge. Row
heights were also uneven (the first row shorter than the rest).

### N7. `gizmos_open` has no counterpart, so a verified resident stays open on the person's screen (confusing)

**Observed:** `gizmos_open {gizmoID: "r5.downloads-biggest"}` at 21:03:06
returned `{"opened": true}`. The panel was still open at 21:09 and refreshed
seven times. Each refresh walks 38,653 files.

**Expected:** an agent that opens a surface to check it can close it again, or
the reply says the panel stays until the person dismisses it.

### N8. `originalPath` rewrites `/private/tmp` to `/tmp` (cosmetic)

**Input:** `{path: "/private/tmp/claude-501/…/reveal-probe/sample-r5.txt"}`.

**Returned:** `originalPath: "/tmp/claude-501/…/reveal-probe/sample-r5.txt"`.
It still resolves (the reveal worked), but an agent comparing the path it sent
with the one it got back sees two different files. Keep the path as given, or
say that paths are standardized.

### N9. The sensitive-content rule isn't checked (confusing)

**Guide:** "a resident that keeps clipboard or screen content … its name and
description must say so."

**Staged anyway:** `r5.diag-sensitive`, the same `onClipboardChange` app named
"Clipboard History" with summary "A list of what you copied today.", staged
without a word.

**Expected:** "must" is either enforced at staging (refuse a clipboard or screen
resident whose name and summary don't disclose it) or softened to "should".

### N10. The guide's "nothing is shown" and "a preview delivers for real" leave out reveal (cosmetic)

**Two sentences miss it:**
- "A run over MCP is headless: nothing is acquired and nothing is shown": a `delivery.reveal` preview opens a Finder window on the person's screen.
- "A preview delivers for real: it copies, speaks and saves the note": this doesn't mention reveal.

Add "and reveals the file in Finder" to the second, and scope the first to acquisition and result windows.

### N11. An empty `draftID` gets an error about activation (cosmetic)

**Call:** `gizmos_run {gizmoID: "r5.table-to-csv", draftID: "", inputs: …}`.
This was a bug in my own script.

**Returned:** `Draft  is not staged. Activation consumes a draft; call gizmos_stage for a new one.`

**Expected:** the double space shows an empty id, but the text sends the reader
toward activation. Say `draftID is empty` instead.

## What worked everywhere

- **Every build is stage → run → activate → apply,** 4 calls for a tool.
- **The guide answered, before any call, every guess round 3 flagged as still open,** except "reply style".
- **Refusals name the fix:** a native name on a prompt op, a delivery on a non-text output, a blind model at stage and at run, a missing input over MCP, a stale workspace revision.
- **Deliveries report themselves** in the run reply.
- **No consent card appeared** for any run or activation.
- **Nothing was acquired from the person:** no Ask panel, no selection read.

## Left behind on this Mac

- **Installed, all `reachable: true`:**
  - Tools in the nested ring folder "Round 3" (`r3-folder`, now 17 of 24): `r5.word-char-count`, `r5.korean-to-clipboard`, `r5.three-bullets`, `r5.reveal-in-finder`, `r5.read-aloud`, `r5.ask-to-note`, `r5.table-to-csv`.
  - Right edge: `r5.copied-today` and `r5.downloads-biggest`.
  - Left edge: `r5.tally`.
  - Workspace revision 71.
- **Drafts never activated:** `r5.diag-sensitive`. The F2 and delivery-type probes were refused and never staged.
- **Settings changed by request 11, still set:**
  - `models.fastModel`: `gpt-oss:20b` → `gemma4`
  - `style.otherStyle`: `casual` → `polite` (this is its value from before round 3)
  - About you: not touched.

  To revert the model: `settings_inspect`, then `settings_apply` at that
  revision with `[{op: set, page: models, key: fastModel, value: "gpt-oss:20b"}]`.
  `r5.table-to-csv` then fails by name until a vision model is chosen.
- **Side effects:**
  - **Clipboard:** restored to its pre-round contents at the end.
  - **`r5.copied-today`:** cleared (state revision 15). Other clipboard residents on this Mac, such as `t2r4.clipboard-today`, will have recorded my probes, the CSV and the restore.
  - **Notes:** one note, "There are 1,440 minutes in a day.".
  - **Speech:** two short spoken phrases.
  - **Finder:** a window opened on the scratchpad folder and was closed.
  - **Ollama:** `gemma4` was unloaded once (`ollama stop gemma4`); it reloads on next use.
  - **Screen:** the Biggest Downloads panel `gizmos_open` opened may still be on the right edge, refreshing every minute.
  - **Screenshot:** the one screenshot was deleted after reading.
