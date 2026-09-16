# tester2 round 3 — real-input correction and edge-kit rerun

Date: 2026-09-16
Tester: tester2
Surface: the already-running Gizmate build, its MCP socket, Aside, and shell-posted session-stream input

## Corrected test method

The earlier round-3 ring, shortcut, and edge failures were not product failures. Computer-use clicks and keys are macOS Accessibility actions with a virtual cursor; Gizmate's CGEvent tap, Carbon hotkeys, and global `mouseMoved` monitor do not receive them. Those earlier outcomes are therefore **not observable with computer use**.

For this correction I used `cliclick` for the real drag selection, pointer movement, and left clicks. Installed `cliclick` 5.1 has no middle-button command and could not resolve alphabetic key events on the active keyboard layout, so two small temporary shell helpers posted the configured Mouse Button 3 and key-code 32 + Control/Option through `CGEvent.post(tap: .cghidEventTap)`. Screenshots were observational only.

At 20:39:42 KST, a real drag followed by the CGHID middle-button event opened the ring immediately. The configured Control-Option-U event also reached Gizmate instead of inserting a control character into the source app. Real pointer movement revealed all three active-display edges.

Evidence:

- Ring: `docs/qa/screenshots/2026-09-16-tester2-round3-real-input-ring.png`
- Expanded More orbit: `docs/qa/screenshots/2026-09-16-tester2-round3-real-input-more-menu.png`
- Round 3 nested orbit: `docs/qa/screenshots/2026-09-16-tester2-round3-real-input-round3-folder.png`
- Assigned shortcut: `docs/qa/screenshots/2026-09-16-tester2-round3-real-input-shortcut.png`

## Consent cards observed

The known separate consent-card issue recurred during the real-input checks:

- `Allow Capture?` was visible around 20:40 KST and clicked **Allow** at 20:41:07 KST.
- `Allow One-Line Summary?` appeared after the 20:43:34 ring launch and was clicked **Allow** at 20:43:55 KST.
- `Allow Read Aloud?` appeared after the 20:46:09 ring launch and was clicked **Allow** at 20:46:26 KST.

Each card was recorded and allowed as instructed. The first launch after a consent card could lose the source selection because the card took focus; verdicts below distinguish that consent effect from the entry-point behavior.

## 1. Selected text → ring → prompt gizmo

I selected `Expert tool for` in Aside with a real drag, opened the ring with Mouse Button 3, opened **More**, and clicked `tester2r3.selection-summary` / **One-Line Summary**.

The prompt gizmo is now proven reachable from the ring. After consent, however, it displayed `Waiting for input…` with an empty `source` field for at least 12 seconds, including on a fresh post-consent selection. The Python gizmo in step 2 received the same selection correctly, so this is not a ring-entry failure.

Evidence: `docs/qa/screenshots/2026-09-16-tester2-round3-real-input-selection-summary-rerun.png`

Verdict: `tester2r3.selection-summary` — **wrong result**. Reachable from the ring, but the required selection was not acquired and no summary was produced.

## 2. Python and native gizmos from the ring

### Python — Word & Character Count

`r3.word-char-count` opened from More and showed the selected input `Expert tool for` plus `3 words, 15 characters (13 without spaces)` by the screenshot six seconds after the click.

Evidence: `docs/qa/screenshots/2026-09-16-tester2-round3-real-input-word-count-result.png`

Verdict: **works**. The result is correct and appeared within six seconds.

### Native — Read Aloud

`r3.read-aloud` was reachable through More → Round 3. The first run showed its consent card, then `Waiting for input…`. A clean post-consent rerun on the final build opened the Read Aloud surface, cleared the waiting/error state, and showed no error after eight seconds. Because the delivery is speech and screenshots cannot attest audible output, audio itself is not independently verified here.

Evidence: `docs/qa/screenshots/2026-09-16-tester2-round3-real-input-read-aloud-result.png`

Verdict: **works at the ring/native-delivery surface; audible speech not screenshot-verifiable**. This is no longer an unreachable verdict.

## 3. Drag into TextEdit

This step was not part of the requested real-input rerun. The old computer-use verdict is invalid and is not carried forward as a product failure. The prompt had no output to drag, while the Python result panel did not expose a drag operation exercised in this correction.

Verdict: **not retested**.

## 4. Edges

Real pointer movement to the exact boundaries revealed all three edges on the built-in display:

- Left reveal and Tap Counter panel: `docs/qa/screenshots/2026-09-16-tester2-round3-real-input-left-edge-reveal.png`, `docs/qa/screenshots/2026-09-16-tester2-round3-real-input-left-edge-panel.png`
- Right reveal and Biggest Downloads panel: `docs/qa/screenshots/2026-09-16-tester2-round3-real-input-right-edge-reveal.png`, `docs/qa/screenshots/2026-09-16-tester2-round3-real-input-right-edge-panel.png`
- Top Ask panel: `docs/qa/screenshots/2026-09-16-tester2-round3-real-input-top-edge-reveal.png`

