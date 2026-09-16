# Unified Gizmo Library Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make every gizmo use one package lifecycle and one transactional workspace configuration that Home Agent can inspect, edit, place, pin, delete, and restore.

**Architecture:** `GizmoLibraryService` becomes the only mutation boundary over package revisions and mutable placement state. `GizmoWorkspaceStore` persists a versioned JSON document and initially adapts existing Ring, Dock, shortcut, and override stores. AgentCore exposes typed lifecycle/workspace tools gated by `library.manage`; UI uses the same service before legacy stores and editors are removed.

**Tech Stack:** Swift 5, SwiftUI, Codable JSON, existing GizmoManifestV2 and GizmoPackageStore, Swift Testing, TypeScript tool definitions.

**Spec:** `docs/superpowers/specs/2026-09-16-unified-gizmo-library-design.md`

## Global Constraints

- `GizmoManifestV2` remains immutable, revisioned, and fingerprinted.
- Placement changes never create package revisions.
- Workspace writes are expected-revision, validated, atomic replacements.
- Home alone receives `library.manage` by default.
- Bundled delete disables; user delete removes the active pointer and retains revisions.
- Ring and Edges remain visible editors; `Your Gizmos` is removed only after parity.

---

### Task 1: Workspace document and store

**Files:**
- Create: `Sources/Gizmate/Platform/GizmoWorkspace.swift`
- Create: `Sources/Gizmate/Platform/GizmoWorkspaceStore.swift`
- Create: `Tests/GizmateTests/GizmoWorkspaceStoreTests.swift`

**Interfaces:**
- Produces: `GizmoWorkspaceV1`, typed ring/edge/shortcut/override fields, `revision`.
- Produces: `snapshot()` and `apply(expectedRevision:operations:)` with atomic persistence.

- [ ] **Step 1: Write failing round-trip, stale-revision, invalid-layout, and atomic-write tests**
- [ ] **Step 2: Run red tests**

Run: `swift test --filter GizmoWorkspaceStoreTests`
Expected: compile failure because the store does not exist.

- [ ] **Step 3: Implement the smallest validated Codable store**

Use `GizmoDisk.write` temporary replacement, reject duplicate placements and invalid dismissal, and publish only after persistence succeeds.

- [ ] **Step 4: Run green tests and commit**

Run: `swift test --filter GizmoWorkspaceStoreTests`
Expected: all selected tests pass.

```bash
git add Sources/Gizmate/Platform/GizmoWorkspace* Tests/GizmateTests/GizmoWorkspaceStoreTests.swift
git commit -m "feat(gizmate): add versioned gizmo workspace"
```

### Task 2: Library mutation service

**Files:**
- Create: `Sources/Gizmate/Platform/GizmoLibraryService.swift`
- Modify: `Sources/Gizmate/Platform/GizmoPackageStore.swift`
- Create: `Tests/GizmateTests/GizmoLibraryServiceTests.swift`

**Interfaces:**
- Consumes: `GizmoPackageStore`, `GizmoWorkspaceStore`.
- Produces: `snapshot`, `activate`, `delete`, `restore`, `applyWorkspace`, and `open`.

- [ ] **Step 1: Write failing lifecycle and rollback tests**

Cover preview-required activation, expected active revision, bundled disable/restore, user delete/restore, placement cleanup, retained revisions, and rollback when workspace persistence fails.

- [ ] **Step 2: Run red tests**

Run: `swift test --filter GizmoLibraryServiceTests`
Expected: compile failure because the service does not exist.

- [ ] **Step 3: Implement coordinated mutations**

Preserve immutable provenance, fingerprint checks, and recovery metadata. Do not publish package or workspace changes until the full mutation succeeds.

- [ ] **Step 4: Run green tests and commit**

Run: `swift test --filter 'GizmoLibraryServiceTests|GizmoWorkspaceStoreTests'`
Expected: all selected tests pass.

```bash
git add Sources/Gizmate/Platform/GizmoLibraryService.swift Sources/Gizmate/Platform/GizmoPackageStore.swift Tests/GizmateTests
git commit -m "feat(gizmate): centralize gizmo library mutations"
```

### Task 3: AgentCore management tools

**Files:**
- Modify: `Sources/Gizmate/Platform/GizmoHostTools.swift`
- Modify: `ToolAgent/src/core-agent.ts`
- Modify: `ToolAgent/test/core-agent.test.ts`
- Create: `Tests/GizmateTests/GizmoHostToolsManagementTests.swift`

**Interfaces:**
- Consumes: `GizmoLibraryService` and Home permission policy.
- Produces: `gizmos.activate/delete/restore/open`, `workspace.inspect/apply`.

- [ ] **Step 1: Write failing host and schema tests for every new tool**
- [ ] **Step 2: Run red Swift and Node tests**

Run: `swift test --filter GizmoHostToolsManagementTests`
Run: `cd ToolAgent && pnpm test`
Expected: missing-tool failures.

- [ ] **Step 3: Implement typed host handlers and model-visible schemas**

Require `expectedActiveRevision` or `expectedRevision`, exact draft fingerprint, and `library.manage`. Return current snapshots on conflicts.

- [ ] **Step 4: Run green checks and commit**

Run: `swift test --filter 'GizmoHostToolsManagementTests|AgentCorePermissionPolicyTests'`
Run: `cd ToolAgent && pnpm test && pnpm typecheck`
Expected: all selected checks pass.

