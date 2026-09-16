import SwiftUI
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// DESIGN.md §21: every edge resident, shipped or agent-built, composes one
/// kit. The chip carries the kit's one rule with an order to it (§9: a
/// background is a state, not a shape), so that order is pinned here.
@MainActor
final class EdgeKitTests: XCTestCase {
    func testAChipRestsBareAndTakesAFillOnlyForAState() {
        XCTAssertEqual(KitChip.fill(isSelected: false, isArmed: false, hovering: false), .clear, "bare at rest")
        XCTAssertEqual(KitChip.fill(isSelected: false, isArmed: false, hovering: true), FlowTheme.subtleFill, "the pointer is on it")
        XCTAssertEqual(KitChip.fill(isSelected: true, isArmed: false, hovering: true), FlowTheme.raised, "selected beats hovered")
        XCTAssertEqual(KitChip.fill(isSelected: true, isArmed: true, hovering: true), FlowTheme.danger.opacity(0.18), "armed beats everything")
    }

    func testAChipsInkFollowsTheSameOrder() {
        XCTAssertEqual(KitChip.ink(isSelected: false, isArmed: false), FlowTheme.inkSecondary)
        XCTAssertEqual(KitChip.ink(isSelected: true, isArmed: false), FlowTheme.ink)
        XCTAssertEqual(KitChip.ink(isSelected: true, isArmed: true), FlowTheme.danger)
    }

    /// There is no styling vocabulary. A key the component does not list is
    /// refused at staging, naming the keys it does take, so an agent that
    /// writes config.color learns the rule from the reply and not from a
    /// view that silently ignored it.
    func testStagingRefusesAConfigKeyTheComponentDoesNotList() throws {
        var manifest = GizmoManifestV2(id: "user.styled", revision: "1", name: "Styled", origin: .user, experience: .app,
            operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Run"))],
            views: [.init(id: "items", component: "list", bindings: ["items": .init(source: .state, path: ["items"])],
                          config: ["titleKey": .string("name"), "color": .string("red")])],
            state: .init(defaultValue: .object(["items": .array([])])))
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest)) { error in
            let text = String(describing: error)
            XCTAssertTrue(text.contains("color"), text)
            XCTAssertTrue(text.contains("titleKey") && text.contains("subtitleKey") && text.contains("emptyText"), "names the keys a list takes: \(text)")
        }
        manifest.views[0].config = ["titleKey": .string("name"), "emptyText": .string("Nothing yet.")]
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest), "the listed keys stage")
        manifest.views[0].component = "text"
        manifest.views[0].config = ["fontSize": .number(24)]
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest)) { error in
            XCTAssertTrue(String(describing: error).contains("takes no config keys"), String(describing: error))
        }
    }

    /// Every key the catalog lists is one the guide it hands out explains,
    /// so the two cannot drift apart.
    func testEveryListedConfigKeyIsInTheAuthoringGuide() {
        for component in GizmoComponentCatalog.components {
            for key in component.config.keys {
                XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("config." + key), "\(component.id).\(key) is not in the guide")
            }
        }
    }

    /// N6: a four-column table on a side edge was clipped, and the kit
    /// allows no width or column config, so the component says how it
    /// lays columns out and the agent chooses how many to declare.
    func testTheTableComponentSaysItsColumnsShareTheWidth() {
        let table = GizmoComponentCatalog.components.first { $0.id == "table" }
        XCTAssertTrue(table?.summary.contains("share the resident's width") == true, table?.summary ?? "no table component")
    }
}
