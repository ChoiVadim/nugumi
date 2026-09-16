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

    // tester1 N3: a prompt with one text output returned {"source": "…"} as its text.
    @MainActor func testPromptWithOneTextOutputSendsTextAndUnwrapsAnEchoedWrapper() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let manifest = GizmoManifestV2(id: "user.polite", revision: "1", name: "Polite", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "source", type: .text)],
                outputs: [.init(name: "rewritten", type: .text)],
                execution: .init(runtime: .prompt, instruction: "Rewrite politely."))])
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        var prompts: [String] = []
        platform.promptExecutor = { context in
            try await GizmoPromptExecutor.execute(context, backend: Backend(response: "{\n  \"source\" : \"Could you please send the file?\"\n}", verify: { prompt, _ in prompts.append(prompt) }), thinking: .low)
        }
        let run = try await platform.run(gizmoID: manifest.id, inputs: ["source": .inline(.string("send me the file now"))])
        XCTAssertEqual(prompts, ["send me the file now"], "one text input is sent as the text itself, not as JSON")
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["rewritten"])), .string("Could you please send the file?"))

        let two = GizmoPromptExecutor.plainPrompt(["message": .string("hi"), "tone": .string("warm")],
            ports: [.init(name: "message", type: .text), .init(name: "tone", type: .text)])
        XCTAssertEqual(two, "message:\nhi\n\ntone:\nwarm")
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

    /// tester1 N1: the guide says "declare any subset of its outputs, none is
    /// fine", `capture.extract`'s executor always emits all three, and the run
    /// refused the two the manifest left out — so "read the text on my
    /// screen" could not be built as `text` alone. For a native capability the
    /// selection is the platform's, applied after the executor returns.
    @MainActor func testNativeCapabilityKeepsOnlyTheDeclaredSubsetOfItsOutputs() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = directory.appendingPathComponent("source.png")
        let pixel = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(pixel.representation(using: .png, properties: [:])).write(to: input)
        let platform = GizmoPlatform(root: directory.appendingPathComponent("Platform"))
        let manifest = GizmoManifestV2(id: "user.ocr-text", revision: "1", name: "OCR text", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "image", type: .image)],
                outputs: [.init(name: "text", type: .text)],
                execution: .init(runtime: .native, capability: "capture.extract"), capabilities: ["capture.extract"])])
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        // What the real executor does: every port the capability has.
        platform.nativeExecutors["capture.extract"] = { context in
            .init(outputs: ["image": context.inputs["image"] ?? .null, "text": .string("read"), "annotations": .array([])])
        }
        let run = try await platform.run(gizmoID: manifest.id,
            inputs: ["image": .inline(.object(["path": .string(input.path), "mediaType": .string("image/png")]))],
            scope: .init(capabilities: ["capture.extract"], fileRoots: [input]))
        XCTAssertEqual(run.status, .succeeded)
        XCTAssertEqual(Array(run.outputs.keys), ["text"])
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["text"])), .string("read"))
    }

    /// The other half of the same rule: a prompt or python tool wrote its own
    /// outputs, so one it did not declare is its bug, still refused and still
    /// named — the fixture that keeps the native filter from becoming a blanket.
    @MainActor func testAPromptToolsUndeclaredOutputIsStillRefusedByName() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let manifest = GizmoManifestV2(id: "user.chatty", revision: "1", name: "Chatty", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "text", type: .text)],
                outputs: [.init(name: "count", type: .number)],
                execution: .init(runtime: .prompt, instruction: "Count."))])
        let draft = try platform.packages.stage(manifest, files: [:])
        _ = try platform.packages.save(draft.id)
        platform.promptExecutor = { _ in .init(outputs: ["count": .number(2), "extra": .string("surprise")]) }
        do {
            _ = try await platform.run(gizmoID: manifest.id, inputs: ["text": .inline(.string("hello"))])
            XCTFail("an undeclared prompt output must be refused")
        } catch GizmoPlatformError.execution(let message) {
            XCTAssertTrue(message.contains("output \"extra\""), message)
            XCTAssertTrue(message.contains("its outputs are count"), message)
        }
    }
}
