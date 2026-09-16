# Home Agent Session Controls Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give Gizmate Home chat independent model, reasoning, permission, command, and usage controls without changing gizmo execution defaults in Settings > Models.

**Architecture:** `AgentCoreConversation` owns and persists `AgentCoreChatConfiguration` and `AgentCoreUsage`. The Node sidecar accepts tune, usage, and compact frames; Swift enforces a typed permission policy before dispatching host tools. A compact SwiftUI bar reads the same model catalog as Settings but stores choices only in the conversation snapshot.

**Tech Stack:** Swift 5, SwiftUI, Foundation Process/JSONL, TypeScript, pi-coding-agent 0.82.1, Swift Testing, Node test runner.

**Spec:** `docs/superpowers/specs/2026-09-16-unified-gizmo-library-design.md`

## Global Constraints

- Settings > Models continues to own Fast/Standard/Deep gizmo execution defaults.
- Home settings are persisted conversation state and do not write those defaults.
- Questions remain option-only with two to four choices.
- Permission enforcement happens at host execution time and does not bypass package capability or macOS consent.
- Unknown slash commands never reach the model.
- Missing usage data is unavailable, never zero.

---

### Task 1: Conversation configuration and command registry

**Files:**
- Create: `Sources/Gizmate/AgentCore/AgentCoreChatConfiguration.swift`
- Create: `Sources/Gizmate/AgentCore/AgentCoreCommand.swift`
- Modify: `Sources/Gizmate/AgentCore/AgentCoreService.swift`
- Test: `Tests/GizmateTests/AgentCoreConversationTests.swift`

**Interfaces:**
- Produces: `AgentCoreChatConfiguration`, `AgentReasoningEffort`, `AgentPermissionMode`, `AgentCoreCommandRegistry`.
- Produces: `AgentCoreConversation.configuration`, `updateConfiguration(_:)`, and snapshot migration from `modelID`.

- [ ] **Step 1: Write failing configuration migration and command dispatch tests**

```swift
@Test func snapshotSeedsMissingChatControlsWithoutChangingModel() async throws {
    let conversation = try fixture(snapshotModelID: "codex/test")
    #expect(conversation.configuration.modelID == "codex/test")
    #expect(conversation.configuration.permissionMode == .workWithCare)
    #expect(conversation.configuration.confirmBigActions)
}

@Test func unknownSlashCommandStaysLocal() {
    #expect(AgentCoreCommandRegistry.resolve("/wat") == .unknown("/wat"))
}
```

- [ ] **Step 2: Run red tests**

Run: `swift test --filter AgentCoreConversationTests`
Expected: compile failure because the configuration and command APIs do not exist.

- [ ] **Step 3: Implement configuration, migration, persistence, and command registry**

```swift
struct AgentCoreChatConfiguration: Codable, Equatable {
    var modelID: String
    var reasoningEffort: AgentReasoningEffort
    var permissionMode: AgentPermissionMode
    var confirmBigActions: Bool
}

enum AgentCoreCommand: Equatable {
    case clear, compact, openModel, openThinking, openPermissions, openUsage
    case unknown(String)
}
```

Keep the legacy snapshot `modelID` decode path, encode only `configuration`, and retain configuration across `clear()`.

- [ ] **Step 4: Run green tests**

Run: `swift test --filter AgentCoreConversationTests`
Expected: all selected tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/Gizmate/AgentCore Tests/GizmateTests/AgentCoreConversationTests.swift
git commit -m "feat(gizmate): persist home chat controls"
```

### Task 2: Sidecar tuning, usage, and compaction

**Files:**
- Modify: `ToolAgent/src/core-agent.ts`
- Modify: `ToolAgent/src/core-agent-service.mts`
- Modify: `ToolAgent/test/core-agent.test.ts`
- Modify: `Sources/Gizmate/AgentCore/AgentCoreService.swift`
- Create: `Sources/Gizmate/AgentCore/AgentCoreUsage.swift`
- Test: `Tests/GizmateTests/AgentCoreTransportTests.swift`

**Interfaces:**
- Consumes: `AgentCoreChatConfiguration` from Task 1.
- Produces: JSONL frames `tune`, `usage`, and `compact`.
- Produces: `AgentCoreUsage { context, session, providerLimits }` and `AgentCoreConversation.usage`.

- [ ] **Step 1: Write failing Node tests**

```ts
test('tune changes thinking without clearing messages', async () => {
  const core = await fixture()
  const before = core.transcript()
  await core.tune({ reasoning: 'high' })
  assert.deepEqual(core.transcript(), before)
})

