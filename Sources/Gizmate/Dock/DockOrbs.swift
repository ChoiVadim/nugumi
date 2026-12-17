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
    static func column(items: [DockItem], selection: DockPick, onSpring: ((String) -> Void)? = nil,
                       onFiles: ((String, [URL]) -> Void)? = nil, onMove: @escaping ([String]) -> Void = { _ in },
                       onPick: @escaping (String) -> Void) -> FramedLayoutView {
        let column = FramedLayoutView()
        let reorder = OrbReorder(column: column, ids: items.map(\.id), onMove: onMove)
        let size = DockGeometry.orbSize
        let length = DockGeometry.orbColumnLength(count: items.count)
        for (index, item) in items.enumerated() {
            let disc = GlassHostView(frame: NSRect(x: 0, y: 0, width: size, height: size),
                                     cornerRadius: size / 2, tintColor: nil, style: .regular,
                                     liquidGlass: true, materialAppearance: NSAppearance(named: .darkAqua))
            let button = DropHostingView(rootView: OrbButton(item: item, selection: selection, reorder: reorder) { onPick(item.id) })
            button.target = { _ in item.id }
            button.glows = true
            button.grows = disc
            button.onSpring = onSpring
            button.onFiles = onFiles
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
        for (index, disc) in topFirst(column).enumerated() {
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

    /// The discs as they stand, top first: a reorder moves them without moving them in `subviews`.
    private static func topFirst(_ column: NSView) -> [NSView] {
        column.subviews.sorted { $0.frame.minY > $1.frame.minY }
    }

    /// Back into the bezel, the reverse of `flyOut`: last out first in,
    /// accelerating away. Held at the end, since the window is ordered out
    /// after. Returns how long the whole column takes.
    @discardableResult
    static func flyBack(_ column: NSView, to edge: DockEdge) -> TimeInterval {
        let travel = DockGeometry.floatInset + DockGeometry.orbSize + 24
        let start = CACurrentMediaTime()
        let stagger = 0.035, duration = 0.2
        let discs = Array(topFirst(column).reversed())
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

/// Buttons that files can be brought to: held over one for a moment, that tool
/// opens (springs, as a Finder folder does); dropped on it, the files go to the
/// tool as a drop on its page. How a file from one tool on an edge reaches
/// another: Files to Cloud without leaving the edge. `target` names the tool
/// under a point: a round button is one tool, a tab strip has one per tab.
final class DropHostingView<Content: View>: NSHostingView<Content> {
    var target: (NSPoint) -> String? = { _ in nil }
    var onSpring: ((String) -> Void)?
    var onFiles: ((String, [URL]) -> Void)?
    private var spring: Timer?
    private var hovered: String?
    /// How long a file rests on a button before the tool opens: Finder's spring-loading feel.
    static var springDelay: TimeInterval { 0.5 }

    required init(rootView: Content) {
        super.init(rootView: rootView)
        safeAreaRegions = []
        wantsLayer = true
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private func files(_ info: any NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }

    /// A round button glows while a file is over it; a strip says it by opening the tab.
    var glows = false
    /// The glass disc that swells a little under a file and blinks when it springs. Moved by its own
    /// layer's transform, never its frame (DESIGN.md §9).
    weak var grows: NSView?
    private var lit = false

    private func highlight(_ on: Bool) {
        guard glows, on != lit else { return }
        lit = on
        guard let layer else { return }
        layer.cornerRadius = bounds.height / 2
        // Micro timing (§6): in quickly, out a touch slower, both easing out.
        let glow = CABasicAnimation(keyPath: "backgroundColor")
        glow.fromValue = layer.presentation()?.backgroundColor ?? layer.backgroundColor
        glow.toValue = on ? NSColor.white.withAlphaComponent(0.28).cgColor : NSColor.clear.cgColor
        glow.duration = on ? 0.12 : 0.15
        glow.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.backgroundColor = glow.toValue as! CGColor
        layer.add(glow, forKey: "glow")
        scale(on ? 1.08 : 1, spring: true)
    }

    /// The disc's scale about its centre; an NSView's layer turns about its corner.
    private func scale(_ factor: CGFloat, spring: Bool) {
        guard let disc = grows?.layer else { return }
        let centre = CGPoint(x: disc.bounds.midX, y: disc.bounds.midY)
        var target = CATransform3DMakeTranslation(centre.x, centre.y, 0)
        target = CATransform3DScale(target, factor, factor, 1)
        target = CATransform3DTranslate(target, -centre.x, -centre.y, 0)
        let move = CASpringAnimation(keyPath: "transform")
        move.fromValue = NSValue(caTransform3D: disc.presentation()?.transform ?? disc.transform)
        move.toValue = NSValue(caTransform3D: target)
        move.stiffness = spring ? 320 : 500
        move.damping = spring ? 22 : 26
        move.duration = move.settlingDuration
        disc.transform = target
        disc.add(move, forKey: "swell")
    }

    /// The button blinks as its tool opens, as a Finder folder does when it springs.
    private func blink() {
        guard let disc = grows?.layer else { return }
        let centre = CGPoint(x: disc.bounds.midX, y: disc.bounds.midY)
        func at(_ f: CGFloat) -> NSValue {
            var t = CATransform3DMakeTranslation(centre.x, centre.y, 0)
            t = CATransform3DScale(t, f, f, 1)
            return NSValue(caTransform3D: CATransform3DTranslate(t, -centre.x, -centre.y, 0))
        }
        let pulse = CAKeyframeAnimation(keyPath: "transform")
        pulse.values = [at(1.08), at(1.16), at(1.0)]
        pulse.keyTimes = [0, 0.4, 1]
        pulse.duration = 0.28
        pulse.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeInEaseOut)]
        disc.add(pulse, forKey: "blink")
    }

    private func track(_ info: any NSDraggingInfo) -> NSDragOperation {
        guard onSpring != nil || onFiles != nil, !files(info).isEmpty,
              let id = target(convert(info.draggingLocation, from: nil)) else { leave(); return [] }
        if id != hovered {
            hovered = id
            highlight(true)
            spring?.invalidate()
            spring = Timer.scheduledTimer(withTimeInterval: Self.springDelay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let id = self.hovered else { return }
                    self.blink()
                    self.onSpring?(id)
                }
            }
        }
        return onFiles != nil ? .copy : .generic
    }

    private func leave() {
        spring?.invalidate()
        hovered = nil
        highlight(false)
    }

    override func draggingEntered(_ info: any NSDraggingInfo) -> NSDragOperation { track(info) }
    override func draggingUpdated(_ info: any NSDraggingInfo) -> NSDragOperation { track(info) }
    override func draggingExited(_ info: (any NSDraggingInfo)?) { leave() }
    override func draggingEnded(_ info: any NSDraggingInfo) { leave() }

    override func performDragOperation(_ info: any NSDraggingInfo) -> Bool {
        let id = target(convert(info.draggingLocation, from: nil))
        leave()
        let urls = files(info)
        guard let id, let onFiles, !urls.isEmpty else { return false }
        onFiles(id, urls)
        return true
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

    /// The views placed, in the order placed.
    var placed: [NSView] { rects.map(\.0) }

    /// The same rects handed to `views` in order: a column reordered in place.
    func reassign(_ views: [NSView]) {
        rects = zip(views, rects.map(\.1)).map { ($0, $1) }
        rects.forEach { $0.0.frame = $0.1 }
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
    @ObservedObject var selection: DockPick
    let reorder: OrbReorder
    let onPick: () -> Void
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isActive = selection.id == item.id
        Button { if !reorder.swallowsClick { onPick() } } label: {
            Image(nsImage: item.icon.image(pointSize: 15))
                .resizable()
                .renderingMode(item.icon.isTemplate ? .template : .original)
                .scaledToFit()
                .frame(width: 17, height: 17)
                .foregroundStyle(isActive || hovering ? FlowTheme.ink : FlowTheme.inkSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // A quiet fill, as the top's switcher has (DESIGN.md §12), fills the picked disc in place and
                // empties the old one: each disc is its own glass with desktop between, so nothing travels.
                .background {
                    Circle().fill(DockPick.fill)
                        .scaleEffect(isActive || reduceMotion ? 1 : 0.86)
                        .opacity(isActive ? 1 : 0)
                }
                .background(Circle().fill(hovering && !isActive ? DockPick.hover : .clear))
                .contentShape(Circle())
                .animation(.timingCurve(0.22, 0.9, 0.3, 1, duration: 0.18), value: isActive)
        }
        .plainButton()
        .onHover { hovering = $0 }
        // The window's space: the disc moves by its layer, its view stays where it was placed.
        .simultaneousGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { reorder.drag(item.id, down: $0.translation.height) }
            .onEnded { _ in reorder.drop() })
        .help(item.title)
    }
}

/// The orbs dragged into a new order (`DockReorder`). Each disc is its own glass, so it moves by its
/// layer's transform, never its frame (DESIGN.md §9); the drop hands the discs their new slots'
/// frames and clears the transforms in the same frame, so nothing jumps.
@MainActor
final class OrbReorder {
    private weak var column: FramedLayoutView?
    private var ids: [String]
    private let onMove: ([String]) -> Void
    private let pitch = DockGeometry.orbSize + DockGeometry.orbSpacing
    private var from: Int?
    private var to = 0
    private var travel: CGFloat = 0
    private var endedAt = Date.distantPast

    init(column: FramedLayoutView, ids: [String], onMove: @escaping ([String]) -> Void) {
        self.column = column
        self.ids = ids
        self.onMove = onMove
    }

    var swallowsClick: Bool { from != nil || -endedAt.timeIntervalSinceNow < DockReorder.clickAfterDrop }

    /// `down` in SwiftUI's sense; AppKit's y grows upward.
    func drag(_ id: String, down: CGFloat) {
        guard ids.count > 1, let discs = column?.placed else { return }
        if from == nil {
            guard let start = ids.firstIndex(of: id) else { return }
            (from, to) = (start, start)
        }
        guard let from else { return }
        travel = DockReorder.clamp(down, from: from, count: ids.count, pitch: pitch)
        slide(discs[from], to: -travel, animated: false)
        let next = DockReorder.target(from: from, travel: travel, pitch: pitch, count: ids.count)
        guard next != to else { return }
        to = next
        for (index, disc) in discs.enumerated() where index != from {
            slide(disc, to: -DockReorder.shift(index, from: from, to: next) * pitch, animated: true)
        }
    }

    func drop() {
        guard let from, let column else { return }
        self.from = nil
        endedAt = Date()
        let discs = column.placed
        guard to != from else { return slide(discs[from], to: 0, animated: true) }
        // Every disc but the carried one already stands on its new slot.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        discs.forEach { $0.layer?.removeAnimation(forKey: "reorder"); $0.layer?.transform = CATransform3DIdentity }
        column.reassign(DockReorder.moved(discs, from: from, to: to))
        CATransaction.commit()
        // The carried one settles from where it was let go, measured from its new slot.
        slide(discs[from], to: 0, animated: true, from: CGFloat(to - from) * pitch - travel)
        ids = DockReorder.moved(ids, from: from, to: to)
        onMove(ids)
    }

    /// `from` when the disc's frame just changed, so what is on screen is no longer the place to start.
    private func slide(_ disc: NSView, to y: CGFloat, animated: Bool, from start: CGFloat? = nil) {
        guard let layer = disc.layer else { return }
        let target = CATransform3DMakeTranslation(0, y, 0)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if animated {
            let move = CASpringAnimation(keyPath: "transform")
            move.fromValue = NSValue(caTransform3D: start.map { CATransform3DMakeTranslation(0, $0, 0) }
                ?? layer.presentation()?.transform ?? layer.transform)
            move.toValue = NSValue(caTransform3D: target)
            move.stiffness = 320
            move.damping = 28
            move.duration = move.settlingDuration
            layer.add(move, forKey: "reorder")
        } else {
            layer.removeAnimation(forKey: "reorder")
        }
        layer.transform = target
        CATransaction.commit()
    }
}
