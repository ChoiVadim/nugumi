# Gizmate Core Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Deliver one conversational creation agent and one manifest/run/artifact contract for prompt, script, agent, and native-component apps, preserving the existing macOS shell.

**Architecture:** Introduce the V2 contract and migration adapters inside the existing Foundation-only core target. A host platform service owns definitions, immutable revisions, artifacts, runs, state, and native capabilities; a Pi agent service owns durable sessions and uses those same capabilities. SwiftUI views render typed data and send operations back through the same coordinator.

**Tech Stack:** Swift 6 package using Swift 5 language mode, macOS 14+, AppKit/SwiftUI, TypeScript, Pi 0.82.1, bundled Node 22.19.0, Python through existing uv.

**Spec:** `docs/architecture/2026-09-15-gizmate-core-proposal.md` (approved by user: "ok lets do it").

## Global Constraints

- Preserve existing native UI, selection/capture/dictation gestures, Ring/Edges/shortcut IDs and user tools.
- One source schema for the new manifest, shared by Swift and TypeScript; legacy conversion occurs at the boundary only.
- A core implementation serves independent main/custom-agent sessions; never a single global conversation.
- Inputs may be supplied inline or by artifact reference; acquisition occurs only for missing data and after authorization.
- Results stay typed and reusable independently of presentation; managed output files survive process and panel lifetime.
- App state is separate from immutable results and uses revision/request checks against stale writes.
- Actual filesystem/process boundaries determine permissions; cwd alone is not a sandbox.
- Preserve current accounts/providers; no secret values in logs, tests, manifests, documentation or transcript.
- Built-in and generated tools use the same registry/operation interface; native executors remain native.
- Draft preview and saving are distinct; validate the exact immutable revision that becomes active.
- No deployment, release, shared push, or destructive migration is part of this work.
- Worktree: `.worktrees/gizmate-core`, branch `codex/gizmate-core`.

## Task 1: Protocol and schema

**Files:** create `Schemas/gizmo-v2.schema.json`, `Scripts/generate-gizmo-protocol.py`, `Sources/GizmateToolAgentCore/GizmoProtocol/*`, `ToolAgent/src/gizmo-protocol.ts`, `Tests/GizmateToolAgentCoreTests/GizmoProtocolTests.swift`.

**Produces:** Codable/Equatable/Sendable `GizmoManifestV2`, `GizmoOperationV2`, `GizmoPortV2`, `GizmoExecutionV2`, `GizmoViewV2`, JSON value `GizmoValueV2`, `GizmoArtifactV2`, `GizmoRunV2`, `GizmoInputBindingV2`; corresponding TS contract and validation. Swift types have public initializers. Manifest supplies identity/revision/name/summary/icon/origin, operations, views, lifecycle, state schema/default and capabilities. Execution has runtime prompt/python/agent/native, entry/instruction/capability/config. Data types include text, markdown, number, boolean, image, audio, video, file, record, table, collection, annotations. Views support registered component IDs and bindings/actions/controls.

API to expose and keep stable for integration:

```swift
try manifest.validate()
let manifest = try JSONDecoder().decode(GizmoManifestV2.self, from: data)
let value = GizmoValueV2.string("hello")
let encoded = try JSONEncoder().encode(manifest)
```

- [x] Write tests rejecting unknown version, invalid entry traversal, missing executor requirements, undefined output binding and invalid data shape; preserve nested numbers/booleans/objects across roundtrip.
- [x] Implement source schema and generation/check script; keep semantic validation in small extensions and reject unsupported combinations explicitly.
- [x] Run `swift test --filter GizmoProtocolTests`; run schema generation `--check` and TS typecheck.
- [x] Review protocol for integration and commit scoped files.

## Task 2: Host registry, artifacts, state and execution

**Files:** create `Sources/Gizmate/Platform/` for registry, artifact/run/state stores, coordinator, legacy adapter, Python executor and capability catalog; test under `Tests/GizmateTests/GizmoPlatform*Tests.swift`. Modify `GizmatePaths.swift` for explicit isolated development root.

**Consumes:** V2 models from Task 1. **Produces:** `@MainActor GizmoPlatform` as the one entry point for listing, staging/saving definitions, running operations, retrieving artifacts and app state. Its integration signatures are fixed after Task 1's generated types are available and recorded in this plan/ledger before Task 3/4 dispatch.

Execution order:

```text
resolve revision → bind supplied values → authorize missing acquisition
→ acquire → validate input → authorize executor → execute
→ validate output → import/persist artifacts → update run → deliver
```

- [x] Test artifact persistence/relaunch, managed-file import, explicit type mismatch, no recapture with supplied image, atomic revision install, stale-state rejection and nested-call scope/cancel.
- [x] Implement atomic package directories with active-revision pointers, preserving the prior active revision on failure; preserve arbitrary package files within bounded relative paths.
- [x] Adapt legacy tools and every built-in catalog entry without modifying their source store; preserve original identity aliases and legacy behavior callbacks.
- [x] Implement prompt/native/Python executors and an injectable agent executor. New Python contract uses JSON input and a dedicated result file; stdout/stderr are logs, not result parsing.
- [x] Persist immutable artifacts/run state, safely import files, and retain context for later use. Add request/revision guarded state operations for apps.
- [x] Run focused tests, review diff, commit.

## Task 3: Durable Pi agent service and native model transport

