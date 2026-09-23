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

    private enum Configured: Equatable { case prompt, python, native(String), control, view(String) }

    /// The other way round. The guide said a form's Save button is
    /// "labelled by config.label", and staging refused label on a form,
    /// while the test above passed because button lists it (tester1 round
    /// 15 N1). Every config key the guide names is pinned here, in the
    /// guide's order, with what it configures, and staged there: a new
    /// mention fails until it says what it names, and one staging refuses
    /// fails outright.
    func testEveryConfigKeyTheGuideNamesStagesWhereItSays() {
        let named: [(key: String, on: [Configured])] = [
            ("model", [.prompt]), ("model", [.prompt]), ("model", [.prompt]), ("model", [.prompt]),
            ("timeoutSeconds", [.python]), ("background", [.python]), ("timeoutSeconds", [.python]),
            ("undated", [.native("reminders.list")]), ("app", [.native("system.open")]),
            ("autosave", [.view("form")]),
            ("placeholder", [.control]), ("typedJSON", [.control]),
            ("label", [.view("button"), .view("form")]),
            ("titleKey", [.view("list"), .view("grid")]), ("subtitleKey", [.view("list"), .view("grid")]),
            ("emptyText", [.view("list"), .view("grid"), .view("gallery")]),
            ("label", [.view("form")]), ("label", [.view("form")]),
        ]
        let guide = MCPInstructions.text
        let mentions = guide.matches(of: #/config\.([A-Za-z]+)/#).map { String($0.output.1) }
        XCTAssertEqual(mentions, named.map(\.key), "every config key the guide names is pinned here, in order")
        for (key, places) in named {
            for place in places {
                XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest(configuring: key, on: place)), "the guide names config.\(key) on \(place), and staging refuses it")
            }
        }
        // The fixture discriminates: a key on a component that does not take it is refused.
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(configuring: "label", on: .view("text"))))
        XCTAssertThrowsError(try GizmoComponentCatalog.validate(manifest(configuring: "label", on: .control)))
    }

    private func manifest(configuring key: String, on place: Configured) -> GizmoManifestV2 {
        let value: GizmoValueV2 = key == "timeoutSeconds" ? .number(60) : (key == "typedJSON" || key == "undated" || key == "background") ? .bool(true) : key == "model" ? .string("standard") : .string("name")
        var manifest = GizmoManifestV2(id: "user.configured", revision: "1", name: "Configured", origin: .user, experience: .app,
            operations: [.init(id: "run", execution: .init(runtime: .prompt, instruction: "Run"))],
            views: [.init(id: "text", component: "text")], state: .init(defaultValue: .object(["text": .string("")])))
        switch place {
        case .prompt:
            manifest.operations[0].execution.config = [key: value]
        case .python:
            manifest.operations[0].execution = .init(runtime: .python, entry: "main.py", config: [key: value])
        case .native(let capability):
            let contract = GizmoComponentCatalog.nativeCapabilities[capability]
            manifest.operations[0] = .init(id: "run", inputs: (contract?.inputs ?? []).map { .init(name: $0.name, type: $0.types[0]) },
                execution: .init(runtime: .native, capability: capability, config: [key: value]), capabilities: [capability])
        case .control:
            manifest.views = [.init(id: "form", component: "form",
                controls: [.init(id: "text", kind: .text, binding: .init(source: .state, path: ["text"]), config: [key: value])])]
        case .view(let component):
            manifest.views = [.init(id: "configured", component: component, config: [key: value])]
        }
        return manifest
    }

    /// N6: a four-column table on a side edge was clipped, and the kit
    /// allows no width or column config, so the component says how it
    /// lays columns out and the agent chooses how many to declare.
    func testTheTableComponentSaysItsColumnsShareTheWidth() {
        let table = GizmoComponentCatalog.components.first { $0.id == "table" }
        XCTAssertTrue(table?.summary.contains("share the resident's width") == true, table?.summary ?? "no table component")
    }
}
