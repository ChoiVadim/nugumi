import AppKit
import ApplicationServices
import AVFoundation
import PermissionGuide
import Contacts
import CoreGraphics
import EventKit
import SwiftUI
import UserNotifications

// MARK: - Every macOS permission Gizmate can use

/// Every privacy grant Gizmate or a gizmo can need, with how to read it and how
/// to ask for it. The Permissions page lists them; the first run still asks
/// only for the two in `PermissionKind`.
enum MacPermission: String, CaseIterable, Identifiable {
    case accessibility, screenRecording, microphone, camera, fullDiskAccess,
         automation, calendars, reminders, contacts, notifications

    enum Status: Equatable {
        case granted, denied, notRequested
        /// macOS does not say (Automation while System Events is not running).
        case unknown
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accessibility: return "Accessibility"
        case .screenRecording: return "Screen & System Audio Recording"
        case .microphone: return "Microphone"
        case .camera: return "Camera"
        case .fullDiskAccess: return "Full Disk Access"
        case .automation: return "Automation"
        case .calendars: return "Calendars"
        case .reminders: return "Reminders"
        case .contacts: return "Contacts"
        case .notifications: return "Notifications"
        }
    }

    var detail: String {
        switch self {
        case .accessibility: return "Reads the text you select in any app and puts a result back in its place."
        case .screenRecording: return "For gizmos that take a screenshot or record system audio. Only what you capture."
        case .microphone: return "Dictation, Live and voice notes."
        case .camera: return "Gizmos that take a photo or show the camera."
        case .fullDiskAccess: return "Gizmos that read files other apps keep private, like Mail or Safari history."
        case .automation: return "Gizmos that control other apps with AppleScript. macOS asks once per app."
        case .calendars: return "Gizmos that read or add events."
        case .reminders: return "Gizmos that read or add reminders."
        case .contacts: return "Gizmos that look up people."
        case .notifications: return "Gizmos that tell you when something finished."
        }
    }

    var symbol: String {
        switch self {
        case .accessibility: return "accessibility"
        case .screenRecording: return "rectangle.dashed.badge.record"
        case .microphone: return "mic"
        case .camera: return "camera"
        case .fullDiskAccess: return "internaldrive"
        case .automation: return "gearshape.2"
        case .calendars: return "calendar"
        case .reminders: return "checklist"
        case .contacts: return "person.crop.circle"
        case .notifications: return "bell.badge"
        }
    }

    /// The System Settings pane for this grant.
    var settingsURL: URL {
        let pane: String
        switch self {
        case .accessibility: pane = "Privacy_Accessibility"
        case .screenRecording: pane = "Privacy_ScreenCapture"
        case .microphone: pane = "Privacy_Microphone"
        case .camera: pane = "Privacy_Camera"
        case .fullDiskAccess: pane = "Privacy_AllFiles"
        case .automation: pane = "Privacy_Automation"
        case .calendars: pane = "Privacy_Calendars"
        case .reminders: pane = "Privacy_Reminders"
        case .contacts: pane = "Privacy_Contacts"
        case .notifications:
            return URL(string: "x-apple.systempreferences:com.apple.preference.notifications?id=\(Bundle.main.bundleIdentifier ?? "com.gizmate.app")")!
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!
    }

    /// The lists an app is dragged into. These open PermissionGuide's guide
    /// rather than the bare pane.
    var guide: PermissionGuide.Permission? {
        switch self {
        case .accessibility: return .accessibility
        case .screenRecording: return .screenRecording
        case .fullDiskAccess: return .fullDiskAccess
        default: return nil
        }
    }

    private static var isAppBundle: Bool { Bundle.main.bundleURL.pathExtension == "app" }

    /// Synchronous for everything but notifications, whose status macOS only
    /// hands out asynchronously.
    func status() async -> Status {
        switch self {
        case .accessibility:
            return AXIsProcessTrusted() ? .granted : .denied
        case .screenRecording:
            return CGPreflightScreenCaptureAccess() ? .granted : .denied
        case .microphone:
            return Self.map(AVCaptureDevice.authorizationStatus(for: .audio))
        case .camera:
            return Self.map(AVCaptureDevice.authorizationStatus(for: .video))
        case .fullDiskAccess:
            // ponytail: the person's TCC.db opens only with Full Disk Access.
            let db = NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db"
            return FileHandle(forReadingAtPath: db) != nil ? .granted : .denied
        case .automation:
            return Self.automationStatus(ask: false)
        case .calendars:
            return Self.map(EKEventStore.authorizationStatus(for: .event))
        case .reminders:
            return Self.map(EKEventStore.authorizationStatus(for: .reminder))
        case .contacts:
            switch CNContactStore.authorizationStatus(for: .contacts) {
            case .notDetermined: return .notRequested
            case .denied, .restricted: return .denied
            default: return .granted
            }
        case .notifications:
            // UNUserNotificationCenter.current() aborts outside an .app bundle.
            guard Self.isAppBundle else { return .unknown }
            switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
            case .notDetermined: return .notRequested
            case .denied: return .denied
            default: return .granted
            }
        }
    }

    /// Asks macOS's own dialog while it still can, and otherwise opens the
    /// pane, or the drag guide where the list takes an app.
    @MainActor
    func request() async {
        let current = await status()
        // Outside the .app there is no Info.plist usage string, and macOS kills
        // a process that asks for these without one. The pane still works.
        let canAsk = current == .notRequested && Self.isAppBundle
        switch self {
        case .microphone where canAsk:
            _ = await AVCaptureDevice.requestAccess(for: .audio); return
        case .camera where canAsk:
            _ = await AVCaptureDevice.requestAccess(for: .video); return
        case .calendars where canAsk:
            _ = try? await EKEventStore().requestFullAccessToEvents(); return
        case .reminders where canAsk:
            _ = try? await EKEventStore().requestFullAccessToReminders(); return
        case .contacts where canAsk:
            _ = try? await CNContactStore().requestAccess(for: .contacts); return
        case .notifications where canAsk:
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]); return
        case .automation where current != .granted && current != .denied:
            await Self.askAutomation(); return
        default:
            break
        }
        openSettings()
    }

    /// Opens this permission's pane. For a list an app is dragged into, that is
    /// PermissionGuide's guide: the screen dims but the list, and Gizmate's
    /// icon docks beside System Settings to drag in. Every "Open settings" in
    /// the app comes here. Outside the .app there is no bundle to drag, so the
    /// bare pane opens.
    @MainActor
    func openSettings() {
        guard let guide, Self.isAppBundle else {
            NSWorkspace.shared.open(settingsURL)
            return
        }
        // ponytail: one manager per guide. A kept one polls, and probes a fresh
        // copy of the app every 5 s, for as long as anything is missing.
        let manager = PermissionManager(permissions: [guide])
        // Already on: nothing to drag, so show the pane to turn it off in.
        guard manager.status(of: guide) != .granted else {
            NSWorkspace.shared.open(settingsURL)
            return
        }
        Task { @MainActor in
            await manager.guide(to: guide)
            _ = manager // kept until the guide closes; its poll loop ends after
        }
    }

    private static func map(_ status: AVAuthorizationStatus) -> Status {
        switch status {
        case .authorized: return .granted
        case .notDetermined: return .notRequested
        default: return .denied
        }
    }

    private static func map(_ status: EKAuthorizationStatus) -> Status {
        switch status {
        case .fullAccess, .writeOnly: return .granted
        case .notDetermined: return .notRequested
        default: return .denied
        }
    }

    // Automation is granted per target app. System Events stands in for "the
    // apps a gizmo scripts": it is what most AppleScript ends up talking to.
    private static let systemEvents = "com.apple.systemevents"

    private static func automationStatus(ask: Bool) -> Status {
        var target = AEAddressDesc()
        let id = Array(systemEvents.utf8)
        guard AECreateDesc(typeApplicationBundleID, id, id.count, &target) == noErr else { return .unknown }
        defer { AEDisposeDesc(&target) }
        switch AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, ask) {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notRequested
        default: return .unknown // procNotFound: System Events is not running
        }
    }

    /// Starts System Events if needed, then lets macOS show its consent dialog.
    /// Off the main thread: the call blocks until the person answers.
    private static func askAutomation() async {
        if NSRunningApplication.runningApplications(withBundleIdentifier: systemEvents).isEmpty,
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: systemEvents) {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            _ = try? await NSWorkspace.shared.openApplication(at: url, configuration: config)
        }
        await Task.detached { _ = automationStatus(ask: true) }.value
    }
}
