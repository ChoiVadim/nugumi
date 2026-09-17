import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// The legacy `.surface` renderer drew a meter and a sparkline for a year
/// and no catalog component reached them, so a gizmo could print a reading
/// but never its shape (DESIGN.md §21). The day the Mac-usage reading was a
/// gizmo rather than a built-in was the day they joined the kit.
@MainActor
final class KitChartTests: XCTestCase {
    func testTheChartTakesAnArrayOfFiniteNumbersAndNothingElse() {
        XCTAssertEqual(KitChart.series(from: .array([.number(18), .number(22), .number(19.5)])), [18, 22, 19.5])
        XCTAssertNil(KitChart.series(from: nil), "nothing bound is nothing drawn")
        XCTAssertNil(KitChart.series(from: .array([.number(42)])), "one point is not a line")
        XCTAssertNil(KitChart.series(from: .array([])))
        XCTAssertNil(KitChart.series(from: .string("18,22")), "the legacy comma string is not the typed shape")
        XCTAssertNil(KitChart.series(from: .array([.number(1), .string("2")])))
        XCTAssertNil(KitChart.series(from: .array([.number(1), .number(.nan)])))
        let tooMany = (0...KitChart.maximumCount).map { GizmoValueV2.number(Double($0)) }
        XCTAssertNil(KitChart.series(from: .array(tooMany)), "more than an edge strip can resolve")
        XCTAssertNotNil(KitChart.series(from: .array(tooMany.dropLast())))
    }

    func testTheMeterTakesAFractionAndRefusesAPercentItCannotTellApart() {
        XCTAssertEqual(KitMeter.fraction(from: .number(0.488)), 0.488)
        XCTAssertEqual(KitMeter.fraction(from: .number(0)), 0, "zero is a reading, not an absence")
        XCTAssertEqual(KitMeter.fraction(from: .number(1)), 1)
        XCTAssertNil(KitMeter.fraction(from: .number(48.8)), "48.8 meant something; a full bar would hide that")
        XCTAssertNil(KitMeter.fraction(from: .number(-0.1)))
        XCTAssertNil(KitMeter.fraction(from: .string("48.8%")), "the legacy percent string is not the typed shape")
        XCTAssertNil(KitMeter.fraction(from: nil))
    }

    /// A gauge binding nothing drew a label over an empty frame and staged
    /// happily, which is the half-a-gizmo the catalog exists to refuse. The
    /// shape is checked where staging can see it, and only there.
    func testStagingRefusesAGaugeWithNothingToDraw() {
        func app(_ view: GizmoViewV2, state: GizmoValueV2 = .object(["series": .array([]), "fraction": .number(0)])) -> GizmoManifestV2 {
            .init(id: "user.usage", revision: "1", name: "Usage", origin: .user, experience: .app,
                  operations: [.init(id: "measure", execution: .init(runtime: .python, entry: "main.py"))],
                  views: [view], state: .init(defaultValue: state))
        }
        let series = GizmoViewBindingV2(source: .state, path: ["series"])
        let fraction = GizmoViewBindingV2(source: .state, path: ["fraction"])

        XCTAssertNoThrow(try GizmoComponentCatalog.validate(app(.init(id: "cpu", component: "chart", bindings: ["content": series]))),
                         "an empty array is a series nothing has measured yet")
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(app(.init(id: "used", component: "meter", bindings: ["content": fraction]))))
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(app(.init(id: "rows", component: "list", bindings: ["items": series],
                                                                     children: [.init(id: "cpu", component: "chart", bindings: ["content": .init(source: .item, path: ["series"])])]))),
                         "a row's own key is read at render time, not here")
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(app(.init(id: "cpu", component: "chart",
                                                                     bindings: ["content": .init(source: .output, operation: "measure", name: "series")]))),
                         "an output has no value until something runs; that is what the preview is for")

        XCTAssertThrowsError(try GizmoComponentCatalog.validate(app(.init(id: "cpu", component: "chart")))) { error in
            XCTAssertEqual(error.localizedDescription, "view \"cpu\" (chart) binds no content, so it has nothing to draw. Bind content to an array of 2 to 120 finite numbers: a state key ({\"source\": \"state\", \"path\": [\"series\"]}), an output of an operation, or, inside a list or grid row, the item's own key ({\"source\": \"item\", \"path\": [\"series\"]}). Then call gizmos_stage again.")
        }
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(app(.init(id: "used", component: "meter")))) { error in
            XCTAssertTrue(error.localizedDescription.contains("binds no content"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("a number from 0 through 1"), error.localizedDescription)
        }
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(app(.init(id: "cpu", component: "chart", bindings: ["content": series]),
                                                                   state: .object(["series": .string("18,22")])))) { error in
            XCTAssertEqual(error.localizedDescription, "view \"cpu\" (chart) binds content to state key series, whose value is \"18,22\", a string; it draws an array of 2 to 120 finite numbers. Default it to an empty array and have the operation that measures write the readings there, then call gizmos_stage again.")
        }
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(app(.init(id: "used", component: "meter", bindings: ["content": fraction]),
                                                                   state: .object(["fraction": .number(48.8)])))) { error in
            XCTAssertEqual(error.localizedDescription, "view \"used\" (meter) binds content to state key fraction, whose value is 48.8, a number; it draws a number from 0 through 1. Default it to 0 and have the operation that measures write the fraction there, dividing a percent by a hundred where it knows it has one, then call gizmos_stage again.")
        }
    }

    /// Both are in the catalog with the one key each draws, the kit rule
    /// names them, and the renderer has a case for each; the parity test
    /// holds the two sides together.
    func testTheCatalogOffersBothGaugesAndTheKitRuleNamesThem() throws {
        for id in ["chart", "meter"] {
            let component = try XCTUnwrap(GizmoComponentCatalog.components.first { $0.id == id })
            XCTAssertEqual(component.bindings, ["content"])
            XCTAssertEqual(component.events, [], "a gauge is a reading, not a control")
            XCTAssertEqual(component.config, [:], "there is no styling")
            XCTAssertFalse(component.summary.isEmpty)
            XCTAssertEqual(KitComponent(rawValue: id)?.rawValue, id)
            XCTAssertTrue(GizmoComponentCatalog.kitRule.contains(id), "the kit rule names \(id)")
        }
        let chart = try XCTUnwrap(GizmoComponentCatalog.components.first { $0.id == "chart" })
        XCTAssertTrue(chart.summary.contains("normalised to its own lowest and highest"), chart.summary)
        XCTAssertTrue(chart.summary.contains("starts as an empty array"), chart.summary)
        let meter = try XCTUnwrap(GizmoComponentCatalog.components.first { $0.id == "meter" })
        XCTAssertTrue(meter.summary.contains("from 0 through 1"), meter.summary)
    }
}
