# tester1, round 8: ten more strangers, other corners of a day

Every id starts with `r8.`. I built each request from what the server says:
- its `initialize` instructions;
- the tool descriptions;
- what the tools return.

I didn't read `Sources/` to build anything. Where a finding needed a cause, I
read logs, run records, defaults, and in four places the source; each of those
places says so.

This session's own MCP link was closed at start. As in rounds 5–7, I called the
socket through the `gizmo` stdio shim (`~/.local/bin/gizmo mcp`), opening one
connection per call.

**Two builds served the round.** Each call reconnects, so the restart cost
nothing.

| Gizmate pid | Started  | Binary built | Used for                  |
| ----------- | -------- | ------------ | ------------------------- |
| 59760       | 22:22:01 | 22:14        | discovery, requests 1–6   |
| 66892       | 22:54:21 | 22:53:15 (between 1e2643d and 321dad6) | requests 7–10, the scratchpad revision, cleanup |

**Discovery:**
- `initialize`: 17.1K.
- 19 tools.
- `capabilities_list`: 15.4K; seven native capabilities.
- `components_list`: 3.7K.
- `gizmos_list`: 57.8K (99 gizmos).
- `workspace_inspect`: 2.1K.
- Prompt gizmos run on `fastModel` `gpt-oss:20b` (local).
- An OpenAI key is set.

**The stranger eval ran during requests 1–7.** It put `eval.*` gizmos in the
More folder and on every edge. At 22:55 it cleared them. Because of it:
- the Round 8 folder went inside More, not in a root slot;
- request 7 found `r7.pomodoro` back on the top edge, where the eval's cleanup had put it.

A second eval run (tester2, `korean`) was using the clipboard from about 23:01.

**Total:** 136 calls, 10 failed (4 on purpose). All counts below exclude the
shared discovery and inspect calls.

## Summary

| #  | Request                                                         | Result                                   | Calls (failed)         |
| -- | --------------------------------------------------------------- | ---------------------------------------- | ---------------------- |
| 1  | Shorten the selected paragraph to half, keep the meaning         | **built with guesses**                   | 8 (0)                  |
| 2  | Turn the selected email into a reply that says no, politely      | **built with guesses**                   | 7 (0)                  |
| 3  | Extract every date and time from the selection into a list      | **built with guesses**                   | 4 (0), plus a 4-call probe (1) |
| 4  | Copy the selection as a Markdown quote linking the front page   | **could not build**: needs a macOS Automation grant nobody gave | 2 (1) |
| 5  | CPU and memory load on the left edge, live                      | **built with guesses**; seen updating    | 10 (0)                 |
| 6  | A scratchpad on the right edge that keeps what I type           | **built with guesses**; typing not verified by a real keystroke | 18 (1 deliberate) |
| 7  | Count down to my flight 2026-10-03 09:40 on the top edge         | **built with guesses**; seen on the edge | 13 (1 deliberate)      |
| 8  | Compress the selected image files into a zip on my Desktop      | **built with guesses**                   | 7 (2: 1 deliberate, 1 N6) |
| 9  | Read my clipboard aloud, in whatever language it is in          | **built with guesses**; the language part holds only because an OpenAI key is set (N7) | 5 (0) |
| 10 | When I copy a URL, save its title to a note                     | **built with guesses**; two real copies saved two notes | 17 (2) |

Ten new defects are below:
- **N1** keeps every copied text, passwords included, on disk and shows it in a window.
- **N2** blocks request 4.

**Round 7's N6 still reproduces** (see the end).

---

## 1. "Shorten the selected paragraph to half its length, keep the meaning." — built with guesses

`r8.shorten` is a prompt tool:
- **Input:** `text`, acquisition `selection`.
- **Output:** `shortened`, text, `delivery: replace`.
- **Placement:** the first slot of a new folder, `r8-tools` ("Round 8"), in More's slot 15.

**Previews:**

| Instruction                                  | English (95 words, 572 chars) | Korean (217 chars)  |
| -------------------------------------------- | ----------------------------- | ------------------- |
| "about half of its word count (40–60%)"      | 53 words (56%)                | 164 chars (**76%**) |
| "count its characters … 40%–55% of that count" | 359 chars (63%)             | 98 chars (45%)      |

