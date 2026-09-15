import Foundation
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class GizmoPlatformReviewTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
    }

    private func definition(_ id: String = "user.review", stateful: Bool = false) -> GizmoManifestV2 {
        var manifest = GizmoManifestV2(id: id, revision: "1", name: "Review", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "source", type: .text, acquisition: ["selection", "ask"])],
                outputs: [.init(name: "answer", type: .text)], execution: .init(runtime: .prompt, instruction: "Echo"))])
        if stateful { manifest.state = .init(defaultValue: .object(["text": .string("initial")])) }
        return manifest
    }

    @MainActor private func install(_ manifest: GizmoManifestV2, on platform: GizmoPlatform) throws {
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
    }

    @MainActor func testAcquisitionFallbackAuthorizesEveryAttemptAndDoesNotCatchCancellation() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try install(definition(), on: platform)
        var events: [String] = []
        platform.authorize = { _, capabilities in events.append(capabilities.sorted().joined()); return true }
        platform.acquire = { port in
            XCTAssertEqual(port.acquisition.count, 1)
            let provider = try XCTUnwrap(port.acquisition.first)
            events.append(provider)
            if provider == "selection" { throw GizmoPlatformError.missingInput("source") }
            return .init(value: .string("asked"))
        }
        platform.promptExecutor = { .init(outputs: ["answer": try XCTUnwrap($0.inputs["source"])]) }
        _ = try await platform.run(gizmoID: "user.review")
        XCTAssertEqual(events, ["input.selection", "selection", "input.ask", "ask"])
        events = []
        _ = try await platform.run(gizmoID: "user.review", inputs: ["source": .inline(.string("supplied"))])
        XCTAssertTrue(events.isEmpty)
        platform.acquire = { _ in events.append("cancel"); throw CancellationError() }
        do { _ = try await platform.run(gizmoID: "user.review"); XCTFail("cancelled") } catch is CancellationError {} catch { XCTFail("\(error)") }
        XCTAssertEqual(events, ["input.selection", "cancel"])
    }

    @MainActor func testOlderAcquisitionCannotReplaceNewerRequestOrStateSnapshot() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try install(definition(stateful: true), on: platform)
        platform.authorize = { _, _ in true }
        let acquiring = expectation(description: "older acquisition suspended")
        var resume: CheckedContinuation<GizmoAcquiredInput, Never>?
        platform.acquire = { _ in
            await withCheckedContinuation { continuation in resume = continuation; acquiring.fulfill() }
        }
        var seenOldState: GizmoValueV2?
        platform.promptExecutor = { context in
            let source = try XCTUnwrap(context.inputs["source"])
            if source == .string("old") { seenOldState = context.state?.value }
            return .init(outputs: ["answer": source], state: .object(["text": source]))
        }
        let old = Task { try await platform.run(gizmoID: "user.review", instanceID: "same", itemID: "row", requestID: "old") }
        await fulfillment(of: [acquiring], timeout: 2)
        XCTAssertEqual(try platform.states.state(instanceID: "same").requests["row"], "old")
        _ = try await platform.run(gizmoID: "user.review", inputs: ["source": .inline(.string("new"))], instanceID: "same", itemID: "row", requestID: "new")
        resume?.resume(returning: .init(value: .string("old")))
        do { _ = try await old.value; XCTFail("stale run must fail") } catch GizmoPlatformError.staleState {} catch { XCTFail("\(error)") }
        XCTAssertEqual(seenOldState?["text"], .string("initial"))
        XCTAssertEqual(try platform.states.state(instanceID: "same").value["text"], .string("new"))
        XCTAssertEqual(try platform.states.state(instanceID: "same").requests["row"], "new")
        XCTAssertEqual(platform.runs.runs.first(where: { $0.requestID == "old" })?.status, .failed)
    }

    @MainActor func testScopeNarrowingBlocksHistoricalArtifactsAndLateResults() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        try install(definition(), on: platform)
        platform.promptExecutor = { .init(outputs: ["answer": try XCTUnwrap($0.inputs["source"])]) }
        let a = try await platform.run(gizmoID: "user.review", inputs: ["source": .inline(.string("A"))])
        let b = try await platform.run(gizmoID: "user.review", inputs: ["source": .inline(.string("B"))])
        let refA = try XCTUnwrap(a.outputs["answer"])
        let refB = try XCTUnwrap(b.outputs["answer"])
        let host = GizmoHostTools(platform: platform)
        try host.attach([refA, refB], to: "session")
        try host.setScope(.init(artifactIDs: [refA.id]), for: "session")
        let started = expectation(description: "scoped execution suspended")
        var resume: CheckedContinuation<Void, Never>?
        platform.promptExecutor = { context in
            await withCheckedContinuation { continuation in resume = continuation; started.fulfill() }
            return .init(outputs: ["answer": try XCTUnwrap(context.inputs["source"])])
        }
        let request: GizmoValueV2 = .object(["gizmoID": .string("user.review"), "inputs": try .init(encoding: ["source": GizmoInputBindingV2.artifact(refA)])])
        let pending = Task { try await host.handle("gizmos.run", params: request, sessionID: "session") }
        await fulfillment(of: [started], timeout: 2)
        try host.setScope(.init(artifactIDs: [refB.id]), for: "session")
        resume?.resume()
        let result = try await pending.value
        let lateRun = try XCTUnwrap(result["run"]).decode(GizmoRunV2.self)
        let lateRef = try XCTUnwrap(lateRun.outputs["answer"])
        let listed = try await host.handle("artifacts.list", params: .object([:]), sessionID: "session")
        XCTAssertEqual(try listed.decode([GizmoArtifactV2].self).map(\.id), [refB.id])
        for ref in [refA, lateRef] {
            do { _ = try await host.handle("artifacts.read", params: .object(["id": .string(ref.id)]), sessionID: "session"); XCTFail("outside ceiling") } catch GizmoPlatformError.permissionRequired {} catch { XCTFail("\(error)") }
        }
        do { _ = try await host.handle("gizmos.run", params: request, sessionID: "session"); XCTFail("outside run ceiling") } catch GizmoPlatformError.permissionRequired {} catch { XCTFail("\(error)") }
        try host.attach([refA], to: "session")
        _ = try await host.handle("artifacts.read", params: .object(["id": .string(refA.id)]), sessionID: "session")
        platform.promptExecutor = { .init(outputs: ["answer": try XCTUnwrap($0.inputs["source"])]) }
        let created = try await host.handle("gizmos.run", params: request, sessionID: "session")
        let createdRun = try XCTUnwrap(created["run"]).decode(GizmoRunV2.self)
        _ = try await host.handle("artifacts.read", params: .object(["id": .string(try XCTUnwrap(createdRun.outputs["answer"]).id)]), sessionID: "session")
    }

    @MainActor func testDefaultExplicitAndDraftAppInstancesUseSameResolver() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform)
        for id in ["user.first", "user.second"] { try install(definition(id, stateful: true), on: platform) }
        for id in ["user.first", "user.second"] {
            _ = try await host.handle("state.update", params: .object(["gizmoID": .string(id), "instanceID": .string("shared"), "expectedRevision": .number(0), "value": .object(["text": .string(id)])]), sessionID: "home")
        }
        _ = try await host.handle("state.update", params: .object(["gizmoID": .string("user.first"), "expectedRevision": .number(0), "value": .object(["text": .string("saved default")])]), sessionID: "home")
        platform.promptExecutor = { context in
            .init(outputs: ["answer": context.state?.value["text"] ?? .string("no state")])
        }
        for (id, instance, expected) in [("user.first", "shared", "user.first"), ("user.second", "shared", "user.second"), ("user.first", "default", "saved default")] {
            var params: [String: GizmoValueV2] = ["gizmoID": .string(id), "inputs": try .init(encoding: ["source": GizmoInputBindingV2.inline(.string("x"))])]
            if instance != "default" { params["instanceID"] = .string(instance) }
            let result = try await host.handle("gizmos.run", params: .object(params), sessionID: "home")
            let run = try XCTUnwrap(result["run"]).decode(GizmoRunV2.self)
            XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["answer"])), .string(expected))
        }
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: definition("user.draft", stateful: true))]), sessionID: "home")
        let result = try await host.handle("gizmos.run", params: .object(["gizmoID": .string("user.draft"), "draftID": try XCTUnwrap(staged["draftID"]), "inputs": try .init(encoding: ["source": GizmoInputBindingV2.inline(.string("x"))])]), sessionID: "home")
        let run = try XCTUnwrap(result["run"]).decode(GizmoRunV2.self)
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["answer"])), .string("initial"))
        XCTAssertEqual(GizmoPlatform.appInstanceID(sessionID: "home", gizmoID: "user.first"), "home:user.first:default")
        XCTAssertNotEqual(GizmoPlatform.appInstanceID(sessionID: "a:b", gizmoID: "c"), GizmoPlatform.appInstanceID(sessionID: "a", gizmoID: "b:c"))
        do {
            _ = try await host.handle("state.update", params: .object(["gizmoID": .string("user.first"), "expectedRevision": .number(Double(Int.max)), "value": .object([:])]), sessionID: "home")
            XCTFail("rounded Int max must be rejected")
        } catch GizmoPlatformError.execution {} catch { XCTFail("\(error)") }
    }

    @MainActor func testDraftPreviewsNeverReadOrChangeInstalledAppState() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform)
        let installed = definition("user.preview", stateful: true)
        try install(installed, on: platform)
        var originals: [String: GizmoStateSnapshot] = [:]
        for instance in ["default", "shared"] {
            let id = GizmoPlatform.appInstanceID(sessionID: "home", gizmoID: installed.id, instanceID: instance)
            originals[id] = try platform.states.update(instanceID: id, expectedRevision: 0,
                value: .object(["text": .string("saved " + instance)]), definition: installed.state)
        }
        platform.promptExecutor = { context in
            .init(outputs: ["answer": context.state?.value["text"] ?? .null],
                  state: .object(["text": .string("preview changed")]))
        }
        for version in [1, 2] {
            var preview = installed
            preview.revision = String(version + 1)
            preview.state = .init(defaultValue: .object(["text": .string("draft default " + String(version))]), version: version)
            let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: preview)]), sessionID: "home")
            let draftID = try XCTUnwrap(staged["draftID"]?.stringValue)
            for instance in ["default", "shared"] {
                var params: [String: GizmoValueV2] = ["gizmoID": .string(installed.id), "draftID": .string(draftID),
                    "inputs": try .init(encoding: ["source": GizmoInputBindingV2.inline(.string("x"))])]
                if instance != "default" { params["instanceID"] = .string(instance) }
                let result = try await host.handle("gizmos.run", params: .object(params), sessionID: "home")
                let run = try XCTUnwrap(result["run"]).decode(GizmoRunV2.self)
                XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["answer"])), .string("draft default " + String(version)))
                let previewID = GizmoPlatform.appInstanceID(sessionID: "home", gizmoID: installed.id, instanceID: instance, draftID: draftID)
                XCTAssertEqual(try platform.states.state(instanceID: previewID, definition: preview.state).value["text"], .string("preview changed"))
                for (id, original) in originals { XCTAssertEqual(try platform.states.state(instanceID: id, definition: installed.state), original) }
            }
        }
        let newDraft = definition("user.new-preview", stateful: true)
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: newDraft)]), sessionID: "home")
        _ = try await host.handle("gizmos.run", params: .object(["gizmoID": .string(newDraft.id), "draftID": try XCTUnwrap(staged["draftID"]),
            "inputs": try .init(encoding: ["source": GizmoInputBindingV2.inline(.string("x"))])]), sessionID: "home")
        let installedID = GizmoPlatform.appInstanceID(sessionID: "home", gizmoID: newDraft.id)
        XCTAssertNil(platform.states.states[installedID])
        XCTAssertFalse(FileManager.default.fileExists(atPath: platform.states.directory.appendingPathComponent(GizmoDisk.key(installedID) + ".json").path))
        XCTAssertNotEqual(GizmoPlatform.appInstanceID(sessionID: "home", gizmoID: installed.id, instanceID: "shared:draft:x"),
                          GizmoPlatform.appInstanceID(sessionID: "home", gizmoID: installed.id, instanceID: "shared", draftID: "x"))
        XCTAssertNotEqual(GizmoPlatform.appInstanceID(sessionID: "home", gizmoID: installed.id, draftID: "a:b"),
                          GizmoPlatform.appInstanceID(sessionID: "home", gizmoID: installed.id, draftID: "a%3Ab"))
    }

    @MainActor func testSetupAndWorkspaceFailuresPersistFailedRuns() async throws {
        for failure in ["State", "Workspaces"] {
            let directory = try root()
            defer { try? FileManager.default.removeItem(at: directory) }
            let platform = GizmoPlatform(root: directory)
            try install(definition(stateful: true), on: platform)
            try Data("blocked".utf8).write(to: directory.appendingPathComponent(failure))
            do {
                _ = try await platform.run(gizmoID: "user.review", inputs: ["source": .inline(.string("x"))], instanceID: "instance")
                XCTFail("setup should fail")
            } catch {}
            XCTAssertEqual(platform.runs.runs.count, 1)
            XCTAssertEqual(platform.runs.runs.first?.status, .failed)
            XCTAssertTrue(platform.activeRunIDs.isEmpty)
            XCTAssertEqual(GizmoRunStore(directory: platform.runs.directory).runs.first?.status, .failed)
        }
    }

    @MainActor func testFastExitingProcessCannotReturnOversizedLogs() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("fake-uv")
        try Data("#!/bin/sh\nexec /usr/bin/head -c 1048577 /dev/zero\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
        let platform = GizmoPlatform(root: directory.appendingPathComponent("Platform"))
        var manifest = definition()
        manifest.operations[0].inputs = []
        manifest.operations[0].execution = .init(runtime: .python, entry: "main.py", config: ["timeoutSeconds": .number(1e100)])
        let draft = try platform.packages.stage(manifest, files: ["main.py": Data("pass".utf8)])
        _ = try platform.packages.save(draft.id)
        platform.pythonExecutor = { try await GizmoPythonExecutor.execute($0, uv: executable) }
        do {
            _ = try await platform.run(gizmoID: manifest.id, scope: .init(capabilities: ["execution.trusted-local"]))
            XCTFail("oversized log should fail")
        } catch GizmoPlatformError.execution(let message) {
            XCTAssertTrue(message.contains("log limit"))
        } catch { XCTFail("unexpected failure: \(error)") }
        XCTAssertEqual(platform.runs.runs.first?.status, .failed)
    }

    func testPythonTimeoutAndFinishedLogBounds() throws {
        XCTAssertEqual(GizmoPythonExecutor.timeoutSeconds(1e100), 900)
        XCTAssertEqual(GizmoPythonExecutor.timeoutSeconds(-1e100), 5)
        XCTAssertEqual(GizmoPythonExecutor.timeoutSeconds(nil), 120)
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("finished.log")
        try Data(repeating: 65, count: 1024 * 1024 + 1).write(to: file)
        XCTAssertThrowsError(try GizmoPythonExecutor.readLogs(file))
        try Data("small log".utf8).write(to: file)
        XCTAssertEqual(try GizmoPythonExecutor.readLogs(file), "small log")
    }
}
