import AppKit
import SwiftUI

/// The leaves every chat in Gizmate is built from.
///
/// Extracted when Home grew a chat of its own. Two transcripts drawing a
/// question pill and a markdown answer from two copies of the same code is
/// exactly the drift DESIGN.md §12 is about — and the answer half is where it
/// would hurt, because it carries a real fix (see `MarkdownLabel`) that a copy
/// would not have.

/// Sized to its own text and pushed right, with a hard gap on its left so a
/// long question never becomes a full-width slab indistinguishable from the
/// answer under it.
struct ChatQuestionBubble: View {
    let text: String
    /// What was shown along with the words, if anything was. Above the pill and
    /// not inside it: a picture is already a shape on the page, and a fill
    /// behind one only draws a second border around a border.
    var images: [ChatImage] = []

    var body: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 28)
            VStack(alignment: .trailing, spacing: 6) {
                if !images.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(images) { ChatImageThumb(image: $0, side: 92) }
                    }
                }
                if !text.isEmpty {
                    Text(text)
                        .font(.system(size: 12.5))
                        .foregroundStyle(FlowTheme.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 11)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(FlowTheme.subtleFill)
                        )
                }
            }
        }
    }
}

/// A picture in a chat, at the size the surface showing it can spare.
///
/// One view for the composer and the transcript, per DESIGN.md §12: the only
/// real difference is that a picture waiting to be sent can be taken back and a
/// picture already sent cannot, so removal is the parameter.
struct ChatImageThumb: View {
    let image: ChatImage
    var side: CGFloat = 92
    var onRemove: (() -> Void)?

    var body: some View {
        ZStack(alignment: .topTrailing) {
            preview
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .stroke(FlowTheme.hairline, lineWidth: 1)
                )
            if let onRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(FlowTheme.ink)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(Color.black.opacity(0.65)))
                }
                .plainButton()
                .help("Remove")
                .padding(3)
            }
        }
    }

    /// Decoded from the small encoding `ChatImage` keeps for exactly this, so a
    /// row redrawn on every streamed chunk is not decoding a 2048px JPEG.
    @ViewBuilder
    private var preview: some View {
        if let decoded = NSImage(data: image.thumbnail) {
            Image(nsImage: decoded)
                .resizable()
                .aspectRatio(contentMode: .fill)
        } else {
            Rectangle().fill(FlowTheme.subtleFill)
        }
    }
}

/// Markdown through `TranslationContentView.renderedMarkdownText`, the same
/// renderer the floating answer panel uses rather than a second one that would
/// drift from it, and shown in AppKit so its work survives.
struct ChatAnswerText: View {
    let markdown: String

    var body: some View {
        MarkdownLabel(
            text: TranslationContentView.renderedMarkdownText(
                markdown,
                font: .systemFont(ofSize: 12.5),
                color: NSColor(calibratedWhite: 1, alpha: 0.9)
            )
        )
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An answer, held clear of the right edge.
///
/// It used to carry Gizmate's mark down the left, on the argument that a mark is
/// what makes a transcript read as two people. It is not: the question is a
/// filled pill pushed to the right edge and the answer is bare text on the left,
/// which separates them at a glance and keeps doing so with the mark gone. What
/// the mark did instead was indent every answer by 29pt while Home's own turns
/// stayed flush left, so one transcript had two left margins — and it repeated
/// the same logo down the page for a conversation with one participant on each
/// side. Decoration paying no rent.
struct ChatAssistantTurn<Content: View>: View {
    /// How much room is kept clear on the right. The builder's chat is a narrow
    /// panel and wants a wide gutter so an answer never runs to its own edge;
    /// a capped column has that already.
    var trailingGutter: CGFloat = 60
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            content()
            Spacer(minLength: trailingGutter)
        }
        .frame(maxWidth: .infinity)
    }
}

/// One line that breathes while work is in flight.
///
/// Scoped to the opacity with `value:` rather than driven by `withAnimation` at
/// `onAppear`: a `repeatForever` curve opened as a transaction also catches the
/// layout settling in that same pass, and then the row's height oscillates
/// forever and the scroller breathes with it.
struct ChatThinkingText: View {
    let text: String

    @State private var pulse = false

    var body: some View {
        Text(text)
            .font(.system(size: 12.5))
            .foregroundStyle(FlowTheme.inkSecondary)
            .opacity(pulse ? 0.45 : 1)
            .animation(
                .easeInOut(duration: 0.9).repeatForever(autoreverses: true),
                value: pulse
            )
            .onAppear { pulse = true }
    }
}

