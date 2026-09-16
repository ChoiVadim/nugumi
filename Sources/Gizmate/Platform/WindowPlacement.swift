import AppKit
import ApplicationServices
import GizmateToolAgentCore

/// `window.place`: move and size the front application's focused window to
/// a named region of the screen it is on, through the Accessibility grant
/// Gizmate already holds.
///
/// tester1 round 12, request 10: "move the front window to the left half"
/// had no native action, so the agent wrote the Accessibility calls itself
/// in pyobjc, re-found the window by title, and got the coordinate space
/// wrong twice. The closed catalog exists so no stranger writes that.
enum WindowRegion: String, CaseIterable, Sendable {
    case leftHalf, rightHalf, topHalf, bottomHalf, topLeft, topRight, bottomLeft, bottomRight, full, center

    static let names = allCases.map(\.rawValue).joined(separator: ", ")

    /// The region's frame inside a screen's visible frame (the screen less
    /// its menu bar and Dock), in that frame's own coordinate space.
    func frame(in visible: CGRect) -> CGRect {
        let half = CGSize(width: visible.width / 2, height: visible.height / 2)
        switch self {
        case .full: return visible
        case .leftHalf: return CGRect(x: visible.minX, y: visible.minY, width: half.width, height: visible.height)
        case .rightHalf: return CGRect(x: visible.midX, y: visible.minY, width: half.width, height: visible.height)
        case .topHalf: return CGRect(x: visible.minX, y: visible.midY, width: visible.width, height: half.height)
        case .bottomHalf: return CGRect(x: visible.minX, y: visible.minY, width: visible.width, height: half.height)
        case .topLeft: return CGRect(x: visible.minX, y: visible.midY, width: half.width, height: half.height)
        case .topRight: return CGRect(x: visible.midX, y: visible.midY, width: half.width, height: half.height)
        case .bottomLeft: return CGRect(x: visible.minX, y: visible.minY, width: half.width, height: half.height)
        case .bottomRight: return CGRect(x: visible.midX, y: visible.minY, width: half.width, height: half.height)
        case .center:
            let size = CGSize(width: visible.width * 0.7, height: visible.height * 0.8)
            return CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
        }
    }

    /// How the confirmation names it.
    var spoken: String {
        switch self {
        case .leftHalf: "the left half"
        case .rightHalf: "the right half"
        case .topHalf: "the top half"
        case .bottomHalf: "the bottom half"
        case .topLeft: "the top left quarter"
        case .topRight: "the top right quarter"
        case .bottomLeft: "the bottom left quarter"
        case .bottomRight: "the bottom right quarter"
        case .full: "the whole screen"
        case .center: "the centre"
        }
    }
}

/// One screen as AppKit reports it: both rects in Cocoa coordinates, whose
/// origin is the bottom left of the primary screen.
struct WindowPlacementScreen: Equatable, Sendable {
    var frame: CGRect
    var visibleFrame: CGRect
}

enum WindowPlacement {
    static let capability = "window.place"

    static let accessibilityOffReason = "Accessibility is off for Gizmate, so no window can be moved. Turn it on in System Settings › Privacy & Security › Accessibility."

    static func unavailableReason(accessibilityTrusted: Bool) -> String? {
        accessibilityTrusted ? nil : accessibilityOffReason
    }

    /// Accessibility reports and takes a window's frame with the origin at
    /// the top left of the primary screen and y growing downward; AppKit's
    /// origin is the primary screen's bottom left with y growing upward.
    /// The primary screen's height is the whole difference.
    static func cocoaRect(fromAccessibility rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.minY - rect.height, width: rect.width, height: rect.height)
    }

    static func accessibilityRect(fromCocoa rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.minY - rect.height, width: rect.width, height: rect.height)
    }

    /// Where the window goes: the region of the screen holding the window's
    /// centre (the first screen when none does), in Accessibility coordinates.
    static func target(region: WindowRegion, window: CGRect, screens: [WindowPlacementScreen]) throws -> CGRect {
        guard let primary = screens.first else { throw GizmoPlatformError.execution("No screen is attached, so there is nowhere to place the window.") }
        let primaryHeight = primary.frame.height
        let cocoa = cocoaRect(fromAccessibility: window, primaryHeight: primaryHeight)
        let centre = CGPoint(x: cocoa.midX, y: cocoa.midY)
        let screen = screens.first { $0.frame.contains(centre) } ?? primary
        return accessibilityRect(fromCocoa: region.frame(in: screen.visibleFrame), primaryHeight: primaryHeight)
    }
}

