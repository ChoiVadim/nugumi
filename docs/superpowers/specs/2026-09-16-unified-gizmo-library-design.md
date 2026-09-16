# Unified Gizmo Library

**Date:** 2026-09-16  
**Status:** Approved direction  
**Scope:** One definition contract and one workspace configuration contract for every Gizmate tool, with full Home Agent management and no `Your Gizmos` rail.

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

The Home Agent may execute a destructive mutation when the user's current request explicitly asks for it. If intent is ambiguous, it uses the existing option-only question contract. Validation failures are returned as tool errors and no partial mutation remains.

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

Agent clarification remains option-only. There is no free-text `ask_user` input. A direct request such as "delete X" is sufficient authorization for the requested deletion. A request such as "clean up my tools" requires choices before destructive changes.

## 7. Migration

Migration is versioned and idempotent.

### Phase 1: Facade over current stores

1. Add `GizmoLibraryService` and typed snapshots.
2. Route current Ring, Dock, shortcut, package, and override mutations through the service.
3. Add AgentCore activate/delete/restore/open/workspace tools.
4. Keep existing persistence temporarily behind adapters.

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

## 10. Completion Criteria

The migration is complete when:

- all active gizmos resolve through `GizmoManifestV2` packages;
- one workspace document owns Ring, Edges, pin, shortcuts, overrides, and disabled bundled gizmos;
- Home Agent can perform the complete definition and placement lifecycle;
- UI and AgentCore use the same library service;
- saved agents lack management access by default;
- legacy editors, adapters, and persistence are removed;
- the `Your Gizmos` rail is removed;
- the packaged-app acceptance flow passes after restart.
