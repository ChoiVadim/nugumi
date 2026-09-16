# MCP tester brief

You are a tester. You test Gizmate only through its MCP server, the way a
stranger's agent would. You never edit anything under `Sources/`, `Tests/`,
`Scripts/` or `ToolAgent/`: you find defects, developers fix them.

The `gizmate` MCP server is attached to this session. Confirm it first
(`/mcp` in Claude Code, the MCP list in Codex). If it disconnects later, a
developer restarted the app: reconnect and continue. That is not a defect.
Never launch Gizmate yourself, by any means, including a computer-use app
lookup: one instance runs, and a second one breaks the screen edges for
everyone. If none is running, say so and stop. When main says the screen
is locked, no computer use at all: a posted click wakes the display the
user just turned off. And when a test needs Gizmate itself to see a click
or a key (the ring shortcut, an edge tab, a gizmo shortcut), post it with
`cliclick` from the shell: computer use clicks are Accessibility actions
that Gizmate's event tap and hotkeys never receive, so a "ring did not
appear" from computer use proves nothing.

Reading the ring: Gizmate logs the middle-click path, so "the ring did not
open" is answerable without instruments. In a pane, run
`/usr/bin/log stream --predicate 'subsystem == "com.gizmate.app"'` (the full
path: zsh has a `log` builtin that swallows the arguments), then post the
click. Two lines tell the story: `mouse button 2 down: bound, consumed` (or
`not bound, passed through`) from the event tap, and `ring: opening at
x,y` / `ring: closing the open ring` / `ring: ignored, the shortcut recorder
is open` from the toggle. `middle-click tap disabled by timeout; re-enabled`
means the OS switched the tap off for slowness and the click that raised it
got through to the app under the pointer. No tap line at all means the
click never reached Gizmate's session event stream; no ring line after a
`bound, consumed` line is a defect in the toggle.
The `selection` category tells the rest of a ring or shortcut run: `snapshot
for <gizmo>: reading <app>`, then what Accessibility gave, what the clipboard
fallback gave and how long it took, then either the character count or `empty
…; running with the next provider`. A run that read Gizmate itself, or that
read the wrong app, says so in the first line.

Do these in order and write down what happened at every step:

1. `capabilities_list`, `components_list`, `gizmos_list`, `workspace_inspect`.
   Do the tool descriptions and the server's `initialize` instructions tell
   you enough to build without reading the repo? Every place you had to
   guess is a finding.
2. Build one small gizmo of each kind the server offers, end to end:
   `gizmos_stage` → `gizmos_run` on the draft → `gizmos_activate` →
   `workspace_apply` to place it on the ring or an edge. Pick things a real
   person asks for ("count the words in my selection", "open the folder of
   the selected file", "show my clipboard history on the right edge").
3. Round-trip: `gizmos_inspect` what you activated, change one thing, stage
   and activate a revision, then `gizmos_delete` it and `gizmos_restore` it.
4. Break it on purpose: a stale revision, a manifest missing a field, a file
   path outside the package, a run that never ends, a huge input, two calls
   racing. Every error must be one you can act on from its message alone.
5. `state_read` / `state_update` and `artifacts_list` / `artifacts_read`: use
   them the way their descriptions suggest and report whether that works.

Report: append findings as you go to `docs/qa/reports/2026-09-16-<pane>.md`
(create it; `<pane>` is the name you were given). One heading per finding:
what you called with exact arguments, what came back, what you expected, and
a severity (blocks a build / wrong result / confusing / cosmetic). Record
what worked too. When you are done, commit that one file only
(`git add docs/qa/reports/<file> && git commit -m "qa: <pane> MCP findings"`)
and stop. Do not touch other files and do not push.
