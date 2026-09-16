# tester2 round 3 — use it like a person

Date: 2026-09-16
Tester: tester2
Surface: the already-running Gizmate instance, its MCP server, and TextEdit through native computer use

I did not launch Gizmate or edit `Sources/`, `Tests/`, `Scripts/`, or `ToolAgent/`. I first confirmed the existing MCP server with `capabilities_list`, `components_list`, `gizmos_list`, and `workspace_inspect`. The app restarted once during the round; as instructed, I treated the closed transport as operational, reconnected through the shipped `gizmo mcp` shim, re-inspected the workspace, and continued.

I built one prompt gizmo for this round entirely through MCP:

- `tester2r3.selection-summary` / **One-Line Summary**
- `gizmos_stage` returned draft `38B5B788-A8B8-4BBF-9F44-BD6C43EABA7D` and fingerprint `0b546d3790faa233481b1998e38038d794d1c76c6bdb5b107f512528f108a048`.
- `gizmos_run` preview succeeded in about 2.2 seconds and returned: “Gizmate places small tools beneath the cursor and along screen edges, which are built by agents over MCP and can be launched by users from regular applications.”
- `gizmos_activate` installed revision `1`.
- `workspace_apply` placed it in the existing **More** folder. A later `workspace_inspect` confirmed it remained there while other testers added their round-3 gizmos.

## 1. Selected text → ring → prompt gizmo

Test input in TextEdit:

> Gizmate keeps small tools close to the work

The persisted Quick menu shortcut was `mouseButton`, button number `2` (Mouse Button 3 / middle click). I selected the sentence in TextEdit and pressed the middle mouse button at the selection. After 448 ms, the selection was still present and no ring appeared. A second attempt had the same outcome. Because the ring did not appear, **One-Line Summary** could not be clicked and there was no result panel or user-visible duration to measure.

Screenshot: `docs/qa/screenshots/2026-09-16-tester2-round3-ring-middle-click.png`

Verdict:

- `tester2r3.selection-summary` (prompt): **unreachable** from the configured ring shortcut. Its MCP preview works, but the user surface never appeared.

## 2. Same selected text with Python and native gizmos

I repeated the same selected-text setup for the placed Python and native gizmos already present in the workspace.

- `r3.word-char-count` / **Word & Character Count** (Python) is in the **More** ring folder. The ring never appeared, so it could not be clicked and showed no result panel. **Verdict: unreachable.**
- `tester1.read-aloud` / **Read Aloud** (native `delivery.speak`) is installed, but it was not reachable from the visible ring because the ring itself did not appear. Nothing was spoken. **Verdict: unreachable.**
- `tester2.copy-selection` / **Copy Selection** (native `delivery.clipboard`) is placed on the right edge. The right-edge tab did not reveal in step 4, so the native operation could not be clicked. **Verdict: unreachable.**

Supporting screenshots:

- `docs/qa/screenshots/2026-09-16-tester2-round3-ring-middle-click.png`
- `docs/qa/screenshots/2026-09-16-tester2-round3-right-edge.png`

## 3. Drag a ring/result-panel result into TextEdit

No ring or result panel became visible in steps 1–2, so no drag handle was available to grab. I did not substitute an MCP artifact drag because this step specifically tests the on-screen drag affordance a person sees. TextEdit remained unchanged by any Gizmate result because there was no draggable result.

Screenshot: `docs/qa/screenshots/2026-09-16-tester2-round3-ring-middle-click.png`

Verdict:

- Result drag into TextEdit: **unreachable**. No drag handle appeared and nothing landed in TextEdit.

## 4. Screen edges

Workspace revision `37` reported these placements before the shortcut-only change:

- Left: `tester2.tap-counter`, `tester2.subject-line`, `tester2.initials`
- Right: `tester1r2.tally`, `tester2.copy-selection`
- Top: `builtin.ask`

Using native pointer input, I moved to and clicked the exact left, right, and top boundaries. The cursor reached each boundary, but no tab revealed and no panel opened. I am recording only the visible state, per the round instructions.

Screenshots:

- Left: `docs/qa/screenshots/2026-09-16-tester2-round3-left-edge.png`
- Right: `docs/qa/screenshots/2026-09-16-tester2-round3-right-edge.png`
- Top: `docs/qa/screenshots/2026-09-16-tester2-round3-top-edge.png`

Verdicts:

- `tester2.tap-counter`: **unreachable** — no left-edge tab.
- `tester2.subject-line`: **unreachable** — no left-edge tab.
- `tester2.initials`: **unreachable** — no left-edge tab.
- `tester1r2.tally`: **unreachable** — no right-edge tab.
- `tester2.copy-selection`: **unreachable** — no right-edge tab.
- `builtin.ask`: **unreachable** — no top-edge tab.

## 5. Assign and press a gizmo shortcut

Through `workspace_apply` at inspected revision `37`, I assigned **One-Line Summary** the combo shortcut ⌃⌥U (`keyCode: 32`, `modifiers: 786432`). The call succeeded and returned workspace revision `38` with the shortcut present.

With the same sentence selected in TextEdit, I pressed ⌃⌥U. After 531 ms, no Gizmate panel appeared. TextEdit instead replaced the selected sentence with the U control character (`U+0015`). As a control, I restored and selected the sentence, then pressed the already-configured built-in **Explain** shortcut ⌃⌥T. It likewise opened no Gizmate surface and replaced the selection with `U+0014`.

Screenshots:

- Assigned prompt shortcut: `docs/qa/screenshots/2026-09-16-tester2-round3-shortcut-prompt.png`
- Existing built-in shortcut control: `docs/qa/screenshots/2026-09-16-tester2-round3-builtin-shortcut.png`

Verdicts:

- `tester2r3.selection-summary` via assigned shortcut: **unreachable**; no result panel, and the keystroke changed the source document.
- `builtin.explain` via existing shortcut control: **unreachable**; same observable failure class.

## Overall

The MCP build/preview/activate/place path worked for the new prompt gizmo. The human-facing paths tested in this round did not: the configured ring shortcut showed no ring, no edge revealed tabs, no result panel exposed a drag handle, and both the newly assigned and existing keyboard shortcuts reached TextEdit instead of Gizmate. Consequently, every prompt, Python, native, edge, drag, and shortcut verdict in the requested visible workflow is **unreachable**, not “wrong result.”
