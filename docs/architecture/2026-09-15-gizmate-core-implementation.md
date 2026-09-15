# Gizmate Core implementation

Status: implemented on `codex/gizmate-core`, 2026-09-15. This records implemented branch behavior; the [proposal](2026-09-15-gizmate-core-proposal.md) remains the design brief. Live native acceptance is recorded separately below.

## Architecture and entrypoints

Home and saved agent gizmos use the same Pi-based AgentCore. Home, Ring, shortcuts, Edges, and native app surfaces invoke the same operation coordinator. Existing macOS selection, capture, dictation, Notes, and delivery controllers remain the native integrations.

```text
Home / Ring / shortcuts / Edges / app component actions
                         ↓
              GizmoPlatform.run
       bind → acquire missing input → authorize
       → prompt / Python / agent / native executor
       → validate → import artifacts → guarded state update
                         ↓
              reusable native results
```

Source paths below are relative to the repository root.

| Responsibility | Source entrypoint |
| --- | --- |
| Authoritative wire schema and generation | `Schemas/gizmo-v2.schema.json`, `Scripts/generate-gizmo-protocol.py` |
| Swift/TypeScript contract and semantic validation | `Sources/GizmateToolAgentCore/GizmoProtocol/`, `ToolAgent/src/gizmo-protocol.ts` |
| Operation execution, permissions, cancellation, nested-call scope | `Sources/Gizmate/Platform/GizmoPlatform.swift` |
| Package revisions, artifacts, run history, state | `Sources/Gizmate/Platform/GizmoPackageStore.swift`, `GizmoArtifactStore.swift`, `GizmoRunStore.swift`, `GizmoStateStore.swift` |
| Agent-visible host operations | `Sources/Gizmate/Platform/GizmoHostTools.swift` |
| Durable Swift client and Node service | `Sources/Gizmate/AgentCore/AgentCoreService.swift`, `ToolAgent/src/core-agent-service.mts`, `ToolAgent/src/core-agent.ts` |
| App startup, acquisition, executor wiring, agent file import | `Sources/Gizmate/App/GizmateApp+GizmoPlatform.swift` |
| Home transcript and staged-package Save | `Sources/Gizmate/MainWindow/Sections/HomeChatPane.swift` |
| Native forms, bindings, result reuse, app state | `Sources/Gizmate/Platform/UI/GizmoPresentation.swift`, `GizmoSurfaceView.swift`, `GizmoArtifactView.swift` |
| Available components and capabilities | `Sources/Gizmate/Platform/GizmoComponentCatalog.swift` |

AgentCore persists separate conversation histories and resumes Home history. It supports structured tools, streamed messages, questions after tool execution, cancellation, compaction, reasoning settings, and bounded tool steps. Saved-agent invocations receive independent run sessions. `gizmos.run`, artifact/state access, and staging are host RPC operations; model-facing tool names use underscores. Workspace tools expose scoped read/write/edit/list operations. `agent_finish` returns named typed outputs. Existing credential brokers supply provider auth through private transport; credentials are not placed in model prompts or command arguments.

## One package and data contract

A package contains `manifest.json` and optional relative code/assets. The manifest declares identity/revision, operations, named input/output ports, runtime, native views, capabilities, and optional lifecycle/state. Runtime choices are `prompt`, `python`, `agent`, and `native`; an app is `experience: app` using the same operations and artifacts.

Inputs are inline typed values or saved artifact references, including selected paths. Missing inputs alone invoke declared acquisition providers. Types include text/markdown, numbers, booleans, records, images/audio/video/files, collections, tables, and annotations. Collections carry `{id,type,value}` items; tables declare typed columns and stable-ID rows. Files remain managed artifacts after temporary execution workspaces are removed.

Staging validates an immutable candidate. A successful preview enables the visible Save action; saving verifies the same package fingerprint. Installation switches an active revision pointer. Seeding uses the ordinary store and never restores deleted examples or replaces user edits. State is stored separately from results, with version/revision/request checks; stale completions cannot overwrite newer edits or displayed results.

The registered native components are stack, text, markdown, table, list, grid, gallery, card, file, image, annotations, form, and button. Forms submit explicitly; file/drop controls bind named inputs. The catalog rejects unsupported action events and editable binding sources. Output bindings retain their operation and artifact identity. Image inputs, including nested typed collections/tables, use `GizmoImageInputs.swift` and existing `ChatImage` normalization to at most 2048 pixels and JPEG; record strings never implicitly load files.

## Bundled acceptance packages

`Sources/Gizmate/Platform/GizmoExamples.swift` loads the packages in `Sources/Gizmate/Resources/Gizmos/`. Unique resource filenames accommodate SwiftPM's processed bundle; installation produces ordinary package directories.