- Both `replace` deliveries came back `delivered: false`, with the reason "A run over MCP has no selection to type over", and the text as the artifact.
- **Calls:** stage, run ×2, stage, run ×2, activate, apply (creates the folder and puts it in More). **8.**

**Guesses:**
- **Replace or show:** "shorten the selected paragraph" reads as an edit in place, so I chose `replace`. A preview can't show a replace, so what the person would get is unverified.
- **What "half" is measured in:** words fail for Korean, so I used characters.
- **"Half" is only approximate:** the local model lands between 45% and 63%. The ops can't chain, so nothing can measure and retry.

## 2. "Turn the selected email into a reply that says no, politely." — built with guesses

`r8.polite-no` is a prompt tool:
- **Input:** `email`, acquisition `selection`.
- **Output:** `reply`, text, `delivery: clipboard`.

**Previews:**
- **First instruction:** "Hi Hannah, Thank you for the invitation. I'm afraid I can't accept. Best wishes." It's correct but curt.
- **Second instruction** (three to five sentences, thank for the specific thing, no invented reason): a four-sentence English reply, and a Korean reply to a Korean meeting request.
- **Delivery:** every preview replied `deliveries: [{delivered: true, delivery: clipboard, bytes: …}]`, and `pbpaste` matched.

**Calls:** stage, run, stage, run ×2, activate, apply (together with request 3). **7.**

**Guesses:**
- **Clipboard or replace:** a reply shouldn't type over the email it answers, so I chose clipboard.
- **Length and warmth.**
- **Language:** the email's.
- **Signature:** none. The model doesn't know the person's name. About you has it, but nothing says a prompt gizmo sees About you.
- **Trailing spaces:** the Korean reply's lines end in two spaces (Markdown line breaks from the model), and they reach the clipboard as they are.

## 3. "Extract every date and time from the selection into a list." — built with guesses

`r8.dates` is a prompt tool:
- **Input:** `text`, acquisition `selection`.
- **Output:** `dates`, markdown, no delivery.

**Previews:**
- **A mixed English/Korean text:** eight bullets, including `3/20`, `23–27 March`, `금요일 오후 2시` and `EOD tomorrow`. "Two weeks" was correctly left out. "9:30am starting next Tuesday" came back as two items.
- **"Thanks for the coffee":** `No dates or times found.`

**Calls:** stage, run ×2, activate. **4.**

**Probe, `r8.probe-dates-collection`: can "a list" be a collection?**
- **Instruction without a shape:** "Find every date…" gave ✗ `The prompt returned invalid structured outputs. The data couldn't be read because it isn't in the correct format.` (N5).
- **The same instruction plus "Reply with only this JSON object: {"dates": [{"id": "1", "type": "text", "value": …}]}":** succeeded, with a `collection` artifact of two items.
- **Calls:** stage, run ✗, stage, run. **4.**
- **What stayed unbuilt:** I kept the markdown version. What a tool's result window draws for a collection is not said anywhere.

**Guesses:**
- **List shape:** markdown or collection, and for a collection, what wire shape to ask the model for (N5).
- **Relative dates:** keep them as written, or resolve them. The prompt isn't given today's date, so resolving "next Tuesday" would be a guess. I kept them as written.

## 4. "Copy the selected text as a Markdown quote with a link to this page." — could not build

`r8.quote-link` is a python tool:
- **Input:** `text`, acquisition `selection`.
- **Output:** `quote`, markdown, `delivery: clipboard`.

The script works like this:
1. **Find the browser.** `lsappinfo visibleProcessList` gives apps in front-to-back order; the script takes the first Safari- or Chromium-family browser. Over MCP the front app is the terminal, so the nearest browser, Arc, was the one found.
2. **Ask it for the page.** `osascript` asks for the active tab's URL and title.
3. **Build the quote:** `> text\n>\n> — [title](url)`.

**The failing call** (22:50:16):

```json
{"gizmoID": "r8.quote-link", "draftID": "2B9C6CA2-957F-439A-8FA5-83713C4B9150",
 "inputs": {"text": {"kind": "inline", "value": "Small tools beat big platforms\nwhen the person makes them."}}}
```

The reply, 20.2 s later:

```
Script exited with status 1.
Arc did not answer; allow Gizmate to control Arc in System Settings › Privacy & Security › Automation.
```