/// Why the front window was not placed, as the driver saw it: what
/// Accessibility answered, and nothing more. The executor, which knows the
/// application, turns it into the message (tester1 round 13 N4: "the front
/// application did not let its window be moved (0 and -25200)" named
/// neither the app nor what the numbers meant).
enum WindowPlacementRefusal: Error, Equatable, Sendable {
    /// No focused window, or one whose frame Accessibility would not give.
    case unseen(AXError)
    /// The window was found; what the application answered to the new
    /// position and to the new size. At least one is not success.
    case refused(position: AXError, size: AXError)

    /// Accessibility itself is off for Gizmate, whichever call said so.
    var accessibilityOff: Bool {
        switch self {
        case .unseen(let answer): answer == .apiDisabled
        case .refused(let position, let size): position == .apiDisabled || size == .apiDisabled
        }
    }
}

extension AXError {
    /// The constant's name in Apple's headers, with its number.
    var spelled: String {
        let name: String
        switch self {
        case .success: name = "kAXErrorSuccess"
        case .failure: name = "kAXErrorFailure"
        case .illegalArgument: name = "kAXErrorIllegalArgument"
        case .invalidUIElement: name = "kAXErrorInvalidUIElement"
        case .invalidUIElementObserver: name = "kAXErrorInvalidUIElementObserver"
        case .cannotComplete: name = "kAXErrorCannotComplete"
        case .attributeUnsupported: name = "kAXErrorAttributeUnsupported"
        case .actionUnsupported: name = "kAXErrorActionUnsupported"
        case .notificationUnsupported: name = "kAXErrorNotificationUnsupported"
        case .notImplemented: name = "kAXErrorNotImplemented"
        case .notificationAlreadyRegistered: name = "kAXErrorNotificationAlreadyRegistered"
        case .notificationNotRegistered: name = "kAXErrorNotificationNotRegistered"
        case .apiDisabled: name = "kAXErrorAPIDisabled"
        case .noValue: name = "kAXErrorNoValue"
        case .parameterizedAttributeUnsupported: name = "kAXErrorParameterizedAttributeUnsupported"
        case .notEnoughPrecision: name = "kAXErrorNotEnoughPrecision"
        @unknown default: name = "an Accessibility error without a name"
        }
        return "\(name), \(rawValue)"
    }
}

extension WindowPlacement {
    static let refusalFix = "A window in full screen, a window of fixed size and a locked screen all refuse: bring a window that can be moved and resized to the front, unlock the screen if it is locked, and run it again."

    /// What an agent hears when the window was not placed: the application,
    /// what it answered, what that left on the screen, and what to do.
    /// `before` and `after` are the window's frame as read before the move
    /// and after the refusal (nil when it could not be read back).
    static func failure(_ refusal: WindowPlacementRefusal, app: String,
                        before: CGRect? = nil, after: CGRect? = nil, target: CGRect? = nil) -> String {
        if refusal.accessibilityOff { return "\(app)'s window was not moved: \(accessibilityOffReason)" }
        switch refusal {
        case .unseen(let answer):
            return "\(app) has no window Accessibility can see (\(answer.spelled)), so nothing was moved. Bring a window to the front, unlock the screen if it is locked, and run it again."
        case .refused(let position, let size):
            let answered: String
            if position != .success, size != .success {
                answered = "\(app) refused the position (\(position.spelled)) and the size (\(size.spelled))"
            } else if size != .success {
                answered = "\(app) took the position but refused the size (\(size.spelled))"
            } else {
                answered = "\(app) took the size but refused the position (\(position.spelled))"
            }
            let left: String
            if let before, let after {
                if after == before { left = "so its window did not move" }
                else if let target, after.origin == target.origin, after.size == before.size { left = "so its window moved but kept its size" }
                else if let target, after.size == target.size, after.origin == before.origin { left = "so its window was resized but stayed where it was" }
                else { left = "so its window changed, but not to the region asked for" }
            } else {
                left = "and where its window is now could not be read"
            }
            return "\(answered), \(left). \(refusalFix)"
        }
    }
}

/// Where the placement gets and puts the window, so a test needs no window.
protocol WindowPlacementDriver: Sendable {
    func frontApplication() -> FrontWindowApplication?
    /// Whether the login session says the screen is locked.
    func screenLocked() -> Bool
    /// The focused window's frame in Accessibility coordinates; throws
    /// `WindowPlacementRefusal.unseen` with what Accessibility answered when
    /// the application shows no window it can reach.
    func focusedWindowFrame(pid: pid_t) throws -> CGRect
    /// Throws `WindowPlacementRefusal.refused` with the application's answers
    /// when it would not take the frame.
    func setFocusedWindowFrame(pid: pid_t, to frame: CGRect) throws
    func screens() -> [WindowPlacementScreen]
}

