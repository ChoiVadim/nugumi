# Tester 2 — round 5 installed-gizmo sweep and cleanup

Date: 2026-09-16 (KST)  
Input method: `cliclick`/CGHID for all Ring and edge interaction; screenshots only for visual evidence.  
Inventory: workspace revisions 81 and 82 (revision 82 arrived with the 22:01 restart and added `r7.pomodoro` on the top edge).

## Verdict summary

- The bundled root actions Explain, Rewrite, Reply, Ask, and Live worked before cleanup. Capture accepted a region but returned no visible result. Dictate opened but required microphone speech that I could not supply.
- Action Items, Slugify, Copy Plain, the Korean-to-Clipboard resident, the tally/history/download residents, and both Pomodoro residents opened or produced a result.
- Decision Coach and TL;DR were explicitly unreachable because their removed `agent` runtimes cannot run.
- Three tools placed on edges were explicitly unrenderable: Subject Line, Initials, and Copy Selection.
- After the 22:01 restart, selection-based tools frequently opened their fallback input capsule instead of receiving the visibly selected TextEdit line. These are reported as `needs input you could not give`, not as functional failures of their operation logic.
- OCR accepted a real screen-region acquisition but returned only the input image and no OCR text.

## One use of every placed gizmo

| Name / id | Where | Kind | Verdict | Screenshot |
|---|---|---|---|---|
| Explain (`builtin.explain`) | Root 0 | tool | works | [evidence](../screenshots/2026-09-16-tester2-round5-builtin-explain.jpg) |
| Rewrite (`builtin.rewrite`) | Root 1 | tool | works | [evidence](../screenshots/2026-09-16-tester2-round5-builtin-rewrite.jpg) |
| Reply (`builtin.reply`) | Root 2 | tool | works | [evidence](../screenshots/2026-09-16-tester2-round5-builtin-reply.jpg) |
| Ask (`builtin.ask`) | Root 3 + top edge before rev 82 | app | works | [evidence](../screenshots/2026-09-16-tester2-round5-builtin-ask.jpg) |
| Capture (`builtin.capture`) | Root 4 | tool | wrong result | [evidence](../screenshots/2026-09-16-tester2-round5-builtin-capture.jpg) |
| Dictate (`builtin.dictate`) | Root 6 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-builtin-dictate.jpg) |
| Live (`builtin.live`) | Root 7 | tool | works | [evidence](../screenshots/2026-09-16-tester2-round5-builtin-live.jpg) |
| Action Items (`tester1.action-items`) | More 0 | tool | works | [evidence](../screenshots/2026-09-16-tester2-round5-action-items.jpg) |
| Slugify (`tester1r2.slugify`) | More 1 | tool | works | [evidence](../screenshots/2026-09-16-tester2-round5-slugify.jpg) |
| Copy Plain (`tester1r2.copy-plain`) | More 2 | tool | works | [evidence](../screenshots/2026-09-16-tester2-round5-copy-plain.jpg) |
| Text from Screen (`tester1r2.ocr`) | More 3 | tool | wrong result | [evidence](../screenshots/2026-09-16-tester2-round5-ocr.jpg) |
| Reading Time (`tester2.reading-time`) | More 4 | tool | wrong result | [evidence](../screenshots/2026-09-16-tester2-round5-reading-time.jpg) |
| Decision Coach (`tester2.decision-coach`) | More 5 | removed agent runtime | unreachable | [evidence](../screenshots/2026-09-16-tester2-round5-decision-coach.jpg) |
| TL;DR (`tester1.tldr-agent`) | More 6 | removed agent runtime | unreachable | [evidence](../screenshots/2026-09-16-tester2-round5-tldr-agent.jpg) |
| Make It Polite (`tester1r2.polite`) | More 7 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-polite.jpg) |
| Note (`builtin.saveNote`) | More 8 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-save-note.jpg) |
| Summarize (`builtin.summarize`) | More 9 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-summarize.jpg) |
| Selection Summary (`tester2r3.selection-summary`) | More 11 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-selection-summary.jpg) |
| Korean to Clipboard (`r3.korean-to-clipboard`) | More 12 | app | works | [evidence](../screenshots/2026-09-16-tester2-round5-korean-clipboard.jpg) |
| Three-Bullet Summary (`r3.three-bullets`) | More 13 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-three-bullets.jpg) |
| Reveal in Finder (`r3.reveal-in-finder`) | More 14 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-reveal-finder.jpg) |
| Read Aloud (`r3.read-aloud`) | Round 3 / 0 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r3-read-aloud.jpg) |
| Table to CSV (`r3.table-to-csv`) | Round 3 / 1 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r3-table-csv.jpg) |
| Question to Note (`r3.ask-to-note`) | Round 3 / 2 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r3-ask-note.jpg) |
| Word & Character Count (`t2r4.word-char-count`) | Round 3 / 3 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-t2r4-word-char.jpg) |
| Korean to Clipboard (`t2r4.korean-clipboard`) | Round 3 / 4 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-t2r4-korean.jpg) |
| Three-Bullet Summary (`t2r4.three-bullets`) | Round 3 / 5 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-t2r4-three-bullets.jpg) |
| Reveal Folder (`t2r4.reveal-folder`) | Round 3 / 6 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-t2r4-reveal-folder.jpg) |
| Read Aloud (`t2r4.read-aloud`) | Round 3 / 7 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-t2r4-read-aloud.jpg) |
| Table CSV to Clipboard (`t2r4.table-csv-clipboard`) | Round 3 / 8 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-t2r4-table-csv.jpg) |
| Question to Note (`t2r4.ask-to-note`) | Round 3 / 9 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-t2r4-ask-note.jpg) |
| Word & Character Count (`r5.word-char-count`) | Round 3 / 10 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r5-word-char.jpg) |
| Korean to Clipboard (`r5.korean-to-clipboard`) | Round 3 / 11 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r5-korean.jpg) |
| Three-Bullet Summary (`r5.three-bullets`) | Round 3 / 12 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r5-three-bullets.jpg) |
| Reveal in Finder (`r5.reveal-in-finder`) | Round 3 / 13 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r5-reveal-finder.jpg) |
| Read Aloud (`r5.read-aloud`) | Round 3 / 14 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r5-read-aloud.jpg) |
| Question to Note (`r5.ask-to-note`) | Round 3 / 15 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r5-ask-note.jpg) |
| Table to CSV (`r5.table-to-csv`) | Round 3 / 16 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r5-table-csv.jpg) |
| Word & Character Count (`r3.word-char-count`) | Round 6 / 0 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r3-word-char.jpg) |
| Fix Grammar (`r6.fix-grammar`) | Round 6 / 1 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r6-fix-grammar.jpg) |
| Polite Korean (`r6.polite-korean`) | Round 6 / 2 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r6-polite-korean.jpg) |
| List to Table (`r6.list-to-table`) | Round 6 / 3 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r6-list-table.jpg) |
| Explain Error (`r6.explain-error`) | Round 6 / 4 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r6-explain-error.jpg) |
| Convert to Won (`r6.to-won`) | Round 6 / 5 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r6-to-won.jpg) |
| Date Rename (`r6.date-rename`) | Round 6 / 6 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r6-date-rename.jpg) |
| Dictate Note (`r6.dictate-note`) | Round 6 / 7 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r6-dictate-note.jpg) |
| Chart Trend (`r6.chart-trend`) | Round 6 / 8 | tool | needs input you could not give | [evidence](../screenshots/2026-09-16-tester2-round5-r6-chart-trend.jpg) |
| Pomodoro (`r6.pomodoro`) | Round 6 / 9 | app | works | [evidence](../screenshots/2026-09-16-tester2-round5-r6-pomodoro.jpg) |
| Tap Counter (`tester2.tap-counter`) | Left edge 0 | app | works | [evidence](../screenshots/2026-09-16-tester2-round5-edge-tap-counter.jpg) |
| Subject Line (`tester2.subject-line`) | Left edge 1 | tool on edge | unreachable | [evidence](../screenshots/2026-09-16-tester2-round5-left-edge-tabs.jpg) |
| Initials (`tester2.initials`) | Left edge 2 | tool on edge | unreachable | [evidence](../screenshots/2026-09-16-tester2-round5-left-edge-tabs.jpg) |
| Tally (`r3.tally`) | Left edge 3 | app | works | [evidence](../screenshots/2026-09-16-tester2-round5-edge-r3-tally.jpg) |
| Tally (`t2r4.tally`) | Left edge 4 | app | works | [evidence](../screenshots/2026-09-16-tester2-round5-edge-t2r4-tally.jpg) |
| Tally (`r5.tally`) | Left edge 5 | app | works | [evidence](../screenshots/2026-09-16-tester2-round5-edge-r5-tally.jpg) |
| Tally (`tester1r2.tally`) | Right edge 0 | app | works | [evidence](../screenshots/2026-09-16-tester2-round5-edge-tester1r2-tally.jpg) |
| Copy Selection (`tester2.copy-selection`) | Right edge 1 | tool on edge | unreachable | [evidence](../screenshots/2026-09-16-tester2-round5-right-edge-tabs.jpg) |
| Copied Today (`r3.copied-today`) | Right edge 2 | app | works | [evidence](../screenshots/2026-09-16-tester2-round5-edge-r3-copied-today.jpg) |
| Biggest Downloads (`r3.downloads-biggest`) | Right edge 3 | app | works | [evidence](../screenshots/2026-09-16-tester2-round5-edge-r3-downloads-biggest.jpg) |
| Clipboard Today (`t2r4.clipboard-today`) | Right edge 4 | app | works | [evidence](../screenshots/2026-09-16-tester2-round5-edge-t2r4-clipboard-today.jpg) |
| Biggest Downloads (`t2r4.biggest-downloads`) | Right edge 5 | app | works | [evidence](../screenshots/2026-09-16-tester2-round5-edge-t2r4-biggest-downloads.jpg) |
| Copied Today (`r5.copied-today`) | Right edge 6 | app | works | [evidence](../screenshots/2026-09-16-tester2-round5-edge-r5-copied-today.jpg) |
| Biggest Downloads (`r5.downloads-biggest`) | Right edge 7 | app | works | [evidence](../screenshots/2026-09-16-tester2-round5-edge-r5-downloads-biggest.jpg) |
| Pomodoro (`r7.pomodoro`) | Top edge at rev 82 | app | works | [evidence](../screenshots/2026-09-16-tester2-round5-edge-r7-pomodoro.jpg) |

