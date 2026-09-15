# Task 5 — Five acceptance packages

Implementation commit: `24c5ed4` — Add five manifest-backed Gizmo acceptance packages.

## Delivered

Five ordinary V2 packages, all revision `1`, with unique resource filenames for SwiftPM's flattened `.process` bundle:

| ID | Runtime / experience | Inputs and results |
| --- | --- | --- |
| `bundled.explain-v2` | prompt / tool | `source:text` (selection, then ask), `language:text` (English default) → `answer:markdown` |
| `bundled.image-batch-v2` | Python / tool | `files:file[]`, `size:number` → `gallery:collection`, `summary:table`, `files:file[]` |
| `bundled.research-assistant-v2` | agent / tool, plus ordinary Python `fetch` operation | `question:text`, `urls:text[]`, `materials:collection` → `report:markdown`, `sources:table`, `reportFile:file` |
| `bundled.reading-inbox-v2` | Python and prompt / app | ordinary run/add/search/select/edit/remove/summarize/storeSummary operations; persistent version-1 state; native forms/list/cards/file previews |
| `bundled.capture-extract-v2` | native / tool | `image:image` (screenshot acquisition) → `image:image`, `text:text`, `annotations:annotations` |

No built-in identity is overwritten. No tool-specific renderer or executor was introduced. `GizmoExamples.packages()` loads and validates manifests and declared entry files from `Bundle.module`. `try GizmoExamples.seed(into: platform.packages)` uses the existing seed ledger and returns the newly installed IDs.

## Behavior

- Image Batch uses dependency-free Python through `uv`, with macOS `/usr/bin/sips`. Each input has a stable row ID and succeeds or fails independently. Successful images become PNGs under `GIZMO_WORKSPACE`; the platform imports both file-array and gallery outputs before deleting the workspace. A non-image produces an explicit error row while good images remain usable.
- Research Assistant is a discoverable AgentCore profile, not synthetic research output. It names the real `gizmos_list`, `gizmos_run`, `artifacts_read`, `workspace_write`, `ask_user`, and `agent_finish` tool families. Its declared `fetch` operation retrieves HTTP(S) sources with urllib/HTMLParser, strips scripts/styles, bounds responses, and reports errors per URL. Network use is declared on `fetch`. The profile requires real-source citations and asks for missing sources/context.
- Reading Inbox can add pasted text, HTTP(S) links and multiple files. Text files become readable text; binary files remain attachments and are never falsely summarized. Input files already imported by the platform remain durable in state. Select populates a state-bound editor. Edit validates item version and clears the old summary. Summarize uses a real prompt operation with source record → summary and target `{id,version}`. The visible Save summary action calls Python `storeSummary`; it rejects summaries for changed/deleted items. This explicit two-step flow avoids pretending dynamic `stateTarget` support exists.
- Capture & Extract declares `capture.extract` and screenshot acquisition. Supplying its image input bypasses acquisition through the common coordinator. It binds the image/annotation and plain-text views, permitting reuse through common result controls.

## Verified

`swift test --filter GizmoExamplesTests` — **5/5 pass**, 0 failures, 1.725 seconds (2026-09-15 local run).

1. All five resources decode and validate through the common manifest and component catalogs; every declared entry exists; all four runtime kinds are represented.
2. Seed once, edit Explain, delete Image Batch, recreate the store, and seed again: user edits remain and the deleted package stays deleted.
3. Actual `uv`/Python/sips integration: a generated 16×8 PNG becomes 8×4; an accompanying text file creates an error row. Gallery has the one successful image. Workspace is removed; output remains readable after a new platform instance loads it.
4. Actual Inbox Python integration: add text/link plus Markdown file; remove original file; recreate platform; durable attachment still exists; select/edit/search; reject version-1 summary after version-2 edit; store valid summary; remove file item; recreate platform and verify remaining stable ID and saved summary.
5. Actual Research fetch against a loopback fixture HTTP server: verify retrieved title/text and source URL, exclude script content, reject `file:` URL with an error row while keeping the successful source. The fixture avoids hostname resolution and external network/provider dependency.

The first contract run caught a missing declared native capability; it was corrected before rerunning. The first HTTP fixture used Python HTTPServer's hostname lookup and timed out waiting for startup; direct loopback binding removed that test-only DNS dependency. No mocked LLM output is described as live acceptance. `git diff --check` passes.

## Root integration / remaining acceptance

- Seed the packages during platform startup with the API above.
- Native UI and real model runs are root integration work. Open Explain, submit selected/provided text and language; run Image Batch with one image and one text file; run Research with an actual question/source URL; use Inbox Add → Select → Save changes → Summarize → Save summary → relaunch; run Capture & Extract with supplied image and screenshot acquisition separately.
- The common input renderer needs typed editing for `text[]` and collection values. Root confirmed it is adding that support; the artifact selector already supports collection reuse.
- `workspace_write` currently returns a relative path. Research returns that exact path for `reportFile`; root must resolve it against the private agent workspace, grant/import it safely, and return a managed absolute artifact. This was explicitly reported during implementation. Never invent an absolute path in the model profile.
- Source-only packages do not prove live provider tool use, native OCR accuracy, rendered layout, or cross-tool UI chains. Those remain part of the final combined acceptance pass.

## Review follow-up — component event contracts

The Task 5 reviewer identified four actions that the renderer happened to invoke as buttons but whose declared events were outside their component contracts: Add, Search, and Save changes used `click` on forms; Save summary used `click` directly on markdown.

All three form actions now declare `submit`. Summary review is a native stack containing the markdown preview and a separate button with the supported `click` event. No tool-specific renderer logic was added. A recursive bundled-package regression compares every nested action event with the component catalog, preventing hidden invalid actions in cards or containers. A source-level comparison reproduced four violations in the prior committed manifest and none in the corrected packages. The root integration owner is strengthening generic catalog validation separately.

Post-fix integrated verification succeeded: `.build/core-ui-integration-tests.log` records **113/113 focused tests passing**, including all **6 GizmoExamplesTests**. The root's generic component-event validator is now active. Package source-level validation and scoped `git diff --check` pass.

## Integration follow-up — shared typed image inputs

Added `GizmoImageInputs.collect(inputs:ports:roots:)`, returning named attachments whose `input` is an existing `ImageInput`. Both prompt and saved-agent adapters now consume this collector (App adapter wiring belongs to the App integration owner). It follows declared image ports, multiple values, collection item types, and table column types; arbitrary record properties, plain strings, and generic files never trigger image reads. Each image must be a regular file within the explicitly granted roots and below the existing 32 MB input bound. `ChatImage` supplies the existing 2048-pixel JPEG normalization, keeping the original artifact unchanged. Invalid declared image pixels produce an input error rather than silently dropping the attachment.

`GizmoImageInputsTests` exercises real encoded pixels and both executors' shared boundary: a 3200×1000 source becomes 2048×640 JPEG; nested table/collection images retain order; smaller images are not upscaled; outside-root paths and symlink escapes fail; record/string/file paths are ignored; malformed image data fails; and a prompt backend receives the normalized nested image.

Verification: `.build/app-final-focused.log` records **25/25 tests passing**, including all **6 GizmoImageInputsTests**, **3 GizmoAppIntegrationTests**, existing prompt/OCR executor tests, legacy execution, and surface behavior (2026-09-15). The image suite passed in 0.200 seconds. Scoped `git diff --check` passes; no second build was needed after the coordinated combined run.
