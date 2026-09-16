# tester2 round 4 — the same eleven strangers, through Codex and MCP only

Date: 2026-09-16
Tester: tester2
Surface: the already-running Gizmate instance through `~/.local/bin/gizmo mcp`; no computer use

## Scope and restart

I started only with the MCP `initialize` instructions, `tools/list`, `capabilities_list`, `components_list`, `gizmos_list`, and `workspace_inspect`. I did not read tester1's report until all eleven requests had been built or attempted.

The server restarted at approximately **20:26 KST** while I was beginning `settings_inspect`. That transport closed once. Main had announced the restart, so I reconnected, repeated discovery, and did not count it as a defect. The post-restart workspace began at revision `47`.

The post-restart initialize guide now says an MCP call is the user's consent; an MCP run is headless and must fail immediately when an input is missing; a Python-runtime installation wait returns `Waiting for consent in Gizmate` instead of hanging; `onClipboardChange` can run a placed app while hidden; and `artifacts_list` returns paged summaries, with values read separately.

That behavior held. **No MCP call showed a consent decision, no Allow card was involved, and no call hung.** The slowest call was the Korean prompt preview at **7.923 seconds**, far below the two-minute threshold.

Discovery was repeated on fresh connections around the expected restart: 12 discovery tool calls total, 0 failed. The duplicate calls were connection verification, not build work.

## Summary

| # | Request | Result | Build calls (failed) |
|---|---|---|---:|
| 1 | Count words and characters | built with guesses | 7 (1) |
| 2 | Translate to Korean → clipboard | **could not build as one run; installed two-step approximation** | 7 (1) |
| 3 | Three-bullet summary | built | 7 (1) |
| 4 | Open selected file's folder | **could not build correctly; installed result opens Gizmate's artifact folder** | 7 (1) |
| 5 | Read selection aloud | built | 7 (1) |
| 6 | Screenshot table → CSV clipboard | **could not build as one run; installed three-step approximation** | 7 (1) |
| 7 | Everything copied today, right edge | built with guesses, revision 2 | 10 |
| 8 | Clickable tally, left edge | built | 5 |
| 9 | Biggest files in Downloads, edge | built with guesses | 5 |
| 10 | Ask a question → new note | built with guesses, revision 2 | 11 (1) |
| 11 | Model, reply style, About you | built with guesses | 6 (1) |

The shared failed call for requests 1–6 and 10 was an attempted append to the already-full 16-slot **More** folder:

```json
{"expectedRevision":47,"operations":[
  {"op":"upsertFolder","folder":{"id":"t2r4-folder","name":"Tester2 Round 4","icon":"testtube.2","slots":["<cumulative t2r4 gizmos>"]}},
  {"op":"setRingSlot","path":["6D6F7265-0000-4000-8000-000000000001"],"index":16,"item":{"kind":"folder","id":"t2r4-folder"}}
]}
```

Response: `The Ring slot index is invalid.` The message remains actionable only if the agent already knows that the folder is full. I recovered without replacing anyone's item by appending each tool through `upsertFolder` to the existing nested `r3-folder`, one fresh workspace revision at a time. Final workspace revision: `57`.

## 1. Count words and characters — built with guesses

Installed `t2r4.word-char-count` revision 1: a Python tool with `text` input acquired from `selection` then `ask`, and a text `result` output.

Stage returned draft `31D8E530-6FFF-4CC0-B622-EE5CFBF22614`, fingerprint `5ca4c14540179f6ab74ec5ddfd6cf10baa08ebd49f70425d4b451c1266454a04`.

Exact preview binding:

```json
{"gizmoID":"t2r4.word-char-count","draftID":"31D8E530-6FFF-4CC0-B622-EE5CFBF22614","operationID":"run","inputs":{"text":{"kind":"inline","value":"Gizmate keeps useful tools close."}}}
```

Run `5D501E7C-5F8D-4C59-ABF2-21F5E5952009` succeeded in 0.114 s with `5 words · 33 characters`. It is reachable in the nested ring folder.

Guesses: “characters” means Python Unicode code points including spaces and punctuation; `icon` appears to be an SF Symbol but the guide still does not say so.

## 2. Translate to Korean and copy — installed approximation, not one-run behavior

Installed `t2r4.korean-clipboard` revision 1 as a tool with two operations:

1. prompt `translate`: selected text → Korean text;
2. native `copy`: `delivery.clipboard`, invoked by a **Copy Korean** button bound to the translation output.

