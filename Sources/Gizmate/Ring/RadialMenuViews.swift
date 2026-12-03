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

/// Transparent backdrop behind the ring buttons, and the only view in the
/// panel that takes a click. Selection is angular — what a click does is
/// decided by the direction the cursor points from the ring's center, not by
/// which disc happens to sit under it — so the click has to be resolved in one
/// place that knows the whole ring. Cursor movement reaches the controller by
/// monitor instead (this panel is non-activating and never key).
///
/// It also tracks hover over the ring's center: the panel occludes the
/// presenter's own tracking area, so the bar underneath cannot see those
/// hovers itself.
final class RadialMenuBackdropView: NSView {
    /// A left click landed. The controller runs whatever is picked, or
    /// dismisses when the cursor points at nothing.
    var onClick: (() -> Void)?
    var onDismissClick: (() -> Void)?
    var onCenterHoverChange: ((Bool) -> Void)?
    private var centerTrackingArea: NSTrackingArea?

    func trackCenterHover(in rect: NSRect) {
        if let centerTrackingArea {
            removeTrackingArea(centerTrackingArea)
        }
        let area = NSTrackingArea(
            rect: rect,
            options: [.mouseEnteredAndExited, .activeAlways],
            owner: self
        )
        addTrackingArea(area)
        centerTrackingArea = area
    }

    /// Every click in the panel belongs to this view. The buttons and their
    /// callouts sit on top, but a pick is a direction rather than a rectangle,
    /// so letting a subview intercept the click would make the disc's own
    /// 46pt outline matter again.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseEntered(with event: NSEvent) {
        onCenterHoverChange?(true)
    }

    override func mouseExited(with event: NSEvent) {
        onCenterHoverChange?(false)
    }

    // Fire on mouseUp, not mouseDown: a press that starts pointing one way and
    // is released pointing another must run the one the user ended up on.
    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        onClick?()
    }

    // Right-click never runs anything — it only ever meant "put this away".
    override func rightMouseDown(with event: NSEvent) {
        onDismissClick?()
    }
}

