import AppKit
import EventKit
import Foundation
import GizmateToolAgentCore

/// One event as `calendar.events` hands it to a gizmo.
struct CalendarEventRecord: Equatable, Sendable {
    let id: String
    let title: String
    let calendar: String
    let start: Date
    let end: Date
    let location: String?
}

/// One event to add, as `calendar.createEvent` reads it from its record.
struct CalendarEventDraft: Equatable, Sendable {
    var title: String
    var start: Date
    var end: Date
    var allDay = false
    var notes: String?
    var location: String?
    /// By name; nil is the person's default calendar for new events.
    var calendar: String?

    static let shape = "{title, start, end or durationMinutes, notes, location, calendar}"
    static let dateShapes = "2026-09-25T12:30 (local time), 2026-09-25T12:30:00+09:00 (with a zone), or 2026-09-25 for all day"

    /// From the `event` record: title and start are required; end, or
    /// durationMinutes (60 by default), gives the end; a date with no time is
    /// an all-day event; the record's calendar wins over `config.calendar`.
    /// tester1 round 10, request 6: the model wrote "next Friday" as 09-21
    /// once and 09-22 once, so a start that is not a date is refused by name.
    init(record: GizmoValueV2?, config: [String: GizmoValueV2]) throws {
        guard let fields = record?.objectValue else {
            throw GizmoPlatformError.execution("input \"event\" is not a record: pass \(Self.shape).")
        }
        guard let title = fields["title"]?.stringValue?.trimmingCharacters(in: .whitespaces), !title.isEmpty else {
            throw GizmoPlatformError.execution("input \"event\" has no \"title\": the event's name, as text.")
        }
        guard let startText = fields["start"]?.stringValue else {
            throw GizmoPlatformError.execution("input \"event\" has no \"start\": when the event begins, as \(Self.dateShapes). A model writes it from the text; \"next Friday\" is not a date.")
        }
        guard let (start, dateOnly) = Self.parse(startText) else {
            throw GizmoPlatformError.execution("input \"event\": \"start\" is \"\(startText)\", which is not a date. Write \(Self.dateShapes).")
        }
        self.title = title
        self.start = start
        if let endText = fields["end"]?.stringValue {
            guard let (end, _) = Self.parse(endText) else {
                throw GizmoPlatformError.execution("input \"event\": \"end\" is \"\(endText)\", which is not a date. Write \(Self.dateShapes), or durationMinutes instead.")
            }
            guard end > start else { throw GizmoPlatformError.execution("input \"event\": \"end\" \(endText) is not after \"start\" \(startText).") }
            self.end = end
        } else if dateOnly {
            self.end = start.addingTimeInterval(86_400)
            allDay = true
        } else {
            let minutes = fields["durationMinutes"]?.numberValue ?? 60
            guard minutes > 0 else { throw GizmoPlatformError.execution("input \"event\": \"durationMinutes\" must be above 0.") }
            self.end = start.addingTimeInterval(minutes * 60)
        }
        notes = fields["notes"]?.stringValue
        location = fields["location"]?.stringValue
        calendar = fields["calendar"]?.stringValue ?? config["calendar"]?.stringValue
    }

    /// ISO 8601 with a zone, else local time; a date alone is all day.
    static func parse(_ text: String) -> (Date, dateOnly: Bool)? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let iso = ISO8601DateFormatter()
        for options: ISO8601DateFormatter.Options in [[.withInternetDateTime], [.withInternetDateTime, .withFractionalSeconds]] {
            iso.formatOptions = options
            if let date = iso.date(from: trimmed) { return (date, false) }
        }
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.timeZone = .current
        for format in ["yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"] {
            local.dateFormat = format
            if let date = local.date(from: trimmed) { return (date, false) }
        }
        local.dateFormat = "yyyy-MM-dd"
        if let date = local.date(from: trimmed) { return (date, true) }
        return nil
    }
}

/// Where the events come from and go: EventKit in the app, or a stub in a test.
protocol CalendarEventSource: Sendable {
    /// Whether the person has allowed Calendar access, asking if never asked.
    func requestAccess() async -> Bool
    func events(from start: Date, to end: Date) async throws -> [CalendarEventRecord]
    /// Adds the event and returns it as saved, with its id.
    func createEvent(_ draft: CalendarEventDraft) async throws -> CalendarEventRecord
}

/// EventKit, in the app: macOS asks the person once, from Gizmate, at first
/// use, the way Accessibility is asked; a refusal opens the Calendars pane
/// the way Accessibility opens its own. A python gizmo cannot do either: its
/// request answered "not granted" with no prompt, and AppleScript raised a
/// prompt for the terminal instead (tester1 round 6, N2).
final class EventKitCalendarSource: CalendarEventSource, @unchecked Sendable {
    private let store = EKEventStore()

    /// The `swift run` binary carries no Info.plist, and EventKit terminates
    /// a process that asks without a usage description: only Gizmate.app,
    /// whose Info.plist carries `NSCalendarsFullAccessUsageDescription`, may
    /// ask at all.
    static var canAsk: Bool { Bundle.main.object(forInfoDictionaryKey: "NSCalendarsFullAccessUsageDescription") != nil }

    static let cannotAskReason = "Calendar can only be read or written from the packaged Gizmate.app, which carries the Calendar usage description macOS requires; this build cannot ask for access."

    /// Why `calendar.events` cannot run on this copy right now, for
    /// capabilities_list and gizmos_stage; nil when it can, or can ask.
    static var unavailableReason: String? {
        guard canAsk else { return cannotAskReason }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .denied, .restricted, .writeOnly:
            return "Calendar access is off for Gizmate, so it can neither read events nor add one. Turn it on in System Settings › Privacy & Security › Calendars."
        default:
            return nil
        }
    }

    func requestAccess() async -> Bool {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            return true
        case .denied, .restricted, .writeOnly:
            await MainActor.run {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars")!)
            }
            return false
        default:
            return (try? await store.requestFullAccessToEvents()) ?? false
        }
    }

    func createEvent(_ draft: CalendarEventDraft) async throws -> CalendarEventRecord {
        let event = EKEvent(eventStore: store)
        event.title = draft.title
        event.startDate = draft.start
        event.endDate = draft.end
        event.isAllDay = draft.allDay
        event.notes = draft.notes
        event.location = draft.location
        if let name = draft.calendar {
            guard let calendar = store.calendars(for: .event).first(where: { $0.title == name }) else {
                let names = store.calendars(for: .event).map(\.title).sorted().joined(separator: ", ")
                throw GizmoPlatformError.execution("No calendar is named \"\(name)\". The calendars are \(names); name one of them, or leave calendar out for the default.")
            }
            event.calendar = calendar
        } else {
            guard let calendar = store.defaultCalendarForNewEvents else {
                throw GizmoPlatformError.execution("No default calendar is set for new events. Choose one in Calendar › Settings › General, or name a calendar in the event.")
            }
            event.calendar = calendar
        }
        try store.save(event, span: .thisEvent, commit: true)
        return CalendarEventRecord(id: event.eventIdentifier ?? UUID().uuidString, title: event.title ?? draft.title, calendar: event.calendar?.title ?? "",
                                   start: event.startDate, end: event.endDate, location: event.location)
    }

    func events(from start: Date, to end: Date) async throws -> [CalendarEventRecord] {
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate).map { event in
            CalendarEventRecord(id: event.eventIdentifier ?? UUID().uuidString, title: event.title ?? "", calendar: event.calendar?.title ?? "",
                                start: event.startDate, end: event.endDate, location: event.location)
        }
    }
}