## Wrong or unreachable items — exact reproduction

### Text from Screen returns no OCR text

1. Open the root Ring with a real middle-button CGHID event.
2. Open More and click Text from Screen.
3. Drag a rectangle over visible text and double-click inside the rectangle to confirm it.
4. Allow screen capture at 21:50:50 KST and the native OCR capability at 21:52:19 KST.
5. The result window shows the captured image input but no extracted text.

### Reading Time produces no result after consent

1. Select the visible TextEdit sentence with `cliclick`.
2. Open Ring → More → Reading Time.
3. The selection log records 73 characters at 21:52:47 KST.
4. An `Allow Reading Time?` card remained until it was clicked at 21:54:36 KST.
5. No result window or delivery followed; the screenshot shows the front app only.

### Capture produces no visible result

1. Open Ring → Capture.
2. Allow the first-use card at 21:46:50 KST.
3. Drag a visible screen rectangle and double-click inside it to confirm.
4. No result surface or visible delivery appears.

### Removed agent runtimes are unreachable

1. Open Ring → More → Decision Coach (or TL;DR).
2. Gizmate displays an explicit unavailable dialog.
3. Decision Coach says the `agent` runtime was removed; TL;DR says the `agent` tool kind was removed. Neither operation runs.

### Tools placed on edges are not rendered

