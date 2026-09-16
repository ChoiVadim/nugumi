import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 12, request 10: "move the front window to the left half"
/// had no native action, so the agent drove Accessibility from pyobjc, found
/// the window by title and got the coordinate space wrong. window.place is
/// the catalog's answer, done by Gizmate through the grant it holds.
@MainActor
final class GizmoWindowPlacementTests: XCTestCase {
    private final class Moves: @unchecked Sendable { var frames: [CGRect] = [] }

    private struct Stub: WindowPlacementDriver {
        var app: FrontWindowApplication? = .init(name: "Safari", bundleID: "com.apple.Safari", pid: 42)
        var window: CGRect? = CGRect(x: 300, y: 300, width: 500, height: 352)
        var attached: [WindowPlacementScreen] = [.init(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 80, width: 1440, height: 795))]
        var moves = Moves()
        func frontApplication() -> FrontWindowApplication? { app }
        func focusedWindowFrame(pid: pid_t) -> CGRect? { window }
        func setFocusedWindowFrame(pid: pid_t, to frame: CGRect) throws { moves.frames.append(frame) }
        func screens() -> [WindowPlacementScreen] { attached }
    }

    private func manifest(region: String? = "leftHalf", output: Bool = true) -> GizmoManifestV2 {
        .init(id: "user.left-half", revision: "1", name: "Left half", origin: .user, operations: [
            .init(id: "run", inputs: [.init(name: "region", type: .text, defaultValue: region.map(GizmoValueV2.string))],
                  outputs: output ? [.init(name: "text", type: .text)] : [],
                  execution: .init(runtime: .native, capability: "window.place"), capabilities: ["window.place"]),
        ])
    }

    private func context(_ manifest: GizmoManifestV2, region: String) -> GizmoExecutionContext {
        .init(package: .init(manifest: manifest, directory: FileManager.default.temporaryDirectory), operation: manifest.operations[0],
              runID: "r", inputs: ["region": .string(region)], workspace: FileManager.default.temporaryDirectory, scope: .init(), state: nil)
    }

    /// Accessibility's origin is the top left with y downward; AppKit's is the
    /// bottom left with y upward. A 1440×900 primary screen with a menu bar
    /// (visible frame 795 tall, 80 up from the bottom for the Dock).
    func testTheLeftHalfIsTheVisibleFrameConvertedToAccessibilityCoordinates() throws {
        let screen = WindowPlacementScreen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 80, width: 1440, height: 795))
        let target = try WindowPlacement.target(region: .leftHalf, window: CGRect(x: 300, y: 300, width: 500, height: 352), screens: [screen])
        XCTAssertEqual(target, CGRect(x: 0, y: 25, width: 720, height: 795), "under the 25 pt menu bar, above the Dock")
        XCTAssertEqual(try WindowPlacement.target(region: .rightHalf, window: .zero, screens: [screen]), CGRect(x: 720, y: 25, width: 720, height: 795))
        XCTAssertEqual(try WindowPlacement.target(region: .bottomRight, window: .zero, screens: [screen]), CGRect(x: 720, y: 422.5, width: 720, height: 397.5))
        XCTAssertEqual(try WindowPlacement.target(region: .topLeft, window: .zero, screens: [screen]), CGRect(x: 0, y: 25, width: 720, height: 397.5))
        XCTAssertEqual(try WindowPlacement.target(region: .full, window: .zero, screens: [screen]), CGRect(x: 0, y: 25, width: 1440, height: 795))
        let centre = try WindowPlacement.target(region: .center, window: .zero, screens: [screen])
        XCTAssertEqual(centre.midX, 720, accuracy: 0.01)
        XCTAssertEqual(centre.midY, 25 + 795 / 2, accuracy: 0.01)
        let back = WindowPlacement.cocoaRect(fromAccessibility: target, primaryHeight: 900)
        XCTAssertEqual(back, CGRect(x: 0, y: 80, width: 720, height: 795), "and back again")
    }

    /// A window on a second display to the right, whose Cocoa origin is the
    /// primary's: the region is that display's, in the shared AX space.
    func testTheRegionIsTakenOnTheScreenHoldingTheWindow() throws {
        let primary = WindowPlacementScreen(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875))
        let second = WindowPlacementScreen(frame: CGRect(x: 1440, y: -100, width: 1920, height: 1080), visibleFrame: CGRect(x: 1440, y: -100, width: 1920, height: 1055))
        let onSecond = CGRect(x: 2000, y: 200, width: 600, height: 400)
        XCTAssertEqual(try WindowPlacement.target(region: .leftHalf, window: onSecond, screens: [primary, second]),
                       CGRect(x: 1440, y: -55, width: 960, height: 1055))
        XCTAssertEqual(try WindowPlacement.target(region: .leftHalf, window: CGRect(x: 10, y: 10, width: 10, height: 10), screens: [primary, second]),
                       CGRect(x: 0, y: 25, width: 720, height: 875), "the primary keeps its own")
        XCTAssertThrowsError(try WindowPlacement.target(region: .leftHalf, window: .zero, screens: []))
    }

    func testTheExecutorMovesTheFrontWindowAndSaysSo() throws {
        let stub = Stub()
        let result = try GizmoNativeExecutors.placeWindow(context(manifest(), region: "leftHalf"), driver: stub)
        XCTAssertEqual(stub.moves.frames, [CGRect(x: 0, y: 25, width: 720, height: 795)])
        XCTAssertEqual(result.outputs["text"], .string("Moved Safari's window to the left half of its screen."))
        XCTAssertEqual(result.receipt["region"], .string("leftHalf"))
        XCTAssertEqual(result.receipt["width"], .number(720))
        XCTAssertEqual(try GizmoNativeExecutors.placeWindow(context(manifest(output: false), region: "full"), driver: stub).outputs, [:], "an undeclared output is not written")
    }

    func testAWrongRegionNoWindowAndNoFrontAppAreNamed() {
        XCTAssertThrowsError(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "sideways"), driver: Stub())) { error in
            XCTAssertEqual(error.localizedDescription, "region \"sideways\" is not a place: the regions are leftHalf, rightHalf, topHalf, bottomHalf, topLeft, topRight, bottomLeft, bottomRight, full, center.")
        }
        XCTAssertThrowsError(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "leftHalf"), driver: Stub(window: nil))) { error in
            XCTAssertEqual(error.localizedDescription, "Safari has no window Accessibility can move: nothing is placed.")
        }
        XCTAssertThrowsError(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "leftHalf"), driver: Stub(app: nil))) { error in
            XCTAssertEqual(error.localizedDescription, "No application is in front, so there is no window to place.")
        }
    }

    func testTheCatalogOffersItGatedOnAccessibilityAndTheGuideSaysSo() throws {
        let contract = try XCTUnwrap(GizmoComponentCatalog.nativeCapabilities["window.place"])
        XCTAssertEqual(contract.inputs.map(\.name), ["region"])
        XCTAssertEqual(contract.outputs.map(\.name), ["text"])
        XCTAssertTrue(contract.summary.contains("leftHalf, rightHalf, topHalf, bottomHalf, topLeft, topRight, bottomLeft, bottomRight, full, center"), contract.summary)
        XCTAssertNotNil(GizmoComponentCatalog.permissions["window.place"])
        XCTAssertTrue(GizmoComponentCatalog.permissions["<native capability>"]?.contains("window.place") ?? false)
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest()))
        XCTAssertNoThrow(try manifest().validate())
        XCTAssertNil(WindowPlacement.unavailableReason(accessibilityTrusted: true))
        XCTAssertEqual(WindowPlacement.unavailableReason(accessibilityTrusted: false), WindowPlacement.accessibilityOffReason)
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("window.place moves and sizes the front window to a named region of its screen"))
    }
}
