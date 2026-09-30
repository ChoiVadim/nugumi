import SwiftUI

/// A capsule naming one of a row's choices: a tag, a folder, a crumb.
///
/// Bare at rest (DESIGN.md §9, "a background is a state, not a shape"): a
/// row of painted capsules is six pills saying nothing the labels don't. A
/// fill has to earn itself, and there are three ways, in this order: armed
/// to destroy something, selected, pointed at. The rule is a static so a
/// test can pin that order (`EdgeKitTests`); the view only reads it.
///
/// Gestures are the caller's. Notes reads the click count off the event to
/// rename on a double click; the folder hub arms on a double tap and takes
/// drops. A chip that owned a `Button` would fight both.
struct KitChip: View {
    @Environment(\.usesEdgeSurfaceStyle) private var edgeStyle
    var symbol: String? = nil
    let title: String
    var isSelected = false
    var isArmed = false
    /// Capped for a folder named after a page title; a tag is a word.
    var maxTitleWidth: CGFloat? = nil
    /// The hub's ✕ while a chip is armed. Type-erased so the fill and ink
    /// rules stay on one non-generic type.
    var trailing: AnyView? = nil
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 9)) }
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
                .frame(maxWidth: maxTitleWidth, alignment: .leading)
            if let trailing { trailing }
        }
        .foregroundStyle(Self.ink(isSelected: isSelected, isArmed: isArmed))
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(edgeStyle && !isArmed ? Color.clear : Self.fill(isSelected: isSelected, isArmed: isArmed, hovering: hovering)))
        .contentShape(Capsule())
        .onHover { hovering = $0 }
    }

    static func fill(isSelected: Bool, isArmed: Bool, hovering: Bool) -> Color {
        if isArmed { return FlowTheme.danger.opacity(0.18) }
        if isSelected { return FlowTheme.raised }
        return hovering ? FlowTheme.subtleFill : .clear
    }

    static func ink(isSelected: Bool, isArmed: Bool) -> Color {
        if isArmed { return FlowTheme.danger }
        return isSelected ? FlowTheme.ink : FlowTheme.inkSecondary
    }
}

/// The same capsule holding only a `+`: it sits in the row of things it adds
/// to, which is what says what it adds. Bare at rest like every chip.
struct KitAddChip: View {
    @Environment(\.usesEdgeSurfaceStyle) private var edgeStyle
    let accessibilityTitle: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(edgeStyle ? FlowTheme.ink : (hovering ? FlowTheme.inkSecondary : FlowTheme.inkTertiary))
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(Capsule().fill(edgeStyle ? Color.clear : (hovering ? FlowTheme.subtleFill : .clear)))
                .contentShape(Capsule())
        }
        .plainButton()
        .onHover { hovering = $0 }
        .help(accessibilityTitle)
        .accessibilityLabel(accessibilityTitle)
    }
}
