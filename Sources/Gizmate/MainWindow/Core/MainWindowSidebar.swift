import AppKit
import SwiftUI

// MARK: - Sidebar

/// Two levels in one column. The root is the three places and a Settings row;
/// pressing Settings swaps the whole list for every settings page, grouped,
/// with a Back button standing where the brand mark was. Same width, same
/// insets, same 34pt header slot in both — a swap, not a transition, because
/// the header height and the row style are the one thing that does not change.
struct SidebarView: View {
    @EnvironmentObject var bridge: GizmateSettingsBridge

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            header
                // The same inset a row's own content sits at (the row adds 10
                // inside its capsule), so the wordmark and the section icons
                // stand on one line. At 6 the logo sat four points left of
                // every icon under it, which is the kind of misalignment you
                // see without being able to name.
                .padding(.horizontal, 10)
                .padding(.bottom, 20)

            if bridge.section.isSettingsPage {
                settingsRows
            } else {
                rootRows
            }
        }
        // A row's margin is measured against what the eye can see, and on the
        // right that is the detail card's edge, not this view's frame. Padding
        // both sides by 12 put the row 12 from the window and 22 from the card,
        // because the card's own leading inset lands in the same gap. Subtract
        // it and both margins read as 12.
        .padding(.leading, 12)
        .padding(.trailing, 12 - DetailCardMetrics.leadingInset)
        .padding(.top, 30)   // clear the traffic lights
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: Root

    private var rootRows: some View {
        Group {
            ForEach(MainWindowSection.primary) { NavItem(section: $0) }

            Spacer(minLength: 16)

            Divider().background(FlowTheme.hairline).padding(.vertical, 6)
            // A door, not a destination: there is no `.settings` case, so this
            // is never the selected row — the moment it is pressed, the root
            // list is gone.
            NavRow(symbol: "gearshape", title: "Settings", isSelected: false) {
                bridge.openSettings()
            }
        }
    }

    // MARK: Settings

    private var settingsRows: some View {
        ForEach(MainWindowSection.settingsGroups) { group in
            if let title = group.title {
                groupLabel(title)
            } else {
                Divider().background(FlowTheme.hairline).padding(.vertical, 6)
            }
            ForEach(group.pages) { NavItem(section: $0) }
        }
    }

    /// The same small-caps treatment `TagEditorRow` gives its heading, so a
    /// label reads as a label and never as a row you could press. Row ink
    /// dimmed rather than `inkTertiary`: the sidebar sits on the window's
    /// vibrancy material, not the dark card, and 0.55 white vanished into it.
    private func groupLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(Color(white: 0.82).opacity(0.75))
            .textCase(.uppercase)
            .kerning(0.6)
            .padding(.horizontal, 10)
            .padding(.top, 14)
            .padding(.bottom, 4)
    }

    // MARK: Header

    /// Brand mark on the root, Back on the settings level — the same slot, so
    /// the rows under it do not move. The update badge stays trailing in both.
    private var header: some View {
        HStack(alignment: .center, spacing: 11) {
            if bridge.section.isSettingsPage {
                backButton
            } else {
                brandMark
            }
            Spacer(minLength: 0)
            if bridge.updateAvailable {
                Button(action: { bridge.installUpdate() }) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(FlowTheme.accent)
                }
                .plainButton()
                .help("Update available - click to install")
            }
        }
        .frame(height: 34)
    }

    private var brandMark: some View {
        HStack(alignment: .center, spacing: 11) {
            Image(nsImage: Self.brandIcon)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(width: 32, height: 32)
            // "Gizmate" with a small round β badge raised like a superscript.
            HStack(alignment: .top, spacing: 1) {
                Text("Gizmate")
                    .font(.gizmatePixel(18))
                    .foregroundStyle(.white)
                    .fixedSize()
                Text("β")
                    .font(.system(size: 12, weight: .heavy))
                    .foregroundStyle(FlowTheme.accent)
                    .offset(y: -2)
            }
        }
    }

    /// Styled as an unselected row so it reads as something you press. Drawn
    /// at the header's own inset (`padding(.horizontal, -10)` undoes the
    /// header's, then the row adds its own 10 back), so the chevron lands in
    /// the icon column the rows below use.
    private var backButton: some View {
        NavRow(symbol: "chevron.left", title: "Back", isSelected: false) {
            bridge.leaveSettings()
        }
        .padding(.horizontal, -10)
    }

    private static let brandIcon: NSImage = BrandMark.trimmedIcon ?? NSApp.applicationIconImage
}

// MARK: - Rows

/// A row for a `MainWindowSection`: selected when it is the current one.
struct NavItem: View {
    let section: MainWindowSection
    @EnvironmentObject var bridge: GizmateSettingsBridge

    var body: some View {
        NavRow(symbol: section.symbol, title: section.title, isSelected: bridge.section == section) {
            bridge.section = section
        }
    }
}

/// The row itself, with no opinion about what pressing it means. `NavItem`
/// is the common case; the Settings door and the Back button are the two
/// rows that are not a section.
struct NavRow: View {
    let symbol: String
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            // A macOS sidebar row: the icon in the accent, the current row
            // filled with it and drawn in white.
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 14))
                    .foregroundStyle(isSelected ? Color.white : FlowTheme.accent)
                    .frame(width: 20)
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(isSelected ? Color.white : FlowTheme.ink)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 8)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isSelected ? FlowTheme.selected : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .plainButton()
    }
}
