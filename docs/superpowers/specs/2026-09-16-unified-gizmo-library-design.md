# Unified Gizmo Library

**Date:** 2026-09-16  
**Status:** Proposed for review
**Scope:** One definition contract and one workspace configuration contract for every Gizmate tool, plus Codex-style per-conversation controls for the Home Agent and no `Your Gizmos` rail.

## 1. Problem

Gizmate currently executes tools through a shared V2 protocol, but management is split across several older systems:

- installed V2 packages use immutable manifests and package files;
- legacy user tools use `Tools/<uuid>/tool.json` and optional `main.py`;
- bundled actions use `RingActionID` plus `BuiltInOverridesStore`;
- Ring layout, Edge layout and dismissal, shortcuts, and built-in overrides use separate persistence;
- Home renders V2 packages, legacy tools, and built-ins through different rows and editors;
- AgentCore can list, inspect, stage, and run gizmos but cannot activate, edit, delete, restore, place, pin, reorder, or assign shortcuts.

The visible consequence is that tools in `Your Gizmos` have different settings and behavior despite sharing the execution protocol. The product consequence is that the main conversational agent cannot manage the user's complete tool library.

## 2. Product Decisions

1. Remove the `Your Gizmos` rail from Home after the management tools are available.
2. Keep Ring and Edges as direct visual controls and as a way to inspect the agent's changes.
3. Use one immutable `GizmoManifestV2` package format for bundled and user-created prompt, Python, agent, app, and native-capability gizmos.
4. Store mutable user configuration in a separate versioned workspace document.
5. Give the Home Agent full library management access through validated host tools.
6. Saved agent gizmos do not receive library management access unless their manifest explicitly declares `library.manage` and the user approves that capability.
7. A bundled gizmo is "deleted" by disabling it and removing its placements. It can be restored. A user-created gizmo loses its active package pointer but retains immutable revisions for recovery.
8. Runtime state, artifacts, run history, permissions, approvals, and credentials remain outside both the manifest and workspace layout document.
9. Home chat has its own persisted model, reasoning, permission, confirmation, and usage state. Changing a Home chat setting never changes the model used by ordinary gizmo runs.
10. Settings > Models remains the source of execution defaults for tools: Fast for short prompt work, Standard for legacy Ask/screen flows while they remain, and Deep for building and agent gizmos.
11. Home commands are host-owned actions. A recognized slash command is never sent to the model, and an unknown slash command produces a local error.

"One format" means one lifecycle and one management contract. It does not mean showing irrelevant fields: a Python gizmo still has network and timeout configuration, while a prompt gizmo has instructions and a stateful app has views and state.

## 3. Data Model

### 3.1 Package definition

`GizmoManifestV2` remains the canonical definition of what a gizmo does:

- stable ID, active revision, name, summary, icon, and provenance;
- tool or app experience;
- named operations;
- typed inputs and outputs;
- prompt, Python, agent, or native execution;
- views and component bindings;
- lifecycle, state schema, and capabilities;
- package-relative source files.

Package revisions remain immutable and fingerprinted. Editing produces a draft, preview attestation, and a new revision. The host preserves provenance; an agent cannot convert a bundled gizmo into a user gizmo or forge bundled origin.

### 3.2 Workspace configuration

Add one application-owned file under the Gizmo platform root:

`Workspace/GizmoWorkspaceV1.json`

```json
{
  "schemaVersion": 1,
  "revision": 12,
  "ring": {
    "slots": [],
    "folders": []
  },
  "edges": {
    "top": [],
    "left": [],
    "right": [],
    "dismissalByGizmo": {
      "builtin.ask": "pinned"
    }
  },
  "shortcuts": {},
  "overrides": {},
  "disabledBundledGizmos": []
}
```

The document owns:

- complete Ring slots and folders;
- Edge membership and order;
- `pinned` or `autoHide` dismissal per Edge item;
- global shortcut bindings;
- supported user overrides such as name, icon, and instruction override;
- disabled bundled gizmo IDs.

Ring is stored as a complete structure because folder identity, empty slots, path depth, and ordering are shared layout state rather than independent per-gizmo properties.

Every update supplies `expectedRevision`. A stale update fails without changing the file. Writes use an atomic temporary-file replacement. The service publishes one change after the entire mutation succeeds.

### 3.3 Data that remains separate