/// The disc that sends what is in the field next to it.
///
/// One shape, two composers: Home's own and the one inside a question card. A
/// second copy would have drifted the moment either grew a state, and the state
/// it already has is the one that matters — a disc that looks pressable with an
/// empty field beside it is a control lying about what it will do.
struct ChatSendDisc: View {
    let idle: Bool
    let action: () -> Void
    var isRunning = false
    var stop: (() -> Void)?

    private var presentation: ChatSendDiscPresentation {
        .init(idle: idle, isRunning: isRunning)
    }

    var body: some View {
        Button(action: isRunning ? (stop ?? action) : action) {
            Image(systemName: presentation.symbol)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color.black.opacity(0.8))
                .frame(width: 22, height: 22)
                .background(Circle().fill(presentation.enabled ? FlowTheme.ink : FlowTheme.ink.opacity(0.22)))
        }
        .plainButton()
        .disabled(!presentation.enabled)
        .help(presentation.label)
        .accessibilityLabel(presentation.label)
    }
}

struct ChatSendDiscPresentation: Equatable {
    let symbol: String
    let label: String
    let enabled: Bool

    init(idle: Bool, isRunning: Bool) {
        symbol = isRunning ? "stop.fill" : "arrow.up"
        label = isRunning ? "Stop" : "Send"
        enabled = isRunning || !idle
    }
}

struct ChatProblemText: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.system(size: 12))
            .foregroundStyle(Color(red: 1, green: 0.55, blue: 0.55))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// An answer, drawn by AppKit.
///
/// SwiftUI's `Text(AttributedString(nsAttributed))` drops paragraph styles, and
/// paragraph styles are most of what `renderedMarkdownText` produces: the space
/// between blocks, and the hanging indent that keeps a wrapped bullet aligned
/// under its own text instead of back at the margin. Both were silently
/// missing, so a list arrived as a bullet, a wide tab from an unhandled tab
/// stop, and every following line flush left — the renderer was working and
/// SwiftUI was throwing half of it away.
///
/// `NSTextView`, like the floating panel, and *not* the `NSTextField` label this
/// used to be. A selectable label has no text of its own to click: the first
/// click hands it to the window's shared field editor, which lays the answer out
/// again with its own 2pt line fragment padding on each side. Four points
/// narrower is a different set of line breaks and, often, one line more — so an
/// answer visibly resized under the pointer the moment you tried to select it.
/// Measured: 60pt tall before the click, 64pt after. A text view is its own
/// editor, so there is no second layout to disagree with the first.
struct MarkdownLabel: NSViewRepresentable {
    let text: NSAttributedString

    /// The width the column last offered, for the measuring passes that arrive
    /// with no width proposed at all. Answering those with `nil` would hand the
    /// layout to the view's intrinsic size, which for wrapped text is the whole
    /// answer on one line.
    final class Coordinator {
        var width: CGFloat = 0
        /// The last measurement, keyed by the string's identity and the width
        /// it was measured at. `boundingRect` lays the whole answer out from
        /// scratch, and SwiftUI asks again on every scroll frame; for a long
        /// report that is tens of milliseconds each, which is the stutter.
        var measured: (text: NSAttributedString, width: CGFloat, height: CGFloat)?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView()
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        // Both zeroed so the view lays the text out on exactly the geometry
        // `boundingRect` measures below. Any inset here and the height is
        // computed for a wider line than the one drawn.
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.textStorage?.setAttributedString(text)
        return view
    }

    /// Only when the answer really changed. A streamed reply changes on every
    /// chunk and must be written through, but an unrelated redraw must not —
    /// rewriting the storage drops whatever the reader had selected.
    func updateNSView(_ view: NSTextView, context: Context) {
        guard view.textStorage?.isEqual(to: text) != true else { return }
        view.textStorage?.setAttributedString(text)
    }

    /// Height comes from the width SwiftUI is offering. Without this the view
    /// measures itself as one very long line and the answer is clipped to its
    /// first row.
    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: NSTextView,
        context: Context
    ) -> CGSize? {
        let offered = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let width = offered ?? context.coordinator.width
        guard width > 0 else { return nil }
        context.coordinator.width = width
        if let measured = context.coordinator.measured, measured.text === text, measured.width == width {
            return CGSize(width: width, height: measured.height)
        }
        let height = ceil(text.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading]
        ).height)
        context.coordinator.measured = (text, width, height)
        return CGSize(width: width, height: height)
    }
}