/// One circular glass button on the ring: an SF Symbol icon on glass that
/// swells when picked. Deliberately inert — it tracks no mouse and handles no
/// click. Selection is angular and lives in the controller, so a disc that
/// answered the cursor on its own would be a second, disagreeing opinion about
/// what is selected.
final class RadialMenuButtonView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        CursorTrackingView.attach(.pointingHand, to: self)
    }

    /// What swells: a plain view around the glass. The glass itself is never
    /// given a transform of its own, only carried by this one's.
    private let discView = NSView()
    private let iconView = NSImageView()
    /// The fill that inverts the picked disc, under the icon and inside
    /// whichever glass backs the circle. Its own view rather than
    /// `NSGlassEffectView.tintColor` so both backings invert identically and
    /// neither path needs a runtime KVC probe — and because inverting means
    /// covering the material, not tinting it.
    ///
    /// It resolves `labelColor` in `updateLayer`, which AppKit runs under the
    /// view's own appearance and again whenever that changes. Reading the
    /// `CGColor` anywhere else FREEZES a dynamic system colour against
    /// whatever appearance was current at the time, and the app pins
    /// `NSApp.appearance` to darkAqua while this panel pins itself to the
    /// SYSTEM one, so a disc built before it joins the panel froze the dark
    /// palette and painted white-on-white on a light-mode Mac.
    private let fillView = RingDiscFillView()

    /// Liquid Glass backing (NSGlassEffectView) when the OS has it; the class
    /// is resolved by name at runtime because the release SDK predates the
    /// symbol (same constraint as GlassHostView). nil means the frosted
    /// fallback. KVC keys are guarded by
    /// responds checks so a future rename degrades to the fallback glass
    /// instead of throwing.
    private static func makeLiquidGlass(diameter: CGFloat) -> (glass: NSView, content: NSView)? {
        guard let cls = NSClassFromString("NSGlassEffectView") as? NSView.Type else { return nil }
        let glass = cls.init(frame: NSRect(x: 0, y: 0, width: diameter, height: diameter))
        guard glass.responds(to: NSSelectorFromString("setCornerRadius:")),
              glass.responds(to: NSSelectorFromString("setContentView:"))
        else { return nil }
        glass.setValue(NSNumber(value: Double(diameter / 2)), forKey: "cornerRadius")
        let content = NSView(frame: glass.bounds)
        content.autoresizingMask = [.width, .height]
        glass.setValue(content, forKey: "contentView")
        return (glass, content)
    }

    init(image: NSImage) {
        let diameter = RadialMenuLayoutPolicy.buttonDiameter
        super.init(frame: NSRect(x: 0, y: 0, width: diameter, height: diameter))
        wantsLayer = true

        // Content (tint overlay + icon) goes inside whichever glass backs the
        // circle: Liquid Glass on macOS 26+, the frosted effect view before.
        let contentHost: NSView
        discView.frame = bounds
        addSubview(discView)
        if let liquid = Self.makeLiquidGlass(diameter: diameter) {
            liquid.glass.frame = bounds
            discView.addSubview(liquid.glass)
            contentHost = liquid.content
        } else {
            let circleView = NSVisualEffectView()
            circleView.material = .hudWindow
            circleView.state = .active
            circleView.blendingMode = .behindWindow
            circleView.wantsLayer = true
            circleView.layer?.cornerRadius = diameter / 2
            circleView.layer?.masksToBounds = true
            circleView.frame = bounds
            discView.addSubview(circleView)
            contentHost = circleView
        }

        fillView.frame = contentHost.bounds
        fillView.autoresizingMask = [.width, .height]
        fillView.alphaValue = 0
        contentHost.addSubview(fillView)

        iconView.image = image
        iconView.contentTintColor = .labelColor
        iconView.imageAlignment = .alignCenter
        // Natural symbol size, dead-center: proportional-down fitting can
        // nudge the glyph a point off-center when the fitted size rounds.
        iconView.imageScaling = .scaleNone
        iconView.frame = contentHost.bounds
        iconView.autoresizingMask = [.width, .height]
        contentHost.addSubview(iconView)

        applyHighlight(false)
        applyInverted(false)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var wantsUpdateLayer: Bool { true }

    // A smaller cousin of the floating button's halo — enough to lift the
    // discs off the backdrop without a heavy drop shadow.
    override func updateLayer() {
        guard let layer = self.layer else { return }
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.2
        layer.shadowRadius = 4
        layer.shadowOffset = CGSize(width: 0, height: -1)
        layer.shadowPath = CGPath(ellipseIn: bounds, transform: nil)
        layer.masksToBounds = false
    }

    /// Controller-driven highlight: the ring's one angular pick decides which
    /// button is swollen, at every layer.
    func setHighlighted(_ on: Bool) {
        applyHighlight(on)
    }

    /// Colours swapped, which is a STRICTLY narrower state than swollen: the
    /// parent of every open orbit stays swollen as a breadcrumb, so swelling
    /// alone cannot say which of two or three lit discs a click would run.
    /// Exactly one button is inverted at a time, and it is the pick.
    func setInverted(_ on: Bool) {
        applyInverted(on)
    }

    /// No fade. The fill and the glyph have to swap on the same frame or the
    /// glyph spends the crossfade in its new colour against the old ground,
    /// which is the one combination that is unreadable — and a pick that
    /// eases in reads as lag on a menu the cursor is sweeping through.
    ///
    /// Both colours are live `NSColor`s, so the swap is one pair for both
    /// appearances: dark ground and light glyph on a light-mode Mac, the other
    /// way round on a dark one, with nothing here to branch on.
    private func applyInverted(_ on: Bool) {
        fillView.alphaValue = on ? 1 : 0
        iconView.contentTintColor = on ? .textBackgroundColor : .labelColor
    }

    /// A springy size bump of the glass disc, as a transform. The glyph is
    /// scaled back by the same amount, so it stays the size it was drawn at
    /// and only the disc swells. No frame moves: see `RingMotion`.
    private func applyHighlight(_ on: Bool) {
        guard on != swollen else { return }
        swollen = on
        let scale: CGFloat = on ? 1.16 : 1
        discView.layer?.ringAnimate(
            "ringSwell", from: .scale(on ? 1 : 1.16, of: discView.layer), to: .scale(scale, of: discView.layer),
            holds: on, duration: RingMotion.out, timing: RingMotion.spring
        )
        iconView.layer?.ringAnimate(
            "ringSwell", from: .scale(on ? 1 : 1 / 1.16, of: iconView.layer), to: .scale(1 / scale, of: iconView.layer),
            holds: on, duration: RingMotion.out, timing: RingMotion.spring
        )
    }

    private var swollen = false
    private var flight = 0

    /// Flies the button between `parked` (an offset from where it lives, where
    /// its parent or the ring's center is) and its own place, fading as it
    /// goes. Out and visible when `landing`; back and gone otherwise, and
    /// hidden once it has arrived. Either can interrupt the other mid-flight.
    func fly(landing: Bool, parked: CGPoint, animated: Bool = true) {
        flight += 1
        let token = flight
        if landing { isHidden = false }
        alphaValue = landing ? 1 : 0
        guard animated, let layer else {
            layer?.removeAnimation(forKey: "ringFlight")
            if !landing { isHidden = true }
            return
        }
        let away = CATransform3DMakeTranslation(parked.x, parked.y, 0)
        layer.ringAnimate(
            "ringFlight",
            from: landing ? away : CATransform3DIdentity, to: landing ? CATransform3DIdentity : away,
            opacity: (landing ? 0 : 1, landing ? 1 : 0),
            duration: landing ? RingMotion.out : RingMotion.back,
            timing: landing ? RingMotion.spring : RingMotion.easeIn
        ) { [weak self] finished in
            guard let self, finished, !landing, self.flight == token else { return }
            self.isHidden = true
        }
    }
}

