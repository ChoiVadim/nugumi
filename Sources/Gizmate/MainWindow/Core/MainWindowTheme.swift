import AppKit
import SwiftUI

// MARK: - Theme

/// The main window's colours are macOS's own: AppKit's semantic colours in
/// Dark Mode and the person's accent from System Settings, so the window looks
/// and follows the system the way System Settings does (DESIGN.md §2).
/// The names predate that and stay, so no view had to change to follow it.
enum FlowTheme {
    /// The person's accent colour: a selected row, a switch that is on, the one
    /// primary action. Never decoration.
    /// `controlAccentColor`, not SwiftUI's `accentColor`: that one is the app's
    /// own accent, blue by default, whatever the person chose.
    static let accent = Color(nsColor: .controlAccentColor)
    static let accentSoft = accent.opacity(0.25)
    static let accentBright = accent

    static let glass = Color.clear
    /// The page panel beside the sidebar: a shade darker than the sidebar's
    /// glass, so the sidebar reads as the lighter of the two (Vadim, 2026-12-09).
    static let pane = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor.black.withAlphaComponent(0.28)
            : NSColor.black.withAlphaComponent(0.04)
    })
    static let card = Color(nsColor: .tertiarySystemFill)

    static let ink = Color(nsColor: .labelColor)
    static let inkSecondary = Color(nsColor: .secondaryLabelColor)
    static let inkTertiary = Color(nsColor: .tertiaryLabelColor)

    static let hairline = Color(nsColor: .separatorColor)
    static let subtleFill = Color(nsColor: .secondarySystemFill)
    static let danger = Color(nsColor: .systemRed)

    static let recess = Color(nsColor: .quaternarySystemFill)
    /// The sidebar's current row: filled with the accent, as a macOS sidebar is.
    static let selected = accent
    static let raised = Color(nsColor: .systemFill)
    static let raisedStrong = Color.white.opacity(0.20)
    static let edge = Color(nsColor: .separatorColor)

    /// A heading in SF Pro: Apple's titles are bold system text, not a serif.
    static func title(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight)
    }
}

extension Font {
    /// Pixelify wordmark. Reuse GizmateFont's resolved NSFont (which registers the
    /// bundled Pixelify and falls back safely), then bridge to SwiftUI via CoreText
    /// so the custom family resolves reliably under `swift run` and in the app.
    static func gizmatePixel(_ size: CGFloat) -> Font {
        let nsFont = GizmateFont.pixelPrompt(size: size)
        return Font(CTFontCreateWithName(nsFont.fontName as CFString, size, nil))
    }
}

/// Forces subtle, auto-hiding overlay scrollers even when macOS is set to
/// "always show scroll bars". Drop inside a ScrollView's content so it can reach
/// the backing `NSScrollView` via `enclosingScrollView`.
struct ScrollerConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        DispatchQueue.main.async { Self.apply(from: view) }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { Self.apply(from: nsView) }
    }

    private static func apply(from view: NSView) {
        guard let scrollView = view.enclosingScrollView else { return }
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.scrollerKnobStyle = .light
    }
}

/// SwiftUI bridge to `NSVisualEffectView` so a container can use a real system
/// material (the same dark translucent look as the status-bar dropdown menu)
/// instead of a flat translucent fill.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        view.blendingMode = blendingMode
    }
}
