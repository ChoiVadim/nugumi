import XCTest
@testable import Gizmate

/// The `agent` kind was retired on 2026-09-16. Its tools are still on disk —
/// in `Tools/<uuid>/tool.json` and inside migrated `legacy.execute` packages
/// decoded at run time — and must load as the kind they most nearly were.
final class ToolKindDecodingTests: XCTestCase {
    private func decode(_ json: String) throws -> GizmateTool {
        try JSONDecoder().decode(GizmateTool.self, from: Data(json.utf8))
    }

    func testARetiredAgentToolDecodesAsAPromptTool() throws {
        let tool = try decode(#"{"id":"0F5C1A3E-0000-4000-8000-000000000001","name":"Triage","kind":"agent","prompt":"Sort this.","maxSteps":12,"brief":"triage links"}"#)
        XCTAssertEqual(tool.kind, .prompt)
        XCTAssertEqual(tool.prompt, "Sort this.", "the instruction is what the tool was")
        XCTAssertTrue(tool.isUsable)
    }

    func testLiveKindsStillDecodeExactly() throws {
        XCTAssertEqual(try decode(#"{"id":"0F5C1A3E-0000-4000-8000-000000000002","kind":"python"}"#).kind, .python)
        XCTAssertEqual(try decode(#"{"id":"0F5C1A3E-0000-4000-8000-000000000003","kind":"native"}"#).kind, .native)
        XCTAssertEqual(try decode(#"{"id":"0F5C1A3E-0000-4000-8000-000000000004"}"#).kind, .prompt)
    }
}
