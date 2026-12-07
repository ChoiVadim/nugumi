import Contacts
import EventKit
import Foundation

/// `gizmate.calendar`, `gizmate.reminders`, `gizmate.contacts`: the person's
/// own Calendar, Reminders and Contacts through EventKit and Contacts, each
/// asking macOS once. Times are milliseconds since 1970, like `Date.now()`.
enum CalendarComponent: WebGizmoComponent {
    static let namespace = "calendar"

    static let js = """
        calendar: {
          events: (options = {}) => post('calendar.events', options),
          calendars: () => post('calendar.calendars'),
          create: (event) => post('calendar.create', event),
        },
        reminders: {
          list: (options = {}) => post('reminders.list', options),
          lists: () => post('reminders.lists'),
          create: (reminder) => post('reminders.create', reminder),
          complete: (id, done = true) => post('reminders.complete', { id, done }),
          update: (id, changes) => post('reminders.update', { ...changes, id }),
        },
        contacts: { search: (query) => post('contacts.search', { query: String(query) }), me: () => post('contacts.me') },
    """

    static let docs = """
    // Calendar, Reminders, Contacts (macOS asks once; the packaged app only). Times: ms since 1970
    calendar.events({from?, to?, calendars?: [id]}?): Promise<{id, title, start, end, allDay, location, notes, calendar, color, url, meeting, status, organizer, attendees}[]>
        // default: today; meeting: the Zoom, Meet, Teams or Webex link found in the event; status: the person's answer
        // ('accepted' 'declined' 'tentative' 'pending'), null when they are not invited (their own event);
        // attendees: [{name, email, status, me}] as invited, organizer: {name, email} or null
    calendar.calendars(): Promise<{id, title, color, writable}[]>
    calendar.create({title, start, end?, allDay?, location?, notes?, calendar?: id}): Promise<id>   // end defaults to an hour after start
    reminders.list({list?: id, completed?: bool}?): Promise<{id, title, notes, due, completed, completedAt, list, priority}[]>
    reminders.lists(); reminders.create({title, due?, notes?, list?: id, priority?}): Promise<id>; reminders.complete(id, done?)
    reminders.update(id, {title?, due?, notes?, list?: id, priority?}): Promise<true>   // only what is given changes; due: null clears it
    contacts.search(query): Promise<{id, name, organization, phones: [{label, number}], emails: [{label, address}],
        addresses: [{label, street, city, postalCode, country}], birthday?}[]>
    contacts.me(): Promise<contact | null>        // the person's own card (Contacts › Card › Make This My Card)
    """

    private static let store = EKEventStore()

    static func call(_ call: WebGizmoCall) async throws -> Any? {
        switch call.name {
        case "events", "calendars", "create": return try await calendar(call)
        default: throw call.unknown()
        }
    }

    static func access(_ type: EKEntityType) async throws {
        let granted = type == .event ? try await store.requestFullAccessToEvents() : try await store.requestFullAccessToReminders()
        guard granted else {
            throw WebGizmo.Problem("\(type == .event ? "Calendar" : "Reminders") access is off for Gizmate (System Settings › Privacy & Security), or this copy runs outside the app bundle")
        }
    }

