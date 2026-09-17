import AppKit
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 12 N4: a password manager marks its copies
/// org.nspasteboard.ConcealedType so clipboard tools skip them, and
/// Gizmate's residents recorded them anyway; and Gizmate's own clipboard
/// delivery of a generated password carried no such mark, so every
/// clipboard manager on the Mac recorded it.
@MainActor
final class ClipboardConcealmentTests: XCTestCase {
    private let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    private func board() -> NSPasteboard {
        let pasteboard = NSPasteboard(name: .init("gizmate-concealed-\(UUID().uuidString)"))
        addTeardownBlock { pasteboard.releaseGlobally() }
        return pasteboard
    }

    private func copy(_ text: String, concealed mark: Bool, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        if mark { pasteboard.setData(Data(), forType: concealed) }
    }

    private func waitUntil(_ condition: @escaping () -> Bool, seconds: TimeInterval = 2) async throws {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while !condition() {
            guard Date() < deadline else { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testTheWatcherReportsAPlainCopyAndNotAConcealedOne() async throws {
        let pasteboard = board()
        let watcher = ClipboardWatcher(pasteboard: pasteboard, interval: 0.02)
        var seen: [String?] = []
        watcher.onChange = { seen.append($0.text) }
        watcher.start()
        defer { watcher.stop() }

        copy("plain", concealed: false, to: pasteboard)
        try await waitUntil { seen.count == 1 }
        copy("hunter2", concealed: true, to: pasteboard)
        try await Task.sleep(nanoseconds: 150_000_000)
        copy("plain again", concealed: false, to: pasteboard)
        try await waitUntil { seen.count == 2 }

        XCTAssertEqual(seen, ["plain", "plain again"], "the concealed copy is no change at all")
        XCTAssertTrue(ClipboardWatcher.isConcealed({ copy("x", concealed: true, to: pasteboard); return pasteboard }()))
        XCTAssertFalse(ClipboardWatcher.isConcealed({ copy("x", concealed: false, to: pasteboard); return pasteboard }()), "the fixture discriminates")
    }

    func testTheAcquisitionReadsAConcealedCopyAsNoText() throws {
        let pasteboard = board()
        copy("hunter2", concealed: true, to: pasteboard)
        XCTAssertThrowsError(try ClipboardAcquisition.value(for: .init(name: "url", type: .text, acquisition: ["clipboard"]), from: pasteboard))
        let record = try ClipboardAcquisition.value(for: .init(name: "copy", type: .record, acquisition: ["clipboard"]), from: pasteboard)
        XCTAssertNil(record.value["text"])
        XCTAssertEqual(record.value["changeCount"], .number(Double(pasteboard.changeCount)))

        copy("https://example.com", concealed: false, to: pasteboard)
        XCTAssertEqual(try ClipboardAcquisition.value(for: .init(name: "url", type: .text, acquisition: ["clipboard"]), from: pasteboard).value,
                       .string("https://example.com"), "the fixture discriminates")
    }

    func testAClipboardDeliveryOfASensitiveOutputIsMarkedConcealed() throws {
        let pasteboard = board()
        let manifest = GizmoManifestV2(id: "user.password", revision: "1", name: "Password", origin: .user, operations: [
            .init(id: "run", inputs: [.init(name: "text", type: .text)], execution: .init(runtime: .native, capability: "delivery.clipboard")),
        ])
        func context(sensitive: Bool) -> GizmoExecutionContext {
            .init(package: .init(manifest: manifest, directory: FileManager.default.temporaryDirectory), operation: manifest.operations[0],
                  runID: "r", inputs: ["text": .string("hunter2")], workspace: FileManager.default.temporaryDirectory, scope: .init(), state: nil,
                  sensitive: sensitive)
        }

        let marked = try GizmoNativeExecutors.copy(context(sensitive: true), to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "hunter2")
        XCTAssertTrue(pasteboard.types?.contains(concealed) ?? false, "the mark password managers use")
        XCTAssertEqual(marked.receipt["concealed"], .bool(true))
        XCTAssertEqual(marked.receipt["bytes"], .number(7))

        let plain = try GizmoNativeExecutors.copy(context(sensitive: false), to: pasteboard)
        XCTAssertFalse(pasteboard.types?.contains(concealed) ?? true, "an ordinary copy carries no mark")
        XCTAssertNil(plain.receipt["concealed"])
    }

    /// 2026-09-17: a clipboard history's Copy had no way to put a picture
    /// back. delivery.clipboard takes an image value too, put on the
    /// pasteboard as PNG and TIFF, and an image output may carry the delivery.
    func testAClipboardDeliveryOfAnImagePutsPNGAndTIFFOnThePasteboard() throws {
        let pasteboard = board()
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gizmate-copy-image-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let file = directory.appendingPathComponent("picture.png")
        try bitmap.representation(using: .png, properties: [:])!.write(to: file)

        let manifest = GizmoManifestV2(id: "user.picture", revision: "1", name: "Picture", origin: .user, operations: [
            .init(id: "run", inputs: [.init(name: "text", type: .image)], execution: .init(runtime: .native, capability: "delivery.clipboard"), capabilities: ["delivery.clipboard"]),
        ])
        let image: GizmoValueV2 = .object(["path": .string(file.path), "mediaType": .string("image/png")])
        let context = GizmoExecutionContext(package: .init(manifest: manifest, directory: directory), operation: manifest.operations[0],
                                            runID: "r", inputs: ["text": image], workspace: directory, scope: .init(fileRoots: [directory]), state: nil)
        let result = try GizmoNativeExecutors.copy(context, to: pasteboard)
        XCTAssertNotNil(pasteboard.data(forType: .png))
        XCTAssertNotNil(pasteboard.data(forType: .tiff))
        XCTAssertNil(pasteboard.string(forType: .string), "a picture, not its path as text")
        XCTAssertEqual(result.logs, "Copied a 3×2 image to the clipboard.")

        // Staging takes the types: a native text input of type image, and
        // an image output carrying the delivery.
        let root = directory.appendingPathComponent("platform", isDirectory: true)
        let platform = GizmoPlatform(root: root)
        XCTAssertNoThrow(try platform.packages.stage(manifest, files: [:]))
        var python = GizmoManifestV2(id: "user.picture-out", revision: "1", name: "Picture out", origin: .user, operations: [
            .init(id: "run", outputs: [.init(name: "picture", type: .image, required: false, delivery: .clipboard)], execution: .init(runtime: .python, entry: "main.py")),
        ])
        XCTAssertNoThrow(try platform.packages.stage(python, files: ["main.py": Data("print(1)".utf8)]))
        python.operations[0].outputs[0].type = .file
        XCTAssertThrowsError(try platform.packages.stage(python, files: ["main.py": Data("print(1)".utf8)]), "a file is not a picture")
    }

    func testTheGuideSaysSo() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("a copy marked concealed or transient (org.nspasteboard.ConcealedType, as a password manager marks its copies and a sensitive output's clipboard delivery does) is no change at all"))
        XCTAssertTrue(guide.contains("A copy marked concealed never reaches it, and the clipboard acquisition reads a concealed copy as no text."))
    }
}
