import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 12, request 10: "move the front window to the left half"
/// had no native action, so the agent drove Accessibility from pyobjc, found
/// the window by title and got the coordinate space wrong. window.place is
/// the catalog's answer, done by Gizmate through the grant it holds.
@MainActor
final class GizmoWindowPlacementTests: XCTestCase {
    private final class Moves: @unchecked Sendable { var frames: [CGRect] = []; var current: CGRect? }

    private struct Stub: WindowPlacementDriver {
        var app: FrontWindowApplication? = .init(name: "Safari", bundleID: "com.apple.Safari", pid: 42)
        var window: CGRect? = CGRect(x: 300, y: 300, width: 500, height: 352)
        /// What CGSSessionScreenIsLocked says.
        var lockedSession = false
        /// What Accessibility answers when there is no window to show.
        var unseen: AXError = .noValue
        /// What the application answers to the new position and size.
        var answers: (position: AXError, size: AXError) = (.success, .success)
        var attached: [WindowPlacementScreen] = [.init(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), visibleFrame: CGRect(x: 0, y: 80, width: 1440, height: 795))]
        var moves = Moves()
        func frontApplication() -> FrontWindowApplication? { app }
        func screenLocked() -> Bool { lockedSession }
        func focusedWindowFrame(pid: pid_t) throws -> CGRect {
            guard let frame = moves.current ?? window else { throw WindowPlacementRefusal.unseen(unseen) }
            return frame
        }
        /// Takes each half the application accepts, as Accessibility does.
        func setFocusedWindowFrame(pid: pid_t, to frame: CGRect) throws {
            moves.frames.append(frame)
            var current = try focusedWindowFrame(pid: pid)
            if answers.position == .success { current.origin = frame.origin }
            if answers.size == .success { current.size = frame.size }
            moves.current = current
            guard answers.position == .success, answers.size == .success else {
                throw WindowPlacementRefusal.refused(position: answers.position, size: answers.size)
            }
        }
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
        XCTAssertEqual(result.logs, "Moved Safari's window to the left half of its screen.", "the Ring's confirmation for a tool with no outputs")
        XCTAssertEqual(result.receipt["region"], .string("leftHalf"))
        XCTAssertEqual(result.receipt["width"], .number(720))
        XCTAssertEqual(try GizmoNativeExecutors.placeWindow(context(manifest(output: false), region: "full"), driver: stub).outputs, [:], "an undeclared output is not written")
    }

    func testAWrongRegionNoWindowAndNoFrontAppAreNamedWithTheFix() {
        XCTAssertThrowsError(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "sideways"), driver: Stub())) { error in
            XCTAssertEqual(error.localizedDescription, "region \"sideways\" is not a place: the regions are leftHalf, rightHalf, topHalf, bottomHalf, topLeft, topRight, bottomLeft, bottomRight, full, center.")
        }
        XCTAssertThrowsError(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "leftHalf"), driver: Stub(window: nil))) { error in
            XCTAssertEqual(error.localizedDescription, "Safari has no window Accessibility can see (kAXErrorNoValue, -25212), so nothing was moved. Bring a window to the front, unlock the screen if it is locked, and run it again.")
        }
        XCTAssertThrowsError(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "leftHalf"), driver: Stub(window: nil, unseen: .cannotComplete))) { error in
            XCTAssertEqual(error.localizedDescription, "Safari has no window Accessibility can see (kAXErrorCannotComplete, -25204), so nothing was moved. Bring a window to the front, unlock the screen if it is locked, and run it again.")
        }
        XCTAssertThrowsError(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "leftHalf"), driver: Stub(app: nil))) { error in
            XCTAssertEqual(error.localizedDescription, "No application is in front, so there is no window to place. Bring the window to the front and run it again.")
        }
    }

    /// tester1 round 13 N4: with the screen locked, "The front application
    /// did not let its window be moved (Accessibility answered 0 and
    /// -25200)" named neither Finder, nor what the numbers meant, nor
    /// whether the window half-moved, nor what to do.
    func testARefusedMoveNamesTheApplicationEachAnswerWhatItLeftAndTheFix() {
        let fix = "A window in full screen, a window of fixed size and a locked screen all refuse: bring a window that can be moved and resized to the front, unlock the screen if it is locked, and run it again."
        XCTAssertThrowsError(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "leftHalf"), driver: Stub(answers: (.success, .failure)))) { error in
            XCTAssertEqual(error.localizedDescription, "Safari took the position but refused the size (kAXErrorFailure, -25200), so its window moved but kept its size. " + fix)
        }
        XCTAssertThrowsError(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "leftHalf"), driver: Stub(answers: (.failure, .cannotComplete)))) { error in
            XCTAssertEqual(error.localizedDescription, "Safari refused the position (kAXErrorFailure, -25200) and the size (kAXErrorCannotComplete, -25204), so its window did not move. " + fix)
        }
        XCTAssertThrowsError(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "leftHalf"), driver: Stub(answers: (.illegalArgument, .success)))) { error in
            XCTAssertEqual(error.localizedDescription, "Safari took the size but refused the position (kAXErrorIllegalArgument, -25201), so its window was resized but stayed where it was. " + fix)
        }
        // Accessibility off is one message wherever the API said so, and it is the fix that matters.
        let off = "Safari's window was not moved: Accessibility is off for Gizmate, so no window can be moved. Turn it on in System Settings › Privacy & Security › Accessibility."
        XCTAssertThrowsError(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "leftHalf"), driver: Stub(answers: (.apiDisabled, .apiDisabled)))) { error in
            XCTAssertEqual(error.localizedDescription, off)
        }
        XCTAssertThrowsError(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "leftHalf"), driver: Stub(window: nil, unseen: .apiDisabled))) { error in
            XCTAssertEqual(error.localizedDescription, off)
        }
        // The frame after the refusal decides the outcome, whatever the answers said.
        let before = CGRect(x: 300, y: 300, width: 500, height: 352)
        let target = CGRect(x: 0, y: 25, width: 720, height: 795)
        XCTAssertTrue(WindowPlacement.failure(.refused(position: .success, size: .failure), app: "Finder", before: before, after: CGRect(x: 0, y: 25, width: 640, height: 352), target: target)
            .contains("so its window changed, but not to the region asked for."))
        XCTAssertTrue(WindowPlacement.failure(.refused(position: .success, size: .failure), app: "Finder", before: before, after: nil, target: target)
            .contains("and where its window is now could not be read."))
        XCTAssertEqual(AXError.failure.spelled, "kAXErrorFailure, -25200")
        XCTAssertEqual(AXError.apiDisabled.spelled, "kAXErrorAPIDisabled, -25211")
        XCTAssertEqual(AXError.noValue.spelled, "kAXErrorNoValue, -25212")
    }

    /// tester1 round 14 N4: on a locked screen the front application is
    /// loginwindow, and window.place took its position. The session's
    /// dictionary and the front application both say locked, and either
    /// refuses before anything is read or moved.
    func testALockedScreenRefusesBeforeAnythingMoves() {
        XCTAssertTrue(ScreenLock.sessionIsLocked(["CGSSessionScreenIsLocked": true]), "a CFBoolean, as CGSessionCopyCurrentDictionary gives it")
        XCTAssertTrue(ScreenLock.sessionIsLocked(["CGSSessionScreenIsLocked": 1]), "or a number")
        XCTAssertFalse(ScreenLock.sessionIsLocked(["kCGSessionOnConsoleKey": true]), "absent while unlocked")
        XCTAssertFalse(ScreenLock.sessionIsLocked(nil))
        XCTAssertTrue(ScreenLock.frontIsLockScreen(.init(name: "loginwindow", bundleID: "com.apple.loginwindow", pid: 1)))
        XCTAssertTrue(ScreenLock.frontIsLockScreen(.init(name: "ScreenSaverEngine", bundleID: "com.apple.ScreenSaver.Engine", pid: 2)))
        XCTAssertTrue(ScreenLock.frontIsLockScreen(.init(name: "loginwindow", bundleID: nil, pid: 1)), "by name when the bundle is unknown")
        XCTAssertFalse(ScreenLock.frontIsLockScreen(.init(name: "Safari", bundleID: "com.apple.Safari", pid: 42)))
        XCTAssertFalse(ScreenLock.frontIsLockScreen(nil))

        let refusal = "The screen is locked; nothing to place. Unlock it and run it again."
        let locked = Stub(lockedSession: true)
        XCTAssertThrowsError(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "leftHalf"), driver: locked)) { error in
            XCTAssertEqual(error.localizedDescription, refusal)
        }
        XCTAssertEqual(locked.moves.frames, [], "nothing was moved")
        let loginwindow = Stub(app: .init(name: "loginwindow", bundleID: "com.apple.loginwindow", pid: 1))
        XCTAssertThrowsError(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "leftHalf"), driver: loginwindow)) { error in
            XCTAssertEqual(error.localizedDescription, refusal)
        }
        XCTAssertEqual(loginwindow.moves.frames, [])
        XCTAssertThrowsError(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "leftHalf"), driver: Stub(app: .init(name: "ScreenSaverEngine", bundleID: "com.apple.ScreenSaver.Engine", pid: 2)))) { error in
            XCTAssertEqual(error.localizedDescription, refusal)
        }
        XCTAssertNoThrow(try GizmoNativeExecutors.placeWindow(context(manifest(), region: "leftHalf"), driver: Stub()), "unlocked, Safari in front")
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("While the screen is locked both refuse and say so: the front application is then loginwindow, and nothing the person cannot see is moved or switched."))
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
        // tester1 round 13 N4: a preview of either acts on the person's Mac, and the guide did not say so.
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("Neither has a dry run: a preview of window.place moves the person's front window (an agent's own terminal, when that is in front) and a preview of system.appearance switches the whole Mac's appearance, so an agent previews them on purpose"))
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("A preview delivers for real: it copies, speaks and saves the note, a delivery.reveal operation opens Finder on the person's screen, a system.open operation opens its page or file there, and window.place and system.appearance act on the person's window and Mac"))
    }
}