| Package ID | Implemented behavior |
| --- | --- |
| `bundled.explain-v2` | Prompt: source text and language → markdown explanation; selection/ask acquisition and reusable result. |
| `bundled.image-batch-v2` | Python/`sips`: multiple files and size → gallery, per-item result/error table, managed output files. Bad inputs do not discard successful images. |
| `bundled.research-assistant-v2` | AgentCore profile: question, URLs, materials → report, source table, report file. Its ordinary Python `fetch` operation retrieves supplied HTTP(S) sources; the profile requires real citations and can ask questions. |
| `bundled.reading-inbox-v2` | Persistent native app: add text/links/files, search, select, edit, remove, summarize. A separate Save summary operation checks the target item ID/version before storing the reviewed prompt result. |
| `bundled.capture-extract-v2` | Native OCR: acquired or supplied image → image, text, typed annotations. Supplying an image bypasses screenshot acquisition. |

## Compatibility and storage

`GizmoLegacyAdapter.swift` projects existing definitions at the boundary; it does not rewrite their original files. `GizmateApp+LegacyPlatform.swift` preserves their executor/delivery behavior through the coordinator. Existing `ToolRef` identities remain `builtin.<action>`, `folderhub`, and `tool.<UUID>`; installed built-in aliases do not gain duplicate generated identities. Native package projections provide stable IDs for placement without another persisted tool format. Ring, Dock/Edges, and shortcut catalogs refresh when packages change. The five new `bundled.*-v2` IDs intentionally coexist with legacy built-ins.

`GizmatePaths.root` owns application storage; V2 stores live below `GizmoPlatform/`. `GIZMATE_DATA_ROOT` accepts an absolute development directory and avoids seeding legacy user data. An invalid isolated root fails rather than falling back to the user's real data directory.

## Runtime boundaries and current limits

- **Python is explicitly trusted local code, not an OS sandbox.** `uv` runs it with the Mac user's filesystem/network access. Package permissions bind to exact package bytes, and subprocess environment/log/time limits apply, but network declarations do not enforce network isolation. Python reads `GIZMO_INPUT_FILE`, writes typed outputs/state to `GIZMO_RESULT_FILE`, and writes artifacts under `GIZMO_WORKSPACE`; stdout/stderr are logs.
- Host artifact reads/imports require scoped file roots; package entries reject traversal and symlinks. Agent workspace operations reject traversal/symlink escapes. Relative agent outputs resolve against that exact conversation workspace; typed files are copied into the operation workspace before managed import. These checks do not constitute protection against another local process racing filesystem changes.
- Generated apps use the registered native catalog. Arbitrary generated SwiftUI, webview JavaScript, and undeclared events are not supported. `stateTarget` requires one output and a declared path; dynamic per-item updates can use explicit operations, as Reading Inbox does.
- Legacy agents declaring `secretNames` fail with a conversion message. Their secret-backed actions must become approved script tools; secrets are not injected into AgentCore's readable workspace or prompt.
- Custom-agent history is durable per invocation; starting a new operation does not resume a failed invocation in place. Home conversation resume is implemented separately.
- Research fetch retrieves supplied URLs; it is not a general web-search engine. Inbox retains binary attachments but does not fabricate summaries of unread binary contents.
- Screen annotation provenance is session-local. Imported images and captures reopened after relaunch use the image-local annotation view instead of guessing a screen position.

## Verification

Verified logs on 2026-09-15:

| Check | Result | Evidence |
| --- | --- | --- |
| Full Swift suite | 999 executed, 1 skipped, 0 failures | `.build/final-swift-tests.log` |
| Full TypeScript suite | 50 passed, 0 failed/skipped | `.build/final-ts-tests.log` |
| Generated schema/types | Current (`--check`) | Final integration check reported by the integration owner |
| Runtime preparation | Pinned runtime prepared successfully | `.build/prepare-core-runtime.log` |

The skipped Swift check is the opt-in real KakaoTalk database test (`GIZMATE_LIVE_KAKAO=1`), not a skipped Gizmo acceptance test. Earlier focused integration tests exercised real `uv`/Python, partial image results, fixture HTTP retrieval, artifact persistence, Inbox CRUD/relaunch/stale writes, typed image normalization, exact package permissions, and native OCR.

Reproduction commands from the repository root, using the pinned Node 22.19.0 / pnpm 11.17.0 environment:

```sh
swift test
pnpm --dir ToolAgent test
pnpm --dir ToolAgent typecheck
python3 Scripts/generate-gizmo-protocol.py --check
bash Scripts/prepare-tool-agent-runtime.sh
```

### Live native QA

See [acceptance evidence](2026-09-15-gizmate-core-acceptance.md) for actual native-model creation of prompt, script, agent and app packages, Save/placement, image → OCR → Explain reuse, cancellation/resume, and persistent app state. Screen acquisition and microphone recording were not exercised against the real Mac; supplied-image bypass and cancellation/acquisition contracts were covered without expanding OS permissions.

### Local preview

`Scripts/build-core-preview.sh` packages a Debug **Gizmate Core Preview.app** in `dist/`, including the native resources, Node service and cached legacy XPC Python runtime. Prepare runtime dependencies first; `SKIP_BUILD=1` packages an already-built Debug tree. Its separate bundle identity and Debug-only data-root metadata preserve `.build/core-preview-data` even when opened normally without shell environment variables. Production bundle metadata is unchanged. The local preview shares the existing credential broker by directory reference; no credential values are embedded in the app. It is an ad-hoc signed local build, not a notarized release.