**Files:** create `ToolAgent/src/core-agent*.ts/mts`, `ToolAgent/test/core-agent.test.ts`, `Sources/Gizmate/AgentCore/`; modify runtime packaging scripts, `ToolAgent/package.json`; correct legacy clarification test fixture.

**Consumes:** V2 contract, host operations exposed by Task 2. **Produces:** main/custom agent session client with start/resume/prompt/steer/cancel and event stream, routed through the same Pi implementation and host RPC.

```text
Swift command(sessionId, prompt, attachments)
→ Pi session/native tool calls
→ host capability request → GizmoPlatform
→ structured result → Pi → streamed assistant response
```

- [x] Test persisted conversation reopening, structured tool roundtrips, cancellation, clarification after tool execution, multiple outputs, and independent sessions with controlled providers.
- [x] Use persisted Pi sessions and compaction, scoped workspace read/write/edit and catalog/run/artifact/draft tools. Discover component/capability schemas instead of example-specific prompting.
- [x] Use provider-native structured messages/tools/streaming with the existing host credential store; map current Codex/Claude/API/Ollama model selection. Keep credentials out of process argv, session files and diagnostic output.
- [x] Validate/save exact draft package through host service; errors return to the agent as repairable tool results. Saving through visible ready card preserves existing product behavior.
- [x] Use the same session implementation for saved agents; expose run_gizmo and typed final outputs.
- [x] Fix obsolete `question`/`answer` fixture to `questions`/`answers`; verify all TS tests on bundled Node.
- [x] Review and commit.

## Task 4: Connect Home, reusable results and app components

**Files:** `MainWindow/Sections/HomeChatPane.swift`, `HomeSection.swift`, `App/GizmateApp.swift`, SettingsHost/bridge, `App/GizmateApp+Tools.swift`, `+BuiltIns.swift`, Ring and Dock adapters; create `Platform/UI/` and focused tests.

**Consumes:** platform service and AgentCore client. **Produces:** one Home transcript with tool events and staged package cards; manifest-backed run/input/result/app surfaces.

- [x] Replace Home BUILD/EDIT routing with AgentCore messages; `@gizmo` attaches an identity reference and does not force an edit.
- [x] Keep existing composer/markdown/visual style, add typed attachment and result cards, one contextual Save action, and resume/reset behavior.
- [x] Route tools from Home, Ring, shortcuts and Edges through platform adapters; preserve legacy placement aliases and automatic authorized Rewrite/Speak delivery.
- [x] Render text/markdown, table, collection/gallery, file preview and annotations; add common "Use in…"/attachment/drag controls.
- [x] Add named-input forms and general app components with event bindings. Persist state and reject delayed results for replaced requests/items.
- [x] Reuse existing capture/drawing/dictation/selection components as input providers; only request missing data.
- [x] Test bindings against simultaneous runs and edited state; visually check real packaged UI; review and commit.

## Task 5: Five real acceptance tools

**Files:** `Sources/Gizmate/Resources/Gizmos/` packages, catalog seeding, tests/eval runner.

- [x] Explain: prompt; supplied/selected text plus language; markdown panel; Notes/reuse.
- [x] Image Batch: Python; mixed image/file inputs plus size form; files/gallery/table; partial failure and durable output.
- [x] Research Assistant: shared AgentCore; question/URL/materials; invokes existing gizmos; report/source table/file; can ask during work.
- [x] Reading Inbox: native-component app; add/drop/search/select/edit/summarize; durable per-item state and artifact links.
- [x] Capture & Extract: bundled native operation; acquired or supplied image; image/OCR/annotations; reuse text in Explain.
- [x] Verify packages with common schema and executors; seed once without replacing modified/deleted packages.
- [x] Exercise cross-tool chains with real data and live model; record evidence including failures and repair, not just schema success.

## Task 6: Integration, review and delivery

- [x] Run complete Swift/TS suites, schema regeneration check and packaging checks on the final tree.
- [x] Run live model creation of multiple kinds from fresh natural-language prompts; preserve credentials and original user artifacts.
- [x] Verify real native UI: acquisition, progress, output display/reuse, app events, relaunch, cancel/resume and saving a generated package.
- [x] Independently review the combined diff; fix material findings and rerun affected checks.
- [x] Record implemented boundaries and any demonstrated external blockers in documentation. Do not mark intended but unimplemented phases complete.
- [x] Deliver branch/build and concise evidence; preserve the original checkout until explicit local integration or handoff.

## Baseline

Original commit `13251bb`: 71 focused Swift tests pass. TS 21/22; remaining failure is a proven obsolete clarification fixture and will be fixed in Task 3. This is a known baseline defect, not a reason to stall the approved implementation.

## Completed verification

Implemented on `codex/gizmate-core` in the isolated worktree. See [implementation](../../architecture/2026-09-15-gizmate-core-implementation.md) and [native acceptance](../../architecture/2026-09-15-gizmate-core-acceptance.md) for the exact supported boundaries and observed results. The full suite finished with 999 Swift tests (one opt-in live Kakao database test skipped, zero failures) and 50 TypeScript tests passing. Four packages were created by the real Home agent, previewed and saved; image → OCR → Explain reuse and persistent native app state were exercised live. Real screen/microphone acquisition and a live-network Research Assistant run remain unverified; fixture/acquisition contract coverage is recorded separately. No deployment or merge into the original checkout was performed.