test('usage reports unavailable fields explicitly', async () => {
  assert.equal((await fixture().usage()).providerLimits.state, 'unavailable')
})
```

- [ ] **Step 2: Run Node red tests**

Run: `cd ToolAgent && pnpm test`
Expected: failures because tune/usage/compact do not exist.

- [ ] **Step 3: Implement sidecar methods and service frames**

Use pi session methods `setModel`, `setThinkingLevel`, `getContextUsage`, `getSessionStats`, and `compact`. Emit a usage event after completed turns and compaction. Validate requested effort against the selected model's available levels before applying it.

- [ ] **Step 4: Write failing Swift transport tests**

Verify exact outgoing frame types, usage decoding, and that configuration changes during a running turn cancel before tune.

- [ ] **Step 5: Run Swift red tests**

Run: `swift test --filter AgentCoreTransportTests`
Expected: failures because Swift does not send or decode the new frames.

- [ ] **Step 6: Implement Swift transport and usage state**

Add `tune(_:)`, `refreshUsage()`, and `compact()` to `AgentCoreConversation`; decode sidecar `usage` events and persist only conversation configuration, not transient quotas.

- [ ] **Step 7: Run green checks and commit**

Run: `cd ToolAgent && pnpm test && pnpm typecheck`
Run: `swift test --filter 'AgentCoreConversationTests|AgentCoreTransportTests'`
Expected: all selected tests pass.

```bash
git add ToolAgent Sources/Gizmate/AgentCore Tests/GizmateTests
git commit -m "feat(gizmate): tune home agent sessions"
```

### Task 3: Permission policy at the host boundary

**Files:**
- Create: `Sources/Gizmate/AgentCore/AgentCorePermissionPolicy.swift`
- Modify: `Sources/Gizmate/Platform/GizmoHostTools.swift`
- Modify: `Sources/Gizmate/App/GizmateApp.swift`
- Create: `Tests/GizmateTests/AgentCorePermissionPolicyTests.swift`

**Interfaces:**
- Consumes: per-session `AgentCoreChatConfiguration`.
- Produces: `AgentCoreOperationRisk` and `AgentCorePermissionDecision`.
- Produces: host hook returning `.allow`, `.block(reason)`, or `.confirm(reason)` before a method runs.

- [ ] **Step 1: Write failing policy matrix tests**

Cover read, reversible write, execute, external, and destructive risk in all three modes, plus `confirmBigActions` and changed-policy invalidation.

- [ ] **Step 2: Run red tests**

Run: `swift test --filter AgentCorePermissionPolicyTests`
Expected: compile failure because the policy API is absent.

- [ ] **Step 3: Implement typed policy and host integration**

Map each existing host method to explicit risk metadata. Keep package capability checks inside `GizmoPlatform.run`. Use the existing option-only question presenter for `.confirm`; capture a policy revision and reject the answer if it changed.

- [ ] **Step 4: Run green tests and commit**

Run: `swift test --filter 'AgentCorePermissionPolicyTests|AgentCoreConversationTests'`
Expected: all selected tests pass.

```bash
git add Sources/Gizmate/AgentCore Sources/Gizmate/Platform/GizmoHostTools.swift Sources/Gizmate/App/GizmateApp.swift Tests/GizmateTests
git commit -m "feat(gizmate): enforce home agent permissions"
```

### Task 4: Home control strip and slash completion

**Files:**
- Create: `Sources/Gizmate/MainWindow/Sections/HomeChatTuneBar.swift`
- Modify: `Sources/Gizmate/MainWindow/Sections/HomeChatPane.swift`
- Modify: `Sources/Gizmate/MainWindow/Sections/ModelPicker.swift`
- Modify: `Sources/Gizmate/MainWindow/Sections/SettingsEngineTabs.swift`
- Test: `Tests/GizmateTests/HomeChatPaneTests.swift`

**Interfaces:**
- Consumes: conversation configuration/usage and `AgentCoreCommandRegistry`.
- Produces: four mutually exclusive popovers and composer command completion.

- [ ] **Step 1: Write failing presentation and routing tests**

Test control order, local command routing, unknown-command error, image rejection for non-vision models, and Settings copy describing tool defaults.

- [ ] **Step 2: Run red tests**

Run: `swift test --filter HomeChatPaneTests`
Expected: failures because controls and commands are absent.

- [ ] **Step 3: Implement the compact control strip**

Place Permissions, Usage, Model, and Thinking between paperclip and send/stop. Reuse the model catalog grouping, show provider and vision, filter effort choices, and keep only one popover open.

- [ ] **Step 4: Implement slash completion and dispatch**

Resolve commands before attachment grants or `conversation.send`. `/clear` and `/compact` execute; the other four open their popovers. Unknown slash commands set a local problem string.

- [ ] **Step 5: Run green tests and commit**

Run: `swift test --filter 'HomeChatPaneTests|AgentCoreConversationTests'`
Expected: all selected tests pass.

```bash
git add Sources/Gizmate/MainWindow Tests/GizmateTests/HomeChatPaneTests.swift
git commit -m "feat(gizmate): add home agent controls"
```

### Task 5: Full validation and packaged-app acceptance

**Files:**
- Modify if evidence requires: files from Tasks 1-4 only.

**Interfaces:**
- Consumes: complete Home controls implementation.
- Produces: packaged runtime and acceptance evidence.

- [ ] **Step 1: Run complete automated checks**

Run: `cd ToolAgent && pnpm test && pnpm typecheck`
Run: `swift test`
Expected: zero failures.

- [ ] **Step 2: Build current runtime and app**

Run: `Scripts/prepare-tool-agent-runtime.sh`
Run: `UNIVERSAL=0 Scripts/build-app-bundle.sh`
Expected: `dist/Gizmate.app` is rebuilt from the current checkout.

- [ ] **Step 3: Validate the visible app**

Open `dist/Gizmate.app`. Verify each pill, one-popover behavior, model/thinking changes, all six commands, permission blocks/confirmations, usage unavailable/available states, tab switching during a run, restart persistence, and unchanged Settings tool defaults.

- [ ] **Step 4: Record evidence and commit any acceptance-only fixes with their regression tests**

Run affected focused tests, then rerun `swift test` and ToolAgent checks before the final commit.