/// The Accessibility-backed driver. The front application is taken on the
/// main actor when the driver is made, past Gizmate's own activation.
struct AccessibilityWindowPlacementDriver: WindowPlacementDriver {
    let front: FrontWindowApplication?
    let lockedSession: Bool
    let attachedScreens: [WindowPlacementScreen]

    @MainActor
    init(front: FrontWindowApplication?) {
        self.front = front
        lockedSession = ScreenLock.currentSessionIsLocked()
        attachedScreens = NSScreen.screens.map { .init(frame: $0.frame, visibleFrame: $0.visibleFrame) }
    }

    func frontApplication() -> FrontWindowApplication? { front }
    func screenLocked() -> Bool { lockedSession }
    func screens() -> [WindowPlacementScreen] { attachedScreens }

    private static func focusedWindow(pid: pid_t) throws -> AXUIElement {
        var window: CFTypeRef?
        let answer = AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute as CFString, &window)
        guard answer == .success else { throw WindowPlacementRefusal.unseen(answer) }
        guard let element = window, CFGetTypeID(element) == AXUIElementGetTypeID() else { throw WindowPlacementRefusal.unseen(.noValue) }
        return (element as! AXUIElement)
    }

    func focusedWindowFrame(pid: pid_t) throws -> CGRect {
        let window = try Self.focusedWindow(pid: pid)
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        let position = AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue)
        guard position == .success else { throw WindowPlacementRefusal.unseen(position) }
        let size = AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue)
        guard size == .success else { throw WindowPlacementRefusal.unseen(size) }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard let positionValue, let sizeValue,
              AXValueGetValue(positionValue as! AXValue, .cgPoint, &origin), AXValueGetValue(sizeValue as! AXValue, .cgSize, &extent) else {
            throw WindowPlacementRefusal.unseen(.noValue)
        }
        return CGRect(origin: origin, size: extent)
    }

    /// Position, size, then position again: an application that clamps its
    /// size to the old position would otherwise land short of the edge.
    func setFocusedWindowFrame(pid: pid_t, to frame: CGRect) throws {
        let window = try Self.focusedWindow(pid: pid)
        var origin = frame.origin
        var extent = frame.size
        guard let position = AXValueCreate(.cgPoint, &origin), let size = AXValueCreate(.cgSize, &extent) else { throw GizmoPlatformError.execution("The window's frame could not be encoded.") }
        let moved = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        let sized = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, size)
        _ = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        guard moved == .success, sized == .success else { throw WindowPlacementRefusal.refused(position: moved, size: sized) }
    }
}

extension GizmoNativeExecutors {
    /// `window.place`: the region input names where the front window goes.
    static func placeWindow(_ context: GizmoExecutionContext, driver: any WindowPlacementDriver) throws -> GizmoExecutionResult {
        guard let name = context.inputs["region"]?.stringValue else { throw GizmoPlatformError.missingInput("region") }
        guard let region = WindowRegion(rawValue: name) else {
            throw GizmoPlatformError.execution("region \"\(name)\" is not a place: the regions are \(WindowRegion.names).")
        }
        // A locked screen's front application is loginwindow, and its
        // window took the position (tester1 round 14 N4).
        let front = driver.frontApplication()
        guard !ScreenLock.isLocked(sessionLocked: driver.screenLocked(), front: front) else {
            throw GizmoPlatformError.execution(ScreenLock.placeRefusal)
        }
        guard let app = front else {
            throw GizmoPlatformError.execution("No application is in front, so there is no window to place. Bring the window to the front and run it again.")
        }
        let window: CGRect
        do { window = try driver.focusedWindowFrame(pid: app.pid) }
        catch let refusal as WindowPlacementRefusal { throw GizmoPlatformError.execution(WindowPlacement.failure(refusal, app: app.name)) }
        let target = try WindowPlacement.target(region: region, window: window, screens: driver.screens())
        do { try driver.setFocusedWindowFrame(pid: app.pid, to: target) }
        catch let refusal as WindowPlacementRefusal {
            // Read back where the window is: "took the position, refused
            // the size" alone leaves an agent unable to tell whether it
            // half-moved.
            let after = try? driver.focusedWindowFrame(pid: app.pid)
            throw GizmoPlatformError.execution(WindowPlacement.failure(refusal, app: app.name, before: window, after: after, target: target))
        }
        let text = "Moved \(app.name)'s window to \(region.spoken) of its screen."
        var outputs: [String: GizmoValueV2] = [:]
        if context.operation.output(named: "text") != nil { outputs["text"] = .string(text) }
        return .init(outputs: outputs, logs: text, receipt: ["app": .string(app.name), "region": .string(region.rawValue),
                                                 "x": .number(target.minX), "y": .number(target.minY), "width": .number(target.width), "height": .number(target.height)])
    }
}
