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

/// Where the placement gets and puts the window, so a test needs no window.
protocol WindowPlacementDriver: Sendable {
    func frontApplication() -> FrontWindowApplication?
    /// The focused window's frame in Accessibility coordinates; nil when the
    /// application shows no window Accessibility can move.
    func focusedWindowFrame(pid: pid_t) -> CGRect?
    func setFocusedWindowFrame(pid: pid_t, to frame: CGRect) throws
    func screens() -> [WindowPlacementScreen]
}

/// The Accessibility-backed driver. The front application is taken on the
/// main actor when the driver is made, past Gizmate's own activation.
struct AccessibilityWindowPlacementDriver: WindowPlacementDriver {
    let front: FrontWindowApplication?
    let attachedScreens: [WindowPlacementScreen]

    @MainActor
    init(front: FrontWindowApplication?) {
        self.front = front
        attachedScreens = NSScreen.screens.map { .init(frame: $0.frame, visibleFrame: $0.visibleFrame) }
    }

    func frontApplication() -> FrontWindowApplication? { front }
    func screens() -> [WindowPlacementScreen] { attachedScreens }

    private static func focusedWindow(pid: pid_t) -> AXUIElement? {
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateApplication(pid), kAXFocusedWindowAttribute as CFString, &window) == .success,
              let element = window, CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        return (element as! AXUIElement)
    }

    func focusedWindowFrame(pid: pid_t) -> CGRect? {
        guard let window = Self.focusedWindow(pid: pid) else { return nil }
        var positionValue: CFTypeRef?
        var sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(window, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let position = positionValue, let size = sizeValue else { return nil }
        var origin = CGPoint.zero
        var extent = CGSize.zero
        guard AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &extent) else { return nil }
        return CGRect(origin: origin, size: extent)
    }

    /// Position, size, then position again: an application that clamps its
    /// size to the old position would otherwise land short of the edge.
    func setFocusedWindowFrame(pid: pid_t, to frame: CGRect) throws {
        guard let window = Self.focusedWindow(pid: pid) else { throw GizmoPlatformError.execution("The front application has no window Accessibility can move.") }
        var origin = frame.origin
        var extent = frame.size
        guard let position = AXValueCreate(.cgPoint, &origin), let size = AXValueCreate(.cgSize, &extent) else { throw GizmoPlatformError.execution("The window's frame could not be encoded.") }
        let moved = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        let sized = AXUIElementSetAttributeValue(window, kAXSizeAttribute as CFString, size)
        _ = AXUIElementSetAttributeValue(window, kAXPositionAttribute as CFString, position)
        guard moved == .success, sized == .success else {
            throw GizmoPlatformError.execution("The front application did not let its window be moved (Accessibility answered \(moved.rawValue) and \(sized.rawValue)).")
        }
    }
}

extension GizmoNativeExecutors {
    /// `window.place`: the region input names where the front window goes.
    static func placeWindow(_ context: GizmoExecutionContext, driver: any WindowPlacementDriver) throws -> GizmoExecutionResult {
        guard let name = context.inputs["region"]?.stringValue else { throw GizmoPlatformError.missingInput("region") }
        guard let region = WindowRegion(rawValue: name) else {
            throw GizmoPlatformError.execution("region \"\(name)\" is not a place: the regions are \(WindowRegion.names).")
        }
        guard let app = driver.frontApplication() else { throw GizmoPlatformError.execution("No application is in front, so there is no window to place.") }
        guard let window = driver.focusedWindowFrame(pid: app.pid) else {
            throw GizmoPlatformError.execution("\(app.name) has no window Accessibility can move: nothing is placed.")
        }
        let target = try WindowPlacement.target(region: region, window: window, screens: driver.screens())
        try driver.setFocusedWindowFrame(pid: app.pid, to: target)
        let text = "Moved \(app.name)'s window to \(region.spoken) of its screen."
        var outputs: [String: GizmoValueV2] = [:]
        if context.operation.output(named: "text") != nil { outputs["text"] = .string(text) }
        return .init(outputs: outputs, receipt: ["app": .string(app.name), "region": .string(region.rawValue),
                                                 "x": .number(target.minX), "y": .number(target.minY), "width": .number(target.width), "height": .number(target.height)])
    }
}