    private static func ms(_ date: Date?) -> Any { date.map { $0.timeIntervalSince1970 * 1000 } ?? NSNull() }
    private static func date(_ value: Any?) -> Date? { (value as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) } }
    private static func hex(_ color: CGColor?) -> String {
        guard let c = color?.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?.components, c.count >= 3 else { return "" }
        return String(format: "#%02X%02X%02X", Int(c[0] * 255), Int(c[1] * 255), Int(c[2] * 255))
    }

    private static func calendar(_ call: WebGizmoCall) async throws -> Any? {
        if call.preview, call.name != "create" { return [] }
        try await access(.event)
        switch call.name {
        case "calendars":
            return store.calendars(for: .event).map { ["id": $0.calendarIdentifier, "title": $0.title, "color": hex($0.cgColor), "writable": $0.allowsContentModifications] }
        case "events":
            let start = date(call.args["from"]) ?? Calendar.current.startOfDay(for: Date())
            let end = date(call.args["to"]) ?? Calendar.current.date(byAdding: .day, value: 1, to: start)!
            let wanted = call.args["calendars"] as? [String]
            let calendars = wanted.map { ids in store.calendars(for: .event).filter { ids.contains($0.calendarIdentifier) } }
            return store.events(matching: store.predicateForEvents(withStart: start, end: end, calendars: calendars)).map { event in
                ["id": event.eventIdentifier ?? "", "title": event.title ?? "", "start": ms(event.startDate), "end": ms(event.endDate),
                 "allDay": event.isAllDay, "location": event.location ?? "", "notes": event.notes ?? "",
                 "calendar": event.calendar.title, "color": hex(event.calendar.cgColor), "url": event.url?.absoluteString ?? "",
                 "meeting": meetingLink(in: [event.url?.absoluteString, event.location, event.notes]) ?? NSNull(),
                 "status": status(event.attendees?.first(where: \.isCurrentUser)?.participantStatus) ?? NSNull(),
                 "organizer": event.organizer.map { ["name": $0.name ?? "", "email": email($0)] } ?? NSNull(),
                 "attendees": (event.attendees ?? []).map { ["name": $0.name ?? "", "email": email($0),
                                                             "status": status($0.participantStatus) ?? NSNull(), "me": $0.isCurrentUser] as [String: Any] }] as [String: Any]
            }
        default: // create
            guard let start = date(call.args["start"]) else { throw WebGizmo.Problem("calendar.create: start is required (ms since 1970)") }
            guard call.acts("add \"\(call.string("title"))\" to Calendar") else { return "preview" }
            let event = EKEvent(eventStore: store)
            event.title = call.string("title")
            event.startDate = start
            event.endDate = date(call.args["end"]) ?? start.addingTimeInterval(3600)
            event.isAllDay = call.bool("allDay") ?? false
            event.location = call.args["location"] as? String
            event.notes = call.args["notes"] as? String
            event.calendar = (call.args["calendar"] as? String).flatMap { store.calendar(withIdentifier: $0) } ?? store.defaultCalendarForNewEvents
            try store.save(event, span: .thisEvent)
            return event.eventIdentifier ?? ""
        }
    }

    // MARK: - Reminders

    static func reminders(_ call: WebGizmoCall) async throws -> Any? {
        if call.preview, call.name != "create", call.name != "complete" { return [] }
        try await access(.reminder)
        switch call.name {
        case "lists":
            return store.calendars(for: .reminder).map { ["id": $0.calendarIdentifier, "title": $0.title, "color": hex($0.cgColor)] }
        case "list":
            let lists = (call.args["list"] as? String).flatMap { store.calendar(withIdentifier: $0) }.map { [$0] }
            let predicate = call.bool("completed") == true
                ? store.predicateForCompletedReminders(withCompletionDateStarting: nil, ending: nil, calendars: lists)
                : store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: lists)
            let found: [EKReminder] = await withCheckedContinuation { continuation in
                store.fetchReminders(matching: predicate) { continuation.resume(returning: $0 ?? []) }
            }
            return found.map { reminder in
                ["id": reminder.calendarItemIdentifier, "title": reminder.title ?? "", "notes": reminder.notes ?? "",
                 "due": ms(reminder.dueDateComponents?.date), "completed": reminder.isCompleted, "completedAt": ms(reminder.completionDate),
                 "list": reminder.calendar.title, "priority": reminder.priority] as [String: Any]
            }
        case "create":
            guard call.acts("add reminder \"\(call.string("title"))\"") else { return "preview" }
            let reminder = EKReminder(eventStore: store)
            reminder.title = call.string("title")
            reminder.notes = call.args["notes"] as? String
            reminder.priority = Int(call.number("priority") ?? 0)
            if let due = date(call.args["due"]) {
                reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
                reminder.addAlarm(EKAlarm(absoluteDate: due))
            }
            reminder.calendar = (call.args["list"] as? String).flatMap { store.calendar(withIdentifier: $0) } ?? store.defaultCalendarForNewReminders()
            try store.save(reminder, commit: true)
            return reminder.calendarItemIdentifier
        case "update":
            guard call.acts("change a reminder") else { return true }
            guard let reminder = store.calendarItem(withIdentifier: call.string("id")) as? EKReminder else { throw WebGizmo.Problem("reminders.update: no reminder \(call.string("id"))") }
            if let title = call.args["title"] as? String { reminder.title = title }
            if let notes = call.args["notes"] as? String { reminder.notes = notes }
            if let priority = call.number("priority") { reminder.priority = Int(priority) }
            if let list = call.args["list"] as? String {
                guard let calendar = store.calendar(withIdentifier: list) else { throw WebGizmo.Problem("reminders.update: no list \(list)") }
                reminder.calendar = calendar
            }
            if call.args.keys.contains("due") {
                // The alarm follows the due time, as create sets them together.
                reminder.alarms?.forEach(reminder.removeAlarm)
                reminder.dueDateComponents = nil
                if let due = date(call.args["due"]) {
                    reminder.dueDateComponents = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: due)
                    reminder.addAlarm(EKAlarm(absoluteDate: due))
                }
            }
            try store.save(reminder, commit: true)
            return true
        case "complete":
            guard call.acts("mark a reminder done") else { return true }
            guard let reminder = store.calendarItem(withIdentifier: call.string("id")) as? EKReminder else { throw WebGizmo.Problem("reminders.complete: no reminder \(call.string("id"))") }
            reminder.isCompleted = call.bool("done") ?? true
            try store.save(reminder, commit: true)
            return true
        default:
            throw call.unknown()
        }
    }

    // MARK: - Contacts

    /// The first video-call link in an event's address, place or notes.
    nonisolated static func meetingLink(in texts: [String?]) -> String? {
        let pattern = #"https?://[^\s<>"]*(zoom\.us/(j|my|s|w)/|meet\.google\.com/|teams\.microsoft\.com/l/meetup-join/|teams\.live\.com/meet/|webex\.com/(meet|join|wbxmjs)/)[^\s<>"]*"#
        for text in texts.compactMap({ $0 }) {
            if let range = text.range(of: pattern, options: .regularExpression) { return String(text[range]) }
        }
        return nil
    }

    /// A participant's address, from their mailto: URL; "" for the urn: ones some servers give.
    private static func email(_ participant: EKParticipant) -> String {
        let url = participant.url.absoluteString
        return url.lowercased().hasPrefix("mailto:") ? String(url.dropFirst(7)).removingPercentEncoding ?? "" : ""
    }

    private static func status(_ status: EKParticipantStatus?) -> String? {
        switch status {
        case .accepted: "accepted"
        case .declined: "declined"
        case .tentative: "tentative"
        case .pending, .unknown: "pending"
        default: nil
        }
    }

    static func contacts(_ call: WebGizmoCall) async throws -> Any? {
        guard ["search", "me"].contains(call.name) else { throw call.unknown() }
        if call.preview { return call.name == "me" ? NSNull() : [] }
        let store = CNContactStore()
        guard try await store.requestAccess(for: .contacts) else {
            throw WebGizmo.Problem("Contacts access is off for Gizmate (System Settings › Privacy & Security), or this copy runs outside the app bundle")
        }
        let keys = [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactOrganizationNameKey, CNContactPhoneNumbersKey,
                    CNContactEmailAddressesKey, CNContactBirthdayKey, CNContactIdentifierKey, CNContactPostalAddressesKey] as [CNKeyDescriptor]
        let query = call.string("query"), me = call.name == "me"
        let found = try await Task.detached { () throws -> [[String: Any]] in
            let store = CNContactStore()
            let contacts = me ? [try? store.unifiedMeContactWithKeys(toFetch: keys)].compactMap { $0 }
                : try store.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: query), keysToFetch: keys)
            return contacts.map { contact in
                var out: [String: Any] = [
                    "id": contact.identifier, "name": [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " "),
                    "organization": contact.organizationName,
                    "phones": contact.phoneNumbers.map { ["label": CNLabeledValue<NSString>.localizedString(forLabel: $0.label ?? ""), "number": $0.value.stringValue] },
                    "emails": contact.emailAddresses.map { ["label": CNLabeledValue<NSString>.localizedString(forLabel: $0.label ?? ""), "address": $0.value as String] },
                    "addresses": contact.postalAddresses.map { ["label": CNLabeledValue<NSString>.localizedString(forLabel: $0.label ?? ""),
                                                                "street": $0.value.street, "city": $0.value.city,
                                                                "postalCode": $0.value.postalCode, "country": $0.value.country] },
                ]
                if let birthday = contact.birthday?.date { out["birthday"] = birthday.timeIntervalSince1970 * 1000 }
                return out
            }
        }.value
        return me ? (found.first ?? NSNull()) : found
    }
}

enum RemindersComponent: WebGizmoComponent {
    static let namespace = "reminders"
    static let js = ""
    static let docs = ""
    static func call(_ call: WebGizmoCall) async throws -> Any? { try await CalendarComponent.reminders(call) }
}

enum ContactsComponent: WebGizmoComponent {
    static let namespace = "contacts"
    static let js = ""
    static let docs = ""
    static func call(_ call: WebGizmoCall) async throws -> Any? { try await CalendarComponent.contacts(call) }
}
