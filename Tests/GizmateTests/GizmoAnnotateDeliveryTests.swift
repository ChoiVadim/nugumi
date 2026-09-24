import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// "It looks at my screen, I ask how to do something in the app I'm in, and
/// it shows me step by step where to click" (2026-09-24) could only be built
/// as text in a window: a prompt could not return marks, and no delivery
/// drew them on the screen the way Ask does. An annotations output may now
/// carry delivery annotate.
@MainActor
final class GizmoAnnotateDeliveryTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("annotate-delivery-\(UUID().uuidString)"))
    }

    override func tearDown() { try? FileManager.default.removeItem(at: directory) }

    private func guide(screen acquisition: [String] = ["screen"], marks: GizmoPortV2 = .init(name: "marks", type: .annotations, delivery: .annotate)) -> GizmoManifestV2 {
        .init(id: "stranger.screen-guide", revision: "1", name: "Screen guide", origin: .user,
              operations: [.init(id: "guide",
                                 inputs: [.init(name: "screen", type: .image, acquisition: acquisition),
                                          .init(name: "question", type: .text, acquisition: ["ask"])],
                                 outputs: [.init(name: "steps", type: .markdown), marks],
                                 execution: .init(runtime: .prompt, instruction: "Answer the question about the screen and point at each control.",
                                                  config: ["model": .string("standard")]))])
    }

    private static let marks: GizmoValueV2 = .array([
        .object(["id": .string("1"), "kind": .string("ellipse"), "geometry": .object(["x": .number(0.2), "y": .number(0.4), "width": .number(0.1), "height": .number(0.1)])]),
        .object(["id": .string("2"), "kind": .string("arrow"), "geometry": .object(["fromX": .number(0.5), "fromY": .number(0.5), "toX": .number(0.25), "toY": .number(0.45)])]),
        .object(["id": .string("3"), "kind": .string("label"), "geometry": .object(["x": .number(0.3), "y": .number(0.55)]), "label": .string("1. Add"),
                 "data": .object(["color": .string("red")])]),
    ])

    func testAnnotateTakesOneAnnotationsValueAndNeedsACapturedScreen() throws {
        XCTAssertNoThrow(try guide().validate())
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(guide()))
        XCTAssertThrowsError(try guide(marks: .init(name: "marks", type: .text, delivery: .annotate)).validate()) { error in
            XCTAssertEqual((error as? GizmoProtocolErrorV2)?.message, "delivery annotate takes one annotations value, the marks drawn over the screen the run captured; output \"marks\" is text")
        }
        // A picture from anywhere else has no place on the screen.
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(guide(screen: ["files"]))) { error in
            XCTAssertTrue(error.localizedDescription.contains("has delivery annotate, which draws over the screen the run captured"), error.localizedDescription)
        }
        for acquisition in ["drawnScreen", "drawnScreenshot"] {
            XCTAssertNoThrow(try GizmoComponentCatalog.validate(guide(screen: [acquisition])), acquisition)
        }
        // A prompt places marks on an image it sees, so it needs one.
        var blind = guide()
        blind.operations[0].inputs.removeFirst()
        blind.operations[0].outputs[1].delivery = nil
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(blind)) { error in
            XCTAssertTrue(error.localizedDescription.contains("is annotations, marks placed in fractions of an image the model sees, and the operation has no image input"), error.localizedDescription)
        }
        XCTAssertEqual(GizmoPlatform.capability(of: .annotate), "delivery.annotate")
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("An annotations output may carry delivery annotate"))
    }

    func testThePromptIsToldTheMarkFormatSoTheAgentWritesOnlyWhatToPointAt() {
        let contract = GizmoPromptExecutor.contract(guide().operations[0].outputs)
        XCTAssertTrue(contract.contains(#""marks": <array of at most 12 marks over the attached image"#), contract)
        XCTAssertTrue(contract.contains("fraction from 0 to 1 of the image"), contract)
    }

    func testMarksBecomeAsksShapesByCentre() throws {
        let marks = try Self.marks.decode([GizmoAnnotationV2].self)
        let shapes = marks.compactMap(GizmoNativeExecutors.askShape)
        XCTAssertEqual(shapes.map(\.type), [.ellipse, .arrow, .label])
        XCTAssertEqual(shapes[0].cx ?? 0, 0.25, accuracy: 1e-9)
        XCTAssertEqual(shapes[0].cy ?? 0, 0.45, accuracy: 1e-9)
        XCTAssertEqual(shapes[2].text, "1. Add")
        XCTAssertEqual(shapes[2].color, "red")
        XCTAssertTrue(shapes.allSatisfy(\.isValid))
    }

    func testTheExecutorDrawsOnTheScreenTheImageWasCapturedFrom() throws {
        let image = directory.appendingPathComponent("screen.png")
        try Data("captured".utf8).write(to: image)
        let frame = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let operation = GizmoOperationV2(id: "guide", inputs: [.init(name: "marks", type: .annotations), .init(name: "image", type: .image)],
                                         execution: .init(runtime: .native, capability: "delivery.annotate"))
        func context(_ path: URL) -> GizmoExecutionContext {
            .init(package: .init(manifest: guide(), directory: directory), operation: operation, runID: "r",
                  inputs: ["marks": Self.marks, "image": .object(["path": .string(path.path)])], workspace: directory,
                  scope: .init(fileRoots: [directory]), state: nil)
        }
        var drawn: [([AskGizmateAnnotation], CGRect)] = []
        let result = try GizmoNativeExecutors.annotate(context(image), screenFrame: { $0 == Data("captured".utf8) ? frame : nil },
                                                       draw: { drawn.append(($0, $1)) })
        XCTAssertEqual(drawn.count, 1)
        XCTAssertEqual(drawn.first?.0.count, 3)
        XCTAssertEqual(drawn.first?.1, frame)
        XCTAssertNil(result.undelivered)
        XCTAssertEqual(result.receipt["marks"], .number(3))

        // An imported picture was never on this screen: nothing is drawn, and the receipt says why.
        let other = directory.appendingPathComponent("other.png")
        try Data("imported".utf8).write(to: other)
        let skipped = try GizmoNativeExecutors.annotate(context(other), screenFrame: { $0 == Data("captured".utf8) ? frame : nil },
                                                        draw: { drawn.append(($0, $1)) })
        XCTAssertEqual(drawn.count, 1)
        XCTAssertTrue(skipped.undelivered?.contains("was not captured from this Mac's screen") ?? false, skipped.undelivered ?? "")
    }

    /// A run over MCP shows nothing on the person's screen: the preview
    /// passes, the marks are in the reply, and the delivery says why it
    /// drew nothing.
    func testARunOverMCPSkipsTheDrawingAndKeepsTheMarks() async throws {
        let platform = GizmoPlatform(root: directory.appendingPathComponent("Platform"))
        let host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        var drew = false
        platform.nativeExecutors["delivery.annotate"] = { _ in drew = true; return .init(outputs: [:]) }
        platform.promptExecutor = { _ in .init(outputs: ["steps": .string("1. Press Add."), "marks": Self.marks]) }
        let image = directory.appendingPathComponent("screen.png")
        try Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]).write(to: image)
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: guide())]), sessionID: "mcp")
        let reply = try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string("stranger.screen-guide"), "draftID": try XCTUnwrap(staged["draftID"]),
            "inputs": .object(["screen": .object(["kind": .string("inline"), "value": .object(["path": .string(image.path)])]),
                               "question": .object(["kind": .string("inline"), "value": .string("How do I add a cube?")])]),
        ]), sessionID: "mcp")
        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"))
        XCTAssertFalse(drew)
        let delivery = try XCTUnwrap(reply["deliveries"]?.arrayValue?.first)
        XCTAssertEqual(delivery["delivery"], .string("annotate"))
        XCTAssertEqual(delivery["delivered"], .bool(false))
        XCTAssertTrue(delivery["reason"]?.stringValue?.hasPrefix("A run over MCP shows nothing on the person's screen") ?? false, delivery.platformText)
    }
}
