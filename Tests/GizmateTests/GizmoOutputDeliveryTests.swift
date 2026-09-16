import AppKit
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 3, requests 2 and 10: "translate the selection to Korean and
/// put it in my clipboard" could not be built, because one run is one
/// operation and a prompt's text had no way to reach the clipboard. An
/// output's `delivery` is that way.
@MainActor
final class GizmoOutputDeliveryTests: XCTestCase {
    private var directory: URL!
    private var platform: GizmoPlatform!
    private var host: GizmoHostTools!
    private var pasteboard: NSPasteboard!

    override func setUp() async throws {
        directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-delivery-\(UUID().uuidString)"))
        platform = GizmoPlatform(root: directory)
        host = GizmoHostTools(platform: platform, library: GizmoLibraryService(packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        // The real copy, onto a board of the test's own: never the person's clipboard.
        pasteboard = NSPasteboard(name: .init("gizmate-delivery-\(UUID().uuidString)"))
        let board = pasteboard!
        platform.nativeExecutors["delivery.clipboard"] = { context in try GizmoNativeExecutors.copy(context, to: board) }
        platform.promptExecutor = { context in
            .init(outputs: ["korean": .string("좋은 아침입니다: " + (context.inputs["source"]?.stringValue ?? ""))])
        }
    }

    override func tearDown() {
        pasteboard.releaseGlobally()
        try? FileManager.default.removeItem(at: directory)
    }

    private func translator(delivery: GizmoDeliveryV2?, capabilities: [String] = []) -> GizmoManifestV2 {
        .init(id: "stranger.korean", revision: "1", name: "Korean", origin: .user,
              operations: [.init(id: "translate",
                                 inputs: [.init(name: "source", type: .text, acquisition: ["selection"])],
                                 outputs: [.init(name: "korean", type: .text, delivery: delivery)],
                                 execution: .init(runtime: .prompt, instruction: "Translate to Korean."),
                                 capabilities: capabilities)])
    }

    private func stage(_ manifest: GizmoManifestV2) async throws -> String {
        let staged = try await host.handle("gizmos.stage", params: .object(["manifest": try .init(encoding: manifest), "files": .object([:])]), sessionID: "mcp")
        return try XCTUnwrap(staged["draftID"]?.stringValue)
    }

    private func message(_ method: String, _ params: GizmoValueV2) async -> String {
        do { _ = try await host.handle(method, params: params, sessionID: "mcp"); return "no error" } catch { return MCPSession.errorText(error) }
    }

    func testAPreviewOfAPromptWithClipboardDeliveryLeavesItsTextOnThePasteboard() async throws {
        pasteboard.clearContents()
        pasteboard.setString("what the person had copied", forType: .string)
        let draftID = try await stage(translator(delivery: .clipboard))

        // No operationID: the first operation, the one the Ring runs, even though it is not named "run".
        let reply = try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string("stranger.korean"), "draftID": .string(draftID),
            "inputs": .object(["source": .object(["kind": .string("inline"), "value": .string("Good morning")])]),
        ]), sessionID: "mcp")

        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"))
        XCTAssertEqual(reply["run"]?["operationID"], .string("translate"))
        XCTAssertEqual(pasteboard.string(forType: .string), "좋은 아침입니다: Good morning")
        XCTAssertEqual(reply["deliveries"], .array([.object(["output": .string("korean"), "delivery": .string("clipboard"), "delivered": .bool(true),
                                                             "bytes": .number(Double("좋은 아침입니다: Good morning".utf8.count))])]))
        // The artifact is the text itself; delivering it changed nothing about the result.
        let output = try XCTUnwrap(reply["run"]?["outputs"]?["korean"]).decode(GizmoArtifactReferenceV2.self)
        XCTAssertEqual(try platform.artifacts.value(output), .string("좋은 아침입니다: Good morning"))
    }

    func testAnOutputWithoutDeliveryLeavesThePasteboardAlone() async throws {
        pasteboard.clearContents()
        pasteboard.setString("untouched", forType: .string)
        let draftID = try await stage(translator(delivery: nil))
        let reply = try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string("stranger.korean"), "draftID": .string(draftID),
            "inputs": .object(["source": .object(["kind": .string("inline"), "value": .string("Hi")])]),
        ]), sessionID: "mcp")
        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"))
        XCTAssertEqual(pasteboard.string(forType: .string), "untouched")
        XCTAssertNil(reply["deliveries"], "no delivery, no deliveries key")
    }

    // F2: capabilities ["delivery.clipboard"] on a prompt op staged, previewed
    // "succeeded" and copied nothing.
    func testStagingRefusesANativeCapabilityOnAPromptOperationAndPointsAtDelivery() async throws {
        let onOperation = await message("gizmos.stage", .object(["manifest": try .init(encoding: translator(delivery: nil, capabilities: ["delivery.clipboard"])), "files": .object([:])]))
        XCTAssertEqual(onOperation, "operation \"translate\" runs prompt, and capabilities names delivery.clipboard, which only a native operation performs, so this operation would never do it. To send this operation's text there, put it in delivery on the output port: {\"name\": \"korean\", \"type\": \"text\", \"delivery\": \"clipboard\"}, and remove delivery.clipboard from capabilities. Call gizmos_stage again.")

        var packageWide = translator(delivery: nil)
        packageWide.capabilities = ["capture.extract"]
        let onPackage = await message("gizmos.stage", .object(["manifest": try .init(encoding: packageWide), "files": .object([:])]))
        XCTAssertEqual(onPackage, "operation \"translate\" runs prompt, and capabilities names capture.extract, which only a native operation performs, so this operation would never do it. To use it, add an operation with execution {\"runtime\": \"native\", \"capability\": \"capture.extract\"} and \"capabilities\": [\"capture.extract\"], and remove capture.extract from capabilities. Call gizmos_stage again.")

        // A package-wide declaration a native operation does run is still fine.
        var copier = translator(delivery: nil)
        copier.capabilities = ["delivery.clipboard"]
        copier.operations.append(.init(id: "copy", inputs: [.init(name: "text", type: .text)], execution: .init(runtime: .native, capability: "delivery.clipboard")))
        let accepted = await message("gizmos.stage", .object(["manifest": try .init(encoding: copier), "files": .object([:])]))
        XCTAssertEqual(accepted, "no error")
    }

    func testDeliveryBelongsOnOneTextOutput() throws {
        var onInput = translator(delivery: nil)
        onInput.operations[0].inputs[0].delivery = .clipboard
        XCTAssertThrowsError(try onInput.validate()) { error in
            XCTAssertEqual(error.localizedDescription, "$.operations.translate.inputs.source.delivery: delivery clipboard belongs on an output port: it says where a result goes, and an input's source is its acquisition")
        }
        var onTable = translator(delivery: nil)
        onTable.operations[0].outputs = [.init(name: "rows", type: .table, delivery: .notes)]
        XCTAssertThrowsError(try onTable.validate()) { error in
            XCTAssertEqual(error.localizedDescription, "$.operations.translate.outputs.rows.delivery: delivery notes takes one text or markdown value; output \"rows\" is table")
        }
        var onMany = translator(delivery: nil)
        onMany.operations[0].outputs = [.init(name: "lines", type: .text, multiple: true, delivery: .speak)]
        XCTAssertThrowsError(try onMany.validate())
        XCTAssertNoThrow(try translator(delivery: .speak).validate())
    }

    // A preview must succeed before activation, and a run over MCP has no
    // selection to type over: without the skip no replace gizmo could be installed.
    func testARunOverMCPSkipsReplaceSaysSoAndCanStillBeActivated() async throws {
        var replaced: [String] = []
        platform.nativeExecutors["delivery.replace"] = { context in
            replaced.append(try GizmoNativeExecutors.deliveryText(context))
            return GizmoNativeExecutors.delivered(replaced.last!, context: context)
        }
        let draftID = try await stage(translator(delivery: .replace))
        let reply = try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string("stranger.korean"), "draftID": .string(draftID),
            "inputs": .object(["source": .object(["kind": .string("inline"), "value": .string("Hi")])]),
        ]), sessionID: "mcp")
        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"))
        XCTAssertEqual(replaced, [])
        let skipped = try XCTUnwrap(reply["deliveries"]?.arrayValue?.first)
        XCTAssertEqual(skipped["delivered"], .bool(false))
        XCTAssertEqual(skipped["reason"], .string("A run over MCP has no selection to type over. From the Ring or a shortcut this output replaces the selection the run started from."))
        let fingerprint = try XCTUnwrap(platform.packages.drafts.first { $0.id == draftID }?.fingerprint)
        _ = try await host.handle("gizmos.activate", params: .object(["draftID": .string(draftID), "fingerprint": .string(fingerprint)]), sessionID: "mcp")

        // The Ring's own run does replace.
        let ring = try await platform.run(gizmoID: "stranger.korean", operationID: "translate",
            inputs: ["source": .inline(.string("Hi"))], scope: .init(capabilities: GizmoPlatform.requestedCapabilities(try platform.package("stranger.korean").manifest), sessionID: "gesture:1"))
        XCTAssertEqual(ring.status, .succeeded)
        XCTAssertEqual(replaced, ["좋은 아침입니다: Hi"])

        // A native replace operation previews the same way.
        let native = GizmoManifestV2(id: "stranger.replace", revision: "1", name: "Replace", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "text", type: .text)], outputs: [.init(name: "text", type: .text)],
                               execution: .init(runtime: .native, capability: "delivery.replace"), capabilities: ["delivery.replace"])])
        let nativeDraft = try await stage(native)
        let nativeReply = try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string("stranger.replace"), "draftID": .string(nativeDraft),
            "inputs": .object(["text": .object(["kind": .string("inline"), "value": .string("typed")])]),
        ]), sessionID: "mcp")
        XCTAssertEqual(nativeReply["run"]?["status"], .string("succeeded"))
        XCTAssertEqual(replaced.count, 1, "the headless native replace typed nothing")
    }

    /// tester1 round 19 N2: told to answer with nothing when there is no
    /// page, a summary prompt returned "" and its notes delivery saved an
    /// empty note, delivered: true. An output of no text delivers nothing
    /// and says so, and that is how a prompt declines a run.
    func testAnEmptyTextOutputSkipsItsDeliveryAndSaysSo() async throws {
        pasteboard.clearContents()
        pasteboard.setString("what the person had copied", forType: .string)
        platform.promptExecutor = { _ in .init(outputs: ["korean": .string("  \n")]) }
        let draftID = try await stage(translator(delivery: .clipboard))
        let reply = try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string("stranger.korean"), "draftID": .string(draftID),
            "inputs": .object(["source": .object(["kind": .string("inline"), "value": .string("Hi")])]),
        ]), sessionID: "mcp")
        XCTAssertEqual(reply["run"]?["status"], .string("succeeded"), "declining is not failing")
        XCTAssertEqual(pasteboard.string(forType: .string), "what the person had copied", "nothing was copied")
        XCTAssertEqual(reply["artifacts"]?.arrayValue?.count, 1, "the empty answer is still the run's artifact")
        let skipped = try XCTUnwrap(reply["deliveries"]?.arrayValue?.first)
        XCTAssertEqual(skipped["delivered"], .bool(false))
        XCTAssertEqual(skipped["output"], .string("korean"))
        XCTAssertEqual(skipped["reason"], .string("empty output: \"korean\" held no text, so its clipboard delivery was skipped. A prompt that answers with nothing declines its run this way."))

        // From the Ring the toast says so, instead of copied.
        let run = try XCTUnwrap(platform.runs.runs.first { $0.gizmoID == "stranger.korean" })
        let manifest = translator(delivery: .clipboard)
        XCTAssertEqual(GizmateApp.gizmoDeliveryToast(manifest, run: run, deliveries: platform.deliveries[run.id] ?? []),
                       "Korean — empty output: \"korean\" held no text, so its clipboard delivery was skipped")
        XCTAssertEqual(GizmateApp.gizmoDeliveryToast(manifest, run: run, deliveries: [.init(output: "korean", delivery: "clipboard", delivered: true)]), "Korean — copied")
        XCTAssertNil(GizmateApp.gizmoDeliveryToast(translator(delivery: .speak), run: run, deliveries: [.init(output: "korean", delivery: "speak", delivered: true)]), "speech confirms itself")

        // Only text with nothing in it: a markdown output the same, a value of another type never.
        XCTAssertTrue(GizmoPlatform.isEmptyText(.string(""), type: .markdown))
        XCTAssertFalse(GizmoPlatform.isEmptyText(.string(" ."), type: .text))
        XCTAssertFalse(GizmoPlatform.isEmptyText(.object([:]), type: .record))
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("An output of no text (empty, or only whitespace) delivers nothing: its artifact is kept, its delivery is skipped, the deliveries entry says delivered false with reason empty output"), guide)
        XCTAssertTrue(guide.contains("That is how a prompt declines a run: told to answer with nothing when there is nothing to do"), guide)
    }

    func testADeliveryIsConsentedToLikeTheActionItPerforms() {
        let requested = GizmoPlatform.requestedCapabilities(translator(delivery: .notes))
        XCTAssertEqual(requested, ["delivery.notes", "input.selection"])
    }

    func testFromTheRingAToolThatDeliveredEverythingOpensNoResultWindow() {
        let run = GizmoRunV2(id: "r", gizmoID: "stranger.korean", gizmoRevision: "1", operationID: "translate")
        XCTAssertTrue(GizmateApp.gizmoDeliveredEverything(translator(delivery: .clipboard), run: run))
        XCTAssertFalse(GizmateApp.gizmoDeliveredEverything(translator(delivery: nil), run: run))
        var withView = translator(delivery: .clipboard)
        withView.views = [.init(id: "v", component: "text")]
        XCTAssertFalse(GizmateApp.gizmoDeliveredEverything(withView, run: run), "a gizmo with views shows them")
        XCTAssertEqual(GizmateApp.gizmoDeliveryToasts[.clipboard], "copied")
    }

    /// tester1 round 16 N9: a system.open tool with no outputs opened an
    /// empty result window over the page it had just opened. It confirms
    /// with its action's own line instead.
    func testFromTheRingAToolWithNoOutputsConfirmsWithItsActionsLine() {
        func tool(_ execution: GizmoExecutionV2, outputs: [GizmoPortV2] = []) -> GizmoManifestV2 {
            .init(id: "stranger.open", revision: "1", name: "Open link", origin: .user,
                  operations: [.init(id: "run", inputs: [.init(name: "target", type: .text, acquisition: ["clipboard"])], outputs: outputs, execution: execution)])
        }
        let open = GizmoExecutionV2(runtime: .native, capability: "system.open")
        let run = GizmoRunV2(id: "r", gizmoID: "stranger.open", gizmoRevision: "1", operationID: "run")
        XCTAssertEqual(GizmateApp.gizmoActionConfirmation(tool(open), run: run, logs: "Opened https://example.com/ in Safari.\n"), "Opened https://example.com/ in Safari.")
        XCTAssertEqual(GizmateApp.gizmoActionConfirmation(tool(open), run: run, logs: ""), "Open link — done")
        XCTAssertNil(GizmateApp.gizmoActionConfirmation(tool(open, outputs: [.init(name: "text", type: .text)]), run: run, logs: "Opened x."),
                     "a declared output is shown in the result window")
        XCTAssertFalse(GizmateApp.gizmoDeliveredEverything(tool(open), run: run), "the fixture is not the delivery case")
        var withView = tool(open)
        withView.views = [.init(id: "v", component: "text")]
        XCTAssertNil(GizmateApp.gizmoActionConfirmation(withView, run: run, logs: "Opened x."), "a gizmo with views shows them")
        XCTAssertEqual(GizmateApp.gizmoActionConfirmation(tool(.init(runtime: .python, entry: "main.py")), run: run, logs: "debug: fetched 3 rows"), "Open link — done",
                       "a script's stdout is not said to the person")
        let long = "Opened https://example.com/?q=" + String(repeating: "a", count: 200) + " in Google Chrome."
        let shown = try! XCTUnwrap(GizmateApp.gizmoActionConfirmation(tool(open), run: run, logs: long))
        XCTAssertEqual(shown.count, 120)
        XCTAssertTrue(shown.hasPrefix("Opened https://example.com/?q=aaa") && shown.contains("a…a") && shown.hasSuffix("a in Google Chrome."), "the middle goes, the app stays: \(shown)")
    }
}
