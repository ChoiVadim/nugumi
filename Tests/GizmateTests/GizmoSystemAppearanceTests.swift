import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 12, request 1: "toggle dark mode from the ring" had no
/// native action and the guide bans osascript from a script, so the agent
/// loaded a private framework through ctypes. system.appearance is the
/// catalog's answer, through System Events, with Gizmate asking once.
@MainActor
final class GizmoSystemAppearanceTests: XCTestCase {
    private func manifest(mode: String? = "toggle", outputs: [GizmoPortV2] = [.init(name: "text", type: .text), .init(name: "dark", type: .boolean)]) -> GizmoManifestV2 {
        .init(id: "user.dark-mode", revision: "1", name: "Dark mode", origin: .user, operations: [
            .init(id: "run", inputs: [.init(name: "mode", type: .text, defaultValue: mode.map(GizmoValueV2.string))], outputs: outputs,
                  execution: .init(runtime: .native, capability: "system.appearance"), capabilities: ["system.appearance"]),
        ])
    }

    private func context(_ manifest: GizmoManifestV2, mode: String) -> GizmoExecutionContext {
        .init(package: .init(manifest: manifest, directory: FileManager.default.temporaryDirectory), operation: manifest.operations[0],
              runID: "r", inputs: ["mode": .string(mode)], workspace: FileManager.default.temporaryDirectory, scope: .init(), state: nil)
    }

    func testEachModeIsOneSystemEventsScriptThatSetsAndReadsBack() {
        XCTAssertTrue(SystemAppearance.script(for: .toggle).contains("set dark mode to not dark mode"))
        XCTAssertTrue(SystemAppearance.script(for: .dark).contains("set dark mode to true"))
        XCTAssertTrue(SystemAppearance.script(for: .light).contains("set dark mode to false"))
        for mode in AppearanceMode.allCases {
            let script = SystemAppearance.script(for: mode)
            XCTAssertTrue(script.hasPrefix("tell application \"System Events\""), script)
            XCTAssertTrue(script.contains("tell appearance preferences"), script)
            XCTAssertTrue(script.contains("return dark mode"), "what the Mac shows, not what was asked")
        }
    }

    func testTheExecutorRunsTheScriptAndSaysWhichModeIsOn() throws {
        var ran: [String] = []
        let dark = try GizmoNativeExecutors.setAppearance(context(manifest(), mode: "toggle")) { ran.append($0); return true }
        XCTAssertEqual(ran, [SystemAppearance.script(for: .toggle)])
        XCTAssertEqual(dark.outputs["text"], .string("Dark mode is on."))
        XCTAssertEqual(dark.logs, "Dark mode is on.", "the Ring's confirmation for a tool with no outputs")
        XCTAssertEqual(dark.outputs["dark"], .bool(true))
        XCTAssertEqual(dark.receipt["mode"], .string("toggle"))
        let light = try GizmoNativeExecutors.setAppearance(context(manifest(outputs: [.init(name: "text", type: .text)]), mode: "light")) { _ in false }
        XCTAssertEqual(light.outputs, ["text": .string("Light mode is on.")], "only the declared output")
        XCTAssertEqual(light.receipt["dark"], .bool(false))
    }

    func testAWrongModeAndARefusedScriptAreNamed() {
        XCTAssertThrowsError(try GizmoNativeExecutors.setAppearance(context(manifest(), mode: "sepia")) { _ in true }) { error in
            XCTAssertEqual(error.localizedDescription, "mode \"sepia\" is not an appearance: the modes are dark, light, toggle.")
        }
        XCTAssertThrowsError(try GizmoNativeExecutors.setAppearance(context(manifest(), mode: "dark")) { _ in throw GizmoPlatformError.execution("Not authorized to send Apple events to System Events.") }) { error in
            XCTAssertEqual(error.localizedDescription, "Not authorized to send Apple events to System Events.")
        }
    }

    /// tester1 round 14 N4: the same guard window.place has. A locked
    /// screen refuses before System Events is asked.
    func testALockedScreenRefusesWithoutRunningTheScript() {
        var ran: [String] = []
        XCTAssertThrowsError(try GizmoNativeExecutors.setAppearance(context(manifest(), mode: "toggle"), screenLocked: true) { ran.append($0); return true }) { error in
            XCTAssertEqual(error.localizedDescription, "The screen is locked; nothing to switch. Unlock it and run it again.")
        }
        XCTAssertEqual(ran, [], "System Events was not asked")
        XCTAssertNoThrow(try GizmoNativeExecutors.setAppearance(context(manifest(), mode: "toggle"), screenLocked: false) { ran.append($0); return true })
        XCTAssertEqual(ran.count, 1)
    }

    func testTheCatalogOffersItAndTheGuideSaysSo() throws {
        let contract = try XCTUnwrap(GizmoComponentCatalog.nativeCapabilities["system.appearance"])
        XCTAssertEqual(contract.inputs.map(\.name), ["mode"])
        XCTAssertEqual(contract.outputs.map(\.name), ["text", "dark"])
        XCTAssertTrue(contract.summary.contains("dark, light, toggle"), contract.summary)
        XCTAssertNotNil(GizmoComponentCatalog.permissions["system.appearance"])
        XCTAssertTrue(GizmoComponentCatalog.permissions["<native capability>"]?.contains("system.appearance") ?? false)
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest()))
        XCTAssertNoThrow(try manifest().validate())
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("system.appearance switches light, dark or toggle (an input mode) through System Events, with the Automation prompt raised once by Gizmate itself; never a private framework or osascript from a script."))
    }
}
