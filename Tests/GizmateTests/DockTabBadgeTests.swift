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

    /// Round 18, request 4: a word of the day read "ephem" on the closed
    /// tab, the five characters a 34pt tab held. Twelve and an ellipsis now,
    /// and the tab grows to hold them.
    func testAValueIsShortAndAtMostTwelveCharactersThenAnEllipsis() {
        XCTAssertEqual(GizmoTabBadge.text(from: .string("16°C")), "16°C")
        XCTAssertEqual(GizmoTabBadge.text(from: .string("  Cloudy  ")), "Cloudy")
        XCTAssertEqual(GizmoTabBadge.text(from: .string("ephemeral")), "ephemeral")
        XCTAssertEqual(GizmoTabBadge.text(from: .string("twelve chars")), "twelve chars", "twelve show whole")
        XCTAssertEqual(GizmoTabBadge.text(from: .string("serendipitous")), "serendipitou…", "the thirteenth is the ellipsis")
        XCTAssertEqual(GizmoTabBadge.face(of: .string("serendipitous")), "serendipitous")
        XCTAssertEqual(GizmoTabBadge.width(of: "16°C"), GizmoTabBadge.width(of: "16°C"))
        XCTAssertGreaterThan(GizmoTabBadge.width(of: "ephemeral"), DockGeometry.tabSize - 2 * DockGeometry.badgeInset, "wider than the plain tab holds")
        XCTAssertLessThanOrEqual(GizmoTabBadge.width(of: "16°C"), DockGeometry.tabSize - 2 * DockGeometry.badgeInset, "a reading keeps the plain tab")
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
        XCTAssertEqual(GizmoTabBadge.maximumCharacters, 12)
    }

    /// The tab is its own size or its badge's, and the strip and the rail
    /// are as thick as their widest tab.
    func testATabAndItsStripGrowToTheBadge() throws {
        XCTAssertEqual(DockGeometry.tabBreadth(badgeWidth: nil), DockGeometry.tabSize)
        XCTAssertEqual(DockGeometry.tabBreadth(badgeWidth: 20), DockGeometry.tabSize, "a short badge changes nothing")
        XCTAssertEqual(DockGeometry.tabBreadth(badgeWidth: 60), 64, "the badge and a gutter either side")
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("tab-breadth-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let manifest = weather()
        let item = DockItem(id: "weather", title: "Weather", icon: .symbol("cloud"), badge: DockCatalog.badge(for: manifest, platform: platform)) { NSView() }
        XCTAssertEqual(item.tabBreadth, DockGeometry.tabSize, "no value yet")
        let instance = GizmoPlatform.installedInstanceID(gizmoID: manifest.id)
        let state = try platform.states.state(instanceID: instance, definition: manifest.state)
        _ = try platform.states.update(instanceID: instance, expectedRevision: state.revision,
                                       value: .object(["temperature": .string("serendipitous"), "summary": .string("")]), definition: manifest.state)
        XCTAssertEqual(item.tabBreadth, GizmoTabBadge.width(of: "serendipitou…") + 2 * DockGeometry.badgeInset, "read live, after the cut")
        XCTAssertGreaterThan(item.tabBreadth, DockGeometry.tabSize)
    }

    /// The default is known at staging, so staging says what the tab would
    /// read, as a warning: the gizmo works, the word is just long.
    func testStagingWarnsWhenTheBadgesDefaultIsLongerThanATabShows() async throws {
        var manifest = weather()
        manifest.state = .init(defaultValue: .object(["temperature": .string("serendipitous"), "summary": .string("")]))
        XCTAssertEqual(GizmoComponentCatalog.warnings(manifest), ["badge binds state key temperature, whose default \"serendipitous\" is 13 characters; an edge tab shows up to 12 and an ellipsis past them, so the tab would read \"serendipitou…\". Keep that key to a word or a reading, or accept the cut."])
        XCTAssertEqual(GizmoComponentCatalog.warnings(weather()), [], "an empty default is no badge yet")
        manifest.state = .init(defaultValue: .object(["temperature": .string("twelve chars"), "summary": .string("")]))
        XCTAssertEqual(GizmoComponentCatalog.warnings(manifest), [], "twelve show whole")
        manifest.state = .init(defaultValue: .object(["temperature": .string("serendipitous"), "summary": .string("")]))
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("badge-warning-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        let files: GizmoValueV2 = .object(["main.py": .string("print('refreshed')")])
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": files]), sessionID: "mcp")
        XCTAssertEqual(staged["warnings"]?.arrayValue?.count, 1)
        XCTAssertNotNil(staged["draftID"], "a warning is not a refusal")
        let plain = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: weather()), "files": files]), sessionID: "mcp")
        XCTAssertNil(plain["warnings"], "absent when there is nothing to say")
        XCTAssertTrue(MCPToolCatalog.tools.first { $0.name == "gizmos_stage" }?.description.contains("warnings, when present") ?? false)
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("its warnings, when present, name what staged but will not read as written, such as a badge whose default is longer than the twelve characters a tab shows"))
    }

    /// Round 18, request 5: a badge bound to the key a timer counts down to
    /// is the time left, redrawn each second; bound to any other key it is
    /// the value as written.
    func testABadgeBoundToTheTimersUntilKeyCountsDown() throws {
        XCTAssertEqual(GizmoTabBadge.countdown(to: 1_000 + 2_759.4, at: 1_000), "46:00", "rounded up, so it reads 0:00 at the end and not a second early")
        XCTAssertEqual(GizmoTabBadge.countdown(to: 1_000 + 2_759, at: 1_000), "45:59")
        XCTAssertEqual(GizmoTabBadge.countdown(to: 1_000 + 3_661, at: 1_000), "1:01:01")
        XCTAssertEqual(GizmoTabBadge.countdown(to: 1_000, at: 1_005), "0:00")
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("tab-countdown-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        func countdown(badge: [String]) -> GizmoManifestV2 {
            .init(id: "user.top-of-hour", revision: "1", name: "Top of the hour", origin: .user, experience: .app,
                  operations: [.init(id: "next", execution: .init(runtime: .python, entry: "main.py"))],
                  views: [.init(id: "clock", component: "timer", bindings: ["until": .init(source: .state, path: ["until"])])],
                  state: .init(defaultValue: .object(["until": .null, "label": .string("")])),
                  badge: .init(source: .state, path: badge))
        }
        let manifest = countdown(badge: ["until"])
        let badge = try XCTUnwrap(DockCatalog.badge(for: manifest, platform: platform))
        XCTAssertTrue(badge.countsDown)
        XCTAssertNil(badge.read(), "nothing to count down to yet")
        let instance = GizmoPlatform.installedInstanceID(gizmoID: manifest.id)
        let state = try platform.states.state(instanceID: instance, definition: manifest.state)
        _ = try platform.states.update(instanceID: instance, expectedRevision: state.revision,
                                       value: .object(["until": .number(Date().timeIntervalSince1970 + 90), "label": .string("")]), definition: manifest.state)
        XCTAssertTrue(["1:30", "1:29"].contains(badge.read() ?? ""), badge.read() ?? "nil")
        XCTAssertFalse(try XCTUnwrap(DockCatalog.badge(for: countdown(badge: ["label"]), platform: platform)).countsDown, "another key is the value as written")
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
        XCTAssertTrue(GizmoComponentCatalog.kitRule.contains("On an edge a resident is a tab showing its icon, plus one value when the manifest's badge binds a state key ({source: state, path: [temperature]}): a short string or a number, up to twelve characters, drawn under the icon and kept current as state changes, the tab growing to hold it"))
        XCTAssertFalse(GizmoComponentCatalog.kitRule.contains("never a value"))
        // Round 16 N10: a 7-character value staged, and nothing said what the tab draws past the limit.
        XCTAssertTrue(GizmoComponentCatalog.kitRule.contains("a longer value shows its first twelve characters and an ellipsis, so keep that key short (a word or a reading, not a sentence; staging warns when the key's default is longer)"))
        XCTAssertTrue(GizmoWireSchemaV2.json.contains("up to twelve characters and an ellipsis past them"))
        XCTAssertTrue(MCPInstructions.text.contains(GizmoComponentCatalog.kitRule))
    }
}