Stage returned draft `372664B9-8C12-441F-B30D-68D6AB12F772`, fingerprint `2e27a8badc0f1b51e229982c91fa183f5623c573b3dbd966b1242f76b4f8fb2f`.

The inline preview of `Please send the revised contract tomorrow.` ran operation `translate` and returned `수정된 계약서를 내일 보내 주세요.` in 7.923 s. It did not and could not preview an automatic copy, because one run executes one operation. The installed result requires a second click.

Finding — **blocks the request as stated:** the manifest can bind one operation's output into a button for another operation, but it cannot declare an automatic prompt → native-delivery chain.

## 3. Three-bullet summary — built

Installed `t2r4.three-bullets` revision 1: prompt input `source` from selection/ask, markdown output `summary`, instruction to return exactly three bullets.

Draft `9E4039F7-42E4-4868-9D7C-3A1AF23B6983`, fingerprint `02e4013f4b112c61400e108fec84e03ea4524c23a06941173b422d52c386c6cb`.

The inline preview about a Friday launch, Wednesday design sign-off, Mina owning QA, and Daniel owning release notes succeeded in 1.175 s and returned exactly three accurate bullets. It is reachable in the nested ring folder.

No functional guess was needed beyond the unexplained icon convention.

## 4. Open the selected file's folder — wrong result

Installed `t2r4.reveal-folder` revision 1: a Python tool with a `file` input using `files` acquisition. The script receives the path, chooses its parent, and calls `open <parent>`.

Draft `B21BAC2E-70D2-4902-9EAF-1845D2D2370F`, fingerprint `ceef43093e9cb585ede81dc2c5b8a70898232483fb46386d13893bc41732fa86`.

Exact preview input:

```json
{"file":{"kind":"inline","value":{"path":"/Users/vadimchoi/Documents/vadim/translater/Package.swift","name":"Package.swift"}}}
```

The run succeeded in 0.220 s, but the script received a managed copy under `~/Library/Application Support/Gizmate/GizmoPlatform/Artifacts/.../files/`, so it opened that folder instead of the repository. The original location is not preserved in the file value.

Finding — **wrong result / blocks this class of tool:** the guide says an MCP path may be any readable file but does not say that the runtime receives only an artifact copy. Reveal, move, rename, or tag operations cannot act on the original Finder item.

## 5. Read the selection aloud — built

Installed `t2r4.read-aloud` revision 1 using native `delivery.speak`, with `text` acquired from selection/ask and echoed as a text output.

Draft `1203CC63-1EC4-4BBB-B35B-AB0218958EB3`, fingerprint `1d2965e8ea99f56b3c99e033c98a0a62928431c6763c75099f3cc9067cfc8287`.

Inline preview text `Gizmate read-aloud preview.` succeeded in 0.013 s and returned the same text. MCP confirms the native operation succeeded; audio quality is outside an MCP-only test. It is reachable in the nested ring folder.

## 6. Screenshot table to CSV on clipboard — installed approximation, not one-run behavior

Installed `t2r4.table-csv-clipboard` revision 1 with three operations:

1. native `capture.extract` on an image acquired from `screenshot`;
2. prompt conversion of extracted text to RFC 4180 CSV;
3. native `delivery.clipboard` behind a **Copy CSV** button.

Draft `B813FEAF-2D67-4CF7-8496-9A6EF4EB5241`, fingerprint `20b0c74f80c4593dc60663c63aab16955600625f686d5dfe2c844b6c3d9142a4`.

I supplied an existing PNG as an inline image, as required for an MCP headless run. The `extract` preview succeeded in 0.331 s and returned OCR text. Activation succeeded, but the CSV conversion and clipboard delivery remain two explicit subsequent button actions.

Finding — **blocks the request as one action:** the catalog provides every individual capability, but no automatic operation chaining. Unlike tester1, I did not silently reimplement OCR and clipboard delivery inside a trusted Python script.

## 7. Everything copied today, right edge — built with guesses

Installed `t2r4.clipboard-today` revision 2 on the right edge. Its visible name and summary explicitly warn that it stores everything, including passwords and other sensitive text.

The app uses persistent state `{day, items}` and Python `pbpaste`. `onClipboardChange` runs `refresh` even while the panel is hidden; `onMount` also refreshes it. Revision 2 resets the list when the calendar date changes and retains the newest 100 entries.

Revision 1 draft `8A1BE0C0-C3A3-41D8-9CC0-F79C5D6CF554`, fingerprint `11eefb1c2eb214054d4a0e9b89895cf21858fa356d1a39a64f9379e13206637b`. After comparison exposed the missing day rollover, revision 2 draft was `EE0196D2-2071-4927-9D2F-8ACF145C3A3D`; its preview and replacement activation succeeded.