```bash
git add Sources/Gizmate/Platform/GizmoHostTools.swift ToolAgent Tests/GizmateTests
git commit -m "feat(gizmate): let home manage the gizmo library"
```

### Task 4: Route Ring, Edges, shortcuts, and package UI through the service

**Files:**
- Modify: `Sources/Gizmate/Ring/RingLayout.swift`
- Modify: `Sources/Gizmate/Dock/DockStore.swift`
- Modify: `Sources/Gizmate/App/Shortcuts/ToolShortcutStore.swift`
- Modify: `Sources/Gizmate/MainWindow/RingSlotPicker.swift`
- Modify: `Sources/Gizmate/MainWindow/Sections/EdgesSection.swift`
- Modify: `Sources/Gizmate/App/GizmateApp+GizmoPlatform.swift`
- Test: `Tests/GizmateTests/RingFolderTests.swift`
- Test: `Tests/GizmateTests/DockStoreTests.swift`
- Test: `Tests/GizmateTests/ToolShortcutStoreTests.swift`

**Interfaces:**
- Consumes: `GizmoLibraryService.applyWorkspace`.
- Produces: one validation path for manual UI and agent mutations.

- [ ] **Step 1: Write failing parity tests for Ring, Edge, pin, reorder, shortcut collisions, and Top resident**
- [ ] **Step 2: Run red tests**

Run: `swift test --filter 'RingFolderTests|DockStoreTests|ToolShortcutStoreTests'`
Expected: new service-parity assertions fail.

- [ ] **Step 3: Replace direct writes with service calls and keep stores as observable adapters**
- [ ] **Step 4: Run green tests and commit**

Run: `swift test --filter 'RingFolderTests|DockStoreTests|ToolShortcutStoreTests|GizmoLibraryServiceTests'`
Expected: all selected tests pass.

```bash
git add Sources/Gizmate/Ring Sources/Gizmate/Dock Sources/Gizmate/App Sources/Gizmate/MainWindow Tests/GizmateTests
git commit -m "refactor(gizmate): share workspace mutations"
```

### Task 5: Legacy package migration and unified inspector

**Files:**
- Create: `Sources/Gizmate/Platform/GizmoLibraryMigration.swift`
- Create: `Sources/Gizmate/MainWindow/GizmoInspector.swift`
- Modify: `Sources/Gizmate/MainWindow/Sections/HomeSection.swift`
- Modify: `Sources/Gizmate/MainWindow/BuiltInEditor.swift`
- Modify: `Sources/Gizmate/MainWindow/ToolEditor.swift`
- Create: `Tests/GizmateTests/GizmoLibraryMigrationTests.swift`

**Interfaces:**
- Consumes: legacy tools, built-in overrides, current placements, and `GizmoLibraryService`.
- Produces: idempotent V2 migration with stable IDs and a universal read-only inspector.

- [ ] **Step 1: Write failing migration tests for prompt, Python, agent, app, and bundled tools**
- [ ] **Step 2: Run red tests**

Run: `swift test --filter GizmoLibraryMigrationTests`
Expected: compile failure because migration does not exist.

- [ ] **Step 3: Implement versioned migration and inspector**

Migrate only kinds with equivalent V2 contracts; retain adapters for native/session tools until parity exists. Record the migration marker only after package and workspace verification.

- [ ] **Step 4: Run green tests and commit**

Run: `swift test --filter 'GizmoLibraryMigrationTests|GizmoProtocolTests'`
Expected: all selected tests pass.

```bash
git add Sources/Gizmate/Platform/GizmoLibraryMigration.swift Sources/Gizmate/MainWindow Tests/GizmateTests
git commit -m "feat(gizmate): migrate tools into the unified library"
```

### Task 6: Remove Your Gizmos and validate full lifecycle

**Files:**
- Modify: `Sources/Gizmate/MainWindow/Sections/HomeSection.swift`
- Modify: `Sources/Gizmate/MainWindow/Core/GizmateSettingsBridge.swift`
- Modify: `Tests/GizmateTests/HomeChatPaneTests.swift`

**Interfaces:**
- Consumes: complete library management tools and visual Ring/Edge adapters.
- Produces: Home without the rail, with `@` completion retained.

- [ ] **Step 1: Write failing test that Home has no rail/toggle and still exposes enabled gizmos to mentions**
- [ ] **Step 2: Run red test**

Run: `swift test --filter HomeChatPaneTests`
Expected: rail assertions fail.

- [ ] **Step 3: Remove rail state and rendering**
- [ ] **Step 4: Run full automated checks**

Run: `cd ToolAgent && pnpm test && pnpm typecheck`
Run: `swift test`
Expected: zero failures.

- [ ] **Step 5: Build and run packaged acceptance**

Run: `Scripts/prepare-tool-agent-runtime.sh`
Run: `UNIVERSAL=0 Scripts/build-app-bundle.sh`

In `dist/Gizmate.app`, create prompt/Python/agent/app gizmos; edit and activate each; place, reorder, pin, delete, restore, restart, and confirm persistence. Switch Home/Ring/Edges during an active run and verify it continues.

- [ ] **Step 6: Commit**

```bash
git add Sources/Gizmate/MainWindow Tests/GizmateTests/HomeChatPaneTests.swift
git commit -m "feat(gizmate): finish unified library home"
```
