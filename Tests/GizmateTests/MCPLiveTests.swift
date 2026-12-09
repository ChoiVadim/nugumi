import XCTest
@testable import Gizmate

/// The Providers page's key check against the real treg and Composio. Run with
/// GIZMATE_LIVE_MCP=1 TREG_KEY=... COMPOSIO_KEY=... swift test --filter MCPLiveTests
@MainActor
final class MCPLiveTests: XCTestCase {
    private func key(_ name: String) throws -> String {
        let env = ProcessInfo.processInfo.environment
        guard env["GIZMATE_LIVE_MCP"] == "1", let value = env[name], !value.isEmpty else { throw XCTSkip("set GIZMATE_LIVE_MCP=1 and \(name)") }
        return value
    }

    private func check(_ name: String, _ key: String) async -> APIKeyValidator.Outcome {
        let preset = MCPPreset.all.first { $0.name == name }!
        return await MCPComponent.check(preset.connection(key), as: "live-\(name)", probe: preset.probe)
    }

    func testTregTakesItsKeyAndRefusesAWrongOne() async throws {
        let good = try key("TREG_KEY")
        guard case .valid = await check("treg", good) else { return XCTFail("treg refused its own key") }
        guard case .invalid = await check("treg", "not-a-real-key") else { return XCTFail("treg took a made-up key") }
    }

    func testComposioTakesItsKeyAndRefusesAWrongOne() async throws {
        let good = try key("COMPOSIO_KEY")
        guard case .valid = await check("composio", good) else { return XCTFail("Composio refused its own key") }
        guard case .invalid = await check("composio", "not-a-real-key") else { return XCTFail("Composio took a made-up key") }
    }
}
