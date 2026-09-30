import AppKit

/// The black bezel blends into the same native glass as the main surface.
/// This view never intercepts the resident's controls or text selection.
final class EdgeGlassShadeView: NSView {
    private let gradient = CAGradientLayer()

    init(edge: DockEdge) {
        super.init(frame: .zero)
        wantsLayer = true
        // The transparent end reveals the same regular glass as the surface.
        // Leave a small unshaded band so the inner edge reaches that material.
        gradient.colors = [NSColor.black.cgColor, NSColor.black.cgColor,
                           NSColor.black.withAlphaComponent(0).cgColor,
                           NSColor.black.withAlphaComponent(0).cgColor]
        gradient.locations = [0, 0.12, 0.85, 1]
        switch edge {
        case .right:
            gradient.startPoint = CGPoint(x: 1, y: 0.5)
            gradient.endPoint = CGPoint(x: 0, y: 0.5)
        case .left:
            gradient.startPoint = CGPoint(x: 0, y: 0.5)
            gradient.endPoint = CGPoint(x: 1, y: 0.5)
        case .top:
            gradient.startPoint = CGPoint(x: 0.5, y: 1)
            gradient.endPoint = CGPoint(x: 0.5, y: 0)
        }
        layer?.addSublayer(gradient)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        gradient.frame = bounds
        CATransaction.commit()
    }
}
