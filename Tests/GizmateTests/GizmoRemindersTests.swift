import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// Calendar was the only thing of the person's the catalog could reach, so
/// "what do I have to do today" and "remind me to renew the passport" had no
/// shape. A reminder is not a short event: it has a title and, usually, no
/// date at all, and a list that left the undated ones out would answer the
/// wrong question.
@MainActor
final class GizmoRemindersTests: XCTestCase {
    private final class StubReminders: ReminderSource, @unchecked Sendable {
        var granted = true
        var open: [ReminderRecord] = []
        var created: ReminderDraft?
        var asked: (start: Date, end: Date, undated: Bool)?

        func requestAccess() async -> Bool { granted }
        func reminders(from start: Date, to end: Date, undated: Bool) async throws -> [ReminderRecord] {
            asked = (start, end, undated)
            return undated ? open : open.filter { $0.due != nil }
        }
        func createReminder(_ draft: ReminderDraft) async throws -> ReminderRecord {
            created = draft
            return .init(id: "R1", title: draft.title, list: draft.list ?? "Reminders", due: draft.due, notes: draft.notes)
        }
    }

    private func context(_ capability: String, inputs: [String: GizmoValueV2] = [:],
                         outputs: [String], config: [String: GizmoValueV2] = [:]) -> GizmoExecutionContext {
        let operation = GizmoOperationV2(
            id: "run", inputs: inputs.keys.sorted().map { .init(name: $0, type: .record) },
            outputs: outputs.map { .init(name: $0, type: $0 == "reminders" ? .table : .text) },
            execution: .init(runtime: .native, capability: capability, config: config),
            capabilities: [capability])
        let manifest = GizmoManifestV2(id: "user.todo", revision: "1", name: "Todo", origin: .user,
                                       operations: [operation], capabilities: [capability])
        return .init(package: .init(manifest: manifest, directory: URL(fileURLWithPath: "/tmp")),
                     operation: operation, runID: "r", inputs: inputs,
                     workspace: URL(fileURLWithPath: "/tmp"), scope: .init(), state: nil)
    }

