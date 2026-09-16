import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 12, request 5: "remind me in 20 minutes to stand up" had
/// no way to notify. The deliveries were clipboard, replace, speak, notes
/// and calendar, a note is silent, and osascript's display notification is
/// what the guide bans. notification is a delivery beside notes.
@MainActor
final class GizmoNotificationDeliveryTests: XCTestCase {
    private func reminder(delivery: GizmoDeliveryV2? = .notification) -> GizmoManifestV2 {
        .init(id: "user.standup", revision: "1", name: "Stand-up reminder", origin: .user, operations: [
            .init(id: "tick", outputs: [.init(name: "reminder", type: .text, required: false, delivery: delivery)],
                  execution: .init(runtime: .python, entry: "main.py")),
        ])
    }

    func testNotificationIsADeliveryTheSchemaTheCatalogAndTheGuideName() throws {
        XCTAssertTrue(GizmoDeliveryV2.allCases.contains(.notification))
        XCTAssertEqual(GizmoPlatform.capability(of: .notification), "delivery.notification")
        XCTAssertEqual(GizmoPlatform.delivery(of: "delivery.notification"), .notification)
        let contract = try XCTUnwrap(GizmoComponentCatalog.nativeCapabilities["delivery.notification"])
        XCTAssertEqual(contract.inputs.map(\.name), ["text"])
        XCTAssertEqual(contract.outputs.map(\.name), ["text"])
        XCTAssertTrue(GizmoComponentCatalog.permissions["<native capability>"]?.contains("delivery.notification") ?? false)
        XCTAssertNoThrow(try reminder().validate())
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(reminder()))
        XCTAssertEqual(GizmoPlatform.requestedCapabilities(reminder()), ["delivery.notification", "execution.trusted-local"], "consented to like the action it performs")
        let enumerated = try XCTUnwrap(GizmoWireSchemaV2.value()["$defs"]?["GizmoDeliveryV2"]?["enum"]?.arrayValue)
        XCTAssertTrue(enumerated.contains(.string("notification")))
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("clipboard, replace, speak, notes or notification (a macOS notification titled with the gizmo's name"))
        XCTAssertTrue(guide.contains("title for notification"))
        XCTAssertEqual(GizmateApp.gizmoDeliveryToasts[.notification], "notified")
    }

    func testTheExecutorPostsTheGizmosNameAndTheText() throws {
        let manifest = reminder()
        let action = GizmoOperationV2(id: "tick", inputs: [.init(name: "text", type: .text)], outputs: [.init(name: "text", type: .text)],
                                      execution: .init(runtime: .native, capability: "delivery.notification"))
        let context = GizmoExecutionContext(package: .init(manifest: manifest, directory: FileManager.default.temporaryDirectory), operation: action,
                                            runID: "r", inputs: ["text": .string("Time to stand up.")], workspace: FileManager.default.temporaryDirectory, scope: .init(), state: nil)
        var posted: [(String, String)] = []
        let result = try GizmoNativeExecutors.notify(context) { posted.append(($0, $1)) }
        XCTAssertEqual(posted.map(\.0), ["Stand-up reminder"])
        XCTAssertEqual(posted.map(\.1), ["Time to stand up."])
        XCTAssertEqual(result.outputs["text"], .string("Time to stand up."))
        XCTAssertEqual(result.receipt["title"], .string("Stand-up reminder"))
    }

    /// A run of a reminder's output goes through the same action, so a
    /// delivery's receipt says notified; a copy outside an app bundle says
    /// why it cannot, at staging, instead of aborting the process.
    func testADeliveryRunsTheActionAndAnUnbundledCopyRefusesAtStaging() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-notify-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        var posted: [String] = []
        platform.nativeExecutors["delivery.notification"] = { context in try GizmoNativeExecutors.notify(context) { title, _ in posted.append(title) } }
        platform.pythonExecutor = { _ in .init(outputs: ["reminder": .string("Time to stand up.")]) }
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: reminder()), "files": .object(["main.py": .string("print(1)\n")])]), sessionID: "mcp")
        let reply = try await host.handle("gizmos.run", params: .object(["gizmoID": .string("user.standup"), "draftID": try XCTUnwrap(staged["draftID"])]), sessionID: "mcp")
        XCTAssertEqual(posted, ["Stand-up reminder"])
        let delivery = try XCTUnwrap(reply["deliveries"]?.arrayValue?.first)
        XCTAssertEqual(delivery["delivery"], .string("notification"))
        XCTAssertEqual(delivery["delivered"], .bool(true))
        XCTAssertEqual(delivery["title"], .string("Stand-up reminder"))

        platform.unavailability["delivery.notification"] = { GizmateApp.notificationsNeedBundleReason }
        do {
            _ = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: reminder()), "files": .object(["main.py": .string("print(1)\n")])]), sessionID: "mcp")
            XCTFail("an unavailable delivery is refused at staging")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("outside an app bundle (swift run)"), error.localizedDescription)
        }
        XCTAssertTrue(GizmateApp.notificationsNeedBundleReason.contains("Run the packaged Gizmate.app"))
    }
}