- **On screen:** a macOS prompt reading "**"cmux"** wants access to control "Arc" … A program running within cmux would like to use AppleScript. [Don't Allow] [Allow]".
- **How long:** it was still up at 23:05, after the script's `osascript` had been killed. It asks for a person's decision, so I didn't click it.
- **Can it be activated:** no. The latest preview failed, so the draft can't be activated, and the request can't be built until someone answers. See N2.

**Calls:** stage, run ✗. **2.**

**Guesses:**
- **What "this page" is:** the front browser's active tab, found by window order.
- **Which browsers:** Safari and the Chromium family have the AppleScript for it. The running Aside and the installed Zen don't, so the script would refuse them.
- **Link text:** the page title.
- **The permission:** whether an Automation prompt is acceptable at all. The guide doesn't mention Automation.

## 5. "Show the current CPU and memory load on the left edge, live." — built with guesses

`r8.load` is an app:
- **Operation:** python `sample`, which uses `psutil`: `cpu_percent(interval=0.5)`, and memory as (total − available) / total.
- **Output:** `load`, text.
- **Lifecycle:** `onMount` and `onRefresh` every 3 s.
- **State:** session state.
- **View:** a `text` bound to `sample.load`.

**Previews (5):** CPU 0%, 24%, 34%, 23%, 32%; memory 85–86% (30.7 of 36 GB).
- **CPU check:** `top -l 2` at the same time said 24.7%.
- **Memory check:** `vm_stat` gives wired 17.6 GB + active 5.1 GB + compressed 7.2 GB ≈ 30 GB, which matches.
- **The first 0% is suspect:** the first sample of a fresh process read 0%.

**Placement:** `setEdge left ["eval.tally", "r7.pomodoro", "r8.load"]` at revision 205.

**Seen live:** with `gizmos_open` and screenshots, the panel read "CPU 35% / Memory 85% (30.7 of 36 GB) / Updated 22:51:58", then 22:52:04, then 22:52:35. The view bound to a lifecycle output shows the latest run.

**Calls:** stage, run ×5, activate, apply, open, close. **10.**

**Guesses:**
- **Interval:** 3 s means a python process about every 3 s, taking about 1 s each, while the panel is shown. Nothing says what's too often.
- **What "memory load" means.**
- **Output or state binding.**
- **Where "live" shows:** only in the opened panel. A tab can't show a value, so the edge itself shows nothing live.
- **An existing gizmo already does this:** `gizmos_list` holds "Mac Usage" (`tool.EA1AADBF-…`, "Shows live CPU, memory, … usage", an app on no edge). A careful agent would offer to place that first.

## 6. "A scratchpad on the right edge that keeps what I type between restarts." — built with guesses; typing not verified

**Revision 1:**
- **State:** persistent, `{text, savedAt}`.
- **View:** a `form` with a `textarea` control bound to `state.text`, and a `submit` action that runs python `save` with input `text` bound to `state.text`.
- **Preview:** `save` with inline text; the draft state became revision 1 with the text.
- **Installed:** placed with `setEdge right [..., "r8.scratchpad"]`. `save` wrote the text, and `gizmos_open` showed the panel.

What the panel showed, top to bottom:
1. A section label "SCRATCHPAD", a "Use saved result ⌄" menu and an **empty text field** (N3).
2. The textarea holding the text.
3. A **Save** button.

**I couldn't verify real typing.** The brief's way to test typing is posting a click and keys with `cliclick`. This session's permission classifier refused the click, and I didn't work around it.

**What the source says instead** (N4):
- **Typing saves:** `GizmoSurfaceModel.edit` → `apply` → `platform.states.update` runs on every edit of a state-bound control, so typing is kept without Save.
- **The empty field:** `GizmoSurfaceView` draws `GizmoInputForm` for every input of the first operation that no control binds with `source: input`. An action's inputs don't count.

**Revision 2:** `save` has no inputs and only stamps `savedAt`.
- **Activating without `expectedActiveRevision` (deliberate):** ✗ `The gizmo is installed at active revision "1"; pass expectedActiveRevision "1" to replace it.`, which I could act on.
- **Activating with `"1"`:** active revision 2, available `["1", "2"]`.
- **The panel** now had one field (focused, text selected) and Save.

