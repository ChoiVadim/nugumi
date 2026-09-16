import Foundation

// MARK: - Permission model

enum PermissionKind {
    case accessibility
    case screenRecording
    case fullDiskAccess

    var analyticsValue: String {
        switch self {
        case .accessibility: return "accessibility"
        case .screenRecording: return "screen_recording"
        case .fullDiskAccess: return "full_disk_access"
        }
    }
}

// MARK: - Full Disk Access probe

/// No macOS API reports Full Disk Access status directly. Probe by attempting
/// to list the KakaoTalk container (what the chat-summary feature actually
/// needs to read): success ⇒ granted, failure ⇒ missing.
enum FullDiskAccessProbe {
    static func isGranted() async -> Bool {
        await Task.detached(priority: .utility) {
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            let container = "\(home)/Library/Containers/com.kakao.KakaoTalkMac/Data/Library/Application Support/com.kakao.KakaoTalkMac"
            // If KakaoTalk isn't installed, fall back to a generic TCC-gated path.
            let probe = FileManager.default.fileExists(atPath: container)
                ? container
                : "\(home)/Library/Application Support/com.apple.TCC"
            return (try? FileManager.default.contentsOfDirectory(atPath: probe)) != nil
        }.value
    }
}
