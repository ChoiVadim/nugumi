import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// Decided 2026-09-16: a call that arrives through the MCP session was
/// approved in the harness's own permission prompt, by a person who could
/// have run the same code from that harness's shell. Gizmate's "Allow
/// <gizmo>?" card asked the same question a second time, once per staged
/// draft, and sat app-modal in front of the edges while it waited.
@MainActor
final class GizmoHarnessConsentTests: XCTestCase {
    private func root() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-harness-consent-\(UUID().uuidString)"))
    }

    /// Everything a card can be shown for, spread over two operations: a
    /// manifest capability, trusted local execution for Python, a native
    /// capability, and an acquired input. Only `run` is ever run here; the
    /// approval is for the package, not the operation.
    private func manifest() -> GizmoManifestV2 {
        .init(id: "user.counter", revision: "1", name: "Counter", origin: .user,
              operations: [
                .init(id: "run", inputs: [], outputs: [.init(name: "text", type: .text)],
                      execution: .init(runtime: .python, entry: "main.py")),
                .init(id: "copy", inputs: [.init(name: "text", type: .text, acquisition: ["selection"])],
                      outputs: [.init(name: "text", type: .text)],
                      execution: .init(runtime: .native, capability: "delivery.clipboard")),
              ],
              capabilities: ["network", "delivery.clipboard"])
    }

    private static let requested: Set<String> = ["network", "execution.trusted-local", "delivery.clipboard", "input.selection"]

    private func platform(at directory: URL) -> GizmoPlatform {
        let platform = GizmoPlatform(root: directory)
        platform.pythonExecutor = { _ in .init(outputs: ["text": .string("ran")]) }
        return platform
    }

    private func stage(_ host: GizmoHostTools, sessionID: String) async throws -> (draftID: String, fingerprint: String) {
        let staged = try await host.handle("gizmos.stage",
            params: .object(["manifest": try .init(encoding: manifest()), "files": .object(["main.py": .string("print('ran')\n")])]),
            sessionID: sessionID)
        return (try XCTUnwrap(staged["draftID"]?.stringValue), try XCTUnwrap(staged["fingerprint"]?.stringValue))
    }

    private func draftSnapshot(_ platform: GizmoPlatform, draftID: String) throws -> GizmoPackageSnapshot {
        let draft = try XCTUnwrap(platform.packages.drafts.first { $0.id == draftID })
        return .init(manifest: draft.manifest, directory: draft.directory)
    }

    func testAnMCPRunOfAnUnapprovedPackageRaisesNoCardAndRecordsTheApproval() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = platform(at: directory)
        platform.authorizePackage = { _, missing in XCTFail("the harness already asked; Gizmate asked again for \(missing.sorted())"); return false }
        platform.authorize = { _, missing in XCTFail("the harness already asked; Gizmate asked again for \(missing.sorted())"); return false }
        let host = GizmoHostTools(platform: platform)
        let (draftID, _) = try await stage(host, sessionID: MCPSession.sessionID)

        let result = try await host.handle("gizmos.run",
            params: .object(["gizmoID": .string("user.counter"), "draftID": .string(draftID)]), sessionID: MCPSession.sessionID)

        XCTAssertEqual(result["run"]?["status"], .string("succeeded"))
        // The same file authorizeGizmo writes after Allow, so a later ring or
        // edge run of these exact bytes finds nothing left to ask about.
        let file = try GizmoPackagePermission.file(try draftSnapshot(platform, draftID: draftID), root: directory)
        XCTAssertEqual(try GizmoDisk.read(Set<String>.self, from: file), Self.requested)
    }

    func testARunFromAnotherSessionStillAsks() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = platform(at: directory)
        var asked: [Set<String>] = []
        platform.authorizePackage = { _, missing in asked.append(missing); return true }
        let host = GizmoHostTools(platform: platform)
        let (draftID, _) = try await stage(host, sessionID: "home")

        let result = try await host.handle("gizmos.run",
            params: .object(["gizmoID": .string("user.counter"), "draftID": .string(draftID)]), sessionID: "home")

        XCTAssertEqual(result["run"]?["status"], .string("succeeded"))
        XCTAssertEqual(asked, [["network", "delivery.clipboard", "execution.trusted-local"]], "the card still asks for what this run needs")
        let file = try GizmoPackagePermission.file(try draftSnapshot(platform, draftID: draftID), root: directory)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path), "a stubbed Allow records nothing; only the app's card does")
    }

    func testActivationThroughMCPRecordsTheApprovalForTheInstalledBytes() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = platform(at: directory)
        platform.authorizePackage = { _, _ in XCTFail("the harness already asked"); return false }
        let host = GizmoHostTools(platform: platform)
        let (draftID, fingerprint) = try await stage(host, sessionID: MCPSession.sessionID)
        _ = try await host.handle("gizmos.run",
            params: .object(["gizmoID": .string("user.counter"), "draftID": .string(draftID)]), sessionID: MCPSession.sessionID)
        // Forget the preview's approval: activation must stand on its own,
        // for a draft previewed before the app last quit.
        try FileManager.default.removeItem(at: try GizmoPackagePermission.file(try draftSnapshot(platform, draftID: draftID), root: directory))

        _ = try await host.handle("gizmos.activate",
            params: .object(["draftID": .string(draftID), "fingerprint": .string(fingerprint)]), sessionID: MCPSession.sessionID)

        let file = try GizmoPackagePermission.file(try platform.package("user.counter"), root: directory)
        XCTAssertEqual(try GizmoDisk.read(Set<String>.self, from: file), Self.requested)
    }

    /// An open is a harness's call too: a resident opened for a look ran its
    /// onMount into "Allow execution.trusted-local before running" (tester1
    /// round 5, seen on gizmos_open of an unapproved app).
    func testOpeningThroughMCPRecordsTheApprovalToo() async throws {
        let directory = try root()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = platform(at: directory)
        platform.authorizePackage = { _, _ in XCTFail("the harness already asked"); return false }
        let library = GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory), opener: { _ in })
        let host = GizmoHostTools(platform: platform, library: library)
        let (draftID, fingerprint) = try await stage(host, sessionID: MCPSession.sessionID)
        _ = try await host.handle("gizmos.run", params: .object(["gizmoID": .string("user.counter"), "draftID": .string(draftID)]), sessionID: MCPSession.sessionID)
        _ = try await host.handle("gizmos.activate", params: .object(["draftID": .string(draftID), "fingerprint": .string(fingerprint)]), sessionID: MCPSession.sessionID)
        try FileManager.default.removeItem(at: try GizmoPackagePermission.file(try platform.package("user.counter"), root: directory))

        _ = try await host.handle("gizmos.open", params: .object(["gizmoID": .string("user.counter")]), sessionID: MCPSession.sessionID)

        let file = try GizmoPackagePermission.file(try platform.package("user.counter"), root: directory)
        XCTAssertEqual(try GizmoDisk.read(Set<String>.self, from: file), Self.requested)
    }
}