/// The solid disc that covers a picked button's glass.
private final class RingDiscFillView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        layer?.backgroundColor = NSColor.labelColor.cgColor
        layer?.cornerRadius = bounds.height / 2
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }
}

/// How the ring moves, in one place.
///
/// Every motion is a Core Animation transform or opacity on a layer whose view
/// stays where it was built. `animator().frame` looks the same and is not:
/// AppKit steps a frame animation on the main thread, once per refresh, and
/// lays out the whole window each step, and a glass view re-renders its shape
/// from every new frame. Sweeping the ring that way kept the window server at
/// half a core. A transform is handed to the render server once and costs the
/// app nothing after that.
enum RingMotion {
    static let out: CFTimeInterval = 0.22
    static let back: CFTimeInterval = 0.15
    /// The same springy overshoot as the bar's hover scale.
    static let spring = CAMediaTimingFunction(controlPoints: 0.34, 1.45, 0.5, 1)
    static let easeIn = CAMediaTimingFunction(name: .easeIn)
    /// `GIZMATE_RING_DEBUG_SLOW=10` stretches every motion, to catch one mid-flight in a screenshot.
    static let slowdown = ProcessInfo.processInfo.environment["GIZMATE_RING_DEBUG_SLOW"].flatMap(Double.init) ?? 1
}

private final class RingAnimationEnd: NSObject, CAAnimationDelegate {
    let done: (Bool) -> Void
    init(_ done: @escaping (Bool) -> Void) { self.done = done }
    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) { done(flag) }
}

extension CATransform3D {
    /// A scale about the middle of `layer`, wherever AppKit put its anchor.
    static func scale(_ scale: CGFloat, of layer: CALayer?) -> CATransform3D {
        guard let layer else { return CATransform3DIdentity }
        let x = layer.bounds.width * (0.5 - layer.anchorPoint.x) * (1 - scale)
        let y = layer.bounds.height * (0.5 - layer.anchorPoint.y) * (1 - scale)
        return CATransform3DMakeAffineTransform(CGAffineTransform(a: scale, b: 0, c: 0, d: scale, tx: x, ty: y))
    }
}