Verdicts on the active display:

- Left edge: **works** for the rendered app residents (`tester2.tap-counter`, `r3.tally`, `t2r4.tally`).
- Right edge: **works** for the rendered app residents (`tester1r2.tally`, `r3.copied-today`, `r3.downloads-biggest`, `t2r4.clipboard-today`, `t2r4.biggest-downloads`).
- Top edge: **works** for `builtin.ask`.
- `tester2.subject-line`, `tester2.initials`, and `tester2.copy-selection` remain in workspace edge arrays but are `experience: tool`; the dock omits them from the rendered app strip. They are **unreachable stale placements**, not edge-hover failures.

Only the built-in Color LCD was online (`3456 x 2234 Retina`). The requested second-display pass was **not observable because no second display was attached**; no single-display evidence is substituted for it.

## 5. Assigned shortcut

The persisted shortcut for One-Line Summary is Control-Option-U (`keyCode: 32`, modifiers `786432`). A real CGHID key event opened the One-Line Summary panel immediately and did not modify the selected browser text. The panel then reproduced the prompt acquisition problem from step 1 (`Waiting for input…`, empty `source`).

Evidence: `docs/qa/screenshots/2026-09-16-tester2-round3-real-input-shortcut.png`

Verdict: **shortcut works; prompt result is wrong**. The Carbon entry point is proven; the old “shortcut unreachable / control character inserted” verdict was an Accessibility-injection artifact.

## Final-build shared edge-kit comparison

After the final 20:54 restart, I reconnected through the shipped `gizmo mcp` shim and inspected workspace revision 59. Notes was no longer on an edge, so I temporarily prepended `builtin.saveNote` to the left edge at revision 60, captured it as the baseline, and later removed only that temporary placement at revision 66 after preserving concurrent revisions from other agents.

Post-restart screenshots (`tester2-kit-*`):

- Notes baseline: `docs/qa/screenshots/2026-09-16-tester2-kit-notes.png`
- Ask: `docs/qa/screenshots/2026-09-16-tester2-kit-ask.png`
- Tap Counter: `docs/qa/screenshots/2026-09-16-tester2-kit-tap-counter.png`
- Tester1 tally: `docs/qa/screenshots/2026-09-16-tester2-kit-tester1r2-tally.png`
- Round-3 tally: `docs/qa/screenshots/2026-09-16-tester2-kit-r3-tally.png`
- Tester2 round-4 tally: `docs/qa/screenshots/2026-09-16-tester2-kit-t2r4-tally.png`
- Copied Today: `docs/qa/screenshots/2026-09-16-tester2-kit-r3-copied-today.png`
- Round-3 Biggest Downloads: `docs/qa/screenshots/2026-09-16-tester2-kit-r3-downloads-biggest.png`
- Tester2 Clipboard Today: `docs/qa/screenshots/2026-09-16-tester2-kit-t2r4-clipboard-today.png`
- Tester2 Biggest Downloads: `docs/qa/screenshots/2026-09-16-tester2-kit-t2r4-biggest-downloads.png`

Parity verdict: **partial, not complete**.

- Shared shell and controls: **yes**. Agent-built residents now use the same black edge surface, inset spacing, system typography, divider rows, rounded buttons, scroll treatment, and edge rail as Notes/Ask. Counter buttons, `Clear`, row tables, and `Use in…` controls no longer look like unrelated raw views.
- Rows: **component-consistent, not identical**. Notes uses rounded note cards; Copied Today and Clipboard Today use divided list rows; Biggest Downloads uses a divided two-column table. These are coherent shared-kit variants rather than the same row presentation.
- Chips: **not comparable in this fixture**. Notes exposes filter chips (`All`, `Personal`, `Work`, `Save`); none of the tested agent manifests requests a chip component, so no agent-built chip can be compared.
- Buttons: **consistent**. The counter actions, Reset, Clear, and Notes controls use the same compact rounded-button language.
- Empty states: **not established**. The list residents were populated, and clearing persistent clipboard/download state would be destructive. Zero-valued counters show `0` plus their action rather than a dedicated empty-state component. No screenshot in this run demonstrates a shared empty-state view.
- Placement contract residue: `tester2.subject-line`, `tester2.initials`, and `tester2.copy-selection` are tool experiences left in edge arrays but do not render as residents. The new placement contract should prevent new invalid placements, but it does not migrate these existing stale entries.

Opening the two Biggest Downloads residents also revealed their file output in Finder on the final build, consistent with the new `originalPath` / `delivery.reveal` path.

## Overall

The corrected real-input result is materially different from the earlier report: **the ring, nested folders, Carbon shortcut, and all three active-display edges work**. Python execution works and returns the correct result. The remaining functional issue is selection acquisition for the prompt gizmo (and the first consent-interrupted native run), plus stale tool-only edge placements. A second-display verdict remains unavailable because only one display was online.

