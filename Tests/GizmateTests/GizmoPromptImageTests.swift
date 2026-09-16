import AppKit
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 and tester2 round 3/4, request 6: "turn a screenshot of a table
/// into CSV on my clipboard" took OCR, a prompt and a copy, three operations
/// with no chaining, and both built a Python OCR instead. A prompt operation
/// takes the image itself, and its text output delivers.
@MainActor
final class GizmoPromptImageTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!
    private var screenshot: URL!
    private var pasteboard: NSPasteboard!

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-prompt-image-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory.appendingPathComponent("platform"))
        host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        pasteboard = NSPasteboard(name: .init("gizmate-prompt-image-\(UUID().uuidString)"))
        let board = pasteboard!
        platform.nativeExecutors["delivery.clipboard"] = { context in try GizmoNativeExecutors.copy(context, to: board) }
        screenshot = directory.appendingPathComponent("table.png")
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 20, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: screenshot)
    }

    override func tearDown() {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: directory)
    }

    private var manifest: GizmoManifestV2 {
        .init(id: "stranger.table-csv", revision: "1", name: "Table to CSV", origin: .user,
              operations: [.init(id: "run",
                                 inputs: [.init(name: "table", type: .image, acquisition: ["screenshot"])],
                                 outputs: [.init(name: "csv", type: .text, delivery: .clipboard)],
                                 execution: .init(runtime: .prompt, instruction: "Read the table in the image and answer with it as CSV."))])
    }

    private func stage() async -> (draftID: String?, error: String?) {
        do {
            let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object([:])]), sessionID: "mcp")
            return (staged["draftID"]?.stringValue, nil)
        } catch { return (nil, MCPSession.errorText(error)) }
    }

    func testAPromptWithAnImagePortSendsThePictureAndDeliversItsText() async throws {
        platform.promptModel = { _ in .init(id: "gemma4", name: "Gemma 4 (vision) (gemma4)", seesImages: true, thinking: .medium) }
        var seen: (prompt: String, images: [ImageInput])?
        platform.promptExecutor = { context in
            try await GizmoPromptExecutor.execute(context, backend: RecordingBackend { prompt, images in
                seen = (prompt, images)
                return "Item,Qty\nApples,4"
            }, thinking: .low)
        }
        let staged = await stage()
        let draftID = try XCTUnwrap(staged.draftID, staged.error ?? "")
        let reply = try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string(manifest.id), "draftID": .string(draftID),
            "inputs": .object(["table": .object(["kind": .string("inline"), "value": .object(["path": .string(screenshot.path)])])]),
        ]), sessionID: "mcp")

        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"))
        XCTAssertEqual(seen?.images.count, 1, "the model was handed the picture")
        XCTAssertEqual(seen?.prompt, "The image is attached.", "and no path to read out in its place")
        XCTAssertEqual(pasteboard.string(forType: .string), "Item,Qty\nApples,4")
    }

    func testABlindPromptModelIsRefusedAtStagingAndAtRunTimeByName() async throws {
        platform.promptModel = { _ in .init(id: "gpt-oss:20b", name: "gpt-oss:20b", seesImages: false, thinking: .low) }
        let refused = await stage()
        XCTAssertNil(refused.draftID)
        XCTAssertEqual(refused.error, "operation \"run\" sends image input \"table\" to the model, and this prompt runs on gpt-oss:20b, the fast slot's model, which cannot see images. Choose a vision model for that slot: settings_inspect lists models under options.models with vision true, and settings_apply sets models.fastModel to one (the person can also pick it in Settings › Models › Fast), or set execution.config.model to standard, whose model can see. Then call gizmos_stage again.")

        // Staged on a vision model, then the model changed: the run says the same, before asking for a screenshot.
        platform.promptModel = { _ in .init(id: "gemma4", name: "Gemma 4 (vision) (gemma4)", seesImages: true, thinking: .medium) }
        let staged = await stage()
        let draftID = try XCTUnwrap(staged.draftID, staged.error ?? "")
        _ = try platform.packages.save(draftID)
        platform.promptModel = { _ in .init(id: "gpt-oss:20b", name: "gpt-oss:20b", seesImages: false, thinking: .low) }
        var acquired = false
        platform.acquire = { _ in acquired = true; throw GizmoPlatformError.cancelled }
        do {
            _ = try await platform.run(gizmoID: manifest.id, scope: .init(capabilities: GizmoPlatform.requestedCapabilities(manifest)))
            XCTFail("a blind model must not be handed a picture")
        } catch {
            XCTAssertTrue(error.localizedDescription.hasSuffix("Then run it again."), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("this prompt runs on gpt-oss:20b, the fast slot's model, which cannot see images"))
        }
        XCTAssertFalse(acquired, "nobody was asked for a screenshot first")
    }

    func testTextInputsBesideAnImageKeepTheirSections() {
        let ports: [GizmoPortV2] = [.init(name: "question", type: .text), .init(name: "picture", type: .image)]
        let prompt = GizmoPromptExecutor.plainPrompt(["question": .string("How many rows?"), "picture": .object(["path": .string("/private/x.png")])], ports: ports)
        XCTAssertEqual(prompt, "question:\nHow many rows?\n\npicture:\n(attached image)")
    }

    private struct RecordingBackend: LLMBackend {
        let answer: (String, [ImageInput]) -> String
        func complete(systemPrompt: String, userPrompt: String, images: [ImageInput], thinkingLevel: ThinkingLevel,
                      onPartial: @escaping (String) -> Void) async throws -> String { answer(userPrompt, images) }
        func translate(_ text: String, images: [ImageInput], to targetLanguage: TranslationLanguage, mode: TranslationMode,
                       composition: CompositionSettings?, thinkingLevel: ThinkingLevel,
                       onPartial: @escaping (String) -> Void) async throws -> String { throw GizmoPlatformError.execution("Unexpected translate") }
        func ask(history: [AskGizmateTurn], question: String, image: ImageInput?, thinkingLevel: ThinkingLevel,
                 onPartial: @escaping (String) -> Void) async throws -> AskGizmateResponse { throw GizmoPlatformError.execution("Unexpected ask") }
    }
}
