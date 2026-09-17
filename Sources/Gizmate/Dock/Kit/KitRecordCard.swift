import SwiftUI

/// A record as the note card (DESIGN.md §21): the note card's chrome, its
/// title at the card's 13.5pt semibold with the record's second line at the
/// trailing end, where a note's tag sits, the record's own views under them
/// and its actions at the bottom trailing corner, shown while the pointer is
/// on the card when every one is an icon, as a note's paperclip and bin are;
/// a labelled button stays. What an app's `list` stacks, 14pt apart with
/// nothing ruled between, so a list of copies or of saved pages reads as
/// Notes does. A list of readings (`SurfaceCard`) keeps its rows.
///
/// With `onTap` the card itself is the button (the list's `click` action):
/// its fill lifts to `raised` under the pointer, as a chip's does (DESIGN.md
/// §9), and a press anywhere but on its own buttons runs it. With `drag` the
/// card can be dragged out of the panel, as a file in a gallery can.
struct KitRecordCard<Content: View, Actions: View>: View {
    let title: String
    var subtitle: String? = nil
    var hasActions = true
    var revealsActionsOnHover = true
    var onTap: (() -> Void)? = nil
    var drag: (() -> NSItemProvider)? = nil
    @ViewBuilder var content: () -> Content
    @ViewBuilder var actions: () -> Actions
    @State private var hovering = false

    var body: some View {
        card
            .contentShape(Rectangle())
            .modifier(KitRecordCardTap(onTap: onTap, hovering: hovering))
            .modifier(KitRecordCardDrag(drag: drag))
            .onHover { hovering = $0 }
    }

    private var card: some View {
        SubCard(padding: 14) {
            VStack(alignment: .leading, spacing: 8) {
                if !title.isEmpty || subtitle != nil {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if !title.isEmpty {
                            Text(title)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(FlowTheme.ink)
                                .lineLimit(3)
                                .textSelection(.enabled)
                        }
                        Spacer(minLength: 0)
                        if let subtitle {
                            Text(subtitle)
                                .font(.system(size: 12))
                                .foregroundStyle(FlowTheme.inkSecondary)
                                .lineLimit(1)
                        }
                    }
                }
                // The bottom inset is the floated actions' height, so the
                // last line never sits under a button when the pointer arrives.
                // On the group, not on `content()` itself: that is a ForEach,
                // and a modifier on a ForEach lands on each child (every
                // child of a clipboard card carried its own 20pt, and a
                // child with nothing to draw carried it too).
                VStack(alignment: .leading, spacing: 8) { content() }
                    .padding(.bottom, hasActions ? 20 : 0)
            }
        }
        // Floated over the corner, as a note's paperclip and bin are, rather
        // than laid out under the body: the card is no taller for them.
        .overlay(alignment: .bottomTrailing) {
            if hasActions {
                HStack(spacing: 4) { actions() }
                    .padding(6)
                    .opacity(revealsActionsOnHover && !hovering ? 0 : 1)
            }
        }
    }
}

/// Only a tappable card lifts under the pointer and takes the tap; the hover
/// fill sits over `SubCard`'s own so the chrome stays one drawing. Outside
/// the card's generic scope, where `Content` would name the card's own.
private struct KitRecordCardTap: ViewModifier {
    let onTap: (() -> Void)?
    let hovering: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if let onTap {
            content
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(hovering ? FlowTheme.subtleFill : .clear).allowsHitTesting(false))
                .onTapGesture(perform: onTap)
                .cursor(.pointingHand)
        } else {
            content
        }
    }
}

private struct KitRecordCardDrag: ViewModifier {
    let drag: (() -> NSItemProvider)?
    @ViewBuilder func body(content: Content) -> some View {
        if let drag { content.onDrag(drag) } else { content }
    }
}