**Kept across a restart: verified.** The text saved at 22:53:21 on pid 59760
read back unchanged at 23:01:53 and 23:02:05 on pid 66892 (started 22:54:21).

**Calls:** stage, run, state_read, activate, apply, state_read, run, state_read, open, close; stage, run, inspect, activate ✗, activate, state_read, open, close, state_read. **18** (the list also counts the retried activate).

**Guesses:**
- **Whether typing saves:** the guide says "Forms submit explicitly", so I added a Save operation it turns out not to need.
- **The empty field:** what it is, and how to get rid of it.
- **Textarea height:** unknown until I read `lineLimit: 1...5`, so the scratchpad shows at most five lines.
- **Whether an app may have no operation at all:** not tried.

## 7. "Count down to my next flight: 2026-10-03 09:40, on the top edge." — built with guesses

`r8.flight` is an app:
- **State:** persistent `{departure: "2026-10-03T09:40"}`, so "my flight moved" is one `state_update`.
- **Operation:** python `tick` formats the time left.
- **Lifecycle:** `onMount`, and `onRefresh` every 30 s.
- **View:** `text`.

**Previews:**
- **Normal:** `16 days 10 h 44 min to your flight\nSat 3 Oct, 09:40`, at 22:55.
- **Bad date (deliberate):** after `state_update` to `"3 Oct 9:40"` at expected revision 0 → ✗ `Script exited with status 1.\nThe flight time '3 Oct 9:40' is not a date like 2026-10-03T09:40.`
- **Fixed:** `state_update` back at revision 1, preview passed, activated.

**Placement:** `setEdge top ["r8.flight"]` at 229 returned
`displaced: [{edge: top, gizmoID: r7.pomodoro, reachable: false, next: "… setEdge top with it puts it back, or setRingSlot puts it on the ring."}]`.
To keep it reachable I put it on the left edge at 230.

**Seen:** `gizmos_open` showed the top panel with the countdown.

**Calls:** stage, run, state_update, run ✗, state_read, state_update, run, activate, state_read, apply, apply, open, close. **13.**

**Guesses:**
- **Time zone:** this Mac's (KST). A flight time is local to its airport.
- **Precision:** minutes, refreshed every 30 s.
- **The pomodoro:** move the displaced gizmo, or ask. I moved it.
- **What shows after departure.**
- **Where the countdown shows:** only in the opened panel. The tab can't show it.

## 8. "Compress the selected image files into a zip on my Desktop." — built with guesses

`r8.zip-images` is a python tool:
- **Input:** `files`, `file`, `multiple`, acquisition `["finderSelection", "files"]`.
- **Output:** `summary`, text.
- **What it does:** keeps image extensions or `image/` media types, and zips them with deflate level 9 into `~/Desktop/Images <date> at <time>.zip`, renaming on a clash.

**Revision as first staged (it also had a `zip` file output)** → ✗ `The result file is outside this run's allowed files.` (N6).
- **Side effect:** the zip was already on the Desktop.
- **The fix:** the file output had to go. The guide says output files are created under `GIZMO_WORKSPACE`, and the person asked for the Desktop.

**Second revision:**
- **`notes.txt` alone (deliberate):** ✗ `Script exited with status 1.\nNone of the selected files is an image.`
- **`beach.png`, `city night.png`, `sunset.jpg`, `notes.txt`:** `Zipped 3 images (0.4 MB → 0.4 MB) into Images 2026-09-16 at 22.57.03.zip on your Desktop. Skipped 1 file that is not an image: notes.txt.`
- **The archive:** `unzip -l` listed the three names as the person's files have them, including the space.
- **Cleanup:** both test zips were deleted from the Desktop.

**Calls:** stage, run ✗, stage, run ✗, run, activate, apply. **7.**

**Guesses:**
- **Port type:** `file` or `image`.
- **"Compress":** a zip only, no re-encoding. 437,776 B went to 416,416 B.
- **Mixed selections:** skip the other files or refuse. I skipped them.
- **Name and clashes.**
- **Showing the file:** how to point the person at a file outside the workspace. Only a text summary can.

## 9. "Read my clipboard aloud, in whatever language it is in." — built with guesses

`r8.read-clipboard` is a python tool:
- **Input:** optional `text`, with no acquisition. When `text` is empty the script reads `pbpaste`.
- **Output:** `spoken`, text, `delivery: speak`.

