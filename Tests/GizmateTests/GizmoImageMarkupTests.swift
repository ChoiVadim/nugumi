import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// "Keep my screenshots in a grid, and when I press one let me draw on it in
/// red" (2026-10-07): the pen only drew over a fresh capture of the screen,
/// never over a picture the person already had.
@MainActor
final class GizmoImageMarkupTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("markup-\(UUID().uuidString)"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func context(_ image: GizmoValueV2, headless: Bool = false) throws -> GizmoExecutionContext {
        let operation = GizmoOperationV2(id: "mark", inputs: [.init(name: "image", type: .image)], outputs: [.init(name: "image", type: .image)],
                                         execution: .init(runtime: .native, capability: GizmoNativeExecutors.markupCapability))
        let manifest = GizmoManifestV2(id: "stranger.shots", revision: "1", name: "Shots", origin: .user, operations: [operation])
        var scope = GizmoRunScope(fileRoots: [directory])
        scope.headless = headless
        let workspace = try GizmoDisk.ensure(directory.appendingPathComponent("Workspace"))
        return .init(package: .init(manifest: manifest, directory: directory), operation: operation, runID: "r",
                     inputs: ["image": image], workspace: workspace, scope: scope, state: nil)
    }

    func testTheDrawingIsSavedBesideThePersonsPictureAndNeverOverIt() async throws {
        let folder = try GizmoDisk.ensure(directory.appendingPathComponent("Screenshots"))
        let shot = folder.appendingPathComponent("Shot.png")
        let png = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        try png.write(to: shot)
        let image: GizmoValueV2 = .object(["path": .string(shot.path), "originalPath": .string(shot.path)])
        var drawnOn: [URL] = []
        let marked = png + Data("marked".utf8)
        for _ in 0..<2 {
            let result = try await GizmoNativeExecutors.markup(try context(image)) { drawnOn.append($0); return marked }
            XCTAssertEqual(result.outputs["image"]?["mediaType"], .string("image/png"))
        }
        XCTAssertEqual(drawnOn.map(\.lastPathComponent), ["Shot.png", "Shot.png"])
        XCTAssertEqual(try Data(contentsOf: shot), png)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("Shot marked.png")), marked)
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("Shot marked 2.png")), marked)
    }

    func testEscapeCancelsAndARunOverMCPRefuses() async throws {
        let shot = directory.appendingPathComponent("Shot.png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: shot)
        let image: GizmoValueV2 = .object(["path": .string(shot.path)])
        do {
            _ = try await GizmoNativeExecutors.markup(try context(image)) { _ in nil }
            XCTFail("Escape must cancel the run")
        } catch is CancellationError {}
        do {
            _ = try await GizmoNativeExecutors.markup(try context(image, headless: true)) { _ in XCTFail("nothing is shown over MCP"); return nil }
            XCTFail("a headless run must refuse")
        } catch {
            XCTAssertTrue(error.localizedDescription.contains("a run over MCP shows nothing on their screen"), error.localizedDescription)
        }
    }

    /// The card's own picture may be passed on; nothing else in state is.
    func testACardsFilesAreTheOnesItsRecordNames() {
        let item: GizmoValueV2 = .object(["id": .string("1"), "picture": .object(["path": .string("/Users/me/Desktop/Screenshots/a.png")]),
                                          "attachments": .array([.object(["path": .string("/tmp/b.pdf")])]), "title": .string("path")])
        XCTAssertEqual(Set(GizmoSurfaceModel.filePaths(in: item)), ["/Users/me/Desktop/Screenshots/a.png", "/tmp/b.pdf"])
        XCTAssertNotNil(GizmoComponentCatalog.nativeCapabilities["image.markup"])
        XCTAssertTrue(GizmoComponentCatalog.permissions["<native capability>"]?.contains("image.markup") ?? false)
    }
}
