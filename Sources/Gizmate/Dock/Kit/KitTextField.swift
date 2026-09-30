import SwiftUI

/// One line, or a few, to type into: the tag editor's field, generalised.
/// Sized by its caller, 13pt, a quiet fill, and a hairline that turns to
/// the accent while the caret is in it.
struct KitTextField: View {
    let placeholder: String
    @Binding var text: String
    var axis: Axis = .horizontal
    var lineLimit: ClosedRange<Int> = 1...1
    /// Medium for a name (a tag), regular for prose.
    var weight: Font.Weight = .regular
    var onSubmit: () -> Void = {}
    /// The caller's focus state when it has to set or read it; otherwise
    /// the field keeps its own, for the ring alone.
    var focus: FocusState<Bool>.Binding? = nil
    @FocusState private var ownFocus: Bool

    private var isFocused: Bool { focus?.wrappedValue ?? ownFocus }

    var body: some View {
        TextField(placeholder, text: $text, axis: axis)
            .textFieldStyle(.plain)
            .lineLimit(lineLimit)
            .font(.system(size: 13, weight: weight))
            .modifier(KitFieldChrome(isFocused: isFocused))
            .focused(focus ?? $ownFocus)
            .onSubmit(onSubmit)
    }
}

/// The field's slab on its own, for a control that is a field to look at
/// but not to type in: a file drop zone that names what was chosen.
struct KitFieldChrome: ViewModifier {
    @Environment(\.usesEdgeSurfaceStyle) private var edgeStyle
    var isFocused = false

    func body(content: Content) -> some View {
        content
            .padding(.vertical, 8)
            .padding(.horizontal, 12)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(edgeStyle ? EdgeSurfaceStyle.field : Color.white.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isFocused ? FlowTheme.accent.opacity(0.55) : FlowTheme.hairline, lineWidth: 1)
            )
    }
}