- app instance state stays in the versioned state store;
- artifacts and run history remain immutable run data;
- credentials remain in their existing protected storage;
- capability permissions and approval hashes remain host-owned security data;
- conversation history remains owned by AgentCore sessions.

### 3.4 Home chat configuration

Add a separate conversation-owned value:

```swift
struct AgentCoreChatConfiguration: Codable, Equatable {
    var modelID: String
    var reasoningEffort: AgentReasoningEffort
    var permissionMode: AgentPermissionMode
    var confirmBigActions: Bool
}
```

It is stored with the AgentCore conversation snapshot, not in `GizmoManifestV2`, `GizmoWorkspaceV1.json`, or Settings > Models.

A Home conversation created after migration is seeded once from the current Standard model and thinking defaults, with `workWithCare` and `confirmBigActions = true`. After that, its values are independent. New Chat clears the transcript and runtime session while retaining the user's last Home chat controls.

The model catalog exposed to Home uses one descriptor:

```swift
struct AgentChatModelDescriptor {
    var id: String
    var name: String
    var provider: String
    var supportsImages: Bool
    var reasoningEfforts: [AgentReasoningEffort]
    var defaultReasoningEffort: AgentReasoningEffort
    var availability: ModelAvailability
}
```

Reasoning choices come from actual model capability metadata. The initial implementation supports the levels the runtime truthfully advertises; it must not show an effort that the selected model will silently ignore. When a model changes, retain the current effort if supported, otherwise choose the model default, then Medium, then its first supported effort, then Off.

Home may show non-vision models. Sending image attachments with one is blocked locally with a direct path to choose a vision-capable model.

### 3.5 Home usage

Add an `AgentCoreUsage` snapshot separate from the existing `UsageStatsStore` run analytics:

- current context tokens, context window, and percentage;
- session input, output, cache-read, and cache-write tokens where reported;
- estimated session cost only where the runtime supplies trustworthy pricing;
- provider quota windows with percent used and reset time for isolated Codex and Claude accounts;
- explicit `unavailable` states instead of displaying missing data as zero.

The sidecar publishes usage after each completed turn and compaction and answers an explicit usage request. Provider quota polling uses the existing Gizmate credential brokers and never reads unrelated global CLI credentials.

Moving a tool, pinning an Edge, or changing a shortcut must never create a package revision or invalidate execution approval.

## 4. Gizmo Library Service

Introduce a `@MainActor` `GizmoLibraryService` as the only mutation boundary used by AgentCore, Home, Ring, Edges, and migration code.

```swift
final class GizmoLibraryService {
    func snapshot(id: String?) throws -> GizmoLibrarySnapshot
    func stageUpdate(_ request: GizmoStageRequest) throws -> GizmoDraftSnapshot
    func activate(_ request: GizmoActivateRequest) throws -> GizmoLibrarySnapshot
    func delete(_ request: GizmoDeleteRequest) throws -> GizmoLibrarySnapshot
    func restore(_ request: GizmoRestoreRequest) throws -> GizmoLibrarySnapshot
    func applyWorkspace(_ request: GizmoWorkspaceMutation) throws -> GizmoWorkspaceSnapshot
    func open(_ request: GizmoOpenRequest) throws
}
```

The service resolves public `gizmoID` values to package and placement identities. The model never constructs legacy UUID aliases or writes `UserDefaults` directly.

### 4.1 Atomic deletion

Deleting a user-created gizmo performs one coordinated mutation:

1. verify the expected active revision;
2. remove the active package pointer while preserving revisions;
3. remove every Ring reference;
4. remove Edge membership and dismissal state;
5. clear shortcut bindings;
6. revoke code and capability approvals tied to the active revision;
7. remove stale session grants that would allow new runs;
8. save the workspace document;
9. publish one catalog/layout change.

Deleting a bundled gizmo adds its ID to `disabledBundledGizmos`, removes placements and shortcuts, and leaves its shipped package available to Restore. Existing run history and artifacts remain readable.

If any validation or persistence step fails, the service restores the previous package pointer and workspace snapshot before publishing changes.

### 4.2 Placement validation

Workspace mutations validate:

- the gizmo exists and is enabled;
- Ring path, capacity, folder depth, and slot indexes;
- one value per Ring slot;
- at most one Edge per gizmo;
- Edge eligibility from manifest experience and views;
- Top Edge's single-resident rule;
- Edge order contains no duplicates;
- dismissal is valid only for a placed Edge item;
- shortcut syntax and collision rules;
- built-in aliases resolve through the host rather than model-generated storage IDs.

