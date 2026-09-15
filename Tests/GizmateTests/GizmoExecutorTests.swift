import AppKit
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

final class GizmoExecutorTests: XCTestCase {
    private struct Backend: LLMBackend {
        let response: String
        var verify: ((String, [ImageInput]) -> Void)?
        func complete(systemPrompt: String, userPrompt: String, images: [ImageInput], thinkingLevel: ThinkingLevel, onPartial: @escaping (String) -> Void) async throws -> String {
            verify?(userPrompt, images)
            return response
        }
        func translate(_ text: String, images: [ImageInput], to targetLanguage: TranslationLanguage, mode: TranslationMode, composition: CompositionSettings?, thinkingLevel: ThinkingLevel, onPartial: @escaping (String) -> Void) async throws -> String { throw GizmoPlatformError.execution("Unexpected translate") }
        func ask(history: [AskGizmateTurn], question: String, image: ImageInput?, thinkingLevel: ThinkingLevel, onPartial: @escaping (String) -> Void) async throws -> AskGizmateResponse { throw GizmoPlatformError.execution("Unexpected ask") }
    }

    @MainActor func testPromptKeepsNamedNumbersAndRecordsAsTypedResults() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let manifest = GizmoManifestV2(id: "user.prompt", revision: "1", name: "Prompt", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "text", type: .text)],
                outputs: [.init(name: "count", type: .number), .init(name: "details", type: .record)],
                execution: .init(runtime: .prompt, instruction: "Count and classify."))])
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        platform.promptExecutor = { context in
            try await GizmoPromptExecutor.execute(context, backend: Backend(response: "{\"count\":2,\"details\":{\"enabled\":true}}"), thinking: .low)
        }
        let run = try await platform.run(gizmoID: manifest.id, inputs: ["text": .inline(.string("hello world"))])
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["count"])), .number(2))
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["details"]))["enabled"], .bool(true))
    }

    @MainActor func testOnDeviceOCRUsesSuppliedImageAndPublishesTextImageAndAnnotations() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: directory) }
        let image = NSImage(size: NSSize(width: 600, height: 140))
        image.lockFocus()
        NSColor.white.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 600, height: 140)).fill()
        ("GIZMATE TEST 123" as NSString).draw(at: NSPoint(x: 24, y: 55), withAttributes: [.font: NSFont.systemFont(ofSize: 36), .foregroundColor: NSColor.black])
        image.unlockFocus()
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: XCTUnwrap(image.tiffRepresentation)))
        let input = directory.appendingPathComponent("source.png")
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: input)
        let platform = GizmoPlatform(root: directory.appendingPathComponent("Platform"))
        let manifest = GizmoManifestV2(id: "user.ocr", revision: "1", name: "OCR", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "image", type: .image, acquisition: ["screenshot"])],
                outputs: [.init(name: "image", type: .image), .init(name: "text", type: .text), .init(name: "annotations", type: .annotations)],
                execution: .init(runtime: .native, capability: "capture.extract"), capabilities: ["capture.extract"])])
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        platform.nativeExecutors["capture.extract"] = { try await GizmoNativeExecutors.captureExtract($0) }
        platform.acquire = { _ in XCTFail("Must not capture supplied image"); throw CancellationError() }
        let run = try await platform.run(gizmoID: manifest.id, inputs: ["image": .inline(.object(["path": .string(input.path), "mediaType": .string("image/png")]))],
            scope: .init(capabilities: ["capture.extract"], fileRoots: [input]))
        let text = try platform.artifacts.value(XCTUnwrap(run.outputs["text"]))
        XCTAssertTrue(text.stringValue?.contains("GIZMATE") == true)
        XCTAssertFalse(try platform.artifacts.value(XCTUnwrap(run.outputs["annotations"])).arrayValue?.isEmpty ?? true)
        XCTAssertNotNil(run.outputs["image"])
    }
}
