import Foundation

// MARK: - Permission model

/// The two permissions the first run asks for, in the order it asks. Every
/// other permission a gizmo can need (Calendar, Automation, Microphone) is
/// asked by macOS the first time that gizmo runs, and Full Disk Access is
/// granted on the Permissions page when a gizmo needs it. None of them is a
/// step here.
enum PermissionKind {
    case accessibility
    case screenRecording

    var analyticsValue: String {
        switch self {
        case .accessibility: return "accessibility"
        case .screenRecording: return "screen_recording"
        }
    }
}
