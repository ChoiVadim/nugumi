import XCTest
@testable import Gizmate

final class AgentConnectCommandTests: XCTestCase {
    func testTheLineIsShortAndNamesNoMachine() {
        XCTAssertEqual(AgentConnectCommand.line(command: MCPShimLink.displayPath, socket: nil), "Run ~/.local/bin/gizmo setup")
        XCTAssertEqual(
            AgentConnectCommand.line(command: MCPShimLink.displayPath, socket: URL(fileURLWithPath: "/tmp/g/mcp.sock")),
            "Run ~/.local/bin/gizmo setup --socket /tmp/g/mcp.sock"
        )
        // Without the link the absolute shim path is the fallback, still one line.
        XCTAssertEqual(AgentConnectCommand.line(command: "/Applications/Gizmate.app/Contents/MacOS/gizmo", socket: nil),
                       "Run /Applications/Gizmate.app/Contents/MacOS/gizmo setup")
    }

    func testTheLinkIsCreatedRepointedAndNeverClobbersARealFile() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("home-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: home) }
        let shim = home.appendingPathComponent("Gizmate.app/Contents/MacOS/gizmo")
        let rebuilt = home.appendingPathComponent("build/gizmo")

        XCTAssertFalse(MCPShimLink.isInstalled(for: shim, home: home))
        try MCPShimLink.install(shim: shim, home: home)
        XCTAssertTrue(MCPShimLink.isInstalled(for: shim, home: home))
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: MCPShimLink.url(home: home).path), shim.path)

        try MCPShimLink.install(shim: rebuilt, home: home)
        XCTAssertTrue(MCPShimLink.isInstalled(for: rebuilt, home: home), "a moved app repoints the link")
        XCTAssertFalse(MCPShimLink.isInstalled(for: shim, home: home))

        try FileManager.default.removeItem(at: MCPShimLink.url(home: home))
        try Data("not a link".utf8).write(to: MCPShimLink.url(home: home))
        XCTAssertThrowsError(try MCPShimLink.install(shim: shim, home: home), "a real file there is somebody's, not ours")
        XCTAssertEqual(try String(contentsOf: MCPShimLink.url(home: home), encoding: .utf8), "not a link")
    }
}