**Previews:**
- **Clipboard `안녕하세요, 클립보드 테스트입니다.`:** succeeded, `deliveries: [{delivered: true, delivery: speak}]`.
- **Inline `Привет, это проверка.`:** the same.
- **Log:** Gizmate's log showed playback starting on the built-in speakers about 3.6 s after each run.

**Calls:** stage, run ×2, activate, apply. **5.**

**Guesses:**
- **Getting the clipboard:** there's no `clipboard` acquisition, so python reads `pbpaste`.
- **How `speak` picks a language:** not said. The source says an OpenAI key → `gpt-4o-mini-tts` (reads any language); no key → `AVSpeechUtterance` with no voice. On this Mac the key is set, so the language held (N7).
- **Previewing speech:** reading the clipboard aloud in the room during a preview.
- **The optional `text` input:** an extra port only so an agent can preview without touching the clipboard.

## 10. "When I copy a URL, save its title to a note." — built with guesses

`r8.url-title` is an app:
- **Lifecycle:** `onClipboardChange: save`.
- **Operation:** python `save`. For an `http(s)` URL it fetches up to 1 MB with a 10 s timeout, parses `<title>` (or `og:title`), outputs `note` (`delivery: notes`, `required: false`) as "title\nurl", and prepends `{title, url, savedAt}` to state (30 kept).
- **Not a URL, an unreachable page, or no title:** it succeeds with no output.
- **View:** a `list` of state `saved`.
- **Placement:** ring folder `r8-tools`, slot 5.

**Staging:**
- **Without views** → ✗ `$.views: An app requires at least one view` (N8).
- **Without the word "passwords"** → ✗ `r8.url-title keeps everything you copy … Add to its summary: "Keeps everything you copy, passwords included."`

  That sentence is false for this gizmo, which keeps only URLs. So I wrote "It sees everything you copy, passwords included, but keeps only web addresses and their page titles." Staging took it.

**Previews:**
- **Plain text:** succeeded, no deliveries, log `not a URL; nothing saved`.
- **`https://example.com`:** note "Example Domain\nhttps://example.com", `noteID 392F10E4-…`.
- **`https://no-such-host-r8.invalid/page`:** succeeded, nothing saved.

**Installed, real copies (`pbcopy`):**

| Copied at | Text                                          | State revision | Note (Gizmate defaults) |
| --------- | --------------------------------------------- | -------------- | ----------------------- |
| 22:59:49  | `https://example.org/`                        | 1              | 22:59:50 "Example Domain" |
| 22:59:56  | `hello, not a link`                           | —              | none                    |
| ~22:59:57 | `https://www.iana.org/help/example-domains`  | 2              | 22:59:57 "Example Domains" |

`artifacts_list {gizmoID: r8.url-title}` listed only the preview's artifact. The
two lifecycle notes were readable only in the app's defaults. That's the same
gap as round 7: nothing over MCP confirms a lifecycle delivery.

**Calls:** stage ✗ ×2, stage ×2, run ×3, state_read, activate, apply, state_read ×2, artifacts_list, open, close, state_read, and one more state_read after deletion. **17.**

**Guesses:**
- **The view:** an app needs one (N8), so I had to invent one.
- **Where to put it:** ring or edge, when the request names no place. I chose the ring.
- **The "passwords" sentence:** the one staging suggested is false here.
- **What a failing lifecycle run shows the person:** not said. Round 7's N1 alert stalled the server, so I made every failure silent.
- **Fetching the link visits it:** a password-reset or magic-sign-in link can be consumed just by copying it. A careful agent must say so, and nothing in the guide prompts that.
- **Note title and body:** the note is titled with the gizmo's name, so the page title goes in the body.

---

## The three changes that would have removed the most guesses

1. **Give a gizmo the front app's page, and say what AppleScript costs.** Request 4 couldn't be built, and nothing the server says warned me.
   - **In the model:** an acquisition (say `frontPage`: `{url, title, app}` of the front browser tab) or a native capability, asked once from Gizmate.
   - **In the guide:** a python script that drives another app raises a macOS Automation prompt on the person's screen that outlives the run (N2).
   - **What it removes:** request 4's failure and its guesses about which browser, which AppleScript, and whether a prompt is acceptable.