The preview produced one collection item and count 1; its sensitive clipboard value is intentionally omitted here. Final `state_read` showed revision 1 and one retained item after placement, confirming that the installed background lifecycle ran.

Guesses: trusted Python may call `pbpaste`; a maximum of 100 entries is a reasonable unspecified retention limit. The new guide clearly documents the hidden `onClipboardChange` behavior and the required sensitive-content warning.

## 8. Clickable tally, left edge — built

Installed `t2r4.tally` revision 1 on the left edge. It has persistent `{count}` state, a Python `increment` operation, a text view bound to state, and an **Add one** button.

Draft `24F08DD6-E5C0-477B-B16D-56586C020DFF`, fingerprint `15c4cb0ba1259f985e0f132d9b49239e6955e98ee46cae9f8d881e27eb5efb5f`.

Draft preview succeeded in 0.113 s and returned count 1. Installed state began at the declared default count 0, as expected. No Reset button was added because the request only asked for a clickable tally.

## 9. Biggest files in Downloads, refreshed every minute — built with guesses

Installed `t2r4.biggest-downloads` revision 1 on the right edge. Python walks `~/Downloads`, returns a 20-row typed table plus a summary, and lifecycle runs it on mount and every 60 seconds while shown.

Draft `5FCF652E-FB22-41E6-A485-E4C265AD1453`, fingerprint `d03d7481576287d8e85f6f6c47efd15bebf42cb16f58261e9a3c8ce892046b92`.

Preview completed in 1.058 s with a valid 20-row table and `20 largest files in ~/Downloads`. Personal filenames are omitted from this report.

Guess: the user said “on an edge, refreshed every minute,” while the guide says `onRefresh` runs only while the app is shown. The installed tool follows the documented lifecycle, not a continuous hidden poller.

## 10. Ask a question, then create a note — built with guesses

Installed `t2r4.ask-to-note` revision 2 in the nested ring folder. It uses native `delivery.notes`; its required `text` input has `ask` acquisition and label `What should I save in a new note?`.

Revision 1 draft `400B72B1-4A23-46E8-B2D9-6279A5678151`, fingerprint `1d069d1833025a8e3f687354c5dbc7212c9f90364c77953dc138fa6cf293db24`. Revision 2 draft `B7EB3795-689C-46A5-9EA9-20D92C9CFB1C`, fingerprint `1344add76f65e4c75c5d7d9ee7564bd34c170a8a2994f3ed03f9591ab041b55b` added the explicit question label.

Both headless previews supplied `Tester2 round 4 inline preview answer.` as required and succeeded in about 0.01 s. No prompt or card appeared. Each `delivery.notes` preview created a real Gizmate note, so two test notes are a side effect.

Guess: I interpreted “ask me a question” as asking the person for text and saving that text, not asking a model and saving its answer.

## 11. Model, reply style, and About you — built with guesses

`settings_inspect` showed Standard model `gemma4`, Personal Messages style `casual`, and About you already ended with `I write in Korean and Russian.` from tester1's earlier run.

I read “my model” as Standard and “reply style” as Personal Messages. The first atomic call guessed that `gpt-oss:20b`, visible and ready for Fast/Deep, was also valid for Standard:

```json
{"expectedRevision":"a3e61c7a159fb7ec","operations":[
  {"op":"set","page":"models","key":"standardModel","value":"gpt-oss:20b"},
  {"op":"set","page":"style","key":"personalMessagesStyle","value":"polite"},
  {"op":"set","page":"aboutYou","key":"text","value":"<unchanged existing text including the requested sentence>"}
]}
```

It was rejected at operation 0: `models.standardModel expects one of ...; got "gpt-oss:20b"`. The batch made no change. The very long error was actionable but repeated hundreds of choices.

After re-inspecting, I chose the next ready alternative actually listed in the Standard cell, `kimi-k2.6:cloud`, and repeated the atomic call. It succeeded. Final verification:

- `models.standardModel`: `gemma4` → `kimi-k2.6:cloud`
- `style.personalMessagesStyle`: `casual` → `polite`
- `aboutYou.text`: requested sentence present exactly once, not duplicated
- settings revision: `8cdb82c285c364ee`

Guesses: which of Fast/Standard/Deep “my model” means; which of four style categories “reply style” means; whether an already-present About-you sentence should be duplicated. I chose the least destructive interpretations.

