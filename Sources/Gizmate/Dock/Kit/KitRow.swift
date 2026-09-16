import SwiftUI

/// A row across the panel: a glyph beside a block of text, everything
/// left-aligned, with the row's own controls at the trailing end. The same
/// row `SurfaceCard` draws for a list of readings (DESIGN.md §13): the glyph
/// in a fixed 30pt slot so every row's text starts at one x, a 13pt semibold
/// title, a 12pt tertiary subtitle, and whatever the row carries below them.
/// Rows are ruled apart with a `KitHairline` by the list that stacks them.
struct KitRow<Leading: View, Content: View, Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var content: () -> Content
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            leading().frame(width: 30)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(FlowTheme.ink)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(FlowTheme.inkTertiary)
                        .lineLimit(1)
                }
                content()
            }
            Spacer(minLength: 0)
            trailing()
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension KitRow where Leading == EmptyView {
    init(title: String, subtitle: String? = nil,
         @ViewBuilder content: @escaping () -> Content, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.init(title: title, subtitle: subtitle, leading: { EmptyView() }, content: content, trailing: trailing)
    }
}

extension KitRow where Leading == EmptyView, Content == EmptyView {
    init(title: String, subtitle: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.init(title: title, subtitle: subtitle, leading: { EmptyView() }, content: { EmptyView() }, trailing: trailing)
    }
}

extension KitRow where Leading == EmptyView, Content == EmptyView, Trailing == EmptyView {
    init(title: String, subtitle: String? = nil) {
        self.init(title: title, subtitle: subtitle, leading: { EmptyView() }, content: { EmptyView() }, trailing: { EmptyView() })
    }
}
