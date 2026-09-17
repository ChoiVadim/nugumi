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
    private final class Created: @unchecked Sendable { var drafts: [CalendarEventDraft] = [] }

    private struct StubSource: CalendarEventSource {
        var access = true
        var events: [CalendarEventRecord] = []
        var asked: [(Date, Date)] = []
        var created = Created()
        func requestAccess() async -> Bool { access }
        func events(from start: Date, to end: Date) async throws -> [CalendarEventRecord] {
            events.filter { $0.start >= start && $0.start < end }
        }
        func createEvent(_ draft: CalendarEventDraft) async throws -> CalendarEventRecord {
            created.drafts.append(draft)
            return .init(id: "evt-\(created.drafts.count)", title: draft.title, calendar: draft.calendar ?? "Default",
                         start: draft.start, end: draft.end, location: draft.location)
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

    // MARK: calendar.createEvent, and delivery calendar

    /// tester1 round 10, request 6: "turn the selection into a calendar
    /// event" could not build; the model had no way to write a calendar, and
    /// operations never chain. The catalog gains calendar.createEvent, one
    /// record in; and a prompt's record output may carry delivery calendar,
    /// so the text-to-fields step and the write are one run of one gizmo.
    private func creator(config: [String: GizmoValueV2] = [:]) -> GizmoManifestV2 {
        .init(id: "user.add-event", revision: "1", name: "Add event", origin: .user,
              operations: [.init(id: "add", inputs: [.init(name: "event", type: .record)],
                                 outputs: [.init(name: "eventID", type: .text), .init(name: "text", type: .text)],
                                 execution: .init(runtime: .native, capability: "calendar.createEvent", config: config),
                                 capabilities: ["calendar.createEvent"])])
    }

    private func extractor(output: GizmoPortV2) -> GizmoManifestV2 {
        .init(id: "user.selection-to-event", revision: "1", name: "Selection to event", origin: .user,
              operations: [.init(id: "extract", inputs: [.init(name: "text", type: .text, acquisition: ["selection"])],
                                 outputs: [output], execution: .init(runtime: .prompt, instruction: "Return {\"event\": {\"title\", \"start\", \"end\"}}"))])
    }

    private func event(_ fields: [String: GizmoValueV2]) -> [String: GizmoValueV2] { ["event": .object(fields)] }

    private func context(_ manifest: GizmoManifestV2, inputs: [String: GizmoValueV2], directory: URL) -> GizmoExecutionContext {
        .init(package: .init(manifest: manifest, directory: directory), operation: manifest.operations[0], runID: "r",
              inputs: inputs, workspace: directory, scope: .init(), state: nil)
    }

    private func local(_ string: String) -> Date {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.date(from: string)!
    }

    func testTheCatalogOffersCreateEventTakingOneRecordAndADeliveryThatRunsIt() throws {
        let contract = try XCTUnwrap(GizmoComponentCatalog.nativeCapabilities["calendar.createEvent"])
        XCTAssertEqual(contract.inputs.map { ($0.name, $0.types) }.map { "\($0.0):\($0.1.map(\.rawValue))" }, ["event:[\"record\"]"])
        XCTAssertEqual(Set(contract.outputs.map(\.name)), ["eventID", "text"])
        XCTAssertEqual(Array(contract.config.keys), ["calendar"])
        XCTAssertNotNil(GizmoComponentCatalog.permissions["calendar.createEvent"])
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(creator(config: ["calendar": .string("Work")])))
        XCTAssertEqual(GizmoPlatform.capability(of: .calendar), "calendar.createEvent", "the delivery runs the same native action")

        let chained = extractor(output: .init(name: "event", type: .record, delivery: .calendar))
        XCTAssertNoThrow(try chained.validate())
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(chained))
        XCTAssertThrowsError(try extractor(output: .init(name: "event", type: .text, delivery: .calendar)).validate()) { error in
            XCTAssertTrue(error.localizedDescription.contains("one record"), error.localizedDescription)
        }
        XCTAssertThrowsError(try extractor(output: .init(name: "event", type: .record, delivery: .clipboard)).validate()) { error in
            XCTAssertTrue(error.localizedDescription.contains("one text, markdown or image"), error.localizedDescription)
        }
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("delivery calendar"), GizmoComponentCatalog.authoringGuide)
    }

    func testAnEventRecordBecomesACalendarEventWithItsFieldsAndDefaults() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-calendar-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = StubSource()
        let fields = event(["title": .string("Lunch with Jordan"), "start": .string("2026-09-25T12:30"), "durationMinutes": .number(90),
                            "location": .string("Hanok Garden, Seongsu"), "notes": .string("about an hour and a half")])
        let result = try await GizmoNativeExecutors.createCalendarEvent(context(creator(config: ["calendar": .string("Work")]), inputs: fields, directory: directory),
                                                                        source: source, canAsk: true)
        let draft = try XCTUnwrap(source.created.drafts.first)
        XCTAssertEqual(draft.title, "Lunch with Jordan")
        XCTAssertEqual(draft.start, local("2026-09-25 12:30"), "a start without a zone is local time")
        XCTAssertEqual(draft.end, local("2026-09-25 14:00"), "durationMinutes fills the end")
        XCTAssertEqual(draft.calendar, "Work", "the config's calendar")
        XCTAssertEqual(draft.location, "Hanok Garden, Seongsu")
        XCTAssertEqual(draft.notes, "about an hour and a half")
        XCTAssertFalse(draft.allDay)
        XCTAssertEqual(result.outputs["eventID"], .string("evt-1"))
        let text = try XCTUnwrap(result.outputs["text"]?.stringValue)
        XCTAssertTrue(text.contains("Lunch with Jordan") && text.contains("Work"), text)
        XCTAssertEqual(result.logs, text, "the Ring's confirmation for a tool with no outputs")
    }

    func testEndBeatsDurationTheRecordsCalendarBeatsTheConfigsAndADateAloneIsAllDay() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-calendar-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = StubSource()
        _ = try await GizmoNativeExecutors.createCalendarEvent(context(creator(config: ["calendar": .string("Work")]),
            inputs: event(["title": .string("Dentist"), "start": .string("2026-10-02 16:00"), "end": .string("2026-10-02 16:45"), "durationMinutes": .number(5), "calendar": .string("Home")]),
            directory: directory), source: source, canAsk: true)
        _ = try await GizmoNativeExecutors.createCalendarEvent(context(creator(), inputs: event(["title": .string("Standup"), "start": .string("2026-10-03T09:00:00+09:00")]), directory: directory),
                                                               source: source, canAsk: true)
        _ = try await GizmoNativeExecutors.createCalendarEvent(context(creator(), inputs: event(["title": .string("Holiday"), "start": .string("2026-10-09")]), directory: directory),
                                                               source: source, canAsk: true)
        XCTAssertEqual(source.created.drafts.count, 3)
        XCTAssertEqual(source.created.drafts[0].end, local("2026-10-02 16:45"), "an end given wins over a duration")
        XCTAssertEqual(source.created.drafts[0].calendar, "Home", "the record's calendar wins over the config's")
        XCTAssertEqual(source.created.drafts[1].start, ISO8601DateFormatter().date(from: "2026-10-03T09:00:00+09:00"), "a zone given is honoured")
        XCTAssertEqual(source.created.drafts[1].end.timeIntervalSince(source.created.drafts[1].start), 3600, "an hour by default")
        XCTAssertNil(source.created.drafts[1].calendar, "no calendar named: the person's default")
        XCTAssertTrue(source.created.drafts[2].allDay, "a date with no time is an all-day event")
    }

    func testAMissingTitleOrAnUnreadableStartIsNamedWithWhatIsAccepted() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-calendar-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        for (fields, word) in [(event(["start": .string("2026-10-02T16:00")]), "title"),
                               (event(["title": .string("Lunch"), "start": .string("next Friday at 12:30")]), "start"),
                               (event(["title": .string("Lunch")]), "start")] {
            do {
                _ = try await GizmoNativeExecutors.createCalendarEvent(context(creator(), inputs: fields, directory: directory), source: StubSource(), canAsk: true)
                XCTFail("\(word) must be named")
            } catch {
                let message = error.localizedDescription
                XCTAssertTrue(message.contains("\"\(word)\""), message)
                if word == "start" { XCTAssertTrue(message.contains("2026-"), "the accepted shape is shown: \(message)") }
            }
        }
    }

    func testDeniedAccessAndABuildThatCannotAskAreNamedForAWriteToo() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-calendar-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let fields = event(["title": .string("Lunch"), "start": .string("2026-10-02T16:00")])
        var denied = StubSource(); denied.access = false
        do {
            _ = try await GizmoNativeExecutors.createCalendarEvent(context(creator(), inputs: fields, directory: directory), source: denied, canAsk: true)
            XCTFail("denied access must throw")
        } catch { XCTAssertEqual(error as? GizmoPlatformError, .permissionRequired("Calendar")) }
        do {
            _ = try await GizmoNativeExecutors.createCalendarEvent(context(creator(), inputs: fields, directory: directory), source: StubSource(), canAsk: false)
            XCTFail("a build without the usage description must not touch EventKit")
        } catch { XCTAssertTrue(error.localizedDescription.contains("Gizmate.app"), error.localizedDescription) }
    }

    /// The whole request as one run: the prompt fills the record from the
    /// selection, and the record's delivery adds the event.
    func testAPromptWhoseRecordOutputCarriesDeliveryCalendarAddsTheEventInTheSameRun() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-calendar-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let manifest = extractor(output: .init(name: "event", type: .record, delivery: .calendar))
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        let record: GizmoValueV2 = .object(["title": .string("Lunch with Jordan"), "start": .string("2026-09-25T12:30"), "end": .string("2026-09-25T14:00")])
        platform.promptExecutor = { _ in .init(outputs: ["event": record]) }
        var received: [GizmoValueV2] = []
        platform.nativeExecutors["calendar.createEvent"] = { context in
            received.append(context.inputs["event"] ?? .null)
            return .init(outputs: ["eventID": .string("evt-9"), "text": .string("Added.")], receipt: ["eventID": .string("evt-9")])
        }
        var scope = GizmoRunScope(capabilities: GizmoPlatform.requestedCapabilities(manifest), sessionID: "mcp")
        scope.headless = true
        let run = try await platform.run(gizmoID: manifest.id, operationID: "extract", inputs: ["text": .inline(.string("lunch next Friday 12:30 at Hanok Garden"))], scope: scope)
        XCTAssertEqual(run.status, .succeeded, run.error ?? "")
        XCTAssertEqual(received, [record], "the delivery hands the native action the record, under its own input name")
        XCTAssertEqual(platform.deliveries[run.id], [.init(output: "event", delivery: "calendar", delivered: true, detail: ["eventID": .string("evt-9")])])
        XCTAssertTrue(GizmoPlatform.requestedCapabilities(manifest).contains("calendar.createEvent"), "the delivery is the capability the run asks for")
    }
}
