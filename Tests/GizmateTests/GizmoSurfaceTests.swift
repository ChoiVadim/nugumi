import Combine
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

    @MainActor func testOlderCompletionCannotReplaceNewerActionStateOrVisibleResults() async throws {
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
        await fulfillment(of: [newStarted], timeout: 2)
        let newVisible = expectation(description: "new result visible")
        let subscription = model.$operationRuns.sink { if $0["run"] != nil { newVisible.fulfill() } }
        completions["new"]?.resume(returning: .init(outputs: ["answer": .string("new")]))
        await fulfillment(of: [newVisible], timeout: 2)
        XCTAssertTrue(model.isRunning)
        XCTAssertEqual(model.state?.value["text"], .string("new"))
        subscription.cancel()
        completions["old"]?.resume(returning: .init(outputs: ["answer": .string("old")]))
        await model.waitForIdle()
        XCTAssertFalse(model.isRunning)
        XCTAssertNil(model.error)
        XCTAssertEqual(model.state?.value["text"], .string("new"))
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
            XCTAssertEqual(GizmoSurfaceActions.perItem(view).map(\.id), ["list", "grid"].contains(component) ? ["click", "select"] : ["select"])
            XCTAssertTrue(GizmoSurfaceActions.global(view).isEmpty)
        }
    }
}