extension CALayer {
    /// One transform (and opacity) animation under `key`, starting from where
    /// the layer is on screen when one is already running, so a new motion
    /// takes over an old one without a jump. The layer's own transform is
    /// never written: AppKit owns it and resets it. A motion that `holds`
    /// stays on the layer at its end value instead.
    func ringAnimate(
        _ key: String,
        from resting: CATransform3D,
        to target: CATransform3D,
        opacity: (from: Float, to: Float)? = nil,
        holds: Bool = false,
        duration: CFTimeInterval,
        timing: CAMediaTimingFunction,
        completion: ((Bool) -> Void)? = nil
    ) {
        let live = animation(forKey: key) != nil ? presentation() : nil
        let move = CABasicAnimation(keyPath: "transform")
        move.fromValue = live?.transform ?? resting
        move.toValue = target
        var parts: [CAAnimation] = [move]
        if let opacity {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = live?.opacity ?? opacity.from
            fade.toValue = opacity.to
            parts.append(fade)
        }
        let group = CAAnimationGroup()
        group.animations = parts
        group.duration = duration * RingMotion.slowdown
        group.timingFunction = timing
        if holds {
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false
        }
        if let completion { group.delegate = RingAnimationEnd(completion) }
        add(group, forKey: key)
    }
}

/// Logi-style callout for a ring button's hover label: solid rounded rect
/// plus a small tail pointing back at the circle. Deliberately fixed white
/// with black text — the old translucent in-panel label was unreadable on
/// busy or dark backgrounds, and a solid callout reads on any of them.
final class RadialMenuLabelBubbleView: NSView {
    private static let tailLength: CGFloat = 6
    /// Corner tails read much larger than side ones — their base already spans
    /// the whole rounded corner — so they poke out less to compensate.
    private static let cornerTailLength: CGFloat = 3
    private static let tailHalfWidth: CGFloat = 5
    private static let hPad: CGFloat = 9
    private static let vPad: CGFloat = 5
    private static let corner: CGFloat = 9
    private static let textAttributes: [NSAttributedString.Key: Any] = {
        let paragraph = NSMutableParagraphStyle()
        // The frame is capped (see `maxTextWidth`), so a label too long for it
        // ends in an ellipsis rather than running out past the panel edge.
        paragraph.lineBreakMode = .byTruncatingTail
        return [
            .font: NSFont.systemFont(ofSize: 11, weight: .semibold),
            .foregroundColor: NSColor.black,
            .paragraphStyle: paragraph,
        ]
    }()
    /// Text room left inside the widest bubble the panel reserves space for.
    private static var maxTextWidth: CGFloat {
        RadialMenuLayoutPolicy.bubbleMaxWidth - hPad * 2 - tailLength
    }

    private let text: String
    /// The bubble edge carrying the tail — the edge that faces the circle.
    private let tailEdge: RadialMenuLabelPlacement

    init(text: String, tailEdge: RadialMenuLabelPlacement) {
        self.text = text
        self.tailEdge = tailEdge

        let textSize = (text as NSString).size(withAttributes: Self.textAttributes)
        var size = NSSize(
            width: min(ceil(textSize.width), Self.maxTextWidth) + Self.hPad * 2,
            height: ceil(textSize.height) + Self.vPad * 2
        )
        switch tailEdge {
        case .left, .right:
            size.width += Self.tailLength
        case .top, .bottom:
            size.height += Self.tailLength
        case .topLeft, .topRight, .bottomLeft, .bottomRight:
            // A corner tail pokes out along both axes.
            size.width += Self.cornerTailLength
            size.height += Self.cornerTailLength
        }
        super.init(frame: NSRect(origin: .zero, size: size))

        wantsLayer = true
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.25
        layer?.shadowRadius = 4
        layer?.shadowOffset = CGSize(width: 0, height: -1)
        layer?.masksToBounds = false
    }

    required init?(coder: NSCoder) {
        nil
    }

