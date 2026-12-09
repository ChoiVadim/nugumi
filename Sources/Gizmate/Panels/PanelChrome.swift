import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreServices
import CoreText
import CryptoKit
import Darwin
import Foundation
import ServiceManagement
import Sparkle
import SwiftUI
import UserNotifications
import Vision

extension NSWindow.Level {
    /// Where Gizmate's own answer UI sits: the floating button, the ring it
    /// opens, and the panel an action lands in.
    ///
    /// `.floating` is not high enough any more. An edge dock is `.statusBar`
    /// so a top dock can grow out of the notch, which means a ring armed from
    /// a note on an edge opened *behind* the note it was about. One point over
    /// the docks puts it back in front, and clears the menu bar (`.mainMenu`,
    /// which `.statusBar` already outranks) on the way — a ring raised near the
    /// top of the screen used to lose its upper slots to it.
    static let gizmateOverlay = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
}

extension NSScreen {
    static func visibleFrame(containing point: NSPoint) -> NSRect {
        NSScreen.screens.first(where: { $0.frame.contains(point) })?.visibleFrame
            ?? NSScreen.main?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1400, height: 900)
    }
}

extension NSVisualEffectView {
    /// Rounds the glass for the window server as well as for the layer.
    ///
    /// `layer.cornerRadius` rounds what the view draws, but a behind-window
    /// material still tells the window server its whole rectangle is there, so
    /// a window with a system shadow got a square shadow around rounded glass:
    /// over a light page every rounded window showed white square corners.
    /// `maskImage` is the shape the window server reads, for the blur and the
    /// shadow. `continuous` is the layer's squircle curve, which the mask
    /// follows to within a point; never for a circle, which it would pinch.
    func roundCorners(_ radius: CGFloat, continuous: Bool = false) {
        wantsLayer = true
        layer?.cornerRadius = radius
        layer?.cornerCurve = continuous ? .continuous : .circular
        layer?.masksToBounds = true
        guard radius > 0 else { maskImage = nil; return }
        let side = 2 * radius + 1
        let image = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        maskImage = image
        window?.invalidateShadow()
    }
}

enum GlassHostStyle {
    case regular
    case clear
}

/// NSVisualEffectView that re-clamps its corner radius on every resize tick.
/// AppKit's `animator().frame` machinery animates subview sizes with its own
/// timer, so a radius set once (or at pin time) goes stale mid-animation and a
/// radius above half the side pinches the mask into a squircle — the floating
/// button rendered non-circular below full size.
final class ClampedCornerEffectView: NSVisualEffectView {
    var desiredCornerRadius: CGFloat = 0

    /// Replaces the plain corner radius with an arbitrary shape, re-derived on
    /// every resize like the radius is. `cornerRadius` can only round corners
    /// outward; a concave corner is a curve that lives outside the rectangle,
    /// so shapes like the edge docks' bezel flare need a mask instead.
    var cornerPath: ((CGRect) -> CGPath)? {
        didSet { applyShape(size: bounds.size) }
    }

    private let shapeMask = CAShapeLayer()

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        applyShape(size: newSize)
    }

    private func applyShape(size: NSSize) {
        guard let cornerPath else {
            layer?.mask = nil
            roundCorners(min(desiredCornerRadius, min(size.width, size.height) / 2))
            return
        }
        layer?.cornerRadius = 0
        maskImage = nil
        shapeMask.path = cornerPath(CGRect(origin: .zero, size: size))
        layer?.mask = shapeMask
    }
}

final class GlassHostView: NSView {
    let contentView = NSView()
    private let material = ClampedCornerEffectView()
    private var liquidMaterial: NSView?
    private var transparentBacking = false
    /// The shape a liquid glass view is cut to when it is not a rounded rect:
    /// `NSGlassEffectView` only rounds outward, like `CALayer.cornerRadius`.
    private var liquidShape: ((CGRect) -> CGPath)?
    private let liquidMask = CAShapeLayer()

