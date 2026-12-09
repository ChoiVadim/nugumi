import AppKit
import SwiftUI

// MARK: - Reusable building blocks

extension View {
    /// A click that acts at once, plus a double-click that does something extra.
    ///
    /// Declaring a single and a `count: 2` tap on the same view costs every
    /// single click the system's double-click interval — SwiftUI has to wait out
    /// the window to learn whether a second click is coming, so the row lights up
    /// a quarter-second after the finger left the button. One gesture reading the
    /// click count off the event has nothing to disambiguate: click one runs
    /// `single` immediately, and click two arrives as a second call that also
    /// runs `double`.
    // ponytail: reads NSApp.currentEvent rather than wrapping an
    // NSClickGestureRecognizer — SwiftUI dispatches taps inside the AppKit event
    // it came from, so the event is right there.
    func onClick(
        _ single: @escaping () -> Void,
        double: (() -> Void)? = nil
    ) -> some View {
        onTapGesture {
            single()
            if let double, (NSApp.currentEvent?.clickCount ?? 1) >= 2 { double() }
        }
        // Carried by the gesture rather than left to each caller: this modifier
        // exists precisely for the things that act on a click but are not
        // `Button`s, which is the set that would otherwise be missed.
        .cursor(.pointingHand)
    }
}

/// The content side of the window. No scroll of its own; sections decide what scrolls.
/// `DetailCard` is generic, so a constant on it can't be named without a type
/// argument. This holds the one measurement another view has to know.
enum DetailCardMetrics {
    /// The gap between the sidebar's frame and the card's edge. Shared,
    /// because the sidebar subtracts it: a row's right margin is read against
    /// this card's edge, not against the sidebar's invisible frame.
    static let leadingInset: CGFloat = 0
}

/// Every page sits on an inset, rounded panel over the window's glass
/// (Vadim, 2026-12-09, Home first): 10pt from every edge, 16pt corners, a
/// faint fill and a hairline, and no opaque background of its own.
struct DetailCard<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        content()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipShape(shape)
            .background(shape.fill(Color.primary.opacity(0.03)))
            .overlay(shape.strokeBorder(Color.primary.opacity(0.08)))
            .padding(10)
    }
}

/// A scrolling "page": a bold system title and the content under it. Sections
/// that need a pinned header use `DetailCard` directly instead.
struct DetailContainer<Content: View>: View {
    let title: String
    var subtitle: String?
    /// Optional control pinned to the header's top-right (e.g. an Add button).
    var accessory: AnyView?
    @ViewBuilder var content: () -> Content

    init(_ title: String, subtitle: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.accessory = nil
        self.content = content
    }

    init<Accessory: View>(
        _ title: String,
        subtitle: String? = nil,
        accessory: Accessory,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.accessory = AnyView(accessory)
        self.content = content
    }

    var body: some View {
        DetailCard {
            VStack(alignment: .leading, spacing: 0) {
                // Pinned header — only the content below scrolls.
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title)
                            .font(FlowTheme.title(22))
                            .foregroundStyle(FlowTheme.ink)
                        if let subtitle {
                            Text(subtitle)
                                .font(.system(size: 13))
                                .foregroundStyle(FlowTheme.inkSecondary)
                        }
                    }
                    if let accessory {
                        Spacer(minLength: 12)
                        accessory.padding(.top, 6)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 40)
                .padding(.bottom, 16)

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        content()
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(ScrollerConfigurator())
                }
            }
        }
    }
}

/// A group of rows, as System Settings draws one: a rounded box of the
/// system's tertiary fill, no border.
struct SubCard<Content: View>: View {
    var padding: CGFloat = 14
    var fillHeight: Bool = false
    @ViewBuilder var content: () -> Content
    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(FlowTheme.card)
            )
    }
}


/// A choice of a few: macOS's own segmented control.
struct PillPicker<Option: Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    let label: (Option) -> String

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(options, id: \.self) { Text(label($0)).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

/// A label + trailing control row.
struct SettingRow<Trailing: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(FlowTheme.ink)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(FlowTheme.inkSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            trailing()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

