import XCTest
import AppKit
@testable import Gizmate
import GizmateToolAgentCore

@MainActor
final class GizmoAppIntegrationTests: XCTestCase {
    private func temporary() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testPermissionTracksScriptBytesInSameDraftRevision() throws {
        let root = try temporary()
        let store = GizmoPackageStore(root: root)
        let manifest = GizmoManifestV2(id: "test.script", revision: "1", name: "Script", origin: .user,
            operations: [.init(id: "run", execution: .init(runtime: .python, entry: "main.py"))])
        let first = try store.stage(manifest, files: ["main.py": Data("print(1)".utf8)])
        let second = try store.stage(manifest, files: ["main.py": Data("print(2)".utf8)])
        let a = GizmoPackageSnapshot(manifest: manifest, directory: first.directory)
        let b = GizmoPackageSnapshot(manifest: manifest, directory: second.directory)
        XCTAssertNotEqual(try GizmoPackagePermission.file(a, root: root), try GizmoPackagePermission.file(b, root: root))
        let permission = try GizmoPackagePermission.file(a, root: root)
        let installed = try store.save(first.id)
        XCTAssertEqual(permission, try GizmoPackagePermission.file(installed, root: root))
    }

    func testAgentFilesResolveRelativeOnlyInsideExactWorkspace() throws {
        let root = try temporary()
        let workspace = try GizmoDisk.ensure(root.appendingPathComponent("agent"))
        let destination = try GizmoDisk.ensure(root.appendingPathComponent("run"))
        let outside = root.appendingPathComponent("outside.txt")
        try Data("private".utf8).write(to: outside)
        try Data("report".utf8).write(to: workspace.appendingPathComponent("report.txt"))
        let value = try GizmateApp.copyAgentResult(.object(["path": .string("report.txt")]), type: .file,
            multiple: false, roots: [workspace], destination: destination, relativeRoot: workspace)
        let file = try XCTUnwrap(value["path"]?.stringValue)
        XCTAssertTrue(GizmoDisk.contained(URL(fileURLWithPath: file), in: destination))
        XCTAssertEqual(try String(contentsOfFile: file), "report")
        XCTAssertThrowsError(try GizmateApp.copyAgentResult(.object(["path": .string("../outside.txt")]), type: .file,
            multiple: false, roots: [root], destination: destination, relativeRoot: workspace))
        try FileManager.default.createSymbolicLink(at: workspace.appendingPathComponent("link.txt"), withDestinationURL: outside)
        XCTAssertThrowsError(try GizmateApp.copyAgentResult(.object(["path": .string("link.txt")]), type: .file,
            multiple: false, roots: [workspace], destination: destination, relativeRoot: workspace))
    }

