import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 7, N5: capabilities_list offered calendar.events on a build
/// that cannot ask for Calendar access, so the resident staged, previewed,
/// failed, and could not be activated. A capability this copy cannot serve
/// says so in the listing, with the reason, and gizmos_stage refuses it with
/// the same reason. An acquisition the copy cannot serve right now is named
/// in the same map but still stages: the person can turn the setting on.
@MainActor
final class GizmoCapabilityAvailabilityTests: XCTestCase {
    private let calendarReason = "Calendar can only be read or written from the packaged Gizmate.app, which carries the Calendar usage description macOS requires; this build cannot ask for access."
    private let screenReason = "Screen Recording is off for Gizmate, so a screen area cannot be captured."

    private func makeHost() throws -> (GizmoHostTools, GizmoPlatform, URL) {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-availability-\(UUID().uuidString)"))
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        return (host, platform, directory)
    }

    private func calendarManifest(id: String = "user.next-events") -> GizmoManifestV2 {
        .init(id: id, revision: "1", name: "Next events", origin: .user,
              operations: [.init(id: "refresh", outputs: [.init(name: "text", type: .text)],
                                 execution: .init(runtime: .native, capability: "calendar.events"), capabilities: ["calendar.events"])])
    }

    private func screenshotManifest() -> GizmoManifestV2 {
        .init(id: "user.read-screen", revision: "1", name: "Read screen", origin: .user,
              operations: [.init(id: "run", inputs: [.init(name: "image", type: .image, acquisition: ["screenshot"])],
                                 outputs: [.init(name: "text", type: .text)],
                                 execution: .init(runtime: .native, capability: "capture.extract"), capabilities: ["capture.extract"])])
    }

    func testTheListingSaysWhichCapabilitiesThisCopyCanServe() async throws {
        let (host, platform, _) = try makeHost()
        platform.unavailability["calendar.events"] = { [calendarReason] in calendarReason }
        platform.unavailability["screenshot"] = { [screenReason] in screenReason }

        let listed = try await host.handle("capabilities.list", params: .object([:]), sessionID: "mcp")
        let calendar = try XCTUnwrap(listed["native"]?["calendar.events"])
        XCTAssertEqual(calendar["available"], .bool(false))
        XCTAssertEqual(calendar["reason"], .string(calendarReason))
        XCTAssertNotNil(calendar["summary"], "the contract is still there beside the availability")
        let extract = try XCTUnwrap(listed["native"]?["capture.extract"])
        XCTAssertEqual(extract["available"], .bool(true))
        XCTAssertNil(extract["reason"])
        XCTAssertEqual(listed["unavailable"], .object(["calendar.events": .string(calendarReason), "screenshot": .string(screenReason)]))
        XCTAssertTrue(listed["acquisitions"]?.arrayValue?.contains(.string("screenshot")) == true, "the acquisition is still listed; the map says it cannot be served now")
    }

    func testEverythingIsAvailableWhenNothingSaysOtherwise() async throws {
        let (host, _, _) = try makeHost()
        let listed = try await host.handle("capabilities.list", params: .object([:]), sessionID: "mcp")
        for (name, entry) in listed["native"]?.objectValue ?? [:] {
            XCTAssertEqual(entry["available"], .bool(true), name)
            XCTAssertNil(entry["reason"], name)
        }
        XCTAssertEqual(listed["unavailable"], .object([:]))
    }

    func testStagingRefusesAnUnavailableCapabilityWithTheSameReason() async throws {
        let (host, platform, _) = try makeHost()
        platform.unavailability["calendar.events"] = { [calendarReason] in calendarReason }
        do {
            _ = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: calendarManifest()), "files": .object([:])]), sessionID: "mcp")
            XCTFail("a capability this copy cannot run must not stage")
        } catch {
            let message = error.localizedDescription
            XCTAssertTrue(message.contains("calendar.events"), message)
            XCTAssertTrue(message.contains(calendarReason), "the refusal carries the listing's reason: \(message)")
            XCTAssertTrue(message.contains("capabilities_list"), message)
        }
        // Available again (the packaged app, or the person turned it on): it stages.
        platform.unavailability["calendar.events"] = { nil }
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: calendarManifest()), "files": .object([:])]), sessionID: "mcp")
        XCTAssertNotNil(staged["draftID"])
    }

    /// A record output's delivery calendar runs calendar.createEvent, so a
    /// copy that cannot write Calendar refuses the prompt that carries it too,
    /// by the output and its delivery: the manifest never names the
    /// capability (tester1 round 11, N3).
    func testStagingRefusesADeliveryWhoseActionIsUnavailableWithTheSameReason() async throws {
        let (host, platform, _) = try makeHost()
        platform.unavailability["calendar.createEvent"] = { [calendarReason] in calendarReason }
        let manifest = GizmoManifestV2(id: "user.selection-to-event", revision: "1", name: "Selection to event", origin: .user,
            operations: [.init(id: "extract", inputs: [.init(name: "text", type: .text, acquisition: ["selection"])],
                               outputs: [.init(name: "event", type: .record, delivery: .calendar)],
                               execution: .init(runtime: .prompt, instruction: "Fill the event."))])
        do {
            _ = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object([:])]), sessionID: "mcp")
            XCTFail("a delivery this copy cannot run must not stage")
        } catch {
            let message = error.localizedDescription
            XCTAssertTrue(message.hasPrefix("output \"event\" of operation \"extract\" has delivery calendar, which runs calendar.createEvent"), message)
            XCTAssertTrue(message.contains(calendarReason), message)
            XCTAssertTrue(message.contains("Remove the delivery, or keep the record"), message)
        }
        platform.unavailability["calendar.createEvent"] = { nil }
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object([:])]), sessionID: "mcp")
        XCTAssertNotNil(staged["draftID"])
    }

    func testAnAcquisitionTheCopyCannotServeNowStillStages() async throws {
        let (host, platform, _) = try makeHost()
        platform.unavailability["screenshot"] = { [screenReason] in screenReason }
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: screenshotManifest()), "files": .object([:])]), sessionID: "mcp")
        XCTAssertNotNil(staged["draftID"], "Screen Recording is the person's switch; the run asks, staging does not refuse")
    }

    func testTheGuideAndTheCatalogSaySo() {
        XCTAssertTrue(MCPInstructions.text.contains("Each native capability says available, with a reason when it is false"))
        XCTAssertTrue(MCPInstructions.text.contains("gizmos_stage refuses one that is unavailable on this copy of Gizmate"))
        let entry = MCPToolCatalog.tools.first { $0.method == "capabilities.list" }
        XCTAssertTrue(entry?.description.contains("available") == true)
    }
}
