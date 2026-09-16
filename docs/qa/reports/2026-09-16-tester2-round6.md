# Tester 2 — round 6: README day one

Date: 2026-09-16

README tested: `main` at `493a969`

Client: Codex
Built gizmo: `tester2.day-one-count`, revision `1` (deleted after the run)

## Verdict

The README path works end to end. I registered the server, built the README request “Count the words and characters in what I selected.”, ran it from the ring against a real TextEdit selection, and changed a Settings value over MCP. The built gizmo returned the correct `5 words · 24 characters` result and was deleted afterward.

There are three documentation/product differences: the setup command printed a checkout-local app path rather than the README's `/Applications` example; the README omits mandatory MCP authoring steps that the connected server supplies later; and an already-open Settings page does not refresh after an MCP write until the person leaves and re-enters it.

## Step 1 — setup and Codex registration

### What the README said

Run:

```text
~/.local/bin/gizmo setup
```

Then register the printed command, reload the agent, and confirm the MCP server connected.

### What happened

- `~/.local/bin/gizmo` existed as a symlink to `dist/Gizmate.app/Contents/MacOS/gizmo`.
- `~/.local/bin/gizmo setup` succeeded and printed registration for Claude Code, Codex, and other MCP clients.
- I ran `codex mcp remove gizmate`, then the printed Codex command:

  ```text
  codex mcp add gizmate -- "/Users/vadimchoi/Documents/vadim/translater/dist/Gizmate.app/Contents/MacOS/gizmo" mcp
  ```

- `codex mcp list` showed `gizmate` enabled.
- MCP `initialize` succeeded with server name `gizmate`, version `0.0`; `capabilities_list` and `components_list` both succeeded.

### Finding — setup path differs from the README example

Severity: confusing

The README's sample registration uses `/Applications/Gizmate.app/Contents/MacOS/gizmo`, while this installed helper printed the checkout-local `/Users/vadimchoi/Documents/vadim/translater/dist/Gizmate.app/Contents/MacOS/gizmo`. The README correctly says the installed path will be filled in, but a day-one reader comparing the two sees a materially different location without an explanation that development builds may register from `dist`.

## Step 2 — build one README request end to end

### What the README said

Ask, in its own words:

> Count the words and characters in what I selected.

It says the agent picks one of the prompt, native, or Python runtimes and the person never has to choose.

### What happened

I picked Python and built a deterministic selection tool:

- `gizmos_stage` accepted `tester2.day-one-count` revision `1`, with a required text input acquired from `selection` and one text result.
- The server's initialization instructions require a deliberate failing preview before the final passing preview. I called `gizmos_run` with no input; it returned the actionable error that MCP runs acquire nothing and showed the exact inline binding to send.
- I then called `gizmos_run` with:

  ```json
  {
    "gizmoID": "tester2.day-one-count",
    "draftID": "8E409B4D-D1D8-44D3-99A8-A1B7CD872C63",
    "inputs": {
      "text": {"kind": "inline", "value": "One two three four five."}
    }
  }
  ```

  It succeeded with `5 words · 24 characters`.
- `gizmos_activate` installed the exact staged fingerprint.
- `workspace_apply` placed it in the existing More ring folder. Workspace revisions changed concurrently, and each stale-revision response correctly told me to inspect and retry.
- No Gizmate consent card appeared for staging, preview, activation, or the later ring run.

### Finding — README omits mandatory authoring steps

Severity: confusing

The README says to reload and “ask for something,” but does not mention that the connected server requires `capabilities_list` and `components_list` first, then `gizmos_stage`, a deliberate failing `gizmos_run`, a final passing run, `gizmos_activate`, `workspace_inspect`, and `workspace_apply`. The `gizmo setup` output and MCP initialization instructions do supply these steps after registration, so this does not block the build, but the README alone is not the complete day-one recipe it presents itself as.

## Step 3 — use it where the README says it lives

### What the README said

Middle-click anywhere to open the ring. A ring gizmo acts on the selected text and opens its result in a panel beside the cursor.

### What happened

- I selected exactly `One two three four five.` in TextEdit with a real `cliclick` drag.
- A real middle-button CGHID event opened the ring. The unified log recorded:

  ```text
  mouse button 2 down: bound, consumed
  ring: opening at 900,517
  snapshot for tester2.day-one-count: reading TextEdit
  accessibility gave 24 characters
  snapshot for tester2.day-one-count: 24 characters after 6 ms
  ```

- Opening More and choosing the built gizmo showed the selected 24-character input and the correct `5 words · 24 characters` result.

Evidence:

- [selected input](../screenshots/2026-09-16-tester2-day-one-selection.jpg)
- [root ring](../screenshots/2026-09-16-tester2-day-one-ring.jpg)
- [More folder](../screenshots/2026-09-16-tester2-day-one-folder.jpg)
- [correct ring result](../screenshots/2026-09-16-tester2-day-one-result.jpg)

No README/app difference was observed in this step.

## Step 4 — change one setting through the agent

### What the README said

Every Settings value is readable and writable over MCP, and “add this about me” is one call.

### What happened

After `settings_inspect`, I called:

```json
{
  "expectedRevision": "6fb8778c63fdb222",
  "operations": [
    {
      "op": "set",
      "page": "aboutYou",
      "key": "text",
      "value": "My name is Vadim; Я стартапер и бизнесман\nКоторый делает свой стартап\nI write in Korean and Russian.\nFor counts, show words and characters."
    }
  ]
}
```

`settings_apply` returned revision `8dd27c71a080f479` and the new value. Settings › About you showed the added sentence after I navigated to General and back to About you.

Evidence:

- [open page still showing the old 100-character value](../screenshots/2026-09-16-tester2-day-one-settings.jpg)
- [same page after navigating away and back, showing the new 139-character value](../screenshots/2026-09-16-tester2-day-one-settings-after-nav.jpg)

### Finding — an open Settings page stays stale after an MCP write

Severity: confusing

Immediately after `settings_apply` returned the new value, the already-open About you page still displayed the old value and `100 / 1,000`. Navigating to General and back refreshed it to the new sentence and `139 / 1,000`. The write works, but the visible confirmation the README invites is stale until a manual page change.

## Cleanup and final verification

- Restored the original About You text through `settings_apply`; the response returned the original `6fb8778c63fdb222` revision and value.
- Deleted `tester2.day-one-count` with `gizmos_delete` at active revision `1` and workspace revision `191`.
- The delete response returned `items: []` and workspace revision `192`; the former ring slot is empty.
- Left all bundled gizmos and the other testers' `eval.*`/resident placements untouched.
