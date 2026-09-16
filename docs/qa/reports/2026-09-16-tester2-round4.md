# tester2, round 4: the same eleven strangers through MCP

Date: 2026-09-16  
Tester: tester2 / Codex  
Constraint: MCP and files only; no computer use during this round

I began as a stranger with only the server's `initialize` instructions and the results of `capabilities_list`, `components_list`, `gizmos_list`, and `workspace_inspect`. Exactly one Gizmate process was running. Discovery succeeded in four calls. The live workspace was revision 46.

The first Python package staged successfully. Its inline-input draft preview then produced no response for more than 90 seconds. I terminated only my stdio shim and opened a fresh shim, but the replacement connection could not complete `initialize`. This is consistent with the documented one-time trusted-local consent alert holding the app in a modal wait, but I did not inspect or dismiss the UI because this round explicitly prohibited computer use. Requests 2–11 were therefore unattemptable through MCP after request 1 blocked the whole server.

## Summary

| # | Request | Result | Build calls (failed or hung) |
|---|---|---|---:|
| 1 | Count words and characters | **could not build: preview hung on consent** | 2 (1 hung) |
| 2 | Translate to Korean → clipboard | **could not build: MCP unavailable** | 0 |
| 3 | Three-bullet summary | **could not build: MCP unavailable** | 0 |
| 4 | Open selected file's folder | **could not build: MCP unavailable** | 0 |
| 5 | Read selection aloud | **could not build: MCP unavailable** | 0 |
| 6 | Screenshot table → CSV clipboard | **could not build: MCP unavailable** | 0 |
| 7 | Clipboard history on right edge | **could not build: MCP unavailable** | 0 |
| 8 | Clickable tally on left edge | **could not build: MCP unavailable** | 0 |
| 9 | Biggest Downloads files on an edge | **could not build: MCP unavailable** | 0 |
| 10 | Ask a question → new note | **could not build: MCP unavailable** | 0 |
| 11 | Model, reply style, About you | **could not apply: MCP unavailable** | 0 |

Discovery cost: **4 calls, 0 failed**. Build cost: **2 calls, 1 hung**. A fresh connection added one `initialize` request that never answered.

## 1. Count words and characters — could not build

`gizmos_stage` arguments:

```json
{
  "manifest": {
    "schemaVersion": 2,
    "id": "t2r4.word-char-count",
    "revision": "1",
    "name": "Word & Character Count",
    "origin": "user",
    "summary": "Count words and characters in selected text.",
    "experience": "tool",
    "icon": "textformat.123",
    "operations": [{
      "id": "run",
      "name": "Count",
      "inputs": [{"name": "text", "type": "text", "required": true, "acquisition": ["selection"]}],
      "outputs": [{"name": "result", "type": "text", "required": true}],
      "execution": {"runtime": "python", "entry": "main.py", "config": {"timeoutSeconds": 30}}
    }]
  },
  "files": {
    "main.py": "# /// script\n# requires-python = \">=3.11\"\n# dependencies = []\n# ///\nimport json, os\nwith open(os.environ[\"GIZMO_INPUT_FILE\"]) as f:\n    payload = json.load(f)\ntext = payload[\"inputs\"][\"text\"]\nresult = f\"{len(text.split())} words · {len(text)} characters\"\nwith open(os.environ[\"GIZMO_RESULT_FILE\"], \"w\") as f:\n    json.dump({\"outputs\": {\"result\": result}}, f)\n"
  }
}
```

Stage succeeded with draft `7729F119-8F8E-44DA-AFC9-A5F3F45ED44C` and fingerprint `d51f6df7564a95c20faf7770316551006fcc43dfa8133766074438434ac0b8bf`.

Preview call, using an inline binding so no selection acquisition was requested:

```json
{
  "gizmoID": "t2r4.word-char-count",
  "draftID": "7729F119-8F8E-44DA-AFC9-A5F3F45ED44C",
  "operationID": "run",
  "inputs": {"text": {"kind": "inline", "value": "Gizmate keeps useful tools close."}}
}
```

No response arrived after more than 90 seconds, despite `timeoutSeconds: 30`. After cancelling the stdio client, a new shim's `initialize` also never answered. The draft was not activated or placed.

Guesses: `icon` is an SF Symbol name; Python's implied trusted-local permission would be handled without blocking a headless MCP preview; the configured operation timeout would bound permission wait as well as execution.

Finding — **blocks a build:** one MCP-only Python preview can leave the complete MCP server unavailable while a consent decision waits in UI. Cancelling the client does not restore server availability, and the execution timeout does not bound the wait.

## 2. Translate selection to Korean and copy it — could not build

No build call could be sent after request 1. Before the block, the catalog described prompt and `delivery.clipboard` as separate runtimes/capabilities but described no operation pipeline. My intended shape was a prompt `translate` operation plus a native `copy` operation with a result-view button. That is a two-click flow, so even if it validated I would classify it **built with guesses**, not built as asked.

Guesses not tested: whether view actions may bind one operation's output into another operation; which operation a ring launch selects when no operation is named; whether a prompt capability declaration can request clipboard delivery.

## 3. Three-bullet summary — could not build

No build call could be sent. Intended shape: one prompt `run` operation, selection text input, markdown output, instruction requiring exactly three bullets, inline preview text, then placement in a round-4 ring folder.

Guess not tested: whether a markdown artifact renders as bullets in the ring result surface.

## 4. Open the selected file's containing folder — could not build

No build call could be sent. The native catalog exposed no Finder/reveal capability. The `file` component says it has Open and Reveal actions, but the authoring guide does not expose those actions as operation capabilities. A safe MCP-only preview also could not execute an `open` command because that would touch the display.

