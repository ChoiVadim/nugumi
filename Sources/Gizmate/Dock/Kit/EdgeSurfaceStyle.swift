import SwiftUI

private struct EdgeSurfaceStyleKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var usesEdgeSurfaceStyle: Bool {
        get { self[EdgeSurfaceStyleKey.self] }
        set { self[EdgeSurfaceStyleKey.self] = newValue }
    }
}

/// Content gets denser inward: clear native glass, dark cards, darker fields.
enum EdgeSurfaceStyle {
    static let card = Color.black.opacity(0.10)
    static let inset = Color.black.opacity(0.16)
    static let field = Color.black.opacity(0.22)
}
