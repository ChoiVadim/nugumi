import SwiftUI

/// The Micro level (DESIGN.md §3): a label over a group, never a heading. A
/// resident has no heading of its own; its name is its tab.
struct KitSectionLabel: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(FlowTheme.inkTertiary)
            .textCase(.uppercase)
            .kerning(0.6)
    }
}

/// What a list says while it holds nothing: one line, centred, in the
/// secondary ink, with an optional second line saying how to fill it.
struct KitEmptyState: View {
    let text: String
    var detail: String? = nil

    var body: some View {
        VStack(spacing: 4) {
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(FlowTheme.inkSecondary)
            if let detail {
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(FlowTheme.inkTertiary)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 24)
    }
}

/// One hairline between things, drawn as a rectangle rather than a
/// `Divider` so its colour is the theme's and not the system's.
struct KitHairline: View {
    var body: some View {
        Rectangle().fill(FlowTheme.hairline).frame(height: 1)
    }
}