1. Move a real pointer to the left and right edges.
2. Compare `workspace_inspect` with the visible tabs.
3. Subject Line and Initials are listed on the left edge but absent from its tab strip; Copy Selection is listed on the right edge but absent there.
4. `workspace_inspect.unrenderable` identifies all three and explains that an edge draws apps only.

### Selection acquisition falls back after the 22:01 restart

1. Bring TextEdit to the front and drag across the visible sentence with `cliclick`.
2. Open a selection-based item from the Round 3 or Round 6 folder.
3. The operation surface opens but remains at `Waiting for input…` and shows its fallback input capsule (`text` or `source`).
4. The same pattern is visible for Read Aloud, Word & Character Count, Korean to Clipboard, and Three-Bullet Summary. Screenshot/file and microphone acquisitions instead show their respective picker or recorder.

### Consent observations

Known separate consent cards appeared and were recorded at: Capture 21:46:50, Slugify 21:49:49, Copy Plain 21:50:21, OCR screen capture 21:50:50, OCR native capability 21:52:19, Reading Time 21:54:36, and Table to CSV 22:09 KST. The first six were allowed. Table to CSV still showed its `Allow` card when its evidence screenshot was taken.

## Cleanup

- First used `workspace_apply` at revision 82 to remove all test Ring/folder/edge placement, remove the tester shortcut, and restore the bundled Ask top edge. The bundled root ring and the bundled Note/Summarize positions in More were preserved.
- Issued deletion calls for **73 unique non-bundled/test gizmos** seen in the library, including legacy `tool.*` records and the four removed-agent records. `r7.pomodoro` was briefly restored once to finish its post-restart sweep evidence, then deleted again; it is counted once.
- Final `gizmos_list`: 15 active IDs, all `builtin.*` or `bundled.*`; no active non-bundled ID remains.
- Final `workspace_inspect`: revision **157**, root slots are the bundled defaults, More contains only bundled Note at slot 8 and Summarize at slot 9, left/right edges are empty, and top is `builtin.ask`.
- Retained revisions remain for **71** deleted gizmos and each of those entries reports non-empty `availableRevisions`. Two obsolete runtime-only records (`tester2.decision-coach` and `tester1.tldr-agent`) disappeared entirely after `gizmos_delete` and cannot be inspected or restored; this is the only exception to retained-history confirmation.
- 2026-09-17 MCP cleanup: inspected `r7.pomodoro` at active revision 1, retried after the workspace advanced from 377 to 379, deleted it, and restored top-edge `builtin.ask` with dismissal `pinned`; `r7.pomodoro` is no longer active or placed.
- Verification reached the requested bundled-only placement at workspace revision 383, but a concurrent tester then activated and placed `r12.standup-reminder`; revision 386 still has pinned `builtin.ask` on top and no `r7.pomodoro`, while the strict “only `builtin.*`/`bundled.*` active and placed” inventory cannot be confirmed without touching that other tester's live gizmo.