UI drag-and-drop and AgentCore use the same methods and therefore enforce the same rules.

## 5. AgentCore API

### 5.1 Definition lifecycle

- `gizmos.list`: return every enabled gizmo with active revision, provenance, editability, deletability, placement summary, and capabilities.
- `gizmos.inspect`: return exact manifest, editable package files, active revision, configuration, placement, and recovery metadata.
- `gizmos.stage`: stage a complete replacement manifest and file map. For an edit, the host copies immutable provenance from the installed package.
- `gizmos.activate`: activate a staged draft only when its fingerprint matches, its preview succeeded, and `expectedActiveRevision` still matches.
- `gizmos.delete`: delete or disable a gizmo using `expectedActiveRevision`.
- `gizmos.restore`: restore a bundled gizmo or a retained user revision.
- `gizmos.open`: open the gizmo's app or normal run surface in Gizmate.

The edit sequence is:

```text
inspect
→ stage complete replacement
→ preview through gizmos.run
→ activate exact fingerprint and expected revision
```

### 5.2 Workspace management

- `workspace.inspect`: return the workspace revision plus Ring, folders, Edges, pin state, shortcuts, overrides, and disabled bundled gizmos.
- `workspace.apply`: apply an ordered list of typed operations against `expectedRevision`.

Supported operations:

- assign, move, clear, or remove a Ring slot;
- create, rename, reorder, or delete a Ring folder;
- dock, undock, or reorder an Edge item;
- set `pinned` or `autoHide`;
- assign or clear a shortcut;
- update or clear supported user overrides;
- enable or disable a bundled gizmo.

The API accepts typed operations rather than an arbitrary replacement file so validation and side effects cannot be bypassed.

### 5.3 Authorization

The Home Agent session receives `library.manage`. Ordinary saved agents retain list, inspect, run, artifact, and state access.

A saved agent may receive `library.manage` only when:

1. its manifest declares the capability;
2. the user approves the exact revision;
3. the current invocation scope includes it.

When `Confirm big actions` is off, an explicit request for a named destructive mutation is sufficient authorization. When it is on, the Home Agent asks one option-only confirmation immediately before the mutation. Ambiguous requests always require choices. Validation failures are returned as tool errors and no partial mutation remains.

### 5.4 Home session tuning

Add a `tune` transport request that applies an `AgentCoreChatConfiguration` to the running conversation.

- Thinking changes apply before the next model call and update a compatible live session immediately.
- Model changes are allowed between turns and preserve the visible transcript and model context. Switching runtime families may restart the sidecar, but it reopens the same persisted conversation. A switch failure leaves the prior model active and surfaces a recoverable error.
- Changing model or permissions during an active turn cancels that turn explicitly before applying the new configuration.
- Permission changes clear temporary path grants and invalidate pending approvals. The host compares the current policy again after every approval response so an answer to an old prompt cannot authorize work under a newer policy.

The Home permission policy is enforced at the host-tool boundary and remains separate from package capability approval and macOS consent:

| Mode | Behavior |
|---|---|
| Just read | Catalog, inspect, artifact, state, and other read operations only. Blocks runs and mutations. |
| Work with care | Default. Allows reversible library and workspace edits; asks for arbitrary execution, external effects, unsafe paths, activation/replacement, and destructive changes. |
| Work anywhere | Allows routine host mutations without per-action approval. Package capability checks and macOS consent still apply. |

`Confirm big actions` independently requires confirmation for deleting or disabling gizmos, destructive workspace resets, external send/publish/submit/purchase actions, and other operations marked irreversible by typed risk metadata.

Permission decisions use operation metadata (`read`, `reversibleWrite`, `execute`, `external`, `destructive`) rather than command-name string matching. The upcoming `GizmoLibraryService` and existing host tools pass that metadata into one policy evaluator immediately before execution.

### 5.5 Home commands

Add a typed local command registry shared by completion and dispatch:

- `/clear` — start a new conversation after stopping the current turn;
- `/compact` — compact the current model context while preserving the visible transcript;
- `/model` — open the model control;
- `/thinking` — open the reasoning control;
- `/permissions` — open the permission control;
- `/usage` — open the usage control.

Commands appear when `/` is the first character in the composer. Keyboard selection can either execute an immediate command or insert one that takes arguments. `/split` is not ported because it is specific to Leviosa's multi-agent team workflow. Unknown slash commands stay local and never become prompts.

