import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester2 round 3, sections 1 and 5: a prompt gizmo run from the ring or
/// its shortcut sat at "Waiting for input…" with an empty source, behind an
/// "Allow One-Line Summary?" card. The gesture had already tried the
/// selection before any Gizmate window was key and found nothing; the run
/// then tried `selection` a second time, now behind the progress panel, so
/// it asked consent for a read that could only inspect Gizmate itself,
/// and only after that fell to `ask`. A provider the gesture tried is not
/// tried again.
@MainActor
final class GizmoGestureAcquisitionTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-gesture-acquisition-\(UUID().uuidString)"))
    }

    private var manifest: GizmoManifestV2 {
        .init(id: "user.summary", revision: "1", name: "One-Line Summary", origin: .user,
              operations: [.init(id: "run", inputs: [.init(name: "source", type: .text, acquisition: ["selection", "ask"])],
                                 outputs: [.init(name: "summary", type: .text)],
                                 execution: .init(runtime: .prompt, instruction: "Summarize"))])
    }

    func testTheGestureReportsTheSelectionItAlreadyTriedForAnUnboundPort() {
        XCTAssertEqual(GizmateApp.gestureTriedAcquisitions(manifest, inputs: [:]), ["selection"])
        XCTAssertEqual(GizmateApp.gestureTriedAcquisitions(manifest, inputs: ["source": .inline(.string("Expert tool for"))]), [])
    }

    func testARunSkipsTheProviderTheGestureTriedAndAsksAtOnce() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        var asked: [Set<String>] = []
        platform.authorizePackage = { _, missing in asked.append(missing); return true }
        var attempted: [String] = []
        platform.acquire = { port in
            attempted.append(port.acquisition.first ?? "?")
            return .init(value: .string("typed instead"))
        }
        platform.promptExecutor = { context in .init(outputs: ["summary": context.inputs["source"] ?? .null]) }

        var scope = GizmoRunScope()
        scope.triedAcquisitions = ["selection"]
        let run = try await platform.run(gizmoID: manifest.id, scope: scope)

        XCTAssertEqual(run.status, .succeeded)
        XCTAssertEqual(attempted, ["ask"], "selection was tried by the gesture; a second try behind a key window reads Gizmate")
        XCTAssertFalse(asked.contains { $0.contains("input.selection") }, "no consent card for a read that cannot succeed: \(asked)")
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["summary"])), .string("typed instead"))
    }

    func testARunWithNothingTriedStillStartsWithTheSelection() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        platform.authorizePackage = { _, _ in true }
        var attempted: [String] = []
        platform.acquire = { port in
            attempted.append(port.acquisition.first ?? "?")
            return .init(value: .string("selected"))
        }
        platform.promptExecutor = { context in .init(outputs: ["summary": context.inputs["source"] ?? .null]) }
        _ = try await platform.run(gizmoID: manifest.id)
        XCTAssertEqual(attempted, ["selection"], "a run over MCP or from a surface has tried nothing yet")
    }
}
