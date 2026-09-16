import XCTest
@testable import GizmateToolAgentCore

/// The Swift constant must be the checked-in schema, byte for byte in meaning:
/// it is what an external agent is handed by `capabilities.list`, and a stale
/// copy would have it write manifests the host then rejects.
final class GizmoWireSchemaTests: XCTestCase {
    private var schemaFile: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Schemas/gizmo-v2.schema.json")
    }

    func testEmbeddedSchemaMatchesTheCheckedInFile() throws {
        let file = try JSONDecoder().decode(GizmoValueV2.self, from: Data(contentsOf: schemaFile))
        XCTAssertEqual(try GizmoWireSchemaV2.value(), file)
    }

    func testEmbeddedSchemaDefinesTheManifest() throws {
        let value = try GizmoWireSchemaV2.value()
        XCTAssertNotNil(value["$defs"]?["GizmoManifestV2"])
        XCTAssertEqual(value["$ref"], .string("#/$defs/GizmoManifestV2"))
    }
}