2. **Say what non-text outputs need.**
   - **Prompt outputs:** the prompt runtime doesn't give the model an output's wire shape, so the instruction must spell it. Better, Gizmate sends it; and the error names the output and the shape it expected (N5).
   - **File outputs:** a file output must be under `GIZMO_WORKSPACE`, and a file the person asked for somewhere else (their Desktop) is written there by the script and reported as text. The refusal should say the same (N6).
   - **What it removes:** request 3's collection guess and request 8's Desktop guess and failed run.
3. **Say how a resident's view behaves.**
   - **Typing:** a control bound to state saves as the person types, and needs no operation (N4).
   - **The first operation's inputs:** if no control binds one, it's drawn as a field above the views (N3).
   - **Views:** an app needs at least one (N8). A value shows only when the panel is open; a tab shows no value.
   - **Watchers:** an `onClipboardChange` watcher still needs a view and a place.
   - **What it removes:** request 6's Save operation and empty field, request 10's invented view, and requests 5 and 7's "live on the edge" expectation.

---

## New defects

### N1. A clipboard watcher keeps every copied text on disk and shows the last copy in its window, whatever the gizmo keeps (wrong result: privacy)

**Observed with `r8.url-title`,** whose script keeps only URLs.

Every copy, not only URLs, is written to disk as the run's input:
- `~/Library/Application Support/Gizmate/GizmoPlatform/Runs/b37a46cc….json`: `gizmoID r8.url-title, session home, operation save, inputs {text: "hello, not a link"}` (13:59:56Z).
- `…/Runs/125b4be7….json`: the same with `inputs {text: "자료를 오늘 오후 3시까지 보내주십시오. 늦으면 안 됩니다."}` (14:01:46Z). This is text the eval copied, which the gizmo ignored.
- The directory holds 1,368 run records. I saw no pruning.

**The window shows the last copy.** `gizmos_open r8.url-title` (23:02:05) opened its window with a "COPIED TEXT · Use saved result ⌄" field holding that Korean sentence, the last thing copied, above the list of saved titles. (Screenshot read, not committed.)

**Why it matters:**
- **For the person:** a password copied from a password manager is written to a run record and shown in clear text in a gizmo's window. The gizmo itself was written, and staged, to keep only web addresses.
- **For the agent:** the guide's "run inputs are not kept as artifacts" is true, but it reads as "not kept". Staging's forced sentence "Keeps everything you copy, passwords included" turns out to describe Gizmate's run records, not the gizmo.

**Expected:**
- A lifecycle run's bound clipboard input isn't persisted beyond the run (or is pruned quickly).
- It isn't shown as an editable field in the resident's view (N3).

### N2. A python script that drives another app raises a macOS Automation prompt that outlives the run; the guide says nothing, and "link to this page" can't be built (blocks a build)

**Observed:** request 4's `osascript` to Arc raised the prompt shown there.
- **The run:** failed after my 20 s timeout. The prompt stayed on screen from 22:50:16 past 23:05, well after the process that asked was gone.
- **Whose name is on it:** "cmux", not Gizmate. The `swift run` build's responsible process is the terminal, so a grant here wouldn't carry to the packaged app.

**Why it matters:**
- **For the agent:** the only route to "the page I'm on" is AppleScript, and the guide doesn't say it prompts, whose name the prompt carries, or that a preview can't pass until someone answers.
- **For the person:** an agent building on their Mac leaves a system dialog in front of them.

This is round 6's N2 (Calendar) again, for browsers.

**Expected:**
- **Model:** a way to read the front browser tab's `{url, title}` from Gizmate (an acquisition or a native capability), since "link to this page" is a request people will make.
- **Guide:** until then, a sentence that scripting another app asks the person through macOS and can't be previewed headlessly.

### N3. A resident draws its first operation's inputs as an empty field above its views, even when an action or a lifecycle trigger supplies them (confusing)

**Observed:**
- `r8.scratchpad` revision 1: "SCRATCHPAD · Use saved result ⌄" and an empty field above the form's textarea.
- `r8.url-title`: "COPIED TEXT · Use saved result ⌄" holding the last copy (N1).

**Cause (source):**
- **Where it's drawn:** `GizmoSurfaceView.swift:37` draws `GizmoInputForm` when `uncoveredInputs(primaryOperation)` isn't empty.
- **What counts as covered:** `GizmoPresentation.swift:213` counts a port as covered only when a control binds it with `source: input`. An action's `inputs` and a lifecycle's filled `text` / `changeCount` don't count.

