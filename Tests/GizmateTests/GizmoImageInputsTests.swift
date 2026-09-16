import AppKit
import Foundation
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class GizmoImageInputsTests: XCTestCase {
    func testMultipleImagesBecomeBoundedJPEGWithoutChangingSource() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try image(directory, width: 3200, height: 1000)
        let original = try Data(contentsOf: source)
        let attachments = try GizmoImageInputs.collect(inputs: ["pictures": .array([
            file(source, name: "First"), file(source, name: "Second")
        ])], ports: [.init(name: "pictures", type: .image, multiple: true)], roots: [directory])
        XCTAssertEqual(attachments.map(\.name), ["First", "Second"])
        for attachment in attachments {
            XCTAssertEqual(attachment.input.mediaType, "image/jpeg")
            XCTAssertEqual(Array(attachment.input.data.prefix(2)), [0xff, 0xd8])
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: attachment.input.data))
            XCTAssertEqual(bitmap.pixelsWide, 2048)
            XCTAssertEqual(bitmap.pixelsHigh, 640)
        }
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertEqual(try XCTUnwrap(NSBitmapImageRep(data: original)).pixelsWide, 3200)
    }

    func testNestedTablesAndCollectionsCollectOnlyTypedImagesInOrder() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try image(directory, width: 32, height: 16)
        let nested = collection([.object([
            "id": .string("table"), "type": .string("table"), "value": table([
                ("pictures", .collection, collection([typedImage(source, id: "nested", name: "Nested image")])),
                ("preview", .image, file(source, name: "Table image")),
                ("metadata", .record, .object(["path": .string("/outside/not-an-image.png")]))
            ])
        ])])
        let attachments = try GizmoImageInputs.collect(inputs: ["materials": nested],
            ports: [.init(name: "materials", type: .collection)], roots: [directory])
        XCTAssertEqual(attachments.map(\.name), ["Nested image", "Table image"])
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(attachments.first).input.data))
        XCTAssertEqual(bitmap.pixelsWide, 32)
        XCTAssertEqual(bitmap.pixelsHigh, 16)
    }

    func testNestedImageCannotReadOutsideGrantedRootsOrThroughEscapingSymlink() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let allowed = try GizmoDisk.ensure(directory.appendingPathComponent("allowed"))
        let outside = try GizmoDisk.ensure(directory.appendingPathComponent("outside"))
        let source = try image(outside, width: 16, height: 8)
        let link = allowed.appendingPathComponent("image.png")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        for url in [source, link] {
            let nested = table([("image", .collection, collection([typedImage(url, id: "image")]))])
            XCTAssertThrowsError(try GizmoImageInputs.collect(inputs: ["table": nested],
                ports: [.init(name: "table", type: .table)], roots: [allowed])) { error in
                XCTAssertEqual(error as? GizmoPlatformError, .fileOutsideRun)
            }
        }
    }

    func testRecordStringsAndGenericFilesNeverImplicitlyLoadImages() throws {
        let nonexistent = URL(fileURLWithPath: "/not-granted/not-present.png")
        let values: [String: GizmoValueV2] = [
            "record": .object(["path": .string(nonexistent.path), "type": .string("image"), "value": file(nonexistent)]),
            "file": file(nonexistent), "text": .string(nonexistent.path)
        ]
        let attachments = try GizmoImageInputs.collect(inputs: values, ports: [
            .init(name: "record", type: .record), .init(name: "file", type: .file), .init(name: "text", type: .text)
        ], roots: [])
        XCTAssertTrue(attachments.isEmpty)
    }

    func testDeclaredImageWithUnreadablePixelsFailsInsteadOfDisappearing() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("broken.png")
        try Data("not image data".utf8).write(to: source)
        XCTAssertThrowsError(try GizmoImageInputs.collect(inputs: ["picture": file(source)],
            ports: [.init(name: "picture", type: .image)], roots: [directory])) { error in
            XCTAssertEqual(error as? GizmoPlatformError, .incompatibleInput("picture"))
        }
    }

    @MainActor func testPromptBackendReceivesNormalizedNestedImages() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try image(directory, width: 3200, height: 1000)
        let operation = GizmoOperationV2(id: "run", inputs: [.init(name: "materials", type: .collection)],
            outputs: [.init(name: "answer", type: .text)], execution: .init(runtime: .prompt, instruction: "Describe the pictures."))
        let manifest = GizmoManifestV2(id: "user.image-prompt", revision: "1", name: "Image prompt", origin: .user, operations: [operation])
        let context = GizmoExecutionContext(package: .init(manifest: manifest, directory: directory), operation: operation,
            runID: "run", inputs: ["materials": collection([typedImage(source, id: "picture")])], workspace: directory,
            scope: .init(fileRoots: [directory]), state: nil)
        var received = false
        let result = try await GizmoPromptExecutor.execute(context, backend: Backend { images in
            received = true
            XCTAssertEqual(images.count, 1)
            XCTAssertEqual(images.first?.mediaType, "image/jpeg")
            XCTAssertEqual(images.first.flatMap { NSBitmapImageRep(data: $0.data)?.pixelsWide }, 2048)
        }, thinking: .low)
        XCTAssertTrue(received)
        XCTAssertEqual(result.outputs["answer"], .string("Described."))
    }

    /// tester1 round 15 N4: an image port took notes.txt, and the script
    /// saw it as one of its images. An image is known by its first bytes.
    func testAnImageIsKnownByWhatItHoldsNotByItsName() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let png = try image(directory, width: 4, height: 4)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: png)))
        func write(_ name: String, _ data: Data?) throws -> URL {
            let url = directory.appendingPathComponent(name)
            try XCTUnwrap(data, name).write(to: url)
            return url
        }
        var images = [png,
            try write("photo.jpg", bitmap.representation(using: .jpeg, properties: [:])),
            try write("scan.tiff", bitmap.representation(using: .tiff, properties: [:])),
            try write("loop.gif", bitmap.representation(using: .gif, properties: [:])),
            try write("old.bmp", bitmap.representation(using: .bmp, properties: [:])),
            // The first bytes of a WebP and of an AVIF, which AppKit does not write.
            try write("web.webp", Data("RIFF\u{24}\0\0\0WEBPVP8 ".utf8)),
            try write("new.avif", Data([0, 0, 0, 0x1C] + Array("ftypavif\0\0\0\0avifmif1miaf".utf8))),
            try write("named-wrong.txt", Data(contentsOf: png))]
        let heic = directory.appendingPathComponent("iphone.heic")
        if let destination = CGImageDestinationCreateWithURL(heic as CFURL, "public.heic" as CFString, 1, nil),
           let cgImage = bitmap.cgImage {
            CGImageDestinationAddImage(destination, cgImage, nil)
            if CGImageDestinationFinalize(destination) { images.append(heic) }
        }
        for url in images { XCTAssertEqual(GizmoImageInputs.holdsImage(url), true, url.lastPathComponent) }

        let notImages = [
            try write("notes.png", Data("r15 notes: buy milk".utf8)),
            try write("bmw.txt", Data("BMW service is due on Tuesday, bring the papers".utf8)),
            try write("clip.mp4", Data([0, 0, 0, 0x18] + Array("ftypisom\0\0\u{2}\0isomiso2".utf8))),
            try write("empty.jpg", Data()),
        ]
        for url in notImages { XCTAssertEqual(GizmoImageInputs.holdsImage(url), false, url.lastPathComponent) }
        XCTAssertNil(GizmoImageInputs.holdsImage(directory.appendingPathComponent("missing.png")), "unreadable: the file checks say so")
    }

    @MainActor func testAnImageInputRefusesAFileThatHoldsNoImageAndNamesTheFormats() async throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory.appendingPathComponent("Platform"))
        let host = GizmoHostTools(platform: platform)
        let manifest = GizmoManifestV2(id: "user.save-images", revision: "1", name: "Save images", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "images", type: .image, multiple: true, acquisition: ["finderSelection"])],
                               outputs: [.init(name: "answer", type: .text)], execution: .init(runtime: .prompt, instruction: "Count"))])
        _ = try platform.packages.save(try platform.packages.stage(manifest, files: [:]).id)
        platform.promptExecutor = { context in .init(outputs: ["answer": .string("\(context.inputs["images"]?.arrayValue?.count ?? 0)")]) }
        let beach = try image(directory, width: 4, height: 4)
        let notes = directory.appendingPathComponent("notes.txt")
        try Data("r15 fixture notes".utf8).write(to: notes)
        func run(_ paths: [URL]) async throws -> GizmoValueV2 {
            try await host.handle("gizmos.run", params: .object(["gizmoID": .string(manifest.id), "inputs": .object([
                "images": .object(["kind": .string("inline"), "value": .array(paths.map { .object(["path": .string($0.path)]) })]),
            ])]), sessionID: "mcp")
        }
        do {
            _ = try await run([beach, notes])
            XCTFail("an image input took a text file")
        } catch {
            XCTAssertEqual(MCPSession.errorText(error), "input \"images\": \"\(notes.path)\" is not an image: what it holds is none of PNG, JPEG, GIF, HEIC, HEIF, AVIF, WebP, TIFF or BMP, whatever its name says. Pass an image in one of those formats, or declare the input as type file.")
        }
        let reply = try await run([beach])
        XCTAssertEqual(reply["artifacts"]?.arrayValue?.first?["value"], .string("1"), "an image still binds")
        XCTAssertTrue(MCPInstructions.text.contains("An image input takes a file by what it holds, not by its name: a file whose contents are none of PNG, JPEG, GIF, HEIC, HEIF, AVIF, WebP, TIFF or BMP is refused"))
    }

    private struct Backend: LLMBackend {
        let verify: ([ImageInput]) -> Void
        func complete(systemPrompt: String, userPrompt: String, images: [ImageInput], thinkingLevel: ThinkingLevel,
                      onPartial: @escaping (String) -> Void) async throws -> String { verify(images); return "Described." }
        func translate(_ text: String, images: [ImageInput], to targetLanguage: TranslationLanguage, mode: TranslationMode,
                       composition: CompositionSettings?, thinkingLevel: ThinkingLevel,
                       onPartial: @escaping (String) -> Void) async throws -> String { throw GizmoPlatformError.execution("Unexpected translate") }
        func ask(history: [AskGizmateTurn], question: String, image: ImageInput?, thinkingLevel: ThinkingLevel,
                 onPartial: @escaping (String) -> Void) async throws -> AskGizmateResponse { throw GizmoPlatformError.execution("Unexpected ask") }
    }

    private func temporaryDirectory() throws -> URL {
        try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-image-inputs-" + UUID().uuidString))
    }

    private func image(_ directory: URL, width: Int, height: Int) throws -> URL {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(context.makeImage()))
        let path = directory.appendingPathComponent("source.png")
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: path)
        return path
    }

    private func file(_ url: URL, name: String? = nil) -> GizmoValueV2 {
        var value: [String: GizmoValueV2] = ["path": .string(url.path), "mediaType": .string("image/png")]
        if let name { value["name"] = .string(name) }
        return .object(value)
    }

    private func typedImage(_ url: URL, id: String, name: String? = nil) -> GizmoValueV2 {
        .object(["id": .string(id), "type": .string("image"), "value": file(url, name: name)])
    }

    private func collection(_ values: [GizmoValueV2]) -> GizmoValueV2 { .array(values) }

    private func table(_ cells: [(String, GizmoDataTypeV2, GizmoValueV2)]) -> GizmoValueV2 {
        .object([
            "columns": .array(cells.map { .object(["name": .string($0.0), "type": .string($0.1.rawValue)]) }),
            "rows": .array([.object(["id": .string("row"), "values": .object(Dictionary(uniqueKeysWithValues: cells.map { ($0.0, $0.2) }))])])
        ])
    }
}