    /// `cornerPath` replaces the plain radius with a shape — the edge docks use
    /// it for the concave flare where the panel meets the bezel. nil keeps the
    /// uniform rounded rectangle every other caller expects.
    init(
        frame: NSRect,
        cornerRadius: CGFloat,
        tintColor: NSColor?,
        style: GlassHostStyle,
        cornerPath: ((CGRect) -> CGPath)? = nil,
        liquidGlass: Bool = false,
        transparent: Bool = false,
        materialAppearance: NSAppearance? = nil,
        solidColor: NSColor? = nil
    ) {
        super.init(frame: frame)
        wantsLayer = true
        contentView.frame = bounds
        contentView.autoresizingMask = [.width, .height]

        if transparent {
            transparentBacking = true
            addSubview(contentView)
            return
        }
        // No material at all: one flat fill in the same shape (the docks' Black look).
        if let solidColor {
            transparentBacking = true
            layer?.backgroundColor = solidColor.cgColor
            layer?.cornerRadius = cornerPath == nil ? cornerRadius : 0
            layer?.cornerCurve = .continuous
            layer?.masksToBounds = cornerPath == nil
            if let cornerPath {
                liquidShape = cornerPath
                liquidMask.path = cornerPath(bounds)
                layer?.mask = liquidMask
            }
            addSubview(contentView)
            return
        }
        // Match the ring's runtime lookup so older SDKs can still compile.
        if liquidGlass,
           let type = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = type.init(frame: bounds)
            if glass.responds(to: NSSelectorFromString("setContentView:")),
               glass.responds(to: NSSelectorFromString("setCornerRadius:")) {
                glass.appearance = materialAppearance
                glass.setValue(cornerPath == nil ? cornerRadius : 0, forKey: "cornerRadius")
                // Apple's regular material keeps content readable over bright backgrounds.
                if glass.responds(to: NSSelectorFromString("setStyle:")) {
                    glass.setValue(0, forKey: "style")
                }
                glass.setValue(contentView, forKey: "contentView")
                // Apple's own glass, untouched: it draws its own rim.
                glass.frame = bounds
                addSubview(glass)
                liquidMaterial = glass
                if let cornerPath {
                    liquidShape = cornerPath
                    liquidMask.path = cornerPath(bounds)
                    layer?.mask = liquidMask
                }
                return
            }
        }

        // Keep this compatible with the current public macOS SDK used by CI/release builds.
        // Referencing NSGlassEffectView directly breaks compilation on Xcode versions whose
        // SDK does not yet define that symbol, even inside an #available(macOS 26.0, *) block.
        material.desiredCornerRadius = cornerRadius
        material.frame = bounds
        material.autoresizingMask = [.width, .height]
        material.appearance = materialAppearance
        material.material = .hudWindow
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        material.layer?.cornerRadius = cornerRadius
        material.layer?.masksToBounds = true
        // After the radius, so the setter's `applyShape` wins over it.
        material.cornerPath = cornerPath
        addSubview(material)
        material.addSubview(contentView)
    }

    required init?(coder: NSCoder) {
        nil
    }

    // Absolute layout instead of mask-based autoresizing: interrupting an
    // in-flight `animator().frame` animation drops autoresizing deltas, so
    // full-bleed subviews drift smaller with every interrupted hover cycle
    // (the floating button's glass visibly shrank). Pinning to bounds on every
    // resize is self-healing — any later resize restores exact geometry.
    override func resizeSubviews(withOldSize oldSize: NSSize) {
        if let liquidShape {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            liquidMask.path = liquidShape(bounds)
            CATransaction.commit()
        }
        if let liquidMaterial {
            liquidMaterial.frame = bounds
            contentView.frame = liquidMaterial.bounds

        } else if transparentBacking {
            contentView.frame = bounds
        } else {
            material.frame = bounds
            contentView.frame = material.bounds
        }
    }
}

final class GlassChromeOverlayView: NSView {
    var cornerRadius: CGFloat = 22

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let path = NSBezierPath(roundedRect: rect, xRadius: cornerRadius, yRadius: cornerRadius)
        NSColor(calibratedWhite: 1.0, alpha: 0.16).setStroke()
        path.lineWidth = 1
        path.stroke()

        let innerRect = bounds.insetBy(dx: 1.5, dy: 1.5)
        let innerPath = NSBezierPath(roundedRect: innerRect, xRadius: max(0, cornerRadius - 1), yRadius: max(0, cornerRadius - 1))
        NSColor(calibratedWhite: 1.0, alpha: 0.06).setStroke()
        innerPath.lineWidth = 1
        innerPath.stroke()
    }
}

