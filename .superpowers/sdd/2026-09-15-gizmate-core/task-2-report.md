# Task 2 — Gizmo host platform

Implemented host storage, execution coordinator, compatibility projections and private agent host tools. App/UI callback wiring belongs to Task 4.

## Changed

- `GizmatePaths` supports explicit absolute `GIZMATE_DATA_ROOT` without seeding the legacy support directory; invalid values never fall back to user data.
- `GizmoPackageStore` stages persistent drafts, hashes all content including hidden files, checks exact revisions, installs revisions atomically and updates the active pointer last. Preview attestations bind a run to the unchanged draft fingerprint; UI save can require a successful preview. Seed/delete tombstones preserve user changes.
- `GizmoArtifactStore` publishes typed values and copies file/media values (including nested collection/table cells) into managed immutable locations. References can select fields and stable item IDs. Inputs are artifacts too.
- `GizmoRunStore` persists status and named outputs; interrupted runs become failed after relaunch. Cancellation reaches executors and nested children; recursive same-operation calls are rejected.
- `GizmoStateStore` persists app state, compare-and-swaps revisions and per-item request IDs, and supports explicit schema-version migration.
- `GizmoPlatform` binds provided/default/acquired inputs, checks acquisition permissions first, validates port types, authorizes execution, runs one selected executor, validates outputs, publishes artifacts, then applies guarded state updates. Scope carries allowed artifact IDs, file roots, capabilities and call ancestry.
- Python uses uv plus explicit JSON input/result files and a filtered environment. Logs are separate and bounded; timeout/cancel reuses existing process-tree termination. It is explicitly trusted local execution, not a filesystem sandbox.
- Prompt executor preserves plain text or named structured outputs; native OCR returns image, text and normalized rectangle annotations.
- Legacy generated and built-in definitions project into the same V2 catalog under unchanged ToolRef IDs. Source stores are not rewritten; legacy script bytes are captured with their revision.
- `GizmoHostTools` exposes catalog/inspect/components/capabilities/stage/run/artifact/state RPC, scoped to persisted session grants. No credential RPC is model-visible; provider auth belongs to Task 3. Saving remains a host UI action.

## Verification

`swift test --filter 'GizmoExecutorTests|GizmoPlatformTests|GizmoPlatformIntegrationTests|GizmoDiskTests|GizmoDevelopmentRootTests'`

Result: **18 tests passed, 0 failures**, including real uv/Python execution (multiple typed outputs, separate stdout logs, synthetic environment-key rejection and durable output file) and real on-device Vision OCR of a generated image. No model credentials or user files used by these tests. Output: `.build/platform-tests.log`.

Tests also cover permission-before-capture, no recapture with supplied image, immutable revision conflict, hidden-file tampering, draft/grant/state relaunch, artifact type/scope reuse, cancellation, state request/revision rejection and all legacy catalog identities.

Initial tests exposed Foundation's `/var` versus `/private/var` enumeration behavior and absent-file symlink resolution; canonicalizing both enumerated and root paths and rejecting symlinks per package path segment fixed those cases. A test compile used nonexistent ThinkingLevel.off; corrected to the real .low enum.

## Remaining integration work

- App wires acquire/authorize/prompt/agent/native/legacy callbacks, plus native automatic delivery and original source PID capture (Task 4).
- UI calls `packages.save(draftID, requiringPreview: true)` for generated ready cards; `.save` without that flag is for bundled/test installation.
- UserDefaults isolation is not provided by the filesystem override; use a disposable bundle ID for live QA and disable legacy-default migration in the isolated app.
- V2 scripts intentionally receive no ambient account keys or notes. Legacy execution must enforce its existing approval/notes/secret rules before lower-level ToolRunner invocation.
- No claim of provider connectivity, mixed live-model creation, or native UI completion at this stage.

## Integration API

`GizmoPlatform(root:)` exposes packages/artifacts/runs/states/catalog. `run(gizmoID:operationID:inputs:scope:instanceID:itemID:requestID:revision:draftID:) async throws -> GizmoRunV2`. `GizmoRunScope` carries capabilities/artifactIDs/fileRoots/sessionID/parentRunID/ancestry/mayRequestPermission. Executors receive `GizmoExecutionContext` and return `GizmoExecutionResult(outputs:state:logs:)`. Acquisition returns `GizmoAcquiredInput(value:fileRoots:)`.