**Why it matters:** the person sees a box that does nothing they can use, and has no Run button to go with it. An agent finds out only by opening the gizmo and looking.

**Expected:** ports that an action binds, or that a lifecycle fills, aren't drawn. Or the guide says how to avoid the field.

### N4. The guide says "Forms submit explicitly", but a control bound to state saves on every keystroke (confusing)

**Guide:** "form for controls the person edits … Forms submit explicitly", and "Actions pass the edited values to an operation".

**Source:** `GizmoSurfaceModel.edit` → `apply(binding:)` → `platform.states.update(...)` for a `source: state` binding, on every change of the text field. A scratchpad needs no operation, action or Save button to keep what's typed.

**Also:** `KitTextField(… lineLimit: 1...5)` means a `textarea` shows at most five lines, and nothing says so.

**Not verified by a real keystroke:** posting the click was refused in this session. A Codex session with computer use can confirm it in one minute:
1. Open `r8.scratchpad` after `gizmos_restore`.
2. Type a word.
3. Call `state_read`.

**Expected:** the guide says a state-bound control writes the state as the person edits it, and actions are for running operations. It also names the textarea's height.

### N5. A prompt with a non-text output fails with an error that names neither the output nor the shape it wanted (blocks a build for non-text outputs)

**Observed:** `r8.probe-dates-collection` (output `dates`, `collection`) with the instruction "Find every date and time … Durations are not dates." →

```
The prompt returned invalid structured outputs.
The data couldn't be read because it isn't in the correct format.
```

Adding `Reply with only this JSON object: {"dates": [{"id": "1", "type": "text", "value": "…"}]}` to the instruction made it pass.

