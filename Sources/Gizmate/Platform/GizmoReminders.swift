import AppKit
import EventKit
import Foundation
import GizmateToolAgentCore

/// One reminder as `reminders.list` hands it to a gizmo.
struct ReminderRecord: Equatable, Sendable {
    let id: String
    let title: String
    let list: String
    /// nil for a reminder with no date on it, which is most of them.
    let due: Date?
    let notes: String?
}

/// One reminder to add, as `reminders.create` reads it from its record.
struct ReminderDraft: Equatable, Sendable {
    var title: String
    var due: Date?
    var notes: String?
    /// By name; nil is the person's default list for new reminders.
    var list: String?

    static let shape = "{title, due, notes, list}"

    /// title alone is required. A reminder with no due date is the ordinary
    /// kind, so due is optional here where an event's start is not; but a due
    /// that is not a date is refused by name rather than dropped, for the
    /// reason the calendar refuses one (tester1 round 10, request 6: a model
    /// wrote "next Friday" as two different dates on two runs).
    init(record: GizmoValueV2?, config: [String: GizmoValueV2]) throws {
        guard let fields = record?.objectValue else {
            throw GizmoPlatformError.execution("input \"reminder\" is not a record: pass \(Self.shape).")
        }
        guard let title = fields["title"]?.stringValue?.trimmingCharacters(in: .whitespaces), !title.isEmpty else {
            throw GizmoPlatformError.execution("input \"reminder\" has no \"title\": what to be reminded of, as text.")
        }
        self.title = title
        if let text = fields["due"]?.stringValue, !text.isEmpty {
            guard let (date, _) = CalendarEventDraft.parse(text) else {
                throw GizmoPlatformError.execution("input \"reminder\": \"due\" is \"\(text)\", which is not a date. Write \(CalendarEventDraft.dateShapes), or leave it out for a reminder with no date.")
            }
            due = date
        }
        notes = fields["notes"]?.stringValue
        list = fields["list"]?.stringValue ?? config["list"]?.stringValue
    }
}

/// What the two reminder capabilities need of the world, so a test can hand
/// them one that answers without a Mac's Reminders in it.
protocol ReminderSource: Sendable {
    func requestAccess() async -> Bool
    /// Open reminders due between the two instants, plus, when `undated` is
    /// true, the ones with no date at all: a list of what to do today is
    /// mostly undated, so leaving them out would answer the wrong question.
    func reminders(from start: Date, to end: Date, undated: Bool) async throws -> [ReminderRecord]
    func createReminder(_ draft: ReminderDraft) async throws -> ReminderRecord
}

/// EventKit again, and the same shape as the calendar's: macOS asks the
/// person once, from Gizmate, and a refusal opens the Reminders pane. A
/// python gizmo can do neither, for the reason it cannot read the calendar.
final class EventKitReminderSource: ReminderSource, @unchecked Sendable {
    private let store = EKEventStore()

    /// The `swift run` binary carries no Info.plist, and EventKit terminates
    /// a process that asks without a usage description.
    static var canAsk: Bool { Bundle.main.object(forInfoDictionaryKey: "NSRemindersFullAccessUsageDescription") != nil }

    static let cannotAskReason = "Reminders can only be read or written from the packaged Gizmate.app, which carries the Reminders usage description macOS requires; this build cannot ask for access."

    static var unavailableReason: String? {
        guard canAsk else { return cannotAskReason }
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .denied, .restricted:
            return "Reminders access is off for Gizmate, so it can neither read reminders nor add one. Turn it on in System Settings › Privacy & Security › Reminders."
        default:
            return nil
        }
    }

    func requestAccess() async -> Bool {
        switch EKEventStore.authorizationStatus(for: .reminder) {
        case .fullAccess:
            return true
        case .denied, .restricted:
            await MainActor.run {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!)
            }
            return false
        default:
            return (try? await store.requestFullAccessToReminders()) ?? false
        }
    }

    func reminders(from start: Date, to end: Date, undated: Bool) async throws -> [ReminderRecord] {
        let dated = await fetch(store.predicateForIncompleteReminders(withDueDateStarting: start, ending: end, calendars: nil))
        var found = dated
        if undated {
            let all = await fetch(store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil))
            found += all.filter { $0.dueDateComponents == nil }
        }
        return found.map { reminder in
            ReminderRecord(id: reminder.calendarItemIdentifier, title: reminder.title ?? "",
                           list: reminder.calendar?.title ?? "",
                           due: reminder.dueDateComponents.flatMap { Calendar.current.date(from: $0) },
                           notes: reminder.notes)
        }
    }

    private func fetch(_ predicate: NSPredicate) async -> [EKReminder] {
        await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { continuation.resume(returning: $0 ?? []) }
        }
    }

    func createReminder(_ draft: ReminderDraft) async throws -> ReminderRecord {
        let reminder = EKReminder(eventStore: store)
        reminder.title = draft.title
        reminder.notes = draft.notes
        if let due = draft.due {
            reminder.dueDateComponents = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: due)
            // A due date with no alarm is a row in a list nobody is told
            // about, which is not what "remind me" means.
            reminder.addAlarm(EKAlarm(absoluteDate: due))
        }
        if let name = draft.list {
            guard let calendar = store.calendars(for: .reminder).first(where: { $0.title == name }) else {
                let names = store.calendars(for: .reminder).map(\.title).sorted().joined(separator: ", ")
                throw GizmoPlatformError.execution("No reminder list is named \"\(name)\". The lists are \(names); name one of them, or leave list out for the default.")
            }
            reminder.calendar = calendar
        } else {
            guard let calendar = store.defaultCalendarForNewReminders() else {
                throw GizmoPlatformError.execution("No default list is set for new reminders. Choose one in Reminders › Settings, or name a list in the reminder.")
            }
            reminder.calendar = calendar
        }
        try store.save(reminder, commit: true)
        return ReminderRecord(id: reminder.calendarItemIdentifier, title: reminder.title ?? draft.title,
                              list: reminder.calendar?.title ?? "", due: draft.due, notes: draft.notes)
    }
}

