import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 6, N2: a python gizmo cannot read Calendar, and trying
/// raised a macOS prompt on the person's screen from a preview they never
/// started. The closed catalog grows for exactly this: calendar.events is
/// a native capability backed by EventKit in the app, which asks Calendar
/// permission at first use, from the app, visibly.
@MainActor
final class GizmoCalendarTests: XCTestCase {
    private struct StubSource: CalendarEventSource {
        var access = true
        var events: [CalendarEventRecord] = []
        var asked: [(Date, Date)] = []
        func requestAccess() async -> Bool { access }
        func events(from start: Date, to end: Date) async throws -> [CalendarEventRecord] {
            events.filter { $0.start >= start && $0.start < end }
        }
    }

    private let now = ISO8601DateFormatter().date(from: "2026-09-16T09:00:00Z")!

    private func event(_ title: String, at hour: Double, calendar: String = "Work", location: String? = nil) -> CalendarEventRecord {
        .init(id: title.lowercased(), title: title, calendar: calendar,
              start: now.addingTimeInterval(hour * 3600), end: now.addingTimeInterval(hour * 3600 + 1800), location: location)
    }

    private func manifest(config: [String: GizmoValueV2] = [:]) -> GizmoManifestV2 {
        .init(id: "user.next-events", revision: "1", name: "Next events", origin: .user, experience: .app,
              operations: [.init(id: "refresh",
                                 outputs: [.init(name: "events", type: .table), .init(name: "text", type: .text)],
                                 execution: .init(runtime: .native, capability: "calendar.events", config: config),
                                 capabilities: ["calendar.events"])],
              views: [.init(id: "list", component: "table", bindings: ["content": .init(source: .output, operation: "refresh", name: "events")])],
              lifecycle: .init(onMount: "refresh", onInterval: "refresh", intervalSeconds: 300))
    }

    private func context(_ manifest: GizmoManifestV2, directory: URL) -> GizmoExecutionContext {
        .init(package: .init(manifest: manifest, directory: directory), operation: manifest.operations[0], runID: "r",
              inputs: [:], workspace: directory, scope: .init(), state: nil)
    }

    func testTheCatalogOffersCalendarEventsAndTheNextThreeEventsResidentBuilds() throws {
        let contract = try XCTUnwrap(GizmoComponentCatalog.nativeCapabilities["calendar.events"])
        XCTAssertEqual(contract.inputs.map(\.name), [])
        XCTAssertEqual(Set(contract.outputs.map(\.name)), ["events", "text"])
        XCTAssertEqual(Set(contract.config.keys), ["hours", "days", "limit"])
        XCTAssertTrue(GizmoComponentCatalog.permissions.keys.contains("calendar.events"))
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest(config: ["days": .number(2), "limit": .number(3)])))
        XCTAssertNoThrow(try manifest().validate())
    }

    func testEventsInTheWindowComeBackAsATableAndALineEach() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-calendar-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        var source = StubSource()
        source.events = [event("Standup", at: 1, location: "Room 2"), event("Lunch", at: 4, calendar: "Home"), event("Retro", at: 30), event("Later", at: 3)]
        let manifest = manifest(config: ["hours": .number(24), "limit": .number(2)])
        let result = try await GizmoNativeExecutors.calendarEvents(context(manifest, directory: directory), source: source, now: now, canAsk: true)

        let table = try XCTUnwrap(result.outputs["events"]).decode(GizmoTableValueV2.self)
        XCTAssertEqual(table.columns.map(\.name), ["title", "start", "end", "calendar", "location"])
        XCTAssertEqual(table.rows.map(\.id), ["standup", "later"], "sorted by start, within 24 hours, capped at the limit")
        XCTAssertEqual(table.rows[0].values["location"], .string("Room 2"))
        XCTAssertEqual(table.rows[0].values["calendar"], .string("Work"))
        XCTAssertEqual(table.rows[0].values["start"], .string(ISO8601DateFormatter().string(from: now.addingTimeInterval(3600))))
        let text = try XCTUnwrap(result.outputs["text"]?.stringValue)
        XCTAssertTrue(text.contains("Standup") && text.contains("Later") && !text.contains("Retro"), text)
    }

    func testAWindowInDaysAndAnEmptyWindowSaySo() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-calendar-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        var source = StubSource()
        source.events = [event("Retro", at: 30)]
        let twoDays = try await GizmoNativeExecutors.calendarEvents(context(manifest(config: ["days": .number(2)]), directory: directory), source: source, now: now, canAsk: true)
        XCTAssertEqual(try XCTUnwrap(twoDays.outputs["events"]).decode(GizmoTableValueV2.self).rows.count, 1)
        let today = try await GizmoNativeExecutors.calendarEvents(context(manifest(), directory: directory), source: source, now: now, canAsk: true)
        XCTAssertEqual(try XCTUnwrap(today.outputs["events"]).decode(GizmoTableValueV2.self).rows.count, 0, "the default window is 24 hours")
        XCTAssertEqual(today.outputs["text"], .string("No events in the next 24 hours."))
    }

    func testDeniedAccessAndABuildThatCannotAskAreNamedNotSwallowed() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-calendar-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        var denied = StubSource(); denied.access = false
        do {
            _ = try await GizmoNativeExecutors.calendarEvents(context(manifest(), directory: directory), source: denied, now: now, canAsk: true)
            XCTFail("denied access must throw")
        } catch { XCTAssertEqual(error as? GizmoPlatformError, .permissionRequired("Calendar")) }
        do {
            _ = try await GizmoNativeExecutors.calendarEvents(context(manifest(), directory: directory), source: StubSource(), now: now, canAsk: false)
            XCTFail("a build without the usage description must not touch EventKit")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("Gizmate.app"), error.localizedDescription)
        }
    }
}