    func testNestedImageAttachmentsAreNormalized() throws {
        let root = try temporary()
        let image = NSImage(size: .init(width: 3200, height: 100))
        image.lockFocus()
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: 3200, height: 100).fill()
        image.unlockFocus()
        let file = root.appendingPathComponent("wide.tiff")
        try XCTUnwrap(image.tiffRepresentation).write(to: file)
        let table = GizmoTableValueV2(columns: [.init(name: "picture", type: .image)],
            rows: [.init(id: "one", values: ["picture": .object(["path": .string(file.path)])])])
        let attachments = try GizmateApp.agentImageAttachments(["table": try .init(encoding: table)],
            operations: [.init(name: "table", type: .table)], roots: [root])
        XCTAssertEqual(attachments.count, 1)
        XCTAssertEqual(attachments.first?.mimeType, "image/jpeg")
        let encoded = try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(attachments.first?.dataBase64)))
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: encoded))
        XCTAssertLessThanOrEqual(decoded.pixelsWide, 2048)
    }
    func testAgentWorkspaceFileCanFeedChildWithoutOpeningSiblingWorkspace() async throws {
        let root = try temporary()
        let platform = GizmoPlatform(root: root.appendingPathComponent("platform"))
        let workspace = try GizmoDisk.ensure(root.appendingPathComponent("agent-one"))
        let sibling = try GizmoDisk.ensure(root.appendingPathComponent("agent-two"))
        let produced = workspace.appendingPathComponent("report.txt")
        let secret = sibling.appendingPathComponent("private.txt")
        try Data("owned".utf8).write(to: produced)
        try Data("private".utf8).write(to: secret)
        let manifest = GizmoManifestV2(id: "test.child", revision: "1", name: "Read file", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "file", type: .file)], outputs: [.init(name: "text", type: .text)],
                execution: .init(runtime: .native, capability: "capture.extract"), capabilities: ["capture.extract"])])
        try platform.packages.seed(manifest, files: [:])
        platform.nativeExecutors["capture.extract"] = { context in
            let path = try XCTUnwrap(context.inputs["file"]?["path"]?.stringValue)
            return .init(outputs: ["text": .string(try String(contentsOfFile: path))])
        }
        let scope = GizmateApp.agentScope(.init(capabilities: ["capture.extract"], artifactIDs: [], mayRequestPermission: false),
            inputArtifactIDs: [], workspace: workspace)
        let run = try await platform.run(gizmoID: manifest.id, inputs: ["file": .inline(.object(["path": .string(produced.path)]))], scope: scope)
        XCTAssertEqual(try platform.artifacts.value(XCTUnwrap(run.outputs["text"])), .string("owned"))
        do {
            _ = try await platform.run(gizmoID: manifest.id, inputs: ["file": .inline(.object(["path": .string(secret.path)]))], scope: scope)
            XCTFail("A sibling agent workspace must not be accessible")
        } catch { XCTAssertEqual(error as? GizmoPlatformError, .fileOutsideRun) }
    }

    func testCaptureProvenanceKeepsOriginalDisplayAfterManagedImport() throws {
        let root = try temporary()
        let captured = root.appendingPathComponent("capture.png")
        let bytes = Data("test pixels on a secondary display".utf8)
        try bytes.write(to: captured)
        let provenance = GizmoCaptureProvenance()
        let secondary = CGRect(x: -1920, y: 240, width: 1920, height: 1080)
        provenance.remember(image: bytes, screenFrame: secondary)
        let store = GizmoArtifactStore(directory: root.appendingPathComponent("artifacts"))
        let artifact = try store.publish(type: .image, value: .object(["path": .string(captured.path)]),
            producer: .init(runID: "r", gizmoID: "g", gizmoRevision: "1", outputName: "image"), fileRoots: [captured])
        let managed = URL(fileURLWithPath: try XCTUnwrap(artifact.value["path"]?.stringValue))
        XCTAssertNotEqual(managed.path, captured.path)
        XCTAssertEqual(provenance.screenFrame(for: try Data(contentsOf: managed)), secondary)
        XCTAssertNil(provenance.screenFrame(for: Data("another file with no capture origin".utf8)))
    }

    func testLegacyAnnotationsBecomeTypedImageLocalShapes() throws {
        let response = AskGizmateResponse.parse("""
        {"message":"Look here","annotations":[
          {"type":"ellipse","cx":0.1,"cy":0.3,"w":0.4,"h":0.2},
          {"type":"arrow","fromX":0.1,"fromY":0.2,"toX":0.8,"toY":0.9},
          {"type":"label","x":0.5,"y":0.4,"text":"Here","color":"red"}
        ]}
        """)
        let marks = GizmateApp.legacyTypedAnnotations(response.annotations)
        XCTAssertEqual(marks.map(\.kind), ["ellipse", "arrow", "label"])
        XCTAssertEqual(marks[0].geometry["x"]?.numberValue, -0.1)
        XCTAssertEqual(marks[1].geometry["toY"]?.numberValue, 0.9)
        XCTAssertEqual(marks[2].label, "Here")
        XCTAssertEqual(marks[2].data?["color"]?.stringValue, "red")
        try GizmoValueV2(encoding: marks).validate(as: .annotations)
    }

    func testArmedSelectionOnlyBindsPortsThatDeclareSelectionAcquisition() {
        let manifest = GizmoManifestV2(id: "test.mixed", revision: "1", name: "Mixed", origin: .user,
            operations: [.init(id: "run", inputs: [
                .init(name: "question", type: .text, acquisition: ["ask"]),
                .init(name: "source", type: .markdown, acquisition: ["selection", "ask"]),
                .init(name: "language", type: .text, defaultValue: .string("English")),
                .init(name: "option", type: .text, required: false)
            ], execution: .init(runtime: .prompt, instruction: "Explain"))])
        let inputs = GizmateApp.gizmoGestureInputs(manifest, selectedText: "Selected code", option: "Brief")
        XCTAssertEqual(inputs["source"]?.value, .string("Selected code"))
        XCTAssertEqual(inputs["option"]?.value, .string("Brief"))
        XCTAssertNil(inputs["question"])
        XCTAssertNil(inputs["language"])
    }

    func testGestureSnapshotsSelectionBeforeLaunchingWhenNoSelectionWasArmed() {
        let manifest = GizmoManifestV2(id: "test.selection", revision: "1", name: "Selection", origin: .user,
            operations: [.init(id: "run", inputs: [
                .init(name: "source", type: .text, acquisition: ["selection"]),
                .init(name: "question", type: .text, acquisition: ["ask"])
            ], execution: .init(runtime: .prompt, instruction: "Explain"))])

        XCTAssertTrue(GizmateApp.gizmoNeedsSelectionSnapshot(manifest, inputs: [:]))
        XCTAssertFalse(GizmateApp.gizmoNeedsSelectionSnapshot(
            manifest,
            inputs: ["source": .inline(.string("Already captured"))]
        ))
    }

    func testGestureSnapshotsSelectionBeforeTryingASecondaryProvider() {
        let manifest = GizmoManifestV2(id: "test.fallback", revision: "1", name: "Fallback", origin: .user,
            operations: [.init(id: "run", inputs: [
                .init(name: "source", type: .text, acquisition: ["selection", "ask"])
            ], execution: .init(runtime: .prompt, instruction: "Explain"))])

        XCTAssertTrue(GizmateApp.gizmoNeedsSelectionSnapshot(manifest, inputs: [:]))
    }

    func testBuiltInTextResultsKeepTheirNativePanelModes() {
        XCTAssertEqual(GizmateApp.legacyBuiltInPanelMode(.explain), .selection)
        XCTAssertEqual(GizmateApp.legacyBuiltInPanelMode(.reply), .smartReply)
        XCTAssertEqual(GizmateApp.legacyBuiltInPanelMode(.capture), .selection)
        XCTAssertEqual(GizmateApp.legacyBuiltInPanelMode(.summarize, sourceKind: "chat"), .summarizeChat)
        XCTAssertEqual(GizmateApp.legacyBuiltInPanelMode(.summarize, sourceKind: "page"), .summarizePage)
        XCTAssertNil(GizmateApp.legacyBuiltInPanelMode(.rewrite))
        XCTAssertNil(GizmateApp.legacyBuiltInPanelMode(.genZ))
        XCTAssertNil(GizmateApp.legacyBuiltInPanelMode(.ask))
    }

    func testInstalledShippedAliasesDoNotCreateGeneratedRingIdentity() {
        var aliases = RingActionID.allCases.map { id in
            GizmoManifestV2(id: ToolRef.builtIn(id).storageID, revision: "2", name: "Edited", origin: .user,
                operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Edited behavior"))])
        }
        aliases.append(.init(id: ToolRef.folderHub.storageID, revision: "2", name: "Edited folders", origin: .user,
            operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Edited folders"))]))
        let ordinary = GizmoManifestV2(id: "user.explain", revision: "1", name: "User tool", origin: .user,
            operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Explain"))])
        let tools = GizmateApp.projectedPackageTools(aliases + [ordinary])
        XCTAssertEqual(tools.count, 1)
        XCTAssertEqual(tools.first?.id, GizmoPresentation.toolID(ordinary.id))
    }

    func testShippedAndGeneratedPlacementReferencesKeepTheirStoredIdentity() {
        for ref in RingActionID.allCases.map(ToolRef.builtIn) + [.folderHub] {
            XCTAssertEqual(GizmoPresentation.legacyPlacementRef(ref.storageID), ref)
            XCTAssertEqual(GizmoPresentation.placementRef(ref.storageID), ref)
        }
        let generated = ToolRef.generated(UUID())
        XCTAssertNil(GizmoPresentation.legacyPlacementRef(generated.storageID))
        XCTAssertEqual(GizmoPresentation.placementRef(generated.storageID), generated)
        XCTAssertNil(GizmoPresentation.legacyPlacementRef("user.new-tool"))
        XCTAssertEqual(GizmoPresentation.placementRef("user.new-tool"), .generated(GizmoPresentation.toolID("user.new-tool")))
    }

    func testBuiltinAppGesturePresentsWithoutExecutingAndPreservesInputs() {
        var manifest = GizmoManifestV2(id: ToolRef.builtIn(.explain).storageID, revision: "2", name: "Explain app",
            origin: .user, experience: .app,
            operations: [.init(id: "run", inputs: [.init(name: "source", type: .text, acquisition: ["selection"])],
                execution: .init(runtime: .prompt, instruction: "Explain"))])
        let inputs = GizmateApp.gizmoGestureInputs(manifest, selectedText: "Selected code")
        var presented: [GizmoManifestV2] = []
        var executed: [GizmoManifestV2] = []
        let present: (GizmoManifestV2, [String: GizmoInputBindingV2]) -> Void = { value, bound in
            presented.append(value)
            XCTAssertEqual(bound, inputs)
        }
        let execute: (GizmoManifestV2, [String: GizmoInputBindingV2]) -> Void = { value, bound in
            executed.append(value)
            XCTAssertEqual(bound, inputs)
        }
        GizmateApp.routeGizmoGesture(manifest, inputs: inputs, present: present, execute: execute)
        XCTAssertEqual(presented, [manifest])
        XCTAssertTrue(executed.isEmpty)

        manifest.experience = .tool
        GizmateApp.routeGizmoGesture(manifest, inputs: inputs, present: present, execute: execute)
        XCTAssertEqual(presented.count, 1)
        XCTAssertEqual(executed, [manifest])
    }

}
