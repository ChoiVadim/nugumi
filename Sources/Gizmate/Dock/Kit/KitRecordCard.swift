import SwiftUI

/// A record as the note card (DESIGN.md §21): the note card's chrome, its
/// title at the card's 13.5pt semibold with the record's second line at the
/// trailing end, where a note's tag sits, the record's own views under them
/// and its actions at the bottom trailing corner, shown while the pointer is
/// on the card when every one is an icon, as a note's paperclip and bin are;
/// a labelled button stays. What an app's `list` stacks, 14pt apart with
/// nothing ruled between, so a list of copies or of saved pages reads as
/// Notes does. A list of readings (`SurfaceCard`) keeps its rows.
struct KitRecordCard<Content: View, Actions: View>: View {
    let title: String
    var subtitle: String? = nil
    var hasActions = true
    var revealsActionsOnHover = true
    @ViewBuilder var content: () -> Content
    @ViewBuilder var actions: () -> Actions
    @State private var hovering = false

    var body: some View {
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
        .onHover { hovering = $0 }
    }
}
