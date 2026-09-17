import Combine
import AppKit
import Foundation
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class GizmoSurfaceTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }
    private func manifest(stateful: Bool = false) -> GizmoManifestV2 {
        var result = GizmoManifestV2(id: "user.surface", revision: "1", name: "Surface", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "source", type: .text, defaultValue: .string("default"))],
                outputs: [.init(name: "answer", type: .text)], execution: .init(runtime: .prompt, instruction: "Echo"))])
        if stateful { result.state = .init(defaultValue: .object(["text": .string("initial")])) }
        return result
    }
    @MainActor private func install(_ definition: GizmoManifestV2, platform: GizmoPlatform) throws {
        let draft = try platform.packages.stage(definition, files: [:])
        _ = try platform.packages.save(draft.id)
    }

    @MainActor func testIncompleteTypedAndNumericEditsPersistAndOnlyBlockRelevantRun() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var definition = manifest()
        definition.operations[0].inputs = [.init(name: "items", type: .text, multiple: true), .init(name: "count", type: .number, defaultValue: .number(1))]
        definition.operations.append(.init(id: "other", outputs: [.init(name: "answer", type: .text)], execution: .init(runtime: .prompt, instruction: "Other")))
        try install(definition, platform: platform)
        let model = GizmoSurfaceModel(platform: platform, manifest: definition)
        let json = GizmoControlV2(id: "items", kind: .textarea, binding: .init(source: .input, operation: "run", name: "items"), config: ["typedJSON": .bool(true)])
        let number = GizmoControlV2(id: "count", kind: .number, binding: .init(source: .input, operation: "run", name: "count"))
        for text in ["[", "[\"first\"", "[1]"] {
            model.edit(json, text: text)
            XCTAssertEqual(model.editorText(json), text)
            XCTAssertNotNil(model.editorError(json))
            XCTAssertFalse(model.canRun("run"))
            XCTAssertTrue(model.canRun("other"))
            model.run()
            XCTAssertFalse(model.isRunning)
            XCTAssertTrue(platform.runs.runs.isEmpty)
        }
        model.edit(json, text: "[\"first\"]")
        XCTAssertNil(model.editorError(json))
        XCTAssertEqual(model.inputValue(operation: "run", name: "items"), .array([.string("first")]))
        for text in ["-", "1e", "1e999", ""] {
            model.edit(number, text: text)
            XCTAssertEqual(model.editorText(number), text)
            XCTAssertNotNil(model.editorError(number))
            XCTAssertFalse(model.canRun())
            XCTAssertEqual(model.inputValue(operation: "run", name: "count"), .number(1))
        }
        model.edit(number, text: "-1.5")
        XCTAssertEqual(model.inputValue(operation: "run", name: "count"), .number(-1.5))
        XCTAssertTrue(model.canRun())
        platform.promptExecutor = { _ in .init(outputs: ["answer": .string("valid")]) }
        model.run()
        await model.waitForIdle()
        XCTAssertEqual(model.operationRuns["run"]?.status, .succeeded)
        XCTAssertFalse(model.isRunning)
    }

    @MainActor func testViewHistoryIsCorrelatedToInstalledDraftAndExplicitInstances() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let definition = manifest()
        try install(definition, platform: platform)
        platform.promptExecutor = { .init(outputs: ["answer": $0.inputs["source"] ?? .null]) }
        // An old home run without an explicit UI index must not be guessed into this view.
        let direct = try await platform.run(gizmoID: definition.id, scope: .init(sessionID: "gesture-unique"))
        let directSurface = GizmoSurfaceModel(platform: platform, manifest: definition, initialRun: direct)
        XCTAssertEqual(directSurface.operationRuns["run"]?.id, direct.id)
        var unrelated = direct
        unrelated.gizmoID = "user.unrelated"
        XCTAssertTrue(GizmoSurfaceModel(platform: platform, manifest: definition, initialRun: unrelated).operationRuns.isEmpty)
        _ = try await platform.run(gizmoID: definition.id, scope: .init(sessionID: "home"))
        let installed = GizmoSurfaceModel(platform: platform, manifest: definition, inputs: ["source": .inline(.string("installed"))])
        XCTAssertTrue(installed.operationRuns.isEmpty)
        installed.run()
        await installed.waitForIdle()
        let installedRun = try XCTUnwrap(installed.operationRuns["run"])
        let draft = try platform.packages.stage(definition, files: [:])
        let preview = GizmoSurfaceModel(platform: platform, manifest: definition, inputs: ["source": .inline(.string("preview"))], draftID: draft.id)
        XCTAssertTrue(preview.operationRuns.isEmpty)
        preview.run()
        await preview.waitForIdle()
        let previewRun = try XCTUnwrap(preview.operationRuns["run"])
        let other = GizmoSurfaceModel(platform: platform, manifest: definition, inputs: ["source": .inline(.string("other"))], instanceID: "other")
        XCTAssertTrue(other.operationRuns.isEmpty)
        other.run()
        await other.waitForIdle()
        let otherRun = try XCTUnwrap(other.operationRuns["run"])
        let restarted = GizmoPlatform(root: directory)
        XCTAssertEqual(GizmoSurfaceModel(platform: restarted, manifest: definition).operationRuns["run"]?.id, installedRun.id)
        XCTAssertEqual(GizmoSurfaceModel(platform: restarted, manifest: definition, draftID: draft.id).operationRuns["run"]?.id, previewRun.id)
        XCTAssertEqual(GizmoSurfaceModel(platform: restarted, manifest: definition, instanceID: "other").operationRuns["run"]?.id, otherRun.id)
        let anotherDraft = try platform.packages.stage(definition, files: [:])
        XCTAssertTrue(GizmoSurfaceModel(platform: platform, manifest: definition, draftID: anotherDraft.id).operationRuns.isEmpty)
    }

    /// tester1 round 9, N1 changed this contract: runs of one app instance go
    /// one at a time (`GizmoRunLane`). A second click on a row while its first
    /// run is still going waits for that run; the first run's write lands,
    /// the second runs on it, and what remains, in state and on screen, is the
    /// newer result. Nothing is refused for finishing late.
    @MainActor func testAClickWhileAnOlderRunOfTheRowIsInFlightWaitsForItAndTheNewerResultRemains() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let definition = manifest(stateful: true)
        try install(definition, platform: platform)
        let model = GizmoSurfaceModel(platform: platform, manifest: definition)
        let oldStarted = expectation(description: "old started")
        let newStarted = expectation(description: "new started")
        var completions: [String: CheckedContinuation<GizmoExecutionResult, Never>] = [:]
        platform.promptExecutor = { context in
            let text = try XCTUnwrap(context.inputs["source"]?.stringValue)
            return await withCheckedContinuation { continuation in
                completions[text] = continuation
                (text == "old" ? oldStarted : newStarted).fulfill()
            }
        }
        let item: GizmoValueV2 = .object(["id": .string("row-1")])
        model.run(action: .init(id: "old", event: "click", operation: "run", inputs: ["source": .init(source: .constant, value: .string("old"))], stateTarget: ["text"]), item: item)
        await fulfillment(of: [oldStarted], timeout: 2)
        model.run(action: .init(id: "new", event: "click", operation: "run", inputs: ["source": .init(source: .constant, value: .string("new"))], stateTarget: ["text"]), item: item)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertNil(completions["new"], "the second click waits for the first run instead of running beside it")
        XCTAssertTrue(model.isRunning)

        completions["old"]?.resume(returning: .init(outputs: ["answer": .string("old")]))
        await fulfillment(of: [newStarted], timeout: 2)
        XCTAssertEqual(model.state?.value["text"], .string("old"), "the first run's write landed before the second began")
        XCTAssertNil(model.operationRuns["run"], "the superseded result is not shown")
        XCTAssertTrue(model.isRunning)

        completions["new"]?.resume(returning: .init(outputs: ["answer": .string("new")]))
        await model.waitForIdle()
        XCTAssertFalse(model.isRunning)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.state?.value["text"], .string("new"))
        XCTAssertEqual(model.state?.revision, 2, "two writes, one per run, neither refused")
        let shown = try XCTUnwrap(model.operationRuns["run"])
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(shown.outputs["answer"])), .string("new"))
        XCTAssertEqual(GizmoSurfaceModel(platform: platform, manifest: definition).operationRuns["run"]?.id, shown.id)
    }

    @MainActor func testStateEditedDuringRunRejectsActionTargetAndKeepsEditorCurrent() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let definition = manifest(stateful: true)
        try install(definition, platform: platform)
        let model = GizmoSurfaceModel(platform: platform, manifest: definition)
        let started = expectation(description: "running")
        var completion: CheckedContinuation<GizmoExecutionResult, Never>?
        platform.promptExecutor = { _ in await withCheckedContinuation { completion = $0; started.fulfill() } }
        let control = GizmoControlV2(id: "text", kind: .text, binding: .init(source: .state, path: ["text"]))
        model.run(action: .init(id: "update", event: "click", operation: "run", stateTarget: ["text"]))
        await fulfillment(of: [started], timeout: 2)
        model.edit(control, text: "user edit")
        XCTAssertEqual(model.state?.value["text"], .string("user edit"))
        completion?.resume(returning: .init(outputs: ["answer": .string("late output")]))
        await model.waitForIdle()
        XCTAssertEqual(model.state?.value["text"], .string("user edit"))
        XCTAssertEqual(model.editorText(control), "user edit")
        XCTAssertTrue(model.operationRuns.isEmpty)
        XCTAssertNotNil(model.error)
        // A later accepted state change must replace a previously valid edit buffer.
        model.set(.init(source: .state, path: ["text"]), to: .string("fresh"))
        XCTAssertEqual(model.editorText(control), "fresh")
    }

    @MainActor func testActionsPreserveSavedFileReferencesAndSelectedOutputPaths() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory.appendingPathComponent("Platform"))
        let source = directory.appendingPathComponent("source.txt")
        try Data("saved bytes".utf8).write(to: source)
        let saved = try platform.artifacts.publish(type: .file, value: .object(["path": .string(source.path)]),
            producer: .init(runID: "fixture", gizmoID: "fixture", gizmoRevision: "1", outputName: "file"), fileRoots: [directory])
        let reference = GizmoArtifactReferenceV2(id: saved.id, revision: saved.revision)
        try FileManager.default.removeItem(at: source)
        let definition = GizmoManifestV2(id: "user.file-actions", revision: "1", name: "Files", origin: .user, operations: [
            .init(id: "run", inputs: [.init(name: "source", type: .file)], outputs: [.init(name: "files", type: .collection)],
                  execution: .init(runtime: .prompt, instruction: "Wrap the file")),
            .init(id: "consume", inputs: [.init(name: "selected", type: .file)], outputs: [.init(name: "text", type: .text)],
                  execution: .init(runtime: .prompt, instruction: "Read the file"))])
        try install(definition, platform: platform)
        platform.promptExecutor = { context in
            if context.operation.id == "run" {
                return .init(outputs: ["files": .array([.object(["id": .string("chosen"), "type": .string("file"),
                    "value": try XCTUnwrap(context.inputs["source"])])])])
            }
            let path = try XCTUnwrap(context.inputs["selected"]?["path"]?.stringValue)
            return .init(outputs: ["text": .string(try String(contentsOfFile: path, encoding: .utf8))])
        }
        let model = GizmoSurfaceModel(platform: platform, manifest: definition)
        let input = GizmoViewBindingV2(source: .input, operation: "run", name: "source")
        model.use(reference, operation: "run", port: "source")
        model.run(action: .init(id: "submit", event: "submit", operation: "run", inputs: ["source": input]))
        await model.waitForIdle()
        XCTAssertNil(model.error)
        let produced = try XCTUnwrap(model.operationRuns["run"])
        XCTAssertEqual(produced.inputs["source"]?.artifact, reference)
        let selected = GizmoViewBindingV2(source: .output, operation: "run", name: "files", path: ["chosen", "value"])
        model.run(action: .init(id: "read", event: "click", operation: "consume", inputs: ["selected": selected]))
        await model.waitForIdle()
        XCTAssertNil(model.error)
        let consumed = try XCTUnwrap(model.operationRuns["consume"])
        XCTAssertEqual(consumed.inputs["selected"]?.artifact?.path, ["chosen", "value"])
        XCTAssertEqual(consumed.inputs["selected"]?.artifact?.id, produced.outputs["files"]?.id)
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(consumed.outputs["text"])), .string("saved bytes"))
        model.set(input, to: .object(["path": .string(directory.appendingPathComponent("ungranted.txt").path)]))
        XCTAssertNil(model.reference(input), "An explicit inline edit must not reuse an older input artifact.")
        model.run(action: .init(id: "submit", event: "submit", operation: "run", inputs: ["source": input]))
        await model.waitForIdle()
        XCTAssertNotNil(model.error)
        XCTAssertEqual(model.operationRuns["run"]?.id, produced.id)
    }

    @MainActor func testDirectRerunUsesVisibleRestoredTextAndFileWithoutAcquisition() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory.appendingPathComponent("Platform"))
        let source = directory.appendingPathComponent("original.txt")
        try Data("original file".utf8).write(to: source)
        let definition = GizmoManifestV2(id: "user.restored-inputs", revision: "1", name: "Restored", origin: .user,
            operations: [.init(id: "run", inputs: [
                .init(name: "text", type: .text, defaultValue: .string("unused default"), acquisition: ["selection"]),
                .init(name: "file", type: .file, acquisition: ["files"])], outputs: [.init(name: "answer", type: .text)],
                execution: .init(runtime: .prompt, instruction: "Read inputs"))])
        try install(definition, platform: platform)
        var acquisitions = 0
        platform.acquire = { _ in acquisitions += 1; throw GizmoPlatformError.execution("Unexpected reacquisition") }
        platform.promptExecutor = { context in
            XCTAssertEqual(context.inputs["text"], .string("original text"))
            let path = try XCTUnwrap(context.inputs["file"]?["path"]?.stringValue)
            XCTAssertEqual(try String(contentsOfFile: path, encoding: .utf8), "original file")
            return .init(outputs: ["answer": .string("correct inputs")])
        }
        let original = try await platform.run(gizmoID: definition.id, inputs: ["text": .inline(.string("original text")),
            "file": .inline(.object(["path": .string(source.path)]))], scope: .init(fileRoots: [directory], sessionID: "gesture"))
        try FileManager.default.removeItem(at: source)
        let first = GizmoSurfaceModel(platform: platform, manifest: definition, initialRun: original)
        XCTAssertEqual(first.inputValue(operation: "run", name: "text"), .string("original text"))
        XCTAssertNotNil(first.inputValue(operation: "run", name: "file"))
        first.run()
        await first.waitForIdle()
        XCTAssertNil(first.error)
        XCTAssertEqual(first.operationRuns["run"]?.inputs, original.inputs)
        let reopened = GizmoSurfaceModel(platform: platform, manifest: definition)
        XCTAssertEqual(reopened.inputValue(operation: "run", name: "text"), .string("original text"))
        XCTAssertNotNil(reopened.inputValue(operation: "run", name: "file"))
        reopened.run()
        await reopened.waitForIdle()
        XCTAssertNil(reopened.error)
        XCTAssertEqual(reopened.operationRuns["run"]?.inputs, original.inputs)
        XCTAssertEqual(acquisitions, 0)
    }

    @MainActor func testAutogeneratedFormOnlyIncludesInputsNotCoveredByExplicitControls() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var definition = manifest()
        definition.operations[0].inputs = [
            .init(name: "source", type: .text), .init(name: "tone", type: .text),
            .init(name: "capture", type: .image, acquisition: ["screenshot"]), .init(name: "extra", type: .text)]
        definition.views = [.init(id: "root", component: "stack", children: [
            .init(id: "form", component: "form", controls: [
                .init(id: "source", kind: .textarea, binding: .init(source: .input, operation: "run", name: "source"))], children: [
                    .init(id: "card", component: "card", controls: [
                        .init(id: "tone", kind: .text, binding: .init(source: .input, operation: "run", name: "tone")),
                        .init(id: "unrelated", kind: .text, binding: .init(source: .input, operation: "other", name: "extra"))])]),
            // Controls on components that do not render controls cannot hide the actual input form.
            .init(id: "plain", component: "text", controls: [
                .init(id: "not-rendered", kind: .text, binding: .init(source: .input, operation: "run", name: "extra"))])])]
        let model = GizmoSurfaceModel(platform: platform, manifest: definition)
        XCTAssertEqual(model.uncoveredInputs(definition.operations[0]).map(\.name), ["capture", "extra"])
        var fullyCovered = definition
        fullyCovered.operations[0].inputs = Array(definition.operations[0].inputs.prefix(2))
        XCTAssertTrue(GizmoSurfaceModel(platform: platform, manifest: fullyCovered).uncoveredInputs(fullyCovered.operations[0]).isEmpty)
    }

    @MainActor func testBackgroundRunRestoresOnlyExactInstalledOrDraftPackageApproval() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var definition = manifest()
        definition.capabilities = ["network"]
        try install(definition, platform: platform)
        let installedPackage = try platform.package(definition.id)
        let installedFingerprint = try GizmoPackageStore.fingerprint(installedPackage.directory)
        let draft = try platform.packages.stage(definition, files: ["extra.txt": Data("different draft bytes".utf8)])
        var snapshots: [URL] = []
        platform.approvedPackageCapabilities = { package in
            snapshots.append(package.directory)
            return (try? GizmoPackageStore.fingerprint(package.directory)) == installedFingerprint ? ["network"] : []
        }
        platform.promptExecutor = { context in
            XCTAssertTrue(context.scope.capabilities.contains("network"))
            return .init(outputs: ["answer": .string("approved")])
        }
        platform.authorize = { _, _ in XCTFail("Background invocation must not prompt"); return false }
        let installed = GizmoSurfaceModel(platform: platform, manifest: definition)
        installed.run(mayRequestPermission: false)
        await installed.waitForIdle()
        XCTAssertEqual(installed.operationRuns["run"]?.status, .succeeded)
        let preview = GizmoSurfaceModel(platform: platform, manifest: definition, draftID: draft.id)
        preview.run(mayRequestPermission: false)
        await preview.waitForIdle()
        XCTAssertNotNil(preview.error)
        XCTAssertTrue(preview.operationRuns.isEmpty)
        XCTAssertEqual(snapshots, [installedPackage.directory, draft.directory])
        // Reopened UI must not recover approval from a modified same-revision draft.
        try Data("tampered".utf8).write(to: draft.directory.appendingPathComponent("extra.txt"))
        _ = GizmoSurfaceModel(platform: platform, manifest: definition, draftID: draft.id)
        XCTAssertEqual(snapshots.count, 2)
    }

    @MainActor func testConcurrentSurfacePermissionsKeepTheirOwningWindowsAcrossSuspension() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var firstDefinition = manifest()
        firstDefinition.capabilities = ["network"]
        var secondDefinition = firstDefinition
        secondDefinition.id = "user.second-surface"
        try install(firstDefinition, platform: platform)
        try install(secondDefinition, platform: platform)
        let first = GizmoSurfaceModel(platform: platform, manifest: firstDefinition)
        let second = GizmoSurfaceModel(platform: platform, manifest: secondDefinition)
        let firstWindow = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        let secondWindow = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        first.permissionOwner.window = firstWindow
        second.permissionOwner.window = secondWindow
        let expected = [firstDefinition.id: firstWindow, secondDefinition.id: secondWindow]
        var authorized: Set<String> = []
        platform.authorizePackage = { package, _ in
            let owner = GizmoPermissionPresentation.owner
            XCTAssertTrue(owner?.window === expected[package.manifest.id])
            await Task.yield()
            XCTAssertTrue(GizmoPermissionPresentation.owner === owner)
            XCTAssertTrue(GizmoPermissionPresentation.presentingWindow {
                XCTFail("A surface run must not guess the key window")
                return nil
            } === expected[package.manifest.id])
            authorized.insert(package.manifest.id)
            return true
        }
        platform.promptExecutor = { _ in .init(outputs: ["answer": .string("done")]) }
        first.run()
        second.run()
        await first.waitForIdle()
        await second.waitForIdle()
        XCTAssertEqual(authorized, Set(expected.keys))
        XCTAssertEqual(first.operationRuns["run"]?.status, .succeeded)
        XCTAssertEqual(second.operationRuns["run"]?.status, .succeeded)
        XCTAssertNil(GizmoPermissionPresentation.owner)
    }

    @MainActor func testMissingSurfaceWindowNeverFallsBackToAnotherWindow() {
        let owner = GizmoOwningWindow()
        var fallbackCalls = 0
        GizmoPermissionPresentation.$owner.withValue(owner) {
            XCTAssertNil(GizmoPermissionPresentation.presentingWindow {
                fallbackCalls += 1
                return nil
            })
        }
        XCTAssertEqual(fallbackCalls, 0)
        XCTAssertNil(GizmoPermissionPresentation.presentingWindow {
            fallbackCalls += 1
            return nil
        })
        XCTAssertEqual(fallbackCalls, 1)
    }

    func testCollectionIdentitySurvivesReorderingAndClickActionsRenderOnlyPerItem() throws {
        let first: GizmoValueV2 = .object(["id": .string("first"), "title": .string("One")])
        let second: GizmoValueV2 = .object(["id": .string("second"), "title": .string("Two")])
        let initial = GizmoSurfaceItem.identify([first, second])
        let reordered = GizmoSurfaceItem.identify([second, first])
        XCTAssertEqual(initial[0].id, reordered[1].id)
        XCTAssertEqual(initial[1].id, reordered[0].id)
        XCTAssertEqual(Set(GizmoSurfaceItem.identify([first, first]).map(\.id)).count, 2)
        let changed = try GizmoValuePath.setting(.array([second, first]), path: ["first", "title"], to: .string("Changed"))
        XCTAssertEqual(changed.arrayValue?[1]["title"], .string("Changed"))
        for component in ["list", "grid", "table", "gallery"] {
            let view = GizmoViewV2(id: "items", component: component, actions: [
                .init(id: "click", event: "click", operation: "run"), .init(id: "select", event: "select", operation: "run"),
                .init(id: "refresh", event: "submit", operation: "run")])
            // A select action is the item's button; on a list or a grid the
            // one click action is the card or cell itself (2026-09-17).
            XCTAssertEqual(GizmoSurfaceActions.perItem(view).map(\.id), ["select"])
            XCTAssertEqual(GizmoSurfaceActions.onItemTap(view)?.id, ["list", "grid"].contains(component) ? "click" : nil)
            XCTAssertTrue(GizmoSurfaceActions.global(view).isEmpty)
        }
    }

    /// 2026-09-17: a clipboard resident's rows each drew a capsule reading
    /// Copy, where Notes draws a row's actions as bare icons. An action may
    /// name one, and staging keeps it.
    @MainActor func testAnActionMayNameAnIconAndStagingKeepsIt() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var definition = manifest()
        definition.experience = .app
        definition.state = .init(defaultValue: .object(["items": .array([])]))
        definition.views = [GizmoViewV2(id: "rows", component: "list", bindings: ["items": .init(source: .state, path: ["items"])], actions: [
            .init(id: "copy", event: "click", operation: "run", inputs: ["source": .init(source: .item, path: ["text"])], icon: "doc.on.doc"),
            .init(id: "open", event: "select", operation: "run")])]
        let draft = try platform.packages.stage(definition, files: [:])
        XCTAssertEqual(draft.manifest.views[0].actions.map(\.icon), ["doc.on.doc", nil])
    }
}
