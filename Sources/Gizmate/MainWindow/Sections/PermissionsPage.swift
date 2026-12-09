import SwiftUI

/// Every macOS permission Gizmate can use, its state, and one button to get it.
/// Statuses refresh while the page is open, so a grant made in System Settings
/// shows up without a reload.
struct PermissionsPage: View {
    @State private var statuses: [MacPermission: MacPermission.Status] = [:]
    private let poll = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        DetailContainer("Permissions",
                        subtitle: "What Gizmate and your gizmos can reach on this Mac. Nothing is asked for until you press a button here or a gizmo needs it.") {
            SubCard {
                VStack(spacing: 16) {
                    ForEach(Array(MacPermission.allCases.enumerated()), id: \.element) { index, permission in
                        if index > 0 { Divider().background(FlowTheme.hairline) }
                        row(permission)
                    }
                }
            }
        }
        .task { await refresh() }
        .onReceive(poll) { _ in Task { await refresh() } }
    }

    private func row(_ permission: MacPermission) -> some View {
        let status = statuses[permission] ?? .unknown
        return HStack(alignment: .center, spacing: 12) {
            Image(systemName: permission.symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(FlowTheme.inkSecondary)
                .frame(width: 22)
            SettingRow(permission.title, subtitle: permission.detail) {
                HStack(spacing: 10) {
                    StatusChip(status: status)
                    SecondaryButton(title: buttonTitle(permission, status), minWidth: 112) {
                        Task {
                            if status == .notRequested || permission == .automation && status == .unknown {
                                await permission.request()
                            } else {
                                permission.openSettings()
                            }
                            await refresh()
                        }
                    }
                }
            }
        }
    }

    private func buttonTitle(_ permission: MacPermission, _ status: MacPermission.Status) -> String {
        switch status {
        case .granted: return "Open Settings"
        case .notRequested: return "Allow"
        case .unknown where permission == .automation: return "Allow"
        default: return permission.guide == nil ? "Open Settings" : "Allow"
        }
    }

    private func refresh() async {
        var next: [MacPermission: MacPermission.Status] = [:]
        for permission in MacPermission.allCases { next[permission] = await permission.status() }
        if next != statuses { statuses = next }
    }
}

private struct StatusChip: View {
    let status: MacPermission.Status

    var body: some View {
        Text(label)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(color.opacity(0.14)))
            .fixedSize()
    }

    private var label: String {
        switch status {
        case .granted: return "Allowed"
        case .denied: return "Off"
        case .notRequested: return "Not asked"
        case .unknown: return "Unknown"
        }
    }

    private var color: Color {
        switch status {
        case .granted: return Color(nsColor: .systemGreen)
        case .denied: return Color(nsColor: .systemOrange)
        case .notRequested, .unknown: return FlowTheme.inkSecondary
        }
    }
}
