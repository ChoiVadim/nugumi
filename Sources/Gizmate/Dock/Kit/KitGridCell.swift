import SwiftUI

/// A cell in a grid of things with a preview: the preview above, the name
/// under it, centred. The numbers are `SurfaceCard`'s grid cell (DESIGN.md
/// §13): a 10pt radius and an 8pt inset, tighter than a card's, because a
/// square cell spends its budget on the preview; the name always reserves
/// two lines so every cell in a row is the same height whatever it wraps to.
struct KitGridCell<Content: View>: View {
    @Environment(\.usesEdgeSurfaceStyle) private var edgeStyle
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 8) {
            content()
            VStack(spacing: 4) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(FlowTheme.ink)
                    .lineLimit(2, reservesSpace: true)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(FlowTheme.inkTertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(edgeStyle ? EdgeSurfaceStyle.inset : FlowTheme.subtleFill))
    }
}
