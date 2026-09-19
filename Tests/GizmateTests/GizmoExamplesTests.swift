import AppKit
import Foundation
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class GizmoExamplesTests: XCTestCase {
    func testEveryShippedPackageUsesTheCommonContractAndRegisteredComponents() throws {
        let packages = try GizmoExamples.packages()
        XCTAssertEqual(packages.count, 9)
        XCTAssertEqual(Set(packages.map(\.manifest.id)).count, 9)
        XCTAssertEqual(Set(packages.flatMap { $0.manifest.operations.map(\.execution.runtime) }), [.prompt, .python, .native])
        for package in packages {
            try package.manifest.validate()
            try GizmoComponentCatalog.validate(package.manifest)
            for entry in package.manifest.operations.compactMap(\.execution.entry) { XCTAssertNotNil(package.files[entry]) }
        }
        let explain = try XCTUnwrap(packages.first { $0.manifest.id == "bundled.explain-v2" }).manifest
        XCTAssertEqual(explain.operation(id: "run")?.input(named: "source")?.acquisition, ["selection", "ask"])
        let capture = try XCTUnwrap(packages.first { $0.manifest.id == "bundled.capture-extract-v2" }).manifest
        XCTAssertEqual(capture.operation(id: "run")?.input(named: "image")?.acquisition, ["screenshot"])
        // 2026-09-17: the Clipboard history and the four screenshot tools.
        let clipboard = try XCTUnwrap(packages.first { $0.manifest.id == "bundled.clipboard-v2" }).manifest
        XCTAssertEqual(clipboard.lifecycle?.onClipboardChange, "record")
        XCTAssertTrue(clipboard.summary.localizedCaseInsensitiveContains("password"), "it keeps what the person copies")
        let shots = ["area": "screenshot", "screen": "screen", "draw": "drawnScreenshot", "marked": "drawnScreen"]
        for (slug, acquisition) in shots {
            let shot = try XCTUnwrap(packages.first { $0.manifest.id == "bundled.shot-\(slug)-v2" }).manifest
            XCTAssertEqual(shot.operations.first?.input(named: "image")?.acquisition, [acquisition], slug)
            XCTAssertEqual(shot.operations.first?.outputs.first?.delivery, .clipboard, slug)
        }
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
        XCTAssertEqual(try GizmoExamples.seed(into: store).count, 9)
        var manifest = try store.package("bundled.explain-v2").manifest
        manifest.name = "My explanation"
        manifest.revision = "user-edit-2"
        let draft = try store.stage(manifest, files: [:])
        _ = try store.save(draft.id)
        try store.delete("bundled.image-batch-v2")
        let restarted = GizmoPackageStore(root: directory)
        XCTAssertEqual(try GizmoExamples.seed(into: restarted), [])
        XCTAssertEqual(restarted.packages.count, 8)
        XCTAssertEqual(try restarted.package(manifest.id).manifest.name, "My explanation")
        XCTAssertThrowsError(try restarted.package("bundled.image-batch-v2"))
    }

    /// A fix to a shipped gizmo has to reach the people who already have it.
    /// Until 2026-09-17 the seed record held only ids, so it never did: the
    /// clipboard history that recorded a copied video as its name went on
    /// doing that forever on every Mac that had it.
    @MainActor func testANewerShippedRevisionSeedsOverAnUntouchedBundledGizmo() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GizmoPackageStore(root: directory)
        let shipped = try XCTUnwrap(GizmoExamples.packages().first { $0.manifest.id == "bundled.clipboard-v2" })
        let files = shipped.files
        // The build before this one: the same gizmo at an earlier revision.
        var earlier = shipped.manifest
        earlier.revision = "seeded-earlier"
        XCTAssertTrue(try store.seed(earlier, files: files))
        XCTAssertEqual(store.activeRevision(for: earlier.id), "seeded-earlier")

        var fixed = shipped.manifest
        fixed.name = "Clipboard, fixed"
        XCTAssertTrue(try store.seed(fixed, files: files), "an untouched bundled gizmo takes the fix")
        XCTAssertEqual(store.activeRevision(for: earlier.id), shipped.manifest.revision)
        XCTAssertEqual(try store.package(earlier.id).manifest.name, "Clipboard, fixed")
        XCTAssertFalse(try store.seed(fixed, files: files), "and only once")

        // Changed by the person or an agent: theirs, and it stays theirs.
        var mine = shipped.manifest
        mine.revision = "mine-1"
        mine.name = "My clipboard"
        _ = try store.save(try store.stage(mine, files: files).id)
        var later = shipped.manifest
        later.revision = "later-still"
        XCTAssertFalse(try store.seed(later, files: files))
        XCTAssertEqual(try store.package(earlier.id).manifest.name, "My clipboard")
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

    /// Code that ships inside the app carries the app's own consent: a seeded
    /// package's first press from the ring raises no card.
    @MainActor func testSeedingApprovesWhatAShippedPackageRequests() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = GizmoPackageStore(root: directory)
        _ = try GizmoExamples.seed(into: store)
        let clipboard = try store.package("bundled.clipboard-v2")
        let approved = try GizmoDisk.read(Set<String>.self, from: GizmoPackagePermission.file(clipboard, root: directory))
        XCTAssertEqual(approved, GizmoPlatform.requestedCapabilities(clipboard.manifest))
        XCTAssertTrue(approved.contains("execution.trusted-local"))
    }

    /// An approval follows the bytes on disk, so it outlives a field the
    /// manifest model gains. `secrets` changed how every manifest
    /// re-encodes, and the Clipboard approved before it failed every copy.
    @MainActor func testAnApprovalOutlivesAFieldTheManifestModelGains() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let bundled = try XCTUnwrap(GizmoExamples.packages().first { $0.manifest.id == "bundled.clipboard-v2" })
        let package = try GizmoDisk.ensure(directory.appendingPathComponent("package"))
        for (path, data) in bundled.files { try data.write(to: package.appendingPathComponent(path)) }
        // manifest.json as a build before `secrets` wrote it.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: GizmoDisk.encode(bundled.manifest)) as? [String: Any])
        object["secrets"] = nil
        let stored = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .prettyPrinted])
        try stored.write(to: package.appendingPathComponent("manifest.json"))
        let files = try GizmoPackageStore.fingerprint(package)
        XCTAssertNotEqual(stored, try GizmoDisk.encode(bundled.manifest), "the fixture must re-encode differently from what is stored")
        let approvedByOlderBuild = directory.appendingPathComponent("Permissions/" + GizmoDisk.key(String(decoding: stored, as: UTF8.self) + "\n" + files) + ".json")

        let snapshot = GizmoPackageSnapshot(manifest: bundled.manifest, directory: package)
        XCTAssertEqual(try GizmoPackagePermission.file(snapshot, root: directory), approvedByOlderBuild)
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
        let environments = platform.pythonEnvironments
        platform.pythonExecutor = { context in
            try await GizmoPythonExecutor.execute(context, uv: URL(fileURLWithPath: uv), environments: environments, environment: [
                "PATH": "/opt/homebrew/bin:/usr/bin:/bin", "HOME": directory.path,
                "UV_CACHE_DIR": directory.appendingPathComponent("cache").path,
                "UV_PYTHON": "/opt/homebrew/bin/python3", "UV_PYTHON_DOWNLOADS": "never"
            ])
        }
        return platform
    }
}
