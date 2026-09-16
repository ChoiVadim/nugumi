import AppKit
import Combine
import SwiftUI

// MARK: - Root view

/// The permissions checklist: cards on the left, a preview of what macOS is
/// about to show on the right.
struct OnboardingRootView: View {
    @ObservedObject var model: OnboardingModel

    private let poll = Timer.publish(every: 1.0, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 0) {
            leftColumn
                .frame(width: 360)
            Rectangle()
                .fill(FlowTheme.hairline)
                .frame(width: 1)
            rightColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The backdrop is a translucent `.hudWindow` vibrancy view that samples
        // the desktop behind the window. On a bright wallpaper it washes out to
        // light, dropping `inkSecondary` body text to near-invisible. The main
        // window never shows this because its text always sits on a scrimmed
        // card (material + black 0.26); onboarding text sits on the bare
        // backdrop, so it needs its own root scrim to keep the dark theme — and
        // the text — readable regardless of what's behind the window.
        // ponytail: single tunable scrim; bump opacity if still too light.
        .background(Color.black.opacity(0.55))
        .onReceive(poll) { _ in model.refreshPermissions() }
    }

    private var leftColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(model.stageText)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(OnboardingPalette.mint)
                .frame(height: 16)

            Text(model.titleText)
                .font(FlowTheme.serif(29))
                .foregroundStyle(FlowTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 12)

            Text(model.subtitleText)
                .font(.system(size: 13))
                .foregroundStyle(FlowTheme.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)

            VStack(spacing: 26) {
                PermissionCard(
                    symbol: "keyboard.badge.eye",
                    fallbackSymbol: "keyboard",
                    title: "Work with selected text anywhere",
                    detail: "Reads the text you select in other apps.",
                    state: model.axTrusted
                        ? .granted
                        : (model.nextPermission == .accessibility ? .active : .waiting)
                )
                PermissionCard(
                    symbol: "rectangle.dashed.badge.record",
                    fallbackSymbol: "rectangle.dashed",
                    title: "Understand what's on screen",
                    detail: "Only used when you capture a screen area.",
                    state: model.scrTrusted
                        ? .granted
                        : (model.nextPermission == .screenRecording ? .active : .waiting)
                )
                PermissionCard(
                    symbol: "externaldrive.fill.badge.checkmark",
                    fallbackSymbol: "externaldrive.fill",
                    title: "Full Disk Access",
                    detail: "Read your KakaoTalk chat history to summarize it.",
                    state: model.fdaGranted
                        ? .granted
                        : (model.nextPermission == .fullDiskAccess ? .active : .waiting)
                )
            }
            .frame(maxHeight: .infinity, alignment: .center)
            .padding(.top, 24)

            Spacer(minLength: 16)

            primaryButton
            skipButton
        }
        .padding(.leading, 36)
        .padding(.trailing, 26)
        .padding(.top, 52)
        .padding(.bottom, 30)
    }

    private var rightColumn: some View {
        PermissionPreviewPanel(
            active: model.nextPermission ?? .screenRecording,
            axTrusted: model.axTrusted,
            scrTrusted: model.scrTrusted,
            fdaGranted: model.fdaGranted
        )
        .padding(EdgeInsets(top: 44, leading: 24, bottom: 32, trailing: 26))
        .animation(.easeInOut(duration: 0.18), value: model.nextPermission)
    }

    private var primaryButton: some View {
        Button(action: { model.primaryAction() }) {
            Text(model.primaryTitle)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(FlowTheme.raisedStrong)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(FlowTheme.edge, lineWidth: 1)
                        )
                )
                .contentShape(Rectangle())
        }
        .plainButton()
    }

    private var skipButton: some View {
        Button(action: { model.skipAction() }) {
            Text(model.skipTitle)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.56))
        }
        .plainButton()
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
    }
}

private enum OnboardingPalette {
    /// Stage labels and eyebrows. Aliases the shared accent so the palette has
    /// one source of truth.
    static let mint = FlowTheme.accentBright
}

// MARK: - Permission card

private struct PermissionCard: View {
    enum CardState {
        case active
        case waiting
        case granted
    }

    let symbol: String
    let fallbackSymbol: String
    let title: String
    let detail: String
    let state: CardState

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: resolvedSymbol)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(iconColor)
                .frame(width: 26, height: 26)

            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(titleColor)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(detailColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            statusChip
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var resolvedSymbol: String {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil ? symbol : fallbackSymbol
    }

    private var statusChip: some View {
        HStack(spacing: 5) {
            if state == .granted {
                // palette-ok: a 7pt dot carries no label, so there is no
                // foreground for the accent to swallow.
                Circle()
                    .fill(FlowTheme.accent)
                    .frame(width: 7, height: 7)
            }
            Text(statusText)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(statusColor)
        }
    }

    private var statusText: String {
        switch state {
        case .active: return "Next"
        case .waiting: return "Later"
        case .granted: return "Done"
        }
    }

    private var iconColor: Color {
        switch state {
        case .active: return .white
        case .waiting: return Color.white.opacity(0.44)
        case .granted: return Color.white.opacity(0.70)
        }
    }

    private var titleColor: Color {
        switch state {
        case .active: return .white
        case .waiting: return Color.white.opacity(0.76)
        case .granted: return Color.white.opacity(0.92)
        }
    }

    private var detailColor: Color {
        switch state {
        case .active: return Color.white.opacity(0.68)
        case .waiting: return Color.white.opacity(0.43)
        case .granted: return Color.white.opacity(0.55)
        }
    }

    private var statusColor: Color {
        switch state {
        case .active: return OnboardingPalette.mint
        case .waiting: return Color.white.opacity(0.48)
        case .granted: return FlowTheme.accent
        }
    }
}

