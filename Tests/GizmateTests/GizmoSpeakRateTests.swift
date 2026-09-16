import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 10, request 8: "read the selected Korean aloud slowly" left
/// Gizmate's speech for `say -r 110` in a script, because delivery.speak had
/// no speed. It takes `rate` in its config: slow, normal or fast, or the
/// synthesizer's own number; the contract lists it and staging checks it.
@MainActor
final class GizmoSpeakRateTests: XCTestCase {
    private func reader(config: [String: GizmoValueV2]) -> GizmoManifestV2 {
        .init(id: "user.slow-korean", revision: "1", name: "Slow Korean", origin: .user,
              operations: [.init(id: "run", inputs: [.init(name: "text", type: .text, acquisition: ["selection"])],
                                 outputs: [.init(name: "text", type: .text)],
                                 execution: .init(runtime: .native, capability: "delivery.speak", config: config),
                                 capabilities: ["delivery.speak"])])
    }

    func testTheContractListsRateAndStagingAcceptsTheThreeWordsAndANumber() throws {
        let contract = try XCTUnwrap(GizmoComponentCatalog.nativeCapabilities["delivery.speak"])
        XCTAssertEqual(Set(contract.config.keys), ["language", "rate"])
        XCTAssertTrue(contract.config["language"]?.contains("BCP 47") == true, contract.config["language"] ?? "")
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(reader(config: ["language": .string("ko"), "rate": .string("slow")])))
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(reader(config: ["language": .string("Korean")]))) { error in
            XCTAssertTrue(error.localizedDescription.contains("config.language is \"Korean\"; delivery.speak takes language as a BCP 47 code (ko, en-GB, zh-Hans), or no language to read the text's own. Fix the key and call gizmos_stage again."), error.localizedDescription)
        }
        XCTAssertTrue(contract.config["rate"]?.contains("slow") == true, contract.config["rate"] ?? "")
        for rate: GizmoValueV2 in [.string("slow"), .string("normal"), .string("fast"), .number(0.4)] {
            XCTAssertNoThrow(try GizmoComponentCatalog.validate(reader(config: ["rate": rate])), "\(rate)")
        }
    }

    func testStagingRefusesARateItCannotSpeakAndNamesWhatItTakes() {
        for rate: GizmoValueV2 in [.string("slowly"), .number(3), .bool(true)] {
            XCTAssertThrowsError(try GizmoComponentCatalog.validate(reader(config: ["rate": rate])), "\(rate)") { error in
                let message = error.localizedDescription
                XCTAssertTrue(message.contains("slow, normal or fast"), message)
                XCTAssertTrue(message.contains("rate"), message)
            }
        }
    }

    func testTheWordsMapToTheSynthesizersScaleAroundItsDefault() throws {
        let slow = try GizmoSpeechRate(config: .string("slow"))
        let normal = try GizmoSpeechRate(config: .string("normal"))
        let fast = try GizmoSpeechRate(config: .string("fast"))
        XCTAssertEqual(try GizmoSpeechRate(config: nil), normal, "no rate is the normal one")
        XCTAssertLessThan(slow.utteranceRate, normal.utteranceRate)
        XCTAssertLessThan(normal.utteranceRate, fast.utteranceRate)
        XCTAssertEqual(normal.utteranceRate, GizmoSpeechRate.defaultUtteranceRate)
        XCTAssertEqual(try GizmoSpeechRate(config: .number(0.3)).utteranceRate, 0.3, "a number is the synthesizer's own rate")
        XCTAssertLessThan(slow.openAISpeed, 1)
        XCTAssertEqual(normal.openAISpeed, 1)
        XCTAssertGreaterThan(fast.openAISpeed, 1)
    }

    func testTheGuideSaysSpeakTakesARateAndALanguage() {
        let guide = GizmoComponentCatalog.authoringGuide
        XCTAssertTrue(guide.contains("config rate slow, normal or fast"), guide)
        XCTAssertTrue(guide.contains("a short text the detector is unsure of (OK, a name) is read in the person's own language rather than a guess"), guide)
        XCTAssertTrue(guide.contains("config language, a BCP 47 code (ko, en-GB, zh-Hans) that fixes the language when the gizmo knows it"), guide)
        XCTAssertTrue(guide.contains("the language's own region's voice, fr-FR before fr-CA, unless the person's languages name a region"), guide)
    }
}