## Prompt from the ring, post-fix

This section supersedes the earlier prompt-acquisition failure verdict.

Retested against the Gizmate process started at 21:32:24 KST with fix `7315d50`. I reconnected through `gizmo mcp`, selected text in TextEdit with a real `cliclick` drag, posted Mouse Button 3 and Control-Option-U through the existing CGHID helpers, and kept a second shell running:

```text
/usr/bin/log stream --style compact --predicate 'subsystem == "com.gizmate.app" AND category == "selection"'
```

Screenshots were observational only.

### Ring -> One-Line Summary

I selected `Expert tool for the` (19 characters), opened More from the ring, and ran `tester2r3.selection-summary`. The result panel appeared with the selected source and a generated summary; it no longer stayed at `Waiting for input…`.

Evidence: `docs/qa/screenshots/2026-09-16-tester2-round3-postfix-ring-prompt.png`

Selection log:

```text
2026-09-16 21:35:20.501 snapshot for tester2r3.selection-summary: reading TextEdit
2026-09-16 21:35:20.501 accessibility gave 19 characters
2026-09-16 21:35:20.502 snapshot for tester2r3.selection-summary: 19 characters after 0 ms
```

Verdict: **works post-fix**. The ring passes the already-captured TextEdit selection into the prompt run and produces a result.

### Control-Option-U -> One-Line Summary

With the same 19-character selection, the assigned shortcut opened the result panel and produced a new summary.

Evidence: `docs/qa/screenshots/2026-09-16-tester2-round3-postfix-shortcut-prompt.png`

Selection log:

```text
2026-09-16 21:35:50.334 snapshot for tester2r3.selection-summary: reading TextEdit
2026-09-16 21:35:50.334 accessibility gave 19 characters
2026-09-16 21:35:50.334 snapshot for tester2r3.selection-summary: 19 characters after 0 ms
```

Verdict: **works post-fix**. The shortcut reaches the prompt gizmo, preserves the selection, and returns a result.

### Gizmate frontmost -> immediate ask fallback

I opened and brought Gizmate's main window to the front, then ran One-Line Summary from the ring. The selection snapshot correctly identified Gizmate, found no selection, and advanced to the `ask` provider. The `source` ask capsule was present in the screenshot taken one second after the ring choice; no Gizmate consent card appeared.

Evidence: `docs/qa/screenshots/2026-09-16-tester2-round3-postfix-main-window-ask.png`

Selection log from the clean rerun:

```text
2026-09-16 21:37:17.528 snapshot for tester2r3.selection-summary: reading Gizmate
2026-09-16 21:37:18.043 accessibility gave nothing; the clipboard fallback gave nothing after 513 ms
2026-09-16 21:37:18.043 snapshot for tester2r3.selection-summary: empty after 515 ms; running with the next provider
```

Verdict: **works post-fix**. The former indefinite wait is gone; the empty Gizmate snapshot advances to the next provider in 515 ms and presents the ask capsule without a permission card.

### Python and native controls

`r3.word-char-count` read the 19-character TextEdit selection and returned `4 words, 19 characters (16 without spaces)`.

Evidence: `docs/qa/screenshots/2026-09-16-tester2-round3-postfix-word-count.png`

```text
2026-09-16 21:37:50.658 snapshot for r3.word-char-count: reading TextEdit
2026-09-16 21:37:50.663 accessibility gave 19 characters
2026-09-16 21:37:50.663 snapshot for r3.word-char-count: 19 characters after 4 ms
```

Verdict: **works**. The count is correct for `Expert tool for the`.

`r3.read-aloud` also read the same selection and completed without an error after approval. The visible control path is verified; audible speech is not independently captured by a screenshot.

Evidence: `docs/qa/screenshots/2026-09-16-tester2-round3-postfix-read-aloud.png`

```text
2026-09-16 21:38:32.908 snapshot for r3.read-aloud: reading TextEdit
2026-09-16 21:38:32.913 accessibility gave 19 characters
2026-09-16 21:38:32.913 snapshot for r3.read-aloud: 19 characters after 4 ms
```

Verdict: **works at the ring/native-delivery surface; audible speech remains outside screenshot evidence**.

### Separate consent/environment interruptions

- At 21:34:38 KST, macOS showed `cmux wants access to control Calendar`; I clicked **Allow**. This OS Automation dialog blocked input but was not a Gizmate gizmo-consent card.
- At 21:38:10 KST, the Python control showed `Allow Word & Character Count?` for `execution.trusted-local`; I clicked **Allow**, and the run then completed.
- At 21:38:42 KST, the native control showed `Allow Read Aloud?`; I clicked **Allow**, and the control then completed.

These first-use control cards are the known separate consent issue. The post-fix prompt runs themselves showed no consent card.
