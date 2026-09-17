import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// The catalog is the wire face of `GizmoHostTools.handle`. Both directions are
/// pinned: every catalog method must dispatch in the host, and every method the
/// host dispatches must be in the catalog. The second half reads the host's
/// switch out of its source, because a `default:` arm means the set cannot be
/// enumerated at runtime — and a method that reaches the host but not the
/// catalog is exactly the "reaches every layer but the one that exposes it"
/// defect this project has shipped before.
final class MCPToolCatalogTests: XCTestCase {
    private let expectedNames: Set<String> = [
        "gizmos_list", "gizmos_inspect", "components_list", "capabilities_list",
        "gizmos_stage", "gizmos_run", "gizmos_activate", "gizmos_delete", "gizmos_restore",
        "gizmos_open", "gizmos_close", "gizmos_secret", "workspace_inspect", "workspace_apply",
        "runs_inspect", "runs_cancel",
        "artifacts_list", "artifacts_read", "state_read", "state_update",
        "settings_inspect", "settings_apply",
    ]

    private var hostToolsSource: String {
        get throws {
            let url = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
                .appendingPathComponent("Sources/Gizmate/Platform/GizmoHostTools.swift")
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    /// Every dotted string literal on a `case` line of the host file:
    /// `"gizmos.list"`, and both of `case "state.read", "state.update":`.
    /// `"setRingSlot"` has no dot and prose strings have no `case`.
    private func dispatchedMethods() throws -> Set<String> {
        let literal = try NSRegularExpression(pattern: #""([a-z]+\.[a-zA-Z]+)""#)
        var found = Set<String>()
        for line in try hostToolsSource.split(separator: "\n") {
            let text = String(line)
            guard text.trimmingCharacters(in: .whitespaces).hasPrefix("case ") else { continue }
            for match in literal.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                found.insert(String(text[Range(match.range(at: 1), in: text)!]))
            }
        }
        return found
    }

    func testCatalogNamesAreTheExpectedTwentyTwo() {
        XCTAssertEqual(Set(MCPToolCatalog.tools.map(\.name)), expectedNames)
        XCTAssertEqual(MCPToolCatalog.tools.count, expectedNames.count, "no duplicate methods")
        let valid = try! NSRegularExpression(pattern: "^[a-zA-Z0-9_-]{1,64}$")
        for tool in MCPToolCatalog.tools {
            XCTAssertNotNil(valid.firstMatch(in: tool.name, range: NSRange(tool.name.startIndex..., in: tool.name)),
                            "\(tool.name) is not a valid MCP tool name")
            XCTAssertEqual(tool.inputSchema["type"], .string("object"), "\(tool.name) schema must be an object")
            XCTAssertNotNil(tool.inputSchema["properties"], "\(tool.name) schema lists its properties")
            XCTAssertFalse(tool.description.isEmpty)
        }
    }

    func testCatalogMatchesTheMethodsTheHostDispatches() throws {
        let dispatched = try dispatchedMethods()
        XCTAssertFalse(dispatched.isEmpty, "the source scan must find the switch")
        XCTAssertEqual(Set(MCPToolCatalog.tools.map(\.method)), dispatched,
                       "catalog and GizmoHostTools.handle disagree")
    }

    /// The live check: a catalog method reaches its arm (any error but
    /// `unsupportedCapability` proves that), and a made-up one does not.
    @MainActor
    func testEveryCatalogMethodReachesTheHostAndAFakeOneDoesNot() async throws {
        let directory = try GizmoDisk.ensure(
            FileManager.default.temporaryDirectory.appendingPathComponent("mcp-catalog-\(UUID().uuidString)")
        )
        defer { try? FileManager.default.removeItem(at: directory) }
        let host = GizmoHostTools(platform: GizmoPlatform(root: directory))

        for tool in MCPToolCatalog.tools {
            do {
                _ = try await host.handle(tool.method, params: .object([:]), sessionID: "mcp")
            } catch let error as GizmoPlatformError {
                if case .unsupportedCapability = error { XCTFail("\(tool.method) is not dispatched by the host") }
            } catch {
                // Missing arguments, missing gizmo: the arm was reached.
            }
        }
        do {
            _ = try await host.handle("nope.nothing", params: .object([:]), sessionID: "mcp")
            XCTFail("a fake method must be refused")
        } catch let error as GizmoPlatformError {
            XCTAssertEqual(error, .unsupportedCapability("nope.nothing"), "the fixture discriminates")
        }
    }

    func testHostMethodRiskIsExplicit() {
        XCTAssertEqual(MCPOperationRisk.forHostMethod("gizmos.list"), .read)
        XCTAssertEqual(MCPOperationRisk.forHostMethod("gizmos.stage"), .reversibleWrite)
        XCTAssertEqual(MCPOperationRisk.forHostMethod("gizmos.run"), .execute)
        XCTAssertEqual(MCPOperationRisk.forHostMethod("gizmos.delete"), .destructive)
        XCTAssertEqual(MCPOperationRisk.forHostMethod("workspace.apply"), .reversibleWrite)
        XCTAssertEqual(MCPOperationRisk.forHostMethod("settings.inspect"), .read)
        XCTAssertEqual(MCPOperationRisk.forHostMethod("settings.apply"), .reversibleWrite)
        XCTAssertEqual(MCPOperationRisk.forHostMethod("unknown.method"), .execute, "unknown is the cautious answer")
    }

    func testAnnotationsFollowTheRiskTable() {
        func annotation(_ name: String, _ key: String) -> Bool? {
            MCPToolCatalog.tool(named: name)?.wire["annotations"]?[key]?.boolValue
        }
        XCTAssertEqual(annotation("gizmos_list", "readOnlyHint"), true)
        XCTAssertEqual(annotation("gizmos_list", "destructiveHint"), false)
        XCTAssertEqual(annotation("gizmos_stage", "readOnlyHint"), false)
        XCTAssertEqual(annotation("gizmos_stage", "destructiveHint"), false)
        XCTAssertEqual(annotation("gizmos_run", "destructiveHint"), true, "a run has the user's local access")
        XCTAssertEqual(annotation("gizmos_delete", "destructiveHint"), true)
        XCTAssertEqual(annotation("gizmos_activate", "destructiveHint"), true)
        XCTAssertEqual(annotation("gizmos_restore", "destructiveHint"), true)
        XCTAssertEqual(annotation("gizmos_open", "destructiveHint"), false)
        XCTAssertEqual(annotation("settings_inspect", "readOnlyHint"), true)
        XCTAssertEqual(annotation("settings_inspect", "destructiveHint"), false)
        XCTAssertEqual(annotation("settings_apply", "readOnlyHint"), false)
        XCTAssertEqual(annotation("settings_apply", "destructiveHint"), false, "every settings operation is reversible with another")
        for tool in MCPToolCatalog.tools {
            XCTAssertEqual(tool.wire["annotations"]?["openWorldHint"]?.boolValue, false, tool.name)
        }
    }

    func testCapabilitiesResultCarriesTheManifestSchema() throws {
        let catalog: GizmoValueV2 = .object(["runtimes": .array([.string("prompt")])])
        let wrapped = MCPToolCatalog.wrap(method: "capabilities.list", result: catalog)
        XCTAssertEqual(wrapped["catalog"], catalog)
        XCTAssertEqual(wrapped["manifestSchema"], try GizmoWireSchemaV2.value())
        XCTAssertEqual(MCPToolCatalog.wrap(method: "gizmos.list", result: catalog), catalog, "only capabilities is wrapped")
    }

    /// tester1 N2: the schema said `{kind, id?}` for every Ring item; the host
    /// took that for `setRingSlot.item` and the Swift enum's own encoding for
    /// `upsertFolder.folder.slots`. Typed on both sides: every case the enum
    /// has encodes to a kind the schema lists with no key the schema lacks,
    /// every kind the schema lists decodes, and a made-up kind does not.
    func testRingItemSchemaAndCodecAgreeOnEveryKind() throws {
        let variants = try XCTUnwrap(
            MCPToolCatalog.tool(named: "workspace_apply")?.inputSchema["properties"]?["operations"]?["items"]?["anyOf"]?.arrayValue)
        func variant(_ op: String) throws -> GizmoValueV2 {
            try XCTUnwrap(variants.first { $0["properties"]?["op"]?["enum"]?.arrayValue == [.string(op)] }, "no \(op) variant")
        }
        let itemSchema = try XCTUnwrap(try variant("setRingSlot")["properties"]?["item"])
        XCTAssertEqual(try variant("upsertFolder")["properties"]?["folder"]?["properties"]?["slots"]?["items"], itemSchema,
                       "setRingSlot.item and upsertFolder.folder.slots must be one shape")
        let properties = try XCTUnwrap(itemSchema["properties"]?.objectValue)
        let schemaKinds = Set(try XCTUnwrap(properties["kind"]?["enum"]?.arrayValue).compactMap { $0.stringValue })
        let cases: [GizmoWorkspaceRingItem] = [.empty, .gizmo("user.a"), .folder("f")]

        var codecKinds = Set<String>()
        for item in cases {
            let wire = try GizmoValueV2(encoding: item)
            let kind = try XCTUnwrap(wire["kind"]?.stringValue, "\(item) encodes no kind")
            codecKinds.insert(kind)
            XCTAssertTrue(Set(try XCTUnwrap(wire.objectValue).keys).isSubset(of: Set(properties.keys)),
                          "\(kind) encodes a key the schema does not list")
            XCTAssertEqual(try wire.decode(GizmoWorkspaceRingItem.self), item)
        }
        XCTAssertEqual(codecKinds, schemaKinds, "catalog ringItem and GizmoWorkspaceRingItem disagree")
        XCTAssertEqual(codecKinds.count, cases.count, "the fixture names every case once")

        for kind in schemaKinds {
            let payload: GizmoValueV2 = kind == "empty"
                ? .object(["kind": .string(kind)])
                : .object(["kind": .string(kind), "id": .string("x")])
            XCTAssertNoThrow(try payload.decode(GizmoWorkspaceRingItem.self), "\(kind) is documented but does not decode")
        }
        XCTAssertThrowsError(try GizmoValueV2.object(["kind": .string("widget")]).decode(GizmoWorkspaceRingItem.self),
                             "the fixture discriminates")
    }

    /// A tombstone was forever (160 after one day of testing); an agent that
    /// will never restore says so with purge, and the host must read it.
    func testGizmosDeleteAdvertisesPurgeAndTheHostReadsIt() throws {
        let delete = try XCTUnwrap(MCPToolCatalog.tool(named: "gizmos_delete"))
        let properties = delete.inputSchema["properties"]?.objectValue
        XCTAssertEqual(properties?["purge"]?["type"], .string("boolean"))
        XCTAssertFalse(delete.inputSchema["required"]?.arrayValue?.contains(.string("purge")) ?? false, "optional: the default keeps the week")
        XCTAssertTrue(delete.description.contains("purge true removes them at once"), delete.description)
        // tester1 round 13 N2: a tombstone has no active revision to supply.
        XCTAssertEqual(delete.inputSchema["required"], .array([.string("gizmoID")]))
        XCTAssertTrue(delete.description.contains("A gizmo already deleted, or only staged and never activated, is purged by gizmoID and purge true alone."), delete.description)
        XCTAssertTrue(try hostToolsSource.contains("params[\"purge\"]"), "the host reads what the catalog advertises")
    }

    func testStateUpdateDoesNotAdvertiseTheIgnoredRequestID() {
        let properties = MCPToolCatalog.tool(named: "state_update")?.inputSchema["properties"]?.objectValue
        XCTAssertNil(properties?["requestID"], "the host never reads it; advertising it would be a lie")
    }

    /// tester1 round 10 N4: gizmos_run listed instanceID and itemID and
    /// described neither, and itemID filled no item binding.
    func testGizmosRunDescribesInstanceIDAndNoLongerTakesItemID() throws {
        let run = try XCTUnwrap(MCPToolCatalog.tool(named: "gizmos_run"))
        let properties = run.inputSchema["properties"]?.objectValue
        XCTAssertNotNil(properties?["instanceID"])
        XCTAssertNil(properties?["itemID"], "it keyed a row's request lock and filled nothing an agent could see")
        XCTAssertTrue(run.description.contains("instanceID names the app state the run reads and writes: omitted, it is \"default\", the instance the gizmo's ring slot or edge tab shows"), run.description)
        XCTAssertTrue(run.description.contains("An action that binds item values (a row's button) runs here with those values passed inline under inputs."), run.description)
        XCTAssertFalse(try hostToolsSource.contains("params[\"itemID\"]"), "the host reads no itemID either")
    }
}