## 6. User Interface

### 6.1 Home

Remove:

- the `Your Gizmos` rail;
- the rail show/hide toggle;
- separate V2, legacy, and built-in row behavior;
- rail-specific `Nowhere` counts and context menus.

Keep:

- the main conversation;
- New Chat;
- attachments and `@gizmo` completion;
- result and activity presentation.

Add a compact control strip inside the Home composer footer:

- Permissions and `Confirm big actions`;
- Usage;
- Model;
- Thinking.

Only one control popover is open at a time. Model rows show provider, availability, and image capability. Thinking lists only efforts supported by the selected model. Usage shows context first, then the selected provider's limits. The controls remain visible while the agent works; changing model or permissions during a run uses the explicit cancel-and-apply behavior above.

The existing paperclip and send/stop disc remain in the composer. The control strip must collapse labels before it pushes either action out of reach in a narrow window.

Users manage the library conversationally: "delete Reading Inbox", "put Explain in Ring slot 3", "pin Ask on the right Edge", or "change this script to produce files".

### 6.2 Ring and Edges

Ring and Edges remain visible editors backed by `GizmoLibraryService`. They provide immediate spatial feedback and manual correction without introducing a second settings model.

Selecting an active item shows one universal read-only inspector containing:

- identity and provenance;
- active revision;
- placement and shortcut;
- capabilities and permissions;
- recent run status;
- recovery availability for its retained revisions.

Restore actions for disabled or deleted gizmos are presented in the Home conversation because those gizmos no longer occupy a Ring or Edge position.

Behavior editing continues in the Home conversation. Type-specific details are rendered from the manifest rather than separate Swift editors.

### 6.3 Questions and destructive actions

Agent clarification remains option-only. There is no free-text `ask_user` input. A direct request such as "delete X" proceeds without a second prompt only when `Confirm big actions` is off. A request such as "clean up my tools" always requires choices before destructive changes.

## 7. Migration

Migration is versioned and idempotent.

### Phase 1: Facade over current stores

1. Add `GizmoLibraryService` and typed snapshots.
2. Route current Ring, Dock, shortcut, package, and override mutations through the service.
3. Add AgentCore activate/delete/restore/open/workspace tools.
4. Keep existing persistence temporarily behind adapters.
5. Add conversation-owned chat configuration, local commands, usage transport, and the permission policy wrapper.

This delivers agent control without making a large storage migration the first dependency.

### Phase 2: Workspace JSON

1. Read existing Ring layout, folders, Dock layout, dismissals, shortcuts, and overrides.
2. Normalize stable placement IDs.
3. Write `GizmoWorkspaceV1.json` atomically.
4. Record a migration marker only after verification succeeds.
5. Preserve a backup of imported values for rollback.
6. Switch old store types into adapters over `GizmoWorkspaceStore`.
7. Stop dual writing after one successful load/save cycle.

### Phase 3: Package migration

1. Convert legacy user tools to real V2 package revisions.
2. Convert simple prompt and native built-ins first.
3. Convert session-oriented Ask, Live, Dictation, Summarize, and Folder Hub after equivalent native capability contracts exist.
4. Preserve stable IDs so Ring, Edge, shortcut, run history, and mentions survive.
5. Remove `GizmoLegacyAdapter`, `ToolEditorPanel`, `BuiltInEditorPanel`, and legacy persistence after parity tests pass.

### Phase 4: Home simplification

1. Verify the Home Agent can list, inspect, edit, activate, delete, restore, place, pin, and assign shortcuts.
2. Remove the `Your Gizmos` rail and toggle.
3. Verify all library management remains possible through conversation and Ring/Edges.
4. Verify model, thinking, permissions, confirmation, commands, and usage remain available without opening Settings.
5. Update Settings > Models copy so it clearly describes tool execution defaults rather than Home chat state.

## 8. Error and Recovery Behavior

- stale package or workspace revisions return a conflict and the latest snapshot;
- invalid layouts return a specific validation error without mutation;
- preview failure prevents activation and leaves the active revision unchanged;
- activation failure preserves the staged draft;
- deletion failure restores package and workspace pointers;
- a missing migrated ID is retained in migration diagnostics and omitted from live placement;
- malformed workspace JSON falls back to the last valid backup and reports a visible recovery error;
- disabled bundled gizmos are absent from normal catalog results but visible to Restore queries;
- retained package revisions and artifacts are never presented as active after deletion.
- an unavailable Home model leaves the previous working model selected and explains how to reconnect it;
- unsupported reasoning falls back deterministically and reports the applied value;
- a permission change invalidates outstanding approvals and temporary grants;
- missing context, token, price, or quota data is displayed as unavailable, never as zero;
- unknown slash commands are handled locally.

