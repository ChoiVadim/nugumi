import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 15, request 1: "fix the spelling without changing anything
/// else" could only run on the fast slot's 20B model, which changed a URL
/// in five runs of six, and nothing could ask for more. A prompt operation
/// now names the Settings › Models slot it runs on.
@MainActor
final class GizmoPromptModelTierTests: XCTestCase {
    private func operation(config: [String: GizmoValueV2] = [:], inputs: [GizmoPortV2] = [.init(name: "text", type: .text)]) -> GizmoOperationV2 {
        .init(id: "run", inputs: inputs, outputs: [.init(name: "text", type: .text)],
              execution: .init(runtime: .prompt, instruction: "Correct misspelled words only.", config: config))
    }

    private func manifest(_ operation: GizmoOperationV2) -> GizmoManifestV2 {
        .init(id: "user.fix-spelling", revision: "1", name: "Fix spelling", origin: .user, operations: [operation])
    }

    func testTheTierMapsToTheSettingsSlotAndDefaultsToFast() {
        XCTAssertEqual(GizmoPromptModelTier.tier(of: operation()), .fast)
        XCTAssertEqual(GizmoPromptModelTier.tier(of: operation(config: ["model": .string("fast")])), .fast)
        XCTAssertEqual(GizmoPromptModelTier.tier(of: operation(config: ["model": .string("standard")])), .standard)
        XCTAssertEqual(GizmoPromptModelTier.tier(of: operation(config: ["model": .string("deep")])), .deep)
        // The three slots of Settings › Models, whose raw values are the
        // defaults keys and never change.
        XCTAssertEqual(GizmoPromptModelTier.fast.scope, .fast)
        XCTAssertEqual(GizmoPromptModelTier.standard.scope, .standard)
        XCTAssertEqual(GizmoPromptModelTier.deep.scope, .deep)
        XCTAssertEqual(GizmoPromptModelTier.fast.scope.rawValue, "textActions")
        XCTAssertEqual(GizmoPromptModelTier.standard.scope.rawValue, "askGizmate")
        XCTAssertEqual(GizmoPromptModelTier.allCases.map(\.scope), ModelUseScope.allCases, "every slot is reachable, and no tier names a slot twice")
        XCTAssertEqual(GizmoPromptModelTier.allCases.map(\.settingsKey), ["fastModel", "standardModel", "deepModel"], "settings_inspect's cells")
        XCTAssertEqual(GizmoPromptModelTier.allCases.map(\.pageName), ["Fast", "Standard", "Deep"])
    }

    func testStagingRefusesAWrongTierAndAnyOtherPromptConfigKeyByName() {
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest(operation(config: ["model": .string("deep")]))))
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(operation(config: ["model": .string("fastest")])))) { error in
            XCTAssertEqual(error.localizedDescription, "operation \"run\": config.model is \"fastest\", not one of fast, standard, deep, the three Settings › Models slots. Use one of them, or omit it for fast, and call gizmos_stage again.")
        }
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(operation(config: ["temperature": .number(0)])))) { error in
            XCTAssertEqual(error.localizedDescription, "operation \"run\": a prompt takes config key model alone, the Settings › Models slot it runs on (fast, standard, deep); \"temperature\" is not one. Remove it and call gizmos_stage again.")
        }
    }

    /// The vision check asks for the slot the prompt names: an image input on
    /// standard passes while the fast model is blind, and the refusal for a
    /// blind slot names that slot's cell, and standard as the way out.
    func testTheImageCheckLooksAtTheSlotThePromptNames() throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("prompt-tier-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        var asked: [GizmoPromptModelTier] = []
        platform.promptModel = { tier in asked.append(tier); return tier == .standard ? .init(id: "gemma4", name: "Gemma 4 (vision) (gemma4)", seesImages: true, thinking: .medium) : .init(id: "gpt-oss:20b", name: "gpt-oss:20b", seesImages: false, thinking: .low) }
        let image = GizmoPortV2(name: "shot", type: .image, acquisition: ["screenshot"])
        XCTAssertNoThrow(try platform.checkPromptModelSees(operation(config: ["model": .string("standard")], inputs: [image]), staging: true))
        XCTAssertThrowsError(try platform.checkPromptModelSees(operation(config: ["model": .string("deep")], inputs: [image]), staging: true)) { error in
            XCTAssertEqual(error.localizedDescription, "operation \"run\" sends image input \"shot\" to the model, and this prompt runs on gpt-oss:20b, the deep slot's model, which cannot see images. Choose a vision model for that slot: settings_inspect lists models under options.models with vision true, and settings_apply sets models.deepModel to one (the person can also pick it in Settings › Models › Deep), or set execution.config.model to standard, whose model can see. Then call gizmos_stage again.")
        }
        XCTAssertNoThrow(try platform.checkPromptModelSees(operation(config: ["model": .string("deep")]), staging: true), "no image, no check")
        XCTAssertEqual(asked, [.standard, .deep])
    }

    func testTheGuideAndTheInstructionsSayWhichSlotRunsWhat() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("A prompt runs on the Settings › Models slot its execution.config.model names, with that slot's model and thinking level, and config.model is a prompt's one config key: fast (the default) is the person's quick model"))
        XCTAssertTrue(guide.contains("standard is the model Ask uses, stronger and able to see, for an instruction that must be followed exactly (change nothing but the spelling, keep every fact, explain this regex correctly), for a record output, or for an image input"))
        XCTAssertTrue(guide.contains("deep is the person's heaviest model, for reasoning over long text, slower and costlier, so name it only when the request says to think hard or standard was not enough"))
        XCTAssertFalse(guide.contains("Prompt gizmos run on Settings › Models › Fast,"))
        XCTAssertTrue(MCPInstructions.text.contains("fastModel runs every prompt gizmo that names no other slot"))
        XCTAssertTrue(MCPInstructions.text.contains("deepModel runs a prompt gizmo whose config.model is deep and nothing else"))
        XCTAssertFalse(MCPInstructions.text.contains("runs nothing today"))
    }
}
