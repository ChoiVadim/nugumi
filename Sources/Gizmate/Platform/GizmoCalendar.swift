import AppKit
import EventKit
import Foundation

/// One event as `calendar.events` hands it to a gizmo.
struct CalendarEventRecord: Equatable, Sendable {
    let id: String
    let title: String
    let calendar: String
    let start: Date
    let end: Date
    let location: String?
}

/// Where the events come from: EventKit in the app, or a stub in a test.
protocol CalendarEventSource: Sendable {
    /// Whether the person has allowed Calendar access, asking if never asked.
    func requestAccess() async -> Bool
    func events(from start: Date, to end: Date) async throws -> [CalendarEventRecord]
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

    static let cannotAskReason = "Calendar can only be read from the packaged Gizmate.app, which carries the Calendar usage description macOS requires; this build cannot ask for access."

    /// Why `calendar.events` cannot run on this copy right now, for
    /// capabilities_list and gizmos_stage; nil when it can, or can ask.
    static var unavailableReason: String? {
        guard canAsk else { return cannotAskReason }
        switch EKEventStore.authorizationStatus(for: .event) {
        case .denied, .restricted, .writeOnly:
            return "Calendar access is off for Gizmate, so calendar.events cannot read events. Turn it on in System Settings › Privacy & Security › Calendars."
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

    func events(from start: Date, to end: Date) async throws -> [CalendarEventRecord] {
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate).map { event in
            CalendarEventRecord(id: event.eventIdentifier ?? UUID().uuidString, title: event.title ?? "", calendar: event.calendar?.title ?? "",
                                start: event.startDate, end: event.endDate, location: event.location)
        }
    }
}