`GizmoHostTools.handle(method, params:GizmoValueV2, sessionID:)` matches AgentCoreService's callback. `attach(references,to:)` grants user-attached artifacts; `setScope(_:for:)` narrows custom-agent nested execution. Stage returns `{draftID,manifest,fingerprint,validation,next}`; run returns `{run,artifacts}`.

## Review fixes — 2026-09-15

All Task 2 findings addressed:

- Session ownership remains persisted separately from the current artifact scope. List/read/run use the current effective references; narrowing from A to B blocks A even when historically owned. Explicit attachment and results produced within the current scope can extend it. Scope generations prevent an older suspended call from extending a newer narrowed scope.
- Shared `GizmoPlatform.appInstanceID(sessionID:gizmoID:instanceID:)` resolves default and explicit app instances for state RPC and runs, including stateful owned drafts. It escapes separators to avoid collisions and yields `home:<gizmoID>:default` for ordinary IDs. Stateless runs do not create state.
- State requests and initiating revisions register synchronously before any suspension. Both executor state and final compare-and-swap use that snapshot. State setup and workspace creation failures persist failed runs.
- Python timeout clamps as Double before safe Int conversion and before launching a process. State revision RPC uses `Int(exactly:)` to reject the rounded `Double(Int.max)` boundary.
- Python checks fresh log sizes while running, checks the final file length after exit and reads at most 1 MiB + 1 byte. The new regression caught Foundation URL resource-size caching; monitoring now reads filesystem attributes and final reading uses the file handle.
- Adopted generated `[String]` acquisition providers. Each fallback attempt receives a one-provider port and authorizes `input.<provider>` first. Only `missingInput` falls through; cancellation propagates. Supplied values skip all acquisition. Legacy adapters/catalog validation use arrays.

### Focused verification

1. `swift test --filter 'GizmoPlatformReviewTests|GizmoPlatformTests|GizmoPlatformIntegrationTests|GizmoExecutorTests'`
   - **19 tests passed, 0 failures**. Log: `.build/platform-review-tests.log`.
   - New regressions cover A→B scope narrowing, late completion, explicit reattachment/current outputs, default/explicit cross-gizmo instances, owned draft state, controlled A/B acquisition ordering, persisted state/workspace failures, acquisition fallback/skip/cancel, numeric boundaries and completed log size.
   - Real uv/Python execution also uses `timeoutSeconds: 1e100`; typed JSON, environment filtering, durable outputs and on-device OCR still pass.
2. Added and ran `swift test --filter 'GizmoPlatformReviewTests/testFastExitingProcessCannotReturnOversizedLogs'` separately.
   - **1 test passed, 0 failures**. Log: `.build/platform-fast-log-test.log`.
   - A real, immediately exiting local process emits 1 MiB + 1 byte and is rejected with the log-limit error; its run persists as failed.

No AgentCore, generated protocol, TypeScript or new UI files changed by this fix work. Parent owns the scoped re-review and app integration.

## Scoped re-review fix — draft app state isolation

The shared app-instance resolver now accepts `draftID: String? = nil`. Installed IDs remain unchanged; preview IDs append escaped `draft` and draft-ID components, giving each staged draft a disjoint state namespace even when an explicit instance name is supplied. Host preview runs pass the draft ID. Home preview UI can use the same resolver.

Focused command: `swift test --filter 'GizmoPlatformReviewTests/testDraftPreviewsNeverReadOrChangeInstalledAppState|GizmoPlatformReviewTests/testDefaultExplicitAndDraftAppInstancesUseSameResolver'`.

Result: **2 tests passed, 0 failures**. Log: `.build/platform-preview-state-tests.log`. Regression covers an installed app with saved data, same-state-version and increased-state-version draft previews, default and explicit instances, preview state writes preserving installed values/revisions/request maps, a new draft leaving no installed state cache/file, and escaped namespace collision boundaries. `git diff --check` passed for the changed source/tests.
