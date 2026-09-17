import AppKit
import Contacts
import Foundation
import GizmateToolAgentCore

/// One person as `contacts.search` hands them to a gizmo.
struct ContactRecord: Equatable, Sendable {
    let id: String
    let name: String
    let organization: String
    let phones: [String]
    let emails: [String]
}

/// What `contacts.search` needs of the world, so a test can hand it one that
/// answers without a Mac's address book in it.
protocol ContactSource: Sendable {
    func requestAccess() async -> Bool
    /// Everyone whose name, organization or address matches; the store does
    /// the matching, since it knows about nicknames and phonetic names.
    func contacts(matching query: String) async throws -> [ContactRecord]
}

/// The Contacts framework, in the app. Same shape as Calendar and Reminders:
/// macOS asks once, from Gizmate, and a refusal opens the Contacts pane.
final class SystemContactSource: ContactSource, @unchecked Sendable {
    private let store = CNContactStore()

    static var canAsk: Bool { Bundle.main.object(forInfoDictionaryKey: "NSContactsUsageDescription") != nil }

    static let cannotAskReason = "Contacts can only be read from the packaged Gizmate.app, which carries the Contacts usage description macOS requires; this build cannot ask for access."

    static var unavailableReason: String? {
        guard canAsk else { return cannotAskReason }
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .denied, .restricted:
            return "Contacts access is off for Gizmate, so it cannot look anybody up. Turn it on in System Settings › Privacy & Security › Contacts."
        default:
            return nil
        }
    }

    func requestAccess() async -> Bool {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized:
            return true
        case .denied, .restricted:
            await MainActor.run {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Contacts")!)
            }
            return false
        default:
            return (try? await store.requestAccess(for: .contacts)) ?? false
        }
    }

    func contacts(matching query: String) async throws -> [ContactRecord] {
        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor, CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactOrganizationNameKey as CNKeyDescriptor, CNContactPhoneNumbersKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactFormatter.descriptorForRequiredKeys(for: .fullName),
        ]
        let found = try store.unifiedContacts(matching: CNContact.predicateForContacts(matchingName: query), keysToFetch: keys)
        return found.map { contact in
            ContactRecord(
                id: contact.identifier,
                name: CNContactFormatter.string(from: contact, style: .fullName) ?? contact.organizationName,
                organization: contact.organizationName,
                phones: contact.phoneNumbers.map(\.value.stringValue),
                emails: contact.emailAddresses.map { $0.value as String })
        }
    }
}

extension GizmoNativeExecutors {
    /// `contacts.search`: who the name input matches, with their numbers and
    /// addresses.
    static func searchContacts(_ context: GizmoExecutionContext, source: any ContactSource,
                               canAsk: Bool = SystemContactSource.canAsk) async throws -> GizmoExecutionResult {
        guard canAsk else { throw GizmoPlatformError.execution(SystemContactSource.cannotAskReason) }
        guard let query = context.inputs["name"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines), !query.isEmpty else {
            throw GizmoPlatformError.missingInput("name")
        }
        guard await source.requestAccess() else { throw GizmoPlatformError.permissionRequired("Contacts") }
        var found = try await source.contacts(matching: query).sorted { $0.name < $1.name }
        if let limit = context.operation.execution.config["limit"]?.numberValue, limit >= 0 {
            found = Array(found.prefix(Int(limit)))
        }
        let table = GizmoTableValueV2(
            columns: [.init(name: "name", type: .text, label: "Name"), .init(name: "organization", type: .text, label: "Organization"),
                      .init(name: "phones", type: .text, label: "Phone"), .init(name: "emails", type: .text, label: "Email")],
            rows: found.map { person in
                .init(id: person.id, values: ["name": .string(person.name), "organization": .string(person.organization),
                                              "phones": .string(person.phones.joined(separator: ", ")),
                                              "emails": .string(person.emails.joined(separator: ", "))])
            })
        let lines = found.map { person in
            ([person.name, person.organization].filter { !$0.isEmpty }.joined(separator: " · "))
                + (person.phones.isEmpty ? "" : "\n  " + person.phones.joined(separator: ", "))
                + (person.emails.isEmpty ? "" : "\n  " + person.emails.joined(separator: ", "))
        }
        let text = lines.isEmpty ? "Nobody in Contacts matches \"\(query)\"." : lines.joined(separator: "\n")
        return .init(outputs: ["contacts": try .init(encoding: table), "text": .string(text)])
    }
}