    private func date(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: text)!
    }

    func testTitleIsRequiredAndADueThatIsNotADateIsRefusedByName() throws {
        let draft = try ReminderDraft(record: .object(["title": .string("Renew passport"), "due": .string("2026-09-25T09:00:00+09:00")]), config: [:])
        XCTAssertEqual(draft.title, "Renew passport")
        XCTAssertEqual(draft.due, date("2026-09-25T09:00:00+09:00"))

        let undated = try ReminderDraft(record: .object(["title": .string("Buy milk")]), config: [:])
        XCTAssertNil(undated.due, "a reminder with no date is the ordinary kind, not an error")

        XCTAssertThrowsError(try ReminderDraft(record: .object(["due": .string("2026-09-25")]), config: [:])) { error in
            XCTAssertTrue(error.localizedDescription.contains("has no \"title\""), error.localizedDescription)
        }
        XCTAssertThrowsError(try ReminderDraft(record: .object(["title": .string("x"), "due": .string("next Friday")]), config: [:])) { error in
            XCTAssertTrue(error.localizedDescription.contains("is not a date"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("leave it out"), error.localizedDescription)
        }
        XCTAssertThrowsError(try ReminderDraft(record: .string("Buy milk"), config: [:])) { error in
            XCTAssertTrue(error.localizedDescription.contains(ReminderDraft.shape), error.localizedDescription)
        }
        let listed = try ReminderDraft(record: .object(["title": .string("x"), "list": .string("Work")]), config: ["list": .string("Home")])
        XCTAssertEqual(listed.list, "Work", "the record's own list wins over config")
        let fallback = try ReminderDraft(record: .object(["title": .string("x")]), config: ["list": .string("Home")])
        XCTAssertEqual(fallback.list, "Home")
    }

    func testTheListIsDatedSoonestFirstThenTheOnesWithNoDate() async throws {
        let source = StubReminders()
        let now = date("2026-09-17T09:00:00+09:00")
        source.open = [
            .init(id: "3", title: "Water the plants", list: "Home", due: nil, notes: nil),
            .init(id: "2", title: "Call the dentist", list: "Home", due: date("2026-09-17T15:00:00+09:00"), notes: nil),
            .init(id: "1", title: "Send the invoice", list: "Work", due: date("2026-09-17T11:00:00+09:00"), notes: "net 30"),
            .init(id: "4", title: "Alphabetically after", list: "Home", due: nil, notes: nil),
        ]
        let result = try await GizmoNativeExecutors.reminders(
            context("reminders.list", outputs: ["reminders", "text"]), source: source, now: now, canAsk: true)
        let table = try XCTUnwrap(result.outputs["reminders"]).decodeTable()
        XCTAssertEqual(table.map(\.0), ["1", "2", "4", "3"], "dated soonest first, then undated by title")
        XCTAssertEqual(table.first?.1["notes"], .string("net 30"))
        let text = try XCTUnwrap(result.outputs["text"]?.stringValue)
        XCTAssertTrue(text.contains("Send the invoice (Work)"), text)
        XCTAssertTrue(text.hasSuffix("Water the plants (Home)"), text)
        XCTAssertEqual(source.asked?.undated, true, "a to-do list is mostly undated")
        XCTAssertEqual(source.asked?.end, now.addingTimeInterval(24 * 3600), "24 hours by default")
    }

    func testTheWindowTheLimitAndLeavingTheUndatedOutAreConfig() async throws {
        let source = StubReminders()
        let now = date("2026-09-17T09:00:00+09:00")
        source.open = [
            .init(id: "1", title: "One", list: "Home", due: date("2026-09-18T09:00:00+09:00"), notes: nil),
            .init(id: "2", title: "Two", list: "Home", due: date("2026-09-19T09:00:00+09:00"), notes: nil),
            .init(id: "3", title: "No date", list: "Home", due: nil, notes: nil),
        ]
        let limited = try await GizmoNativeExecutors.reminders(
            context("reminders.list", outputs: ["reminders", "text"],
                    config: ["days": .number(7), "limit": .number(2), "undated": .bool(false)]),
            source: source, now: now, canAsk: true)
        XCTAssertEqual(source.asked?.undated, false)
        XCTAssertEqual(source.asked?.end, now.addingTimeInterval(7 * 24 * 3600))
        XCTAssertEqual(try XCTUnwrap(limited.outputs["reminders"]).decodeTable().map(\.0), ["1", "2"])

        source.open = []
        let empty = try await GizmoNativeExecutors.reminders(
            context("reminders.list", outputs: ["text"], config: ["days": .number(3)]), source: source, now: now, canAsk: true)
        XCTAssertEqual(empty.outputs["text"], .string("Nothing to do in the next 3 days."))
    }

    func testAddingOneSaysWhereItWentAndWhenItIsDue() async throws {
        let source = StubReminders()
        let result = try await GizmoNativeExecutors.createReminder(
            context("reminders.create", inputs: ["reminder": .object(["title": .string("Renew passport"),
                                                                      "due": .string("2026-09-25T09:00:00+09:00"),
                                                                      "list": .string("Home")])],
                    outputs: ["reminderID", "text"]),
            source: source, canAsk: true)
        XCTAssertEqual(source.created?.title, "Renew passport")
        XCTAssertEqual(result.outputs["reminderID"], .string("R1"))
        let text = try XCTUnwrap(result.outputs["text"]?.stringValue)
        XCTAssertTrue(text.hasPrefix("Added \"Renew passport\" to Home, due "), text)
        XCTAssertEqual(result.logs, text, "the Ring's line for a tool with no outputs")
        XCTAssertEqual(result.receipt["list"], .string("Home"))

        let undated = try await GizmoNativeExecutors.createReminder(
            context("reminders.create", inputs: ["reminder": .object(["title": .string("Buy milk")])], outputs: ["text"]),
            source: source, canAsk: true)
        XCTAssertEqual(undated.outputs["text"], .string("Added \"Buy milk\" to Reminders."))
    }

    func testAccessIsAskedForOnceAndABuildThatCannotAskSaysSo() async {
        let source = StubReminders()
        source.granted = false
        for capability in ["reminders.list", "reminders.create"] {
            let inputs: [String: GizmoValueV2] = capability == "reminders.create"
                ? ["reminder": .object(["title": .string("x")])] : [:]
            await XCTAssertThrowsErrorAsync(try await capability == "reminders.list"
                ? GizmoNativeExecutors.reminders(context(capability, outputs: ["text"]), source: source, canAsk: true)
                : GizmoNativeExecutors.createReminder(context(capability, inputs: inputs, outputs: ["text"]), source: source, canAsk: true)) { error in
                XCTAssertTrue("\(error)".contains("Reminders"), "\(error)")
            }
        }
        source.granted = true
        await XCTAssertThrowsErrorAsync(try await GizmoNativeExecutors.reminders(
            context("reminders.list", outputs: ["text"]), source: source, canAsk: false)) { error in
            XCTAssertEqual(error.localizedDescription, EventKitReminderSource.cannotAskReason)
        }
    }

    func testTheCatalogOffersBothAndTheGuideSaysHowAReminderDiffersFromAnEvent() throws {
        for name in ["reminders.list", "reminders.create"] {
            let contract = try XCTUnwrap(GizmoComponentCatalog.nativeCapabilities[name])
            XCTAssertFalse(contract.summary.isEmpty)
            XCTAssertNotNil(GizmoComponentCatalog.permissions[name])
            XCTAssertTrue(GizmoComponentCatalog.permissions["<native capability>"]?.contains(name) == true)
            XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains(name))
        }
        XCTAssertEqual(GizmoComponentCatalog.nativeCapabilities["reminders.create"]?.inputs.map(\.name), ["reminder"])
        XCTAssertEqual(GizmoComponentCatalog.nativeCapabilities["reminders.list"]?.inputs.count, 0)
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("a reminder has a title and, often, no date at all"),
                      "the guide says why it is not a short event")

        let manifest = GizmoManifestV2(id: "user.today", revision: "1", name: "Today", origin: .user,
            operations: [.init(id: "run", outputs: [.init(name: "text", type: .text)],
                               execution: .init(runtime: .native, capability: "reminders.list", config: ["days": .number(1)]),
                               capabilities: ["reminders.list"])],
            capabilities: ["reminders.list"])
        XCTAssertNoThrow(try manifest.validate())
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest))
    }
}

private extension GizmoValueV2 {
    /// Row ids in order, with their values, which is what these tests assert.
    func decodeTable() -> [(String, [String: GizmoValueV2])] {
        let table = try? decode(GizmoTableValueV2.self)
        return (table?.rows ?? []).map { ($0.id, $0.values) }
    }
}
