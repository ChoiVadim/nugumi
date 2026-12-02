import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreServices
import CoreText
import CryptoKit
import Darwin
import Foundation
import ServiceManagement
import Sparkle
import SwiftUI
import UserNotifications
import Vision

/// Where a ring button's hover bubble sits relative to its circle. Also
/// names the bubble edge (or corner, for diagonals) carrying the tail via
/// `opposite`.
enum RadialMenuLabelPlacement {
    case top
    case left
    case right
    case bottom
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    /// The facing edge — a bubble ABOVE the circle points its tail DOWN,
    /// a bubble to the TOP-RIGHT points its tail from its BOTTOM-LEFT corner.
    var opposite: RadialMenuLabelPlacement {
        switch self {
        case .top: return .bottom
        case .bottom: return .top
        case .left: return .right
        case .right: return .left
        case .topLeft: return .bottomRight
        case .topRight: return .bottomLeft
        case .bottomLeft: return .topRight
        case .bottomRight: return .topLeft
        }
    }
}

/// One button on the radial menu that opens around the floating bar:
/// an image (SF Symbol or, for contextual entries, an app icon), a hover
/// label, and the action to run when picked. Labels avoid "translate"
/// wording deliberately — house copy rule.
/// How a hover-revealed orbit arranges the buttons behind its parent.
enum RingSubLayout {
    /// Fanned outward from the parent with gaps closed up — a short contextual
    /// list, like Summarize's time ranges.
    case fan
    /// A full circle on the same eight directions the ring itself uses, empty
    /// slots left as gaps. A folder is a ring, so it should read like one:
    /// a button stays where it was put instead of sliding over to fill in.
    case slots
}

struct RingItem {
    let label: String
    let image: NSImage
    let handler: () -> Void
    /// When any entry is non-nil, this button is a hover-expandable parent:
    /// hovering (or clicking) it reveals these buttons as a further orbit while
    /// the ring stays, and the parent's own `handler` goes unused. `nil` entries
    /// are empty slots, kept so `.slots` can leave a gap where the user left one.
    var subItems: [RingItem?] = []
    var subLayout: RingSubLayout = .fan
    /// A parent that still runs its own `handler` when clicked, instead of only
    /// opening its orbit. Off for a folder or the Summarize button — neither
    /// has anything to do on its own — and on for Note, where clicking means
    /// "file it under the fallback tag, don't make me choose". Hover opens the
    /// orbit either way, so the choices stay one gesture away.
    var firesOnClick: Bool = false

    /// An orbit with nothing in it is not worth opening — the button behaves
    /// like any other and runs its own handler.
    var expandsOnHover: Bool { subItems.contains { $0 != nil } }

    /// Builds a ring item from an SF Symbol, applying the same fixed
    /// size/weight the ring has always rendered its glyphs at.
    static func symbol(_ name: String, label: String, handler: @escaping () -> Void) -> RingItem {
        let img = NSImage(systemSymbolName: name, accessibilityDescription: label)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 20, weight: .semibold))
            ?? NSImage()
        return RingItem(label: label, image: img, handler: handler)
    }

    /// Builds a ring item from a bundled Phosphor icon (bold weight, rendered
    /// to a 40px template PNG in Resources/PhosphorIcons — see LICENSE.txt
    /// there). Template + 20pt logical size = tints and scales exactly like
    /// the SF Symbol items it replaced.
    static func phosphor(_ name: String, label: String, handler: @escaping () -> Void) -> RingItem {
        let img = GizmateResources.bundle.url(forResource: "\(name)-bold", withExtension: "png")
            .flatMap { NSImage(contentsOf: $0) } ?? NSImage()
        img.isTemplate = true
        img.size = NSSize(width: 20, height: 20)
        return RingItem(label: label, image: img, handler: handler)
    }
}

/// A time window for a chat summary — the second-layer ring buttons.
enum SummaryTimeRange: CaseIterable {
    case today, week, month

    var label: String {
        switch self {
        case .today: return "Today"
        case .week:  return "Week"
        case .month: return "Month"
        }
    }

    /// Messages sent at or after this instant are included.
    func cutoff(now: Date = Date()) -> Date {
        switch self {
        case .today: return Calendar.current.startOfDay(for: now)
        case .week:  return now.addingTimeInterval(-7 * 24 * 3600)
        case .month: return now.addingTimeInterval(-30 * 24 * 3600)
        }
    }
}

/// Renders a short word badge ("Today", "Week", "Month") as an `NSImage` for
/// the time-range ring buttons, which otherwise expect an SF Symbol image.
/// Auto-fits the font so the word fills the circle without clipping.
enum RingTextBadge {
    static func image(_ text: String) -> NSImage {
        let d = RadialMenuLayoutPolicy.buttonDiameter
        let size = NSSize(width: d, height: d)
        let maxWidth: CGFloat = d - 14
        var fontSize: CGFloat = d * 0.31
        var attrs: [NSAttributedString.Key: Any] = [:]
        var r = CGRect.zero
        repeat {
            attrs = [
                .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
                .foregroundColor: NSColor.labelColor
            ]
            r = (text as NSString).boundingRect(with: NSSize(width: 200, height: 40), options: [], attributes: attrs)
            fontSize -= 1
        } while r.width > maxWidth && fontSize > 8
        let img = NSImage(size: size)
        img.lockFocus()
        (text as NSString).draw(
            at: NSPoint(x: (size.width - r.width) / 2, y: (size.height - r.height) / 2),
            withAttributes: attrs
        )
        img.unlockFocus()
        // Template so the button's contentTintColor flips the word black/white
        // to contrast with the glass (same as the SF-symbol buttons).
        img.isTemplate = true
        return img
    }
}