## 9. Verification

### Contract and storage tests

- every bundled and user-created gizmo appears through one library snapshot;
- prompt, Python, agent, app, and native manifests round-trip;
- workspace JSON round-trips Ring folders, empty slots, Edge order, dismissal, shortcuts, overrides, and disabled bundled gizmos;
- stale revisions and invalid operations leave bytes and in-memory state unchanged;
- migration is idempotent and preserves stable IDs.

### Mutation tests

- edit → stage → preview → activate updates exactly one active revision;
- user delete removes all placements, shortcuts, approvals, and grants while preserving recovery data;
- bundled delete disables and Restore re-enables it;
- Ring assign/move/remove matches manual Ring behavior;
- Edge dock/reorder/undock and pin/auto-hide match manual Edges behavior;
- shortcut collision rules match the existing recorder;
- Top Edge rejects a second resident through both UI and AgentCore.

### Authorization tests

- Home Agent can call every management operation;
- ordinary saved agents cannot mutate the library;
- an approved `library.manage` agent can mutate only inside its invocation scope;
- ambiguous destructive requests produce option-only questions.
- every host operation is covered by the permission-mode and risk-metadata matrix;
- package capability approval and macOS consent still run in Work anywhere mode;
- changing permissions while approval is pending cannot execute the old action.

### Home chat control tests

- existing conversations migrate their model from the stored snapshot and seed missing controls from Standard once;
- a new conversation retains the last Home controls but does not mutate Settings > Models;
- same-runtime and cross-runtime model changes preserve transcript and usable context;
- model-switch failure retains the prior model;
- effort choices and fallback match model capabilities;
- image attachments are rejected locally for non-vision models;
- `/clear`, `/compact`, `/model`, `/thinking`, `/permissions`, and `/usage` share one registry and never reach the model;
- unknown slash commands stay local;
- usage refreshes after turns and compaction and distinguishes unavailable values from zero.

### Live acceptance

Using the packaged app:

1. Ask Home to create one prompt gizmo, one Python gizmo, one agent, and one app.
2. Ask Home to edit each and activate the tested revision.
3. Ask Home to place items in a root Ring slot, sub-ring, Left Edge, Right Edge, and Top Edge.
4. Ask Home to pin and unpin an Edge item and reorder two items.
5. Switch Chat → Ring → Edges → Chat during the operation and verify the agent continues.
6. Ask Home to delete a user gizmo and a bundled gizmo, then restore both.
7. Restart Gizmate and verify definitions, placements, pin state, shortcuts, disabled state, and artifacts.
8. Confirm Home contains no `Your Gizmos` rail and `@` completion still exposes enabled tools.
9. Switch Home between two available models and multiple supported thinking levels without losing the transcript.
10. Run the same safe mutation under Just read, Work with care, and Work anywhere; verify the policy result and keep package/macOS capability gates active.
11. Turn on Confirm big actions and verify delete requires a choice, then turn it off and verify an explicit delete request proceeds.
12. Exercise every slash command and confirm no command text appears in model history.
13. Open Usage before and after a turn and compaction; verify context changes and provider quotas show their real availability/reset state.
14. Restart Gizmate and verify Home controls persist independently from Fast/Standard/Deep tool defaults.

## 10. Completion Criteria

The migration is complete when:

- all active gizmos resolve through `GizmoManifestV2` packages;
- one workspace document owns Ring, Edges, pin, shortcuts, overrides, and disabled bundled gizmos;
- Home Agent can perform the complete definition and placement lifecycle;
- UI and AgentCore use the same library service;
- saved agents lack management access by default;
- legacy editors, adapters, and persistence are removed;
- the `Your Gizmos` rail is removed;
- Home chat owns independent model, reasoning, permission, confirmation, command, and usage controls;
- Settings > Models controls tool execution defaults and does not silently change an existing Home conversation;
- Home permissions are enforced at execution time and cannot bypass package capability or macOS consent;
- the packaged-app acceptance flow passes after restart.