extension GizmoNativeExecutors {
    /// `reminders.list`: what is open, due inside the window config names,
    /// plus the undated ones unless config says otherwise.
    static func reminders(_ context: GizmoExecutionContext, source: any ReminderSource,
                          now: Date = Date(), canAsk: Bool = EventKitReminderSource.canAsk) async throws -> GizmoExecutionResult {
        guard canAsk else { throw GizmoPlatformError.execution(EventKitReminderSource.cannotAskReason) }
        guard await source.requestAccess() else { throw GizmoPlatformError.permissionRequired("Reminders") }
        let config = context.operation.execution.config
        let hours = config["hours"]?.numberValue ?? config["days"]?.numberValue.map { $0 * 24 } ?? 24
        let undated = config["undated"]?.boolValue ?? true
        var found = try await source.reminders(from: now, to: now.addingTimeInterval(hours * 3600), undated: undated)
        // Dated first and soonest first; undated after them, since a list
        // reads as "what is coming, then what has no when".
        found.sort { left, right in
            switch (left.due, right.due) {
            case let (l?, r?): return l < r
            case (nil, _?): return false
            case (_?, nil): return true
            default: return left.title < right.title
            }
        }
        if let limit = config["limit"]?.numberValue, limit >= 0 { found = Array(found.prefix(Int(limit))) }
        let iso = ISO8601DateFormatter()
        let when = DateFormatter()
        when.dateStyle = .short
        when.timeStyle = .short
        let table = GizmoTableValueV2(
            columns: [.init(name: "title", type: .text, label: "Reminder"), .init(name: "due", type: .text, label: "Due"),
                      .init(name: "list", type: .text, label: "List"), .init(name: "notes", type: .text, label: "Notes")],
            rows: found.map { item in
                .init(id: item.id, values: ["title": .string(item.title),
                                            "due": .string(item.due.map(iso.string(from:)) ?? ""),
                                            "list": .string(item.list), "notes": .string(item.notes ?? "")])
            })
        let lines = found.map { item in
            (item.due.map { when.string(from: $0) + " " } ?? "") + item.title + " (\(item.list))"
        }
        let window = hours == 24 ? "24 hours" : hours.truncatingRemainder(dividingBy: 24) == 0 ? "\(Int(hours / 24)) days" : "\(Int(hours)) hours"
        let text = lines.isEmpty ? "Nothing to do in the next \(window)." : lines.joined(separator: "\n")
        return .init(outputs: ["reminders": try .init(encoding: table), "text": .string(text)])
    }

    /// `reminders.create`: the reminder record says what and when.
    static func createReminder(_ context: GizmoExecutionContext, source: any ReminderSource,
                               canAsk: Bool = EventKitReminderSource.canAsk) async throws -> GizmoExecutionResult {
        guard canAsk else { throw GizmoPlatformError.execution(EventKitReminderSource.cannotAskReason) }
        let draft = try ReminderDraft(record: context.inputs["reminder"], config: context.operation.execution.config)
        guard await source.requestAccess() else { throw GizmoPlatformError.permissionRequired("Reminders") }
        let created = try await source.createReminder(draft)
        let when = DateFormatter()
        when.dateStyle = .medium
        when.timeStyle = .short
        let text = created.due.map { "Added \"\(created.title)\" to \(created.list), due \(when.string(from: $0))." }
            ?? "Added \"\(created.title)\" to \(created.list)."
        return .init(outputs: ["reminderID": .string(created.id), "text": .string(text)], logs: text,
                     receipt: ["reminderID": .string(created.id), "list": .string(created.list)])
    }
}
