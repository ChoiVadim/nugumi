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