// MARK: - Permission preview (right column)

/// Drawn, not screenshotted: the shipped PNGs were captures of Nugumi's own
/// dialogs, and a picture of another app's name in a permission prompt is
/// worse than a flat mock that says "Gizmate" and never goes stale.
private struct PermissionPreviewPanel: View {
    let active: PermissionKind
    let axTrusted: Bool
    let scrTrusted: Bool
    let fdaGranted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Spacer(minLength: 0)
            if active == .accessibility || active == .fullDiskAccess {
                // No stock macOS dialog for Accessibility or Full Disk Access —
                // both are silent registrations/manual toggles, so the button
                // opens System Settings directly. One step only.
                VStack(alignment: .leading, spacing: 9) {
                    plainCaption("The button opens System Settings - turn Gizmate on in the list.")
                    settingsListPreview
                }
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    stepCaption(1, "macOS will ask first - click “Open System Settings”.")
                    FauxSystemDialog(active: active)
                }
                VStack(alignment: .leading, spacing: 9) {
                    stepCaption(2, "Then turn Gizmate on in the list.")
                    settingsListPreview
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The System Settings list is identical for all three permissions.
    private var settingsListPreview: some View {
        FauxSettingsList(
            active: active,
            gizmateEnabled: currentlyEnabled
        )
    }

    private var currentlyEnabled: Bool {
        switch active {
        case .accessibility: return axTrusted
        case .screenRecording: return scrTrusted
        case .fullDiskAccess: return fdaGranted
        }
    }

    private func plainCaption(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(FlowTheme.inkSecondary)
    }

    private func stepCaption(_ number: Int, _ text: String) -> some View {
        HStack(spacing: 8) {
            Text("\(number)")
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(
                    Circle()
                        .fill(FlowTheme.raisedStrong)
                        .overlay(Circle().strokeBorder(FlowTheme.edge, lineWidth: 1))
                )
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(FlowTheme.inkSecondary)
        }
    }
}

/// Flat mock of the macOS permission dialog, so users recognize what to click.
private struct FauxSystemDialog: View {
    let active: PermissionKind

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(active == .screenRecording ? "Screen Recording" : "Accessibility")
                .font(.system(size: 11.5, weight: .bold))
                .foregroundStyle(Color.white.opacity(0.42))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.05))

            HStack(alignment: .top, spacing: 18) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 38, weight: .medium))
                    .foregroundStyle(Color(red: 0.95, green: 0.59, blue: 0.15))

                VStack(alignment: .leading, spacing: 7) {
                    Text(active == .accessibility
                        ? "\u{201C}Gizmate\u{201D} would like to control this computer"
                        : "\u{201C}Gizmate\u{201D} would like to record this computer's screen and audio.")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.93))
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Grant access to this application in Privacy & Security settings, located in System Settings.")
                        .font(.system(size: 12.5))
                        .foregroundStyle(Color.white.opacity(0.78))
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 10) {
                        Text("Open System Settings")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.90))
                            .padding(.vertical, 6)
                            .padding(.horizontal, 14)
                            .background(RoundedRectangle(cornerRadius: 8).fill(FlowTheme.accent.opacity(0.85)))
                        Text("Deny")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.white.opacity(0.88))
                            .padding(.vertical, 6)
                            .padding(.horizontal, 14)
                            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.14)))
                    }
                    .padding(.top, 8)
                }
            }
            .padding(18)
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Flat mock of the System Settings privacy list with Gizmate's toggle live.
private struct FauxSettingsList: View {
    let active: PermissionKind
    let gizmateEnabled: Bool

    var body: some View {
        VStack(spacing: 0) {
            FauxSettingsRow(
                name: active == .screenRecording ? "Loom" : "Slack",
                iconColor: .blue,
                enabled: true,
                highlighted: false
            )
            Divider().background(Color.white.opacity(0.075))
            FauxSettingsRow(
                name: "Gizmate",
                iconColor: FlowTheme.accent,
                enabled: gizmateEnabled,
                highlighted: true
            )
            Divider().background(Color.white.opacity(0.075))
            FauxSettingsRow(
                name: active == .screenRecording ? "Raycast" : "Notes",
                iconColor: active == .screenRecording ? .red : Color(white: 0.34),
                enabled: true,
                highlighted: false
            )
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.13), lineWidth: 1)
        )
    }
}

private struct FauxSettingsRow: View {
    let name: String
    let iconColor: Color
    let enabled: Bool
    let highlighted: Bool

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(iconColor)
                .frame(width: 26, height: 26)
                .overlay(
                    Group {
                        if highlighted {
                            Text("⌘")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }
                )

            Text(name)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(highlighted ? 0.92 : 0.84))

            Spacer()

            if highlighted, !enabled {
                Image(systemName: "arrow.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.red)
            }

            // Faux toggle.
            Capsule()
                .fill(enabled ? Color.blue : Color(white: 0.31))
                .frame(width: 42, height: 24)
                .overlay(
                    Circle()
                        .fill(Color(white: 0.92))
                        .frame(width: 20, height: 20)
                        .offset(x: enabled ? 9 : -9)
                )
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}