    /// A callout never takes the mouse. It is parked invisible over the band
    /// the next orbit fans into, and a hit there would swallow the hover that
    /// grows those buttons — a bubble nobody can see blocking buttons everyone
    /// can.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func draw(_ dirtyRect: NSRect) {
        // The tail is drawn outside the body but inside the frame — the body
        // rect cedes `tailLength` on the tail edge.
        var body = bounds
        switch tailEdge {
        case .left:
            body.origin.x += Self.tailLength
            body.size.width -= Self.tailLength
        case .right:
            body.size.width -= Self.tailLength
        case .bottom:
            body.origin.y += Self.tailLength
            body.size.height -= Self.tailLength
        case .top:
            body.size.height -= Self.tailLength
        case .bottomLeft:
            body.origin.x += Self.cornerTailLength
            body.size.width -= Self.cornerTailLength
            body.origin.y += Self.cornerTailLength
            body.size.height -= Self.cornerTailLength
        case .bottomRight:
            body.size.width -= Self.cornerTailLength
            body.origin.y += Self.cornerTailLength
            body.size.height -= Self.cornerTailLength
        case .topLeft:
            body.origin.x += Self.cornerTailLength
            body.size.width -= Self.cornerTailLength
            body.size.height -= Self.cornerTailLength
        case .topRight:
            body.size.width -= Self.cornerTailLength
            body.size.height -= Self.cornerTailLength
        }

        let path = NSBezierPath(roundedRect: body, xRadius: Self.corner, yRadius: Self.corner)
        let tail = NSBezierPath()
        let length = Self.tailLength
        let half = Self.tailHalfWidth
        // Corner tails: the base chord spans the rounded corner (radius
        // `corner` along each edge), the tip pokes diagonally outward.
        switch tailEdge {
        case .left:
            tail.move(to: NSPoint(x: body.minX, y: body.midY - half))
            tail.line(to: NSPoint(x: body.minX - length, y: body.midY))
            tail.line(to: NSPoint(x: body.minX, y: body.midY + half))
        case .right:
            tail.move(to: NSPoint(x: body.maxX, y: body.midY - half))
            tail.line(to: NSPoint(x: body.maxX + length, y: body.midY))
            tail.line(to: NSPoint(x: body.maxX, y: body.midY + half))
        case .bottom:
            tail.move(to: NSPoint(x: body.midX - half, y: body.minY))
            tail.line(to: NSPoint(x: body.midX, y: body.minY - length))
            tail.line(to: NSPoint(x: body.midX + half, y: body.minY))
        case .top:
            tail.move(to: NSPoint(x: body.midX - half, y: body.maxY))
            tail.line(to: NSPoint(x: body.midX, y: body.maxY + length))
            tail.line(to: NSPoint(x: body.midX + half, y: body.maxY))
        case .bottomLeft:
            tail.move(to: NSPoint(x: body.minX, y: body.minY + Self.corner))
            tail.line(to: NSPoint(x: body.minX - Self.cornerTailLength, y: body.minY - Self.cornerTailLength))
            tail.line(to: NSPoint(x: body.minX + Self.corner, y: body.minY))
        case .bottomRight:
            tail.move(to: NSPoint(x: body.maxX - Self.corner, y: body.minY))
            tail.line(to: NSPoint(x: body.maxX + Self.cornerTailLength, y: body.minY - Self.cornerTailLength))
            tail.line(to: NSPoint(x: body.maxX, y: body.minY + Self.corner))
        case .topLeft:
            tail.move(to: NSPoint(x: body.minX, y: body.maxY - Self.corner))
            tail.line(to: NSPoint(x: body.minX - Self.cornerTailLength, y: body.maxY + Self.cornerTailLength))
            tail.line(to: NSPoint(x: body.minX + Self.corner, y: body.maxY))
        case .topRight:
            tail.move(to: NSPoint(x: body.maxX - Self.corner, y: body.maxY))
            tail.line(to: NSPoint(x: body.maxX + Self.cornerTailLength, y: body.maxY + Self.cornerTailLength))
            tail.line(to: NSPoint(x: body.maxX, y: body.maxY - Self.corner))
        }
        tail.close()

        // Fill the two shapes separately: a corner tail overlaps the body's
        // rounded-corner bulge, and appending into one path punches an
        // even-odd hole exactly there (the dark sliver bug).
        NSColor.white.setFill()
        path.fill()
        tail.fill()

        // Drawn into a rect rather than at a point: that is what gives the
        // paragraph style somewhere to truncate against.
        (text as NSString).draw(
            in: NSRect(
                x: body.minX + Self.hPad,
                y: body.minY + Self.vPad,
                width: body.width - Self.hPad * 2,
                height: body.height - Self.vPad * 2
            ),
            withAttributes: Self.textAttributes
        )
    }
}

