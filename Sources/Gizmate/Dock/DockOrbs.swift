import AppKit
import SwiftUI

/// The Glass look's side tabs: one round glass button per tool, in a column
/// held off the bezel, which fly out of the edge one after another.
///
/// Each disc is a standalone glass view, not a child of one
/// `NSGlassEffectContainerView`: a container draws from frames and ignores a
/// layer transform, and the fly-out is a transform (DESIGN.md §9).
@MainActor
enum DockOrbs {
    static func column(items: [DockItem], activeID: String?, onPick: @escaping (String) -> Void) -> FramedLayoutView {
        let column = FramedLayoutView()
        let size = DockGeometry.orbSize
        let length = DockGeometry.orbColumnLength(count: items.count)
        for (index, item) in items.enumerated() {
            let disc = GlassHostView(frame: NSRect(x: 0, y: 0, width: size, height: size),
                                     cornerRadius: size / 2, tintColor: nil, style: .regular,
                                     liquidGlass: true, materialAppearance: NSAppearance(named: .darkAqua))
            let button = FirstMouseHostingView(rootView: OrbButton(item: item, isActive: item.id == activeID) { onPick(item.id) })
            button.frame = disc.contentView.bounds
            button.autoresizingMask = [.width, .height]
            disc.contentView.addSubview(button)
            // Top first: AppKit's y grows upward.
            let y = length - CGFloat(index + 1) * size - CGFloat(index) * DockGeometry.orbSpacing
            column.place(disc, at: NSRect(x: 0, y: y, width: size, height: size))
        }
        return column
    }

    /// Out of the bezel in order, top first, each on a spring.
    static func flyOut(_ column: NSView, from edge: DockEdge) {
        let travel = DockGeometry.floatInset + DockGeometry.orbSize + 24
        let start = CACurrentMediaTime()
        for (index, disc) in column.subviews.enumerated() {
            guard let layer = disc.layer else { continue }
            let begin = start + Double(index) * 0.045
            let slide = CASpringAnimation(keyPath: "transform.translation.x")
            slide.fromValue = edge == .left ? -travel : travel
            slide.toValue = 0
            slide.isAdditive = true
            slide.mass = 1
            slide.stiffness = 260
            slide.damping = 22
            slide.duration = slide.settlingDuration
            slide.beginTime = begin
            slide.fillMode = .backwards
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0
            fade.toValue = 1
            fade.duration = 0.16
            fade.beginTime = begin
            fade.fillMode = .backwards
            layer.add(slide, forKey: "flyOut")
            layer.add(fade, forKey: "flyOutFade")
        }
    }

    /// Back into the bezel, the reverse of `flyOut`: last out first in,
    /// accelerating away. Held at the end, since the window is ordered out
    /// after. Returns how long the whole column takes.
    @discardableResult
    static func flyBack(_ column: NSView, to edge: DockEdge) -> TimeInterval {
        let travel = DockGeometry.floatInset + DockGeometry.orbSize + 24
        let start = CACurrentMediaTime()
        let stagger = 0.035, duration = 0.2
        let discs = Array(column.subviews.reversed())
        for (index, disc) in discs.enumerated() {
            guard let layer = disc.layer else { continue }
            let begin = start + Double(index) * stagger
            let slide = CABasicAnimation(keyPath: "transform.translation.x")
            slide.fromValue = 0
            slide.toValue = edge == .left ? -travel : travel
            slide.isAdditive = true
            slide.timingFunction = CAMediaTimingFunction(controlPoints: 0.5, 0, 0.84, 0.4)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
            for animation in [slide, fade] {
                animation.duration = duration
                animation.beginTime = begin
                animation.fillMode = .both
                animation.isRemovedOnCompletion = false
            }
            layer.add(slide, forKey: "flyBack")
            layer.add(fade, forKey: "flyBackFade")
        }
        return Double(max(discs.count - 1, 0)) * stagger + duration
    }
}

/// Lays its subviews out at fixed rects, in its own coordinates. The dock
/// knows every rect already (`DockGeometry`), so nothing here negotiates.
final class FramedLayoutView: NSView {
    private var rects: [(NSView, NSRect)] = []

    func place(_ view: NSView, at rect: NSRect) {
        rects.append((view, rect))
        addSubview(view)
        view.frame = rect
    }

    override func resizeSubviews(withOldSize oldSize: NSSize) {
        rects.forEach { $0.0.frame = $0.1 }
    }

    override func layout() {
        super.layout()
        rects.forEach { $0.0.frame = $0.1 }
    }
}

private struct OrbButton: View {
    let item: DockItem
    let isActive: Bool
    let onPick: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: onPick) {
            Image(nsImage: item.icon.image(pointSize: 15))
                .resizable()
                .renderingMode(item.icon.isTemplate ? .template : .original)
                .scaledToFit()
                .frame(width: 17, height: 17)
                .foregroundStyle(isActive ? Color(white: 0.10) : hovering ? FlowTheme.ink : FlowTheme.inkSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Circle().fill(isActive ? Color.white.opacity(0.95) : hovering ? Color.white.opacity(0.12) : .clear))
                .contentShape(Circle())
        }
        .plainButton()
        .onHover { hovering = $0 }
        .help(item.title)
    }
}
