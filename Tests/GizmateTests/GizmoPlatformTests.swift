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
        try Data([1, 2, 3]).write(to: source)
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
        XCTAssertEqual(run.inputs["source"]?.kind, .artifact)
        try FileManager.default.removeItem(at: files)
        let restarted = GizmoArtifactStore(directory: platform.artifacts.directory)
        let output = try restarted.value(XCTUnwrap(run.outputs["answer"]))
        let outputPath = try XCTUnwrap(output["path"]?.stringValue)
        XCTAssertEqual(try String(contentsOfFile: outputPath, encoding: .utf8), "durable")
        let input = try restarted.value(XCTUnwrap(run.inputs["source"]?.artifact))
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(input["path"]?.stringValue)))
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
