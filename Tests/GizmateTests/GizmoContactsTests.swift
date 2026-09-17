import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// "What is Mia's number" had no answer in the catalog: a script cannot read
/// Contacts, and the person's own address book was the one thing on the Mac
/// a gizmo could not look at.
@MainActor
final class GizmoContactsTests: XCTestCase {
    private final class StubContacts: ContactSource, @unchecked Sendable {
        var granted = true
        var people: [ContactRecord] = []
        var asked: String?
        func requestAccess() async -> Bool { granted }
        func contacts(matching query: String) async throws -> [ContactRecord] {
            asked = query
            return people
        }
    }

    private func context(inputs: [String: GizmoValueV2], outputs: [String],
                         config: [String: GizmoValueV2] = [:]) -> GizmoExecutionContext {
        let operation = GizmoOperationV2(
            id: "run", inputs: inputs.keys.sorted().map { .init(name: $0, type: .text) },
            outputs: outputs.map { .init(name: $0, type: $0 == "contacts" ? .table : .text) },
            execution: .init(runtime: .native, capability: "contacts.search", config: config),
            capabilities: ["contacts.search"])
        let manifest = GizmoManifestV2(id: "user.lookup", revision: "1", name: "Lookup", origin: .user,
                                       operations: [operation], capabilities: ["contacts.search"])
        return .init(package: .init(manifest: manifest, directory: URL(fileURLWithPath: "/tmp")),
                     operation: operation, runID: "r", inputs: inputs,
                     workspace: URL(fileURLWithPath: "/tmp"), scope: .init(), state: nil)
    }

    func testItAnswersWithEveryNumberAndAddressTheMatchHas() async throws {
        let source = StubContacts()
        source.people = [
            .init(id: "2", name: "Mia Sandoval", organization: "Kelp",
                  phones: ["+82 10 1234 5678", "+1 415 555 0101"], emails: ["mia@kelp.example"]),
            .init(id: "1", name: "Alex Mia", organization: "", phones: [], emails: ["alex@example.com"]),
        ]
        let result = try await GizmoNativeExecutors.searchContacts(
            context(inputs: ["name": .string("  Mia  ")], outputs: ["contacts", "text"]), source: source, canAsk: true)
        XCTAssertEqual(source.asked, "Mia", "what the person typed, trimmed")
        let table = try XCTUnwrap(result.outputs["contacts"]).decode(GizmoTableValueV2.self)
        XCTAssertEqual(table.rows.map(\.id), ["1", "2"], "by name")
        XCTAssertEqual(table.rows[1].values["phones"], .string("+82 10 1234 5678, +1 415 555 0101"))
        XCTAssertEqual(table.rows[0].values["organization"], .string(""), "a column a person has nothing for is empty, not missing")
        let text = try XCTUnwrap(result.outputs["text"]?.stringValue)
        XCTAssertTrue(text.contains("Mia Sandoval · Kelp"), text)
        XCTAssertTrue(text.contains("mia@kelp.example"), text)
    }

    func testNobodyMatchingSaysSoRatherThanAnsweringEmpty() async throws {
        let source = StubContacts()
        let result = try await GizmoNativeExecutors.searchContacts(
            context(inputs: ["name": .string("Nobody")], outputs: ["text"]), source: source, canAsk: true)
        XCTAssertEqual(result.outputs["text"], .string("Nobody in Contacts matches \"Nobody\"."))
    }

    func testAnEmptyNameIsRefusedBeforeAnybodyIsAsked() async {
        let source = StubContacts()
        for name in [GizmoValueV2.string("   "), .string("")] {
            await XCTAssertThrowsErrorAsync(try await GizmoNativeExecutors.searchContacts(
                context(inputs: ["name": name], outputs: ["text"]), source: source, canAsk: true)) { error in
                XCTAssertTrue("\(error)".contains("name"), "\(error)")
            }
        }
        XCTAssertNil(source.asked, "the address book is not searched for nothing")
    }

    func testTheLimitIsConfigAndAccessIsAskedForOnce() async throws {
        let source = StubContacts()
        source.people = (1...5).map { .init(id: "\($0)", name: "Person \($0)", organization: "", phones: [], emails: []) }
        let limited = try await GizmoNativeExecutors.searchContacts(
            context(inputs: ["name": .string("Person")], outputs: ["contacts"], config: ["limit": .number(2)]),
            source: source, canAsk: true)
        XCTAssertEqual(try XCTUnwrap(limited.outputs["contacts"]).decode(GizmoTableValueV2.self).rows.count, 2)

        source.granted = false
        await XCTAssertThrowsErrorAsync(try await GizmoNativeExecutors.searchContacts(
            context(inputs: ["name": .string("Mia")], outputs: ["text"]), source: source, canAsk: true)) { error in
            XCTAssertTrue("\(error)".contains("Contacts"), "\(error)")
        }
        source.granted = true
        await XCTAssertThrowsErrorAsync(try await GizmoNativeExecutors.searchContacts(
            context(inputs: ["name": .string("Mia")], outputs: ["text"]), source: source, canAsk: false)) { error in
            XCTAssertEqual(error.localizedDescription, SystemContactSource.cannotAskReason)
        }
    }

    func testTheCatalogOffersItAndTheGuideStillSaysWhatCannotBeSent() throws {
        let contract = try XCTUnwrap(GizmoComponentCatalog.nativeCapabilities["contacts.search"])
        XCTAssertEqual(contract.inputs.map(\.name), ["name"])
        XCTAssertEqual(contract.outputs.map(\.name), ["contacts", "text"])
        XCTAssertNotNil(GizmoComponentCatalog.permissions["contacts.search"])
        XCTAssertTrue(GizmoComponentCatalog.permissions["<native capability>"]?.contains("contacts.search") == true)
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("contacts.search"))
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("Mail and Messages are not in the catalog"),
                      "an agent is told what it still cannot do, so it stops rather than improvising")

        let manifest = GizmoManifestV2(id: "user.who", revision: "1", name: "Who", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "name", type: .text, acquisition: ["selection"])],
                               outputs: [.init(name: "text", type: .text)],
                               execution: .init(runtime: .native, capability: "contacts.search"),
                               capabilities: ["contacts.search"])],
            capabilities: ["contacts.search"])
        XCTAssertNoThrow(try manifest.validate())
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest))
    }
}