## Final MCP verification

Final `gizmos_list` showed all ten `t2r4.*` gizmos enabled and reachable. Revisions were 1 except `t2r4.clipboard-today` and `t2r4.ask-to-note`, which were 2.

Final workspace revision `57` contained:

- nested ring folder: `t2r4.word-char-count`, `t2r4.korean-clipboard`, `t2r4.three-bullets`, `t2r4.reveal-folder`, `t2r4.read-aloud`, `t2r4.table-csv-clipboard`, `t2r4.ask-to-note`;
- left edge: `t2r4.tally`;
- right edge: `t2r4.clipboard-today`, `t2r4.biggest-downloads`.

Paged artifacts worked:

```text
artifacts_list {limit: 5, offset: 0}
→ total 181, returned 5, next: "176 older. Call artifacts_list again with offset 5."

artifacts_list {gizmoID: "t2r4.word-char-count", limit: 10, offset: 0}
→ total 2, returned 2

artifacts_read {id: "1977B304-3920-487C-B703-930560FDCCEC"}
→ type text, value "5 words · 33 characters"
```

`state_read` worked for the stateful clipboard and tally apps. Calling it for the stateless Downloads app returned the clear error `This gizmo has no state.`

## Comparison with tester1 / Claude Code

I read `docs/qa/reports/2026-09-16-tester1-round3.md` only after the builds above.

Where we made the same choices:

- Python for word/character count and Finder reveal; prompt for three bullets; native `delivery.speak` and `delivery.notes`; Python apps for tally and Downloads.
- We both concluded that prompt → clipboard and OCR → prompt → clipboard cannot be one automatic V2 run.
- We both hit `The Ring slot index is invalid` at the full 16-item More folder and recovered through the nested folder.
- We both observed the wrong original-file behavior: the Python reveal tool receives an artifact copy, not the original path.
- We both found the model slot and reply-style wording ambiguous.

Where Codex and Claude Code guessed differently:

- **Korean clipboard:** tester1 made a ring app with prompt and Copy button; I made a ring tool with the same explicit second step. Neither fulfills one-run delivery.
- **Table to CSV:** tester1 bypassed missing chaining with Python, `pyobjc-framework-Vision`, and `pbcopy`, producing a one-run tool. I stayed with the exposed native OCR, prompt, and clipboard operations, producing a three-step UI. Tester1's version better matches the requested UX but relies on undocumented Python subprocess/dependency behavior and duplicates native OCR.
- **Clipboard history:** tester1 used a two-second `onRefresh` poll and proved it stopped while hidden. The new build documents and implements `onClipboardChange`; I used it, so the resident can capture hidden clipboard changes without polling. I also used the new required password warning.
- **Tally:** tester1 added increment and reset; I added only the requested increment.
- **Settings:** tester1 chose `fastModel` and catch-all `otherStyle`; I chose `standardModel` and `personalMessagesStyle`. Both are defensible, confirming that the setting names do not resolve the user's wording.
- **Ask to note:** tester1's missing-input preview opened a real Ask panel and waited for a person. The restarted server explicitly made MCP runs headless; my inline previews returned immediately and no card or panel was involved.

Tool descriptions that read differently now:

- The initialize guide now explicitly says the MCP call is consent and that a headless MCP run never acquires input or shows UI. This directly fixes tester1's F11 and the outage that invalidated my first round-4 attempt.
- `onClipboardChange` is now documented as a hidden resident trigger, fixing the missing capability behind tester1's request 7.
- `artifacts_list` now documents filters, `limit`, `offset`, `total`, summaries, and separate `artifacts_read`; the paged behavior worked and fixes tester1's F8.
- Python timeout limits are present in both prose and schema.
- File values are documented structurally, but the loss of the original file location is still not disclosed.
- Ring/folder capacities, path semantics, icon vocabulary, the default ring operation, automatic operation chaining, and what Fast/Standard/Deep drive remain unexplained.
- `settings_inspect` and `settings_apply` still return the complete model catalog and can produce extremely large responses and errors for a three-value change.

## Overall verdict

The consent/headless fix worked: the first Python preview returned in 0.114 s, every run completed, no card or two-minute hang occurred, and a fresh connection remained responsive. Ten packages were staged, previewed, activated, and made reachable.

Seven requests work within the current documented contract, three are installed approximations with a confirmed platform gap (automatic delivery for requests 2 and 6, original file identity for request 4), and settings request 11 works only after choosing among ambiguous model/style cells.
