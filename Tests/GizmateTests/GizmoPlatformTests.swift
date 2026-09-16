import Foundation
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class GizmoPlatformTests: XCTestCase {
    private func root() throws -> URL { try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)) }
    private func manifest(_ id: String = "user.test", input: GizmoDataTypeV2 = .text, output: GizmoDataTypeV2 = .markdown) -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: "Test", origin: .user,
              operations: [.init(id: "run", inputs: [.init(name: "source", type: input)],
                                  outputs: [.init(name: "answer", type: output)],
                                  execution: .init(runtime: .prompt, instruction: "Transform source."))])
    }

    @MainActor func testDraftSurvivesRestartAndHiddenFileTamperCannotBecomeActive() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GizmoPackageStore(root: directory)
        let draft = try store.stage(manifest(), files: [".config": Data("a".utf8)])
        let restarted = GizmoPackageStore(root: directory)
        XCTAssertEqual(restarted.drafts.map(\.id), [draft.id])
        let installed = try restarted.save(draft.id)
        try Data("b".utf8).write(to: installed.directory.appendingPathComponent(".config"))
        XCTAssertThrowsError(try restarted.package("user.test", revision: "1"))
        XCTAssertThrowsError(try restarted.package("user.test"))
        restarted.reload()
        XCTAssertTrue(restarted.packages.isEmpty)
        XCTAssertFalse(restarted.loadErrors.isEmpty)
    }

    @MainActor func testDifferentBytesCannotReplaceImmutableRevisionOrPriorActive() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GizmoPackageStore(root: directory)
        let original = manifest()
        let first = try store.stage(original, files: [:])
        _ = try store.save(first.id)
        var changed = original
        changed.name = "Changed"
        let conflict = try store.stage(changed, files: [:])
        XCTAssertThrowsError(try store.save(conflict.id))
        XCTAssertEqual(try store.package(original.id).manifest.name, "Test")
        changed.revision = "2"
        let revision = try store.stage(changed, files: [:])
        _ = try store.save(revision.id)
        XCTAssertEqual(try store.package(original.id).manifest.revision, "2")
        XCTAssertEqual(try store.package(original.id, revision: "1").manifest.name, "Test")
    }

    @MainActor func testSuppliedImageSkipsCaptureAndArtifactsOutliveWorkspace() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let files = try GizmoDisk.ensure(directory.appendingPathComponent("UserFiles"))
        let source = files.appendingPathComponent("image.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: source)
        let platform = GizmoPlatform(root: directory.appendingPathComponent("Platform"))
        var definition = manifest(input: .image, output: .file)
        definition.operations[0].inputs[0].acquisition = ["screenshot"]
        let draft = try platform.packages.stage(definition, files: [:])
        _ = try platform.packages.save(draft.id)
        var captureCount = 0
        platform.acquire = { _ in captureCount += 1; throw GizmoPlatformError.execution("Unexpected capture") }
        platform.promptExecutor = { context in
            let output = context.workspace.appendingPathComponent("answer.txt")
            try Data("durable".utf8).write(to: output)
            return .init(outputs: ["answer": .object(["path": .string(output.path)])])
        }
        let run = try await platform.run(gizmoID: definition.id,
            inputs: ["source": .init(kind: .inline, value: .object(["path": .string(source.path)]))],
            scope: .init(fileRoots: [files]))
        XCTAssertEqual(captureCount, 0)
        XCTAssertEqual(run.status, .succeeded)
        XCTAssertEqual(run.inputs["source"]?.kind, .inline, "an input is not an artifact (tester1 F36)")
        try FileManager.default.removeItem(at: files)
        let restarted = GizmoArtifactStore(directory: platform.artifacts.directory)
        let output = try restarted.value(XCTUnwrap(run.outputs["answer"]))
        let outputPath = try XCTUnwrap(output["path"]?.stringValue)
        XCTAssertEqual(try String(contentsOfFile: outputPath, encoding: .utf8), "durable")
        let input = try XCTUnwrap(run.inputs["source"]?.value)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(input["path"]?.stringValue)), "its copy outlives the source and the workspace")
    }

    @MainActor func testPermissionPrecedesAcquisitionAndTypeMismatchPreventsExecution() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var definition = manifest()
        definition.operations[0].inputs[0].acquisition = ["selection"]
        let draft = try platform.packages.stage(definition, files: [:])
        _ = try platform.packages.save(draft.id)
        var acquired = false
        var executed = false
        platform.acquire = { _ in acquired = true; return .init(value: .string("x")) }
        platform.promptExecutor = { _ in executed = true; return .init(outputs: ["answer": .string("a")]) }
        do { _ = try await platform.run(gizmoID: definition.id); XCTFail("permission needed") } catch {}
        XCTAssertFalse(acquired)
        do {
            _ = try await platform.run(gizmoID: definition.id, inputs: ["source": .init(kind: .inline, value: .number(3))])
            XCTFail("wrong type")
        } catch {}
        XCTAssertFalse(executed)
    }

    @MainActor func testArtifactReuseUsesTypesAndScopedReferences() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let draft = try platform.packages.stage(manifest(), files: [:])
        _ = try platform.packages.save(draft.id)
        platform.promptExecutor = { .init(outputs: ["answer": $0.inputs["source"] ?? .null]) }
        let first = try await platform.run(gizmoID: "user.test", inputs: ["source": .init(kind: .inline, value: .string("hello"))])
        let ref = try XCTUnwrap(first.outputs["answer"])
        do {
            _ = try await platform.run(gizmoID: "user.test", inputs: ["source": .init(kind: .artifact, artifact: ref)], scope: .init(artifactIDs: []))
            XCTFail("unattached artifact leaked")
        } catch {}
        let reused = try await platform.run(gizmoID: "user.test", inputs: ["source": .init(kind: .artifact, artifact: ref)], scope: .init(artifactIDs: [ref.id]))
        let answer = try platform.artifacts.artifact(XCTUnwrap(reused.outputs["answer"]))
        XCTAssertEqual(answer.value, .string("hello"))
        XCTAssertEqual(answer.derivedFrom, [ref])
    }

    @MainActor func testStateRejectsReplacedRequestAndStaleRevisionAfterRestart() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GizmoStateStore(directory: directory)
        let initial = try store.beginRequest(instanceID: "inbox", itemID: "row-1", requestID: "old")
        _ = try store.beginRequest(instanceID: "inbox", itemID: "row-1", requestID: "new")
        XCTAssertThrowsError(try store.update(instanceID: "inbox", expectedRevision: initial.revision, value: .object(["text": .string("old")]), itemID: "row-1", requestID: "old"))
        let saved = try store.update(instanceID: "inbox", expectedRevision: initial.revision, value: .object(["text": .string("new")]), itemID: "row-1", requestID: "new")
        let restarted = GizmoStateStore(directory: directory)
        XCTAssertEqual(try restarted.state(instanceID: "inbox"), saved)
        XCTAssertThrowsError(try restarted.update(instanceID: "inbox", expectedRevision: initial.revision, value: .object([:])))
    }

    /// tester1 round 3, request 7: a refresh that found nothing new still
    /// bumped the revision, so an agent's `state_update` at the revision it
    /// had just read lost to a two-second poller every time.
    @MainActor func testStateUpdateThatChangesNothingKeepsTheRevision() throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GizmoStateStore(directory: directory)
        let definition = GizmoStateDefinitionV2(defaultValue: .object(["items": .array([])]))
        let list: GizmoValueV2 = .object(["items": .array([.string("first")])])

        let first = try store.update(instanceID: "clip", expectedRevision: 0, value: list, definition: definition)
        XCTAssertEqual(first.revision, 1)
        let same = try store.update(instanceID: "clip", expectedRevision: 1, value: list, definition: definition)
        XCTAssertEqual(same, first, "an equal value changes nothing, revision included")
        XCTAssertEqual(try GizmoStateStore(directory: directory).state(instanceID: "clip"), first, "and nothing else reached disk")

        // The agent that read revision 1 still wins with revision 1.
        let cleared = try store.update(instanceID: "clip", expectedRevision: 1, value: .object(["items": .array([])]), definition: definition)
        XCTAssertEqual(cleared.revision, 2)
        // A run's item-scoped write follows the same rule.
        _ = try store.beginRequest(instanceID: "clip", itemID: "$app", requestID: "r1", definition: definition)
        let unchanged = try store.update(instanceID: "clip", expectedRevision: 2, value: .object(["items": .array([])]),
                                         itemID: "$app", requestID: "r1", definition: definition)
        XCTAssertEqual(unchanged.revision, 2)
    }

    @MainActor func testCancellationPropagatesToExecutorAndPersistsCancelledRun() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let draft = try platform.packages.stage(manifest(), files: [:])
        _ = try platform.packages.save(draft.id)
        let started = expectation(description: "executor started")
        platform.promptExecutor = { _ in
            started.fulfill()
            try await Task.sleep(nanoseconds: 5_000_000_000)
            return .init(outputs: ["answer": .string("should not finish")])
        }
        let task = Task { try await platform.run(gizmoID: "user.test", inputs: ["source": .init(kind: .inline, value: .string("x"))]) }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        do { _ = try await task.value; XCTFail("cancelled") } catch {}
        XCTAssertEqual(platform.runs.runs.last?.status, .cancelled)
        XCTAssertTrue(platform.runs.runs.last?.outputs.isEmpty == true)
        XCTAssertTrue(platform.activeRunIDs.isEmpty)
    }
}
