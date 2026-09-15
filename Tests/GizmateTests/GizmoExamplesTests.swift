import AppKit
import Foundation
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class GizmoExamplesTests: XCTestCase {
    func testAllFivePackagesUseCommonContractAndRegisteredComponents() throws {
        let packages = try GizmoExamples.packages()
        XCTAssertEqual(packages.count, 5)
        XCTAssertEqual(Set(packages.map(\.manifest.id)).count, 5)
        XCTAssertEqual(Set(packages.flatMap { $0.manifest.operations.map(\.execution.runtime) }), [.prompt, .python, .agent, .native])
        for package in packages {
            try package.manifest.validate()
            try GizmoComponentCatalog.validate(package.manifest)
            for entry in package.manifest.operations.compactMap(\.execution.entry) { XCTAssertNotNil(package.files[entry]) }
        }
        let explain = try XCTUnwrap(packages.first { $0.manifest.id == "bundled.explain-v2" }).manifest
        XCTAssertEqual(explain.operation(id: "run")?.input(named: "source")?.acquisition, ["selection", "ask"])
        let capture = try XCTUnwrap(packages.first { $0.manifest.id == "bundled.capture-extract-v2" }).manifest
        XCTAssertEqual(capture.operation(id: "run")?.input(named: "image")?.acquisition, ["screenshot"])
    }

    func testBundledViewActionsUseEventsSupportedByTheirComponents() throws {
        let catalog = Dictionary(uniqueKeysWithValues: GizmoComponentCatalog.components.map { ($0.id, Set($0.events)) })
        func verify(_ views: [GizmoViewV2], packageID: String) throws {
            for view in views {
                let events = try XCTUnwrap(catalog[view.component], "Unknown component in " + packageID)
                for action in view.actions {
                    XCTAssertTrue(events.contains(action.event), "\(packageID) / \(view.id): \(view.component) does not support \(action.event)")
                }
                try verify(view.children, packageID: packageID)
            }
        }
        for package in try GizmoExamples.packages() { try verify(package.manifest.views, packageID: package.manifest.id) }
    }

    @MainActor func testSeedOncePreservesEditedAndDeletedPackagesAcrossRestart() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GizmoPackageStore(root: directory)
        XCTAssertEqual(try GizmoExamples.seed(into: store).count, 5)
        var manifest = try store.package("bundled.explain-v2").manifest
        manifest.name = "My explanation"
        manifest.revision = "user-edit-2"
        let draft = try store.stage(manifest, files: [:])
        _ = try store.save(draft.id)
        try store.delete("bundled.image-batch-v2")
        let restarted = GizmoPackageStore(root: directory)
        XCTAssertEqual(try GizmoExamples.seed(into: restarted), [])
        XCTAssertEqual(restarted.packages.count, 4)
        XCTAssertEqual(try restarted.package(manifest.id).manifest.name, "My explanation")
        XCTAssertThrowsError(try restarted.package("bundled.image-batch-v2"))
    }

    @MainActor func testImageBatchRealPythonPartialFailureAndDurableFiles() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = try pythonPlatform(directory)
        let image = directory.appendingPathComponent("source.png")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 16, pixelsHigh: 8, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        for x in 0..<16 { for y in 0..<8 { bitmap.setColor(NSColor(deviceRed: 1, green: 0, blue: 0, alpha: 1), atX: x, y: y) } }
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: image)
        let text = directory.appendingPathComponent("not-an-image.txt")
        try Data("A text fixture is not an image.".utf8).write(to: text)
        let run = try await platform.run(gizmoID: "bundled.image-batch-v2", inputs: [
            "files": .inline(.array([file(image), file(text)])), "size": .inline(.number(8))
        ], scope: .init(fileRoots: [directory]))
        XCTAssertEqual(run.status, .succeeded)
        let summary = try platform.artifacts.value(XCTUnwrap(run.outputs["summary"])).decode(GizmoTableValueV2.self)
        XCTAssertEqual(summary.rows.count, 2)
        XCTAssertEqual(summary.rows[0].values["status"], .string("resized"))
        XCTAssertEqual(summary.rows[0].values["width"], .number(8))
        XCTAssertEqual(summary.rows[0].values["height"], .number(4))
        XCTAssertEqual(summary.rows[1].values["status"], .string("error"))
        XCTAssertFalse(summary.rows[1].values["error"]?.stringValue?.isEmpty ?? true)
        let filesReference = try XCTUnwrap(run.outputs["files"])
        let gallery = try platform.artifacts.value(XCTUnwrap(run.outputs["gallery"])).decode([GizmoCollectionItemV2].self)
        XCTAssertEqual(gallery.count, 1)
        XCTAssertEqual(gallery[0].type, .image)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Workspaces/" + run.id).path))
        let restarted = GizmoPlatform(root: directory)
        let saved = try XCTUnwrap(restarted.artifacts.value(filesReference).arrayValue?.first)
        let outputPath = try XCTUnwrap(saved["path"]?.stringValue)
        XCTAssertTrue(FileManager.default.fileExists(atPath: outputPath))
        XCTAssertNotNil(NSImage(contentsOfFile: outputPath))
    }

    @MainActor func testReadingInboxRealCRUDPersistenceAndStaleSummaryRejection() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var platform = try pythonPlatform(directory)
        let gizmoID = "bundled.reading-inbox-v2"
        let instanceID = "test-reading-inbox"
        let material = directory.appendingPathComponent("reading.md")
        try Data("# Real file\nThis text survives a relaunch.".utf8).write(to: material)
        let added = try await platform.run(gizmoID: gizmoID, operationID: "add", inputs: [
            "title": .inline(.string("Article")), "text": .inline(.string("Original text")),
            "url": .inline(.string("https://example.com/article")), "files": .inline(.array([file(material)]))
        ], scope: .init(fileRoots: [directory]), instanceID: instanceID)
        XCTAssertEqual(added.status, .succeeded)
        var state = try platform.states.state(instanceID: instanceID).value
        let initialItems = try XCTUnwrap(state["items"]?.arrayValue)
        XCTAssertEqual(initialItems.count, 2)
        let articleID = try XCTUnwrap(initialItems[0]["id"]?.stringValue)
        let fileID = try XCTUnwrap(initialItems[1]["id"]?.stringValue)
        let path = try XCTUnwrap(initialItems[1]["attachments"]?.arrayValue?.first?["path"]?.stringValue)
        XCTAssertTrue(path.contains("Artifacts"))
        try FileManager.default.removeItem(at: material)
        platform = try pythonPlatform(directory)
        state = try platform.states.state(instanceID: instanceID).value
        XCTAssertEqual(state["items"]?.arrayValue?.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        _ = try await platform.run(gizmoID: gizmoID, operationID: "select", inputs: ["itemID": .inline(.string(articleID))], instanceID: instanceID)
        state = try platform.states.state(instanceID: instanceID).value
        XCTAssertEqual(state["editor"]?["title"], .string("Article"))
        _ = try await platform.run(gizmoID: gizmoID, operationID: "edit", inputs: [
            "itemID": .inline(.string(articleID)), "title": .inline(.string("Edited article")),
            "text": .inline(.string("Updated reading content")), "version": .inline(.number(1))
        ], instanceID: instanceID)
        _ = try await platform.run(gizmoID: gizmoID, operationID: "search", inputs: ["query": .inline(.string("Edited"))], instanceID: instanceID)
        state = try platform.states.state(instanceID: instanceID).value
        XCTAssertEqual(state["query"], .string("Edited"))
        XCTAssertEqual(state["items"]?.arrayValue?.first?["version"], .number(2))
        do {
            _ = try await platform.run(gizmoID: gizmoID, operationID: "storeSummary", inputs: [
                "target": .inline(.object(["id": .string(articleID), "version": .number(1)])), "summary": .inline(.string("Stale summary"))
            ], instanceID: instanceID)
            XCTFail("A summary for the old content must not replace the current item.")
        } catch { XCTAssertTrue(error.localizedDescription.contains("changed after")) }
        _ = try await platform.run(gizmoID: gizmoID, operationID: "storeSummary", inputs: [
            "target": .inline(.object(["id": .string(articleID), "version": .number(2)])), "summary": .inline(.string("Current summary fixture"))
        ], instanceID: instanceID)
        _ = try await platform.run(gizmoID: gizmoID, operationID: "remove", inputs: ["itemID": .inline(.string(fileID))], instanceID: instanceID)
        let restarted = GizmoPlatform(root: directory)
        let persisted = try restarted.states.state(instanceID: instanceID).value
        XCTAssertEqual(persisted["items"]?.arrayValue?.count, 1)
        XCTAssertEqual(persisted["items"]?.arrayValue?.first?["id"], .string(articleID))
        XCTAssertEqual(persisted["items"]?.arrayValue?.first?["summary"], .string("Current summary fixture"))
    }

    @MainActor func testResearchFetchUsesRealFixtureHTTPAndReportsPartialFailure() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = try pythonPlatform(directory)
        let portFile = directory.appendingPathComponent("server-port.txt")
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/opt/homebrew/bin/python3")
        server.arguments = ["-u", "-c", """
        from http.server import HTTPServer, BaseHTTPRequestHandler
        from pathlib import Path
        from socketserver import TCPServer
        class Server(HTTPServer):
            def server_bind(self):
                TCPServer.server_bind(self)
                self.server_name = 'localhost'
                self.server_port = self.server_address[1]
        class Handler(BaseHTTPRequestHandler):
            def do_GET(self):
                self.send_response(200)
                self.send_header('Content-Type', 'text/html; charset=utf-8')
                self.end_headers()
                self.wfile.write(b'<html><head><title>Fixture source</title><script>secret junk</script></head><body><h1>Evidence</h1><p>The fixture contains a verified sentence.</p></body></html>')
            def log_message(self, *args): pass
        server = Server(('127.0.0.1', 0), Handler)
        Path('server-port.txt').write_text(str(server.server_port))
        server.serve_forever()
        """]
        server.currentDirectoryURL = directory
        server.environment = ["PATH": "/opt/homebrew/bin:/usr/bin:/bin", "HOME": directory.path]
        server.standardOutput = FileHandle.nullDevice
        server.standardError = FileHandle.nullDevice
        try server.run()
        defer { if server.isRunning { server.terminate(); server.waitUntilExit() } }
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: portFile.path) { try await Task.sleep(nanoseconds: 20_000_000) }
        let port = try String(contentsOf: portFile, encoding: .utf8)
        let url = "http://127.0.0.1:" + port + "/source"
        let run = try await platform.run(gizmoID: "bundled.research-assistant-v2", operationID: "fetch", inputs: [
            "urls": .inline(.array([.string(url), .string("file:///etc/passwd")]))
        ])
        let content = try platform.artifacts.value(XCTUnwrap(run.outputs["content"])).decode([GizmoCollectionItemV2].self)
        XCTAssertEqual(content.count, 1)
        XCTAssertEqual(content[0].value["url"], .string(url))
        XCTAssertEqual(content[0].value["title"], .string("Fixture source"))
        let body = try XCTUnwrap(content[0].value["text"]?.stringValue)
        XCTAssertTrue(body.contains("verified sentence"))
        XCTAssertFalse(body.contains("secret junk"))
        let sources = try platform.artifacts.value(XCTUnwrap(run.outputs["sources"])).decode(GizmoTableValueV2.self)
        XCTAssertEqual(sources.rows.map { $0.values["status"] }, [.string("retrieved"), .string("error")])
    }

    private func temporaryDirectory() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-examples-" + UUID().uuidString))
    }

    private func file(_ url: URL) -> GizmoValueV2 {
        .object(["path": .string(url.path), "name": .string(url.lastPathComponent)])
    }

    @MainActor private func pythonPlatform(_ directory: URL) throws -> GizmoPlatform {
        let uv = ["/opt/homebrew/bin/uv", NSHomeDirectory() + "/.local/bin/uv"].first { FileManager.default.isExecutableFile(atPath: $0) }
        guard let uv, FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/python3") else { throw XCTSkip("Offline integration requires installed uv and Homebrew Python") }
        let platform = GizmoPlatform(root: directory)
        try GizmoExamples.seed(into: platform.packages)
        platform.authorize = { _, _ in true }
        platform.pythonExecutor = { context in
            try await GizmoPythonExecutor.execute(context, uv: URL(fileURLWithPath: uv), environment: [
                "PATH": "/opt/homebrew/bin:/usr/bin:/bin", "HOME": directory.path,
                "UV_CACHE_DIR": directory.appendingPathComponent("cache").path,
                "UV_PYTHON": "/opt/homebrew/bin/python3", "UV_PYTHON_DOWNLOADS": "never"
            ])
        }
        return platform
    }
}