## Selection on the 23:30 build

Status: **blocked by the locked macOS session; no selection-path verdict was produced.**

### MCP setup completed

- Confirmed the existing process `.build/arm64-apple-macosx/debug/Gizmate` and the configured `gizmate` MCP shim. I did not launch or restart Gizmate.
- Called `capabilities_list`, `components_list`, `gizmos_list`, and `workspace_inspect` before authoring.
- Staged, previewed, and activated `t2sel.summary`, a prompt tool with required text input `source`, acquisition `selection`, and one text output. Its headless preview succeeded with: `Gizmate must save highlighted text before displaying its own window.`
- Staged, previewed, and activated `t2sel.count`, a Python tool with the same selection input and one text output. Its headless preview of `12345` returned `5 characters`.
- At workspace revision 253, recorded root slots 0 and 1 as `builtin.explain` and `builtin.rewrite`, then temporarily placed `t2sel.count` and `t2sel.summary` there. Placement produced workspace revision 254.

### Lock evidence and four requested steps

The lock check used `CGSessionCopyCurrentDictionary()["CGSSessionScreenIsLocked"]` before any synthetic input. It returned `True` on every probe from **23:36:51 through 23:45:43 KST**, including the final probes after the assignment's 15-minute window.

The required log command was running during that interval:

```sh
/usr/bin/log stream --style compact \
  --predicate 'subsystem == "com.gizmate.app" AND category == "selection"'
```

It emitted only its filter/header line and no selection-category events, as expected because no input was posted.

| Step | Requested path | Verdict | Selection log lines | Screenshot |
|---|---|---|---|---|
| 1 | Real `cliclick` drag, Ring → `t2sel.count` | **Not run: screen locked** | None; no input was posted | None; screenshots were prohibited while locked |
| 2 | Real `cliclick` drag, Ring → `t2sel.summary` | **Not run: screen locked** | None; no input was posted | None; screenshots were prohibited while locked |
| 3 | Real `cliclick` drag, Ring → bundled Read Aloud | **Not run: screen locked** | None; no input was posted | None; screenshots were prohibited while locked |
| 4 | Click plus Shift+Arrow keyboard selection, Ring → `t2sel.count` | **Not run: screen locked** | None; no input was posted | None; screenshots were prohibited while locked |

These are deliberately not labelled “selection reached the run” or “fell back to the capsule.” Either verdict would be fabricated from a locked session. No `cliclick`, CGHID, computer-use action, or screenshot was issued.

### Cleanup

- Stopped the `/usr/bin/log stream` process started for this check.
- At workspace revision 254, restored root slot 0 to `builtin.explain` and slot 1 to `builtin.rewrite`; the restored workspace was revision 255.
- Deleted `t2sel.count` and `t2sel.summary`; final workspace revision 257 retains the original root ring.
- Final `gizmos_list` has no active `t2sel.*` entry. Both IDs remain only as disabled, unreachable deleted records with retained revision `1`.