**Guide:** it says only "any other output set as a JSON object keyed by output name". It doesn't say:
- that the model isn't told that shape;
- which wire shape each type needs (a collection's items need `id`, `type`, `value`).

**Expected:** Gizmate gives the model the output schema. Or the guide says the instruction must spell it, and the error names the output, the expected shape and what came back.

### N6. A python file output outside `GIZMO_WORKSPACE` fails the run with a message that doesn't say which output, which path, or what to do (confusing)

**Observed:**
- **The first `r8.zip-images`:** it returned `{"zip": {"path": "/Users/…/Desktop/Images 2026-09-16 at 22.56.48.zip", …}}`, and the run failed with `The result file is outside this run's allowed files.`
- **Side effect:** the script had already written the zip to the Desktop, so a failed preview left a real file behind.

**Expected:** "Output `zip` is at `/Users/…/Desktop/….zip`, outside this run's workspace. Create output files under `GIZMO_WORKSPACE`. A file written for the person elsewhere stays there; report its path as text."

### N7. `delivery: speak` reads other languages only when an OpenAI key is set, and the guide doesn't say so (wrong result on installs without the key)

**Guide:** "speak reads it aloud".

**Source** (`LLM/SpeechOut.swift`):
- **With an OpenAI key:** `gpt-4o-mini-tts`, voice `alloy`, which reads any language.
- **Without one:** `AVSpeechSynthesizer().speak(AVSpeechUtterance(string:))` with no voice set. That's the system voice, whatever language the text is in.

**Reply:** `deliveries` says `delivered: true` in both cases, before synthesis starts.

**On this Mac:** a key is set, so request 9 held. On an Ollama-only install, "in whatever language it is in" would read Korean with an English voice, and the agent couldn't tell.

**Expected:** the local path picks a voice from the text's language (`NLLanguageRecognizer` → `AVSpeechSynthesisVoice(language:)`), or the guide says what `speak` does with each language.

### N8. "An app requires at least one view" isn't in the guide, so a background watcher must invent one (confusing; low)

**Observed:** staging `r8.url-title` with lifecycle `onClipboardChange` and `views: []` → ✗ `$.views: An app requires at least one view`.
- **Guide:** it says `onClipboardChange` runs "while the app is installed and placed on the ring or an edge", but not that it needs a view.
- **Why it matters:** a request with nothing to show ("when I copy X, do Y") becomes an app with an invented view in a ring slot.

**Expected:** the guide says it. Or a watcher with no views is allowed, and placed somewhere that isn't a slot.

### N9. `removeFolder` that leaves gizmos on no slot says nothing (confusing; low)

**Observed:** cleanup at revision 240 removed `r8-tools` with six gizmos in it.
- **The reply's `displaced`:** it listed the three gizmos that left the edges, and nothing about the six ring gizmos now reachable nowhere.
- **The reply's keys:** `disabledBundledGizmos, displaced, edges, overrides, revision, ring, schemaVersion, shortcuts`.

**Expected:** `displaced` (or a sibling) names ring gizmos that became unreachable, as it does for edges.

### N10. A nested folder's path has to be worked out by hand, and the error for a wrong one lists only root folders (cosmetic)

**Observed:**
- **`workspace_inspect`:** it lists `ring.folders` flat, `More` and `r8-tools` side by side, and doesn't say `r8-tools` is inside `More`.
- **`setRingSlot` with `path: ["r8-tools"]` (deliberate) →** ✗ `path ["r8-tools"] does not lead to a folder: the root ring has no folder slot with id "r8-tools", and its folders are "More" (id "6D6F7265-…"). path is folder ids from the root, never names.`

The stranger eval's cleanup made the same mistake: dev2's pane showed `["r8-tools"] does not lead to a folder … not deleted: eval.dictate-note`.

**Expected:** the error says `r8-tools` is at `["6D6F7265-…", "r8-tools"]`, or inspect gives each folder its path.

---

## Round 7 items re-checked in passing

| Item  | Was                                                        | Now | Evidence |
| ----- | ---------------------------------------------------------- | --- | -------- |
| r7 N6 | `state_read` on a deleted gizmo points at an old draft     | **still reproduces** | After `gizmos_delete r8.url-title` (23:03:44), `state_read {gizmoID: r8.url-title}` → `r8.url-title is not installed; it is staged as draft AA3DB953-…`, the draft superseded at 22:59:36 by the one I activated. `gizmos_list` said `deleted: true`. |
| r6 N8 / r7 | a lifecycle delivery can't be confirmed over MCP     | **unchanged** | `artifacts_list {gizmoID: r8.url-title}` listed only the preview's artifact; the two lifecycle notes were only in defaults. |

No `r8.` run started after deletion: no run record newer than 23:03:45 names an `r8.` gizmo.

## Notes for main (not Gizmate defects)

- **A macOS dialog is still on the screen.** It reads "cmux wants access to control Arc" and has been up since 22:50:16 (request 4). It's the person's decision, so I left it. Don't Allow is the safe answer if nobody wants cmux scripting Arc.
- **Posting clicks is refused in this pane.** The auto-mode classifier refused `cliclick`, so N4 needs a Codex session or a person.
- **The eval's cleanup found my Round 8 folder** and failed on its path (N10). It reported `eval.dictate-note` not deleted and `tester2.day-one-count` not put back.

## Left behind on this Mac

- **Deleted, revisions retained:**
  - `r8.shorten`, `r8.polite-no`, `r8.dates`, `r8.load`, `r8.flight`, `r8.zip-images`, `r8.read-clipboard`, `r8.url-title`: revision 1 each.
  - `r8.scratchpad`: revisions 1 and 2.
- **Drafts never activated:**
  - `r8.quote-link` `2B9C6CA2-…`;
  - `r8.probe-dates-collection`, two drafts;
  - superseded drafts of `r8.shorten`, `r8.polite-no`, `r8.zip-images`, `r8.url-title`.
- **Workspace (revision 250):**
  - **Top edge:** `r7.pomodoro`, as when request 7 took it.
  - **Left and right edges:** empty, as the eval's cleanup left them.
  - **Round 8 folder:** removed, with More's slot 15 emptied.
- **Notes saved:** three "Copied Link Titles" notes (22:59:36, 22:59:50, 22:59:57). No MCP call deletes a note.
- **Run records:** they hold every text copied between 22:59:49 and 23:03:44 (N1).
- **Clipboard:** not restored. It held an eval case's Korean sentence before my previews, and the running eval now owns it.
- **Desktop:** both test zips deleted.
- **Screenshots:** read and deleted, not committed.
- **Processes:** none left.
- **Settings:** unchanged by me (`fastModel gpt-oss:20b`, revision `6fb8778c63fdb222`).