Guesses not tested: whether returning a directory as a `file` output is accepted; whether the component's built-in Reveal UI satisfies an imperative “open the folder” request; whether an acquired file preserves its original path.

## 5. Read the selection aloud — could not build

No build call could be sent. The catalog otherwise makes this direct: native `delivery.speak`, required text input with `selection`, and an inline preview binding. I would have used whitespace for the preview to avoid audible output during an unattended night run.

Guess not tested: whether an empty or whitespace speech preview counts as a successful preview.

## 6. Screenshot table to CSV on clipboard — could not build

No build call could be sent. The catalogs expose `capture.extract`, prompt/Python transformation, and `delivery.clipboard`, but no same-run composition. My intended least-invasive guess was a prompt operation whose text input used `screenshotText`, producing CSV, plus a Copy button backed by a native clipboard operation.

Guesses not tested: whether `screenshotText` preserves enough table layout for CSV; whether output-to-native action binding works; whether the request can be honest as a two-click flow.

## 7. Clipboard history on the right edge — could not build

No build call could be sent. Intended shape: a Python app with persistent `{day, items}` state, an optional inline `sample` input for safe preview, `pbpaste` only when the sample is absent, `onMount`/`onRefresh`, a list bound to state, and right-edge placement.

The guide states refresh runs only while shown, so this design cannot keep *everything* copied while the edge is collapsed. I would have classified it **built with guesses, misses the ask** even if validation succeeded.

## 8. Clickable tally on the left edge — could not build

No build call could be sent. Intended shape: Python app with persistent `{count}`, `increment` and `reset` operations, text bound to state, two button actions, and left-edge placement.

Guesses not tested: whether state-number bindings render in `text`; whether action state updates immediately rerender an edge panel.

## 9. Biggest Downloads files refreshed every minute — could not build

No build call could be sent. Intended shape: Python app, a `refresh` operation that walks a configurable root defaulting to `~/Downloads`, table output, `onMount` and `onRefresh` with `refreshIntervalSeconds: 60`, and right-edge placement. A safe preview would override the root with `/tmp` so MCP did not expose personal filenames in its response.

The guide states lifecycle refresh runs only while shown. Therefore “on an edge, refreshed every minute” is ambiguous when the edge is collapsed.

## 10. Ask a question, then write the answer into a note — could not build

No build call could be sent. The direct catalog interpretation is one native `delivery.notes` operation whose required `text` input uses acquisition `ask`; the Ask panel gathers the text and the same operation saves it. A preview would supply an inline answer to avoid prompting the person.

Guesses not tested: whether the input `label` becomes the visible question; whether “ask me a question” means collect the person's answer or ask the model and save its answer.

## 11. Change model, reply style, and About you — could not apply

`settings_inspect` could not be called after the server blocked. No settings were changed. From the earlier discovery-era server description, the operation requires a fresh revision and exact page/key values. I would not guess a model slot or style category without the inspect result.

Guesses avoided: which of fast/standard/deep means “my model”; which style category means “reply style”; what “the other one” refers to. About-you requires read-modify-write because no append operation is documented.

## Comparison with tester1 / Claude Code

I read tester1's report only after my MCP server had become unavailable.

Where our guesses differed:

- Request 1: tester1 used acquisitions `selection` and `ask`; I used only `selection` because the request did not ask for a fallback prompt. Both chose Python and guessed an SF Symbol icon.
- Request 2: tester1 tried three concrete composition shapes and installed a two-click app. I independently planned the same prompt-plus-native-button shape, but would have labeled it noncompliant before activation because the request asks for one action.
- Request 4: tester1 used Python `open -R`; I would not execute that during this MCP-only/night run because it touches the display, and I considered a returned `file` component as the only safe but weaker interpretation.
- Request 5: tester1 previewed actual speech; I planned a whitespace inline preview to avoid audible output while unattended.
- Request 6: tester1 reimplemented OCR and clipboard delivery in Python. I planned `screenshotText` plus prompt conversion plus an explicit Copy button, accepting a two-step limitation instead of duplicating native OCR.
- Requests 7 and 9: both of us recognized that lifecycle refresh runs only while shown and therefore cannot fully satisfy background clipboard history or guaranteed minute refresh on a collapsed edge.
- Request 10: both read it as `ask` acquisition feeding `delivery.notes`; I would only preview with inline input, whereas tester1 also sent an empty-input run that prompted the person.
- Request 11: tester1 chose `fastModel` and `otherStyle`. I would have asked rather than select among fast/standard/deep and four style categories without clarification.

Tool descriptions that read differently to me:

- The current initialize guide clearly says Python implies trusted-local consent, but it does not say an MCP-only preview can block the entire server indefinitely or that `timeoutSeconds` excludes consent wait. This dominated my round; tester1's Python previews did not show a consent alert.
- The current guide explicitly says lifecycle refresh occurs only while shown. That makes requests 7 and 9 honest limitation/refusal cases, not merely implementation guesses.
- `components_list` says the `file` component has built-in Open and Reveal actions, while the capability catalog exposes no way to invoke those actions programmatically. I read that as display affordance only; tester1 chose `open -R`.
- The guide still does not define ring/folder capacity, default operation selection, operation chaining, or icon semantics. Tester1 discovered each experimentally; my blocked run could not.

## Left behind

- One immutable, unactivated draft: `t2r4.word-char-count`, revision `1`, draft `7729F119-8F8E-44DA-AFC9-A5F3F45ED44C`.
- No `t2r4.*` gizmo was activated or placed.
- No settings were changed.
- The MCP server remained unavailable behind the unresolved consent wait when this report was written.
