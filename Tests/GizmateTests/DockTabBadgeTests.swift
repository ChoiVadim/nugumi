import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 15, request 3: "today's weather on the top edge" showed a
/// tab called Weather until it was opened, because a tab showed its name and
/// never a value. A manifest may bind badge to a state key, and the tab
/// shows that value under its icon, live.
@MainActor
final class DockTabBadgeTests: XCTestCase {
    private func weather(badge: GizmoViewBindingV2? = .init(source: .state, path: ["temperature"]), experience: GizmoExperienceV2 = .app) -> GizmoManifestV2 {
        .init(id: "user.weather", revision: "1", name: "Weather", origin: .user, experience: experience,
              operations: [.init(id: "refresh", execution: .init(runtime: .python, entry: "main.py"))],
              views: [.init(id: "summary", component: "text", bindings: ["content": .init(source: .state, path: ["summary"])])],
              state: .init(defaultValue: .object(["temperature": .string(""), "summary": .string("")])),
              badge: badge)
    }

    func testAValueIsShortAndAtMostFiveCharacters() {
        XCTAssertEqual(GizmoTabBadge.text(from: .string("16°C")), "16°C")
        XCTAssertEqual(GizmoTabBadge.text(from: .string("  Cloudy  ")), "Cloud", "cut to five, so it fits a 34pt tab")
        XCTAssertEqual(GizmoTabBadge.text(from: .number(12)), "12")
        XCTAssertEqual(GizmoTabBadge.text(from: .number(12.34)), "12.3")
        XCTAssertEqual(GizmoTabBadge.text(from: .number(12345)), "12345")
        XCTAssertEqual(GizmoTabBadge.text(from: .number(123_456)), "123k")
        XCTAssertEqual(GizmoTabBadge.text(from: .number(1_300_000)), "1.3M")
        XCTAssertEqual(GizmoTabBadge.text(from: .number(2_000_000)), "2M")
        XCTAssertEqual(GizmoTabBadge.text(from: .number(-3)), "-3")
        XCTAssertEqual(GizmoTabBadge.text(from: .bool(true)), "on")
        XCTAssertNil(GizmoTabBadge.text(from: .null))
        XCTAssertNil(GizmoTabBadge.text(from: .string("   ")), "nothing to show is no badge")
        XCTAssertNil(GizmoTabBadge.text(from: .object([:])))
        XCTAssertNil(GizmoTabBadge.text(from: nil))
        XCTAssertEqual(GizmoTabBadge.maximumCharacters, 5)
    }

    /// The tab reads the installed instance's state, the one the edge shows
    /// and state_read answers with, each time it draws.
    func testTheTabReadsTheBadgeOffTheInstalledInstancesStateLive() throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("tab-badge-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let manifest = weather()
        let badge = try XCTUnwrap(DockCatalog.badge(for: manifest, platform: platform))
        XCTAssertNil(badge.read(), "the default state's empty string is no badge")
        let instance = GizmoPlatform.installedInstanceID(gizmoID: manifest.id)
        let state = try platform.states.state(instanceID: instance, definition: manifest.state)
        _ = try platform.states.update(instanceID: instance, expectedRevision: state.revision,
                                       value: .object(["temperature": .string("16°C"), "summary": .string("Clear")]), definition: manifest.state)
        XCTAssertEqual(badge.read(), "16°C")
        XCTAssertTrue(badge.states === platform.states, "the tab observes the store the resident writes")
        XCTAssertNil(DockCatalog.badge(for: weather(badge: nil), platform: platform), "no binding, no badge")
        XCTAssertNil(DockCatalog.badge(for: manifest, platform: nil))
    }

    func testAManifestNamesTheBadgeAndStagingHoldsItToState() throws {
        XCTAssertNoThrow(try weather().validate())
        XCTAssertThrowsError(try weather(experience: .tool).validate()) { error in
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.path, "$.badge")
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.message, "A badge is shown on an edge tab, and only an app has one: a tool goes on the ring and shows a result when run")
        }
        XCTAssertThrowsError(try weather(badge: .init(source: .constant, value: .string("16°C"))).validate()) { error in
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.message, "A badge is bound to state: {source: state, path: [key]}, the key whose value the tab shows")
        }
        XCTAssertThrowsError(try weather(badge: .init(source: .state, path: ["wind"])).validate()) { error in
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.path, "$.badge")
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.message, "State path [wind] is not declared in the schema or default")
        }
        // Round 16 N10: a key whose default is an object or a list can never draw,
        // and the default is known at staging.
        func defaulting(_ temperature: GizmoValueV2) -> GizmoManifestV2 {
            var manifest = weather()
            manifest.state = .init(defaultValue: .object(["temperature": temperature, "summary": .string("")]))
            return manifest
        }
        XCTAssertThrowsError(try defaulting(.object(["c": .number(1)])).validate()) { error in
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.path, "$.badge")
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.message, "A badge shows a short string or a number, and state key temperature defaults to an object; bind badge to a key whose value is text or a number (null while there is none)")
        }
        XCTAssertThrowsError(try defaulting(.array([.number(1)])).validate()) { error in
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.message, "A badge shows a short string or a number, and state key temperature defaults to an array; bind badge to a key whose value is text or a number (null while there is none)")
        }
        // Round 17 N10: a boolean is neither.
        XCTAssertThrowsError(try defaulting(.bool(true)).validate()) { error in
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.message, "A badge shows a short string or a number, and state key temperature defaults to a boolean; bind badge to a key whose value is text or a number (null while there is none)")
        }
        XCTAssertNoThrow(try defaulting(.null).validate(), "nothing to show yet")
        XCTAssertNoThrow(try defaulting(.number(16)).validate())
        // The wire model and the schema carry the key together: a manifest
        // JSON with badge decodes, and a misspelt key is refused as every
        // unknown key is.
        let encoded = try JSONEncoder().encode(weather())
        let decoded = try JSONDecoder().decode(GizmoManifestV2.self, from: encoded)
        XCTAssertEqual(decoded.badge, .init(source: .state, path: ["temperature"]))
        XCTAssertTrue(String(decoding: encoded, as: UTF8.self).contains("\"badge\""))
        XCTAssertThrowsError(try JSONDecoder().decode(GizmoManifestV2.self, from: Data(String(decoding: encoded, as: UTF8.self).replacingOccurrences(of: "\"badge\"", with: "\"bagde\"").utf8)))
    }

    func testTheKitRuleSaysWhatATabShows() {
        XCTAssertTrue(GizmoComponentCatalog.kitRule.contains("On an edge a resident is a tab showing its icon, plus one value when the manifest's badge binds a state key ({source: state, path: [temperature]}): a short string or a number, at most five characters, drawn under the icon and kept current as state changes"))
        XCTAssertFalse(GizmoComponentCatalog.kitRule.contains("never a value"))
        // Round 16 N10: a 7-character value staged, and nothing said what the tab draws past five.
        XCTAssertTrue(GizmoComponentCatalog.kitRule.contains("a longer value shows its first five characters, so keep that key short (-40°F, not -40.5°F)"))
        XCTAssertTrue(MCPInstructions.text.contains(GizmoComponentCatalog.kitRule))
    }
}
