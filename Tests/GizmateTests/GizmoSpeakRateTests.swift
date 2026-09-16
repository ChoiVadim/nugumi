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
        XCTAssertEqual(Array(contract.config.keys), ["rate"])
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

    func testTheGuideSaysSpeakTakesARate() {
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("config rate slow, normal or fast"), GizmoComponentCatalog.authoringGuide)
    }
}
