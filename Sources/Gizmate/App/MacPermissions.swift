import AppKit
import ApplicationServices
import AVFoundation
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
        case .fullDiskAccess: return "Chat summaries read the messages apps keep on this Mac."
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

    /// Panes whose list takes an app dropped onto it (they have a + button).
    /// Only these get the drag panel.
    var acceptsDraggedApp: Bool {
        [.accessibility, .screenRecording, .fullDiskAccess].contains(self)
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
    /// pane, with the drag panel where the list takes an app.
    @MainActor
    func request() async {
        let current = await status()
        // Outside the .app there is no Info.plist usage string, and macOS kills
        // a process that asks for these without one. The pane still works.
        let canAsk = current == .notRequested && Self.isAppBundle
        switch self {
        case .accessibility:
            // Registers the Gizmate row without the stock dialog.
            let probe = [kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: false] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(probe)
        case .screenRecording:
            // Registers the row (and shows the stock dialog the first time).
            _ = CGRequestScreenCaptureAccess()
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

    /// Opens this permission's pane, and the drag panel beside it when the
    /// pane's list takes an app. Every "Open settings" in the app comes here.
    @MainActor
    func openSettings() {
        NSWorkspace.shared.open(settingsURL)
        if acceptsDraggedApp, Self.isAppBundle { PermissionDragPanel.show(for: self) }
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

// MARK: - Drag panel

/// The small window that sits under System Settings while one of its lists is
/// open, holding Gizmate's icon to drag into that list. Dropping an app there
/// adds it switched on, which is shorter than finding Gizmate in a file dialog.
/// It follows the System Settings window, and closes once the grant lands or
/// System Settings goes away.
@MainActor
enum PermissionDragPanel {
    private static var panel: NSPanel?
    private static var timer: Timer?

    static func show(for permission: MacPermission) {
        close()
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 92),
            styleMask: [.nonactivatingPanel, .fullSizeContentView, .borderless],
            backing: .buffered,
            defer: false
        )
        panel.level = .floating
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: PermissionDragView(permission: permission, onClose: close))
        self.panel = panel

        var seenSettings = false
        var ticks = 0
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            Task { @MainActor in
                ticks += 1
                if let frame = settingsWindowFrame() {
                    seenSettings = true
                    place(below: frame)
                    if !panel.isVisible { panel.orderFrontRegardless() }
                } else if seenSettings || ticks > 40 {
                    // System Settings closed, or never came up in 10 s.
                    close()
                    return
                }
                // Each tick costs one cheap synchronous check; notifications
                // never get here (no drag panel for them).
                if ticks % 4 == 0, await permission.status() == .granted { close() }
            }
        }
    }

    static func close() {
        timer?.invalidate()
        timer = nil
        panel?.orderOut(nil)
        panel = nil
    }

    /// Under the window, centred, or inside its bottom edge when there is no
    /// room below it on that screen.
    private static func place(below window: NSRect) {
        guard let panel else { return }
        let size = panel.frame.size
        let screen = NSScreen.screens.first { $0.frame.intersects(window) }?.visibleFrame ?? window
        var origin = NSPoint(x: window.midX - size.width / 2, y: window.minY - size.height - 10)
        if origin.y < screen.minY { origin.y = window.minY + 16 }
        origin.x = min(max(origin.x, screen.minX + 8), screen.maxX - size.width - 8)
        if panel.frame.origin != origin { panel.setFrameOrigin(origin) }
    }

    /// System Settings' main window in AppKit coordinates. Window bounds come
    /// without Screen Recording; only titles need it.
    private static func settingsWindowFrame() -> NSRect? {
        guard let pid = NSRunningApplication
            .runningApplications(withBundleIdentifier: "com.apple.systempreferences").first?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return nil }
        let rects = list.compactMap { info -> CGRect? in
            guard info[kCGWindowOwnerPID as String] as? pid_t == pid,
                  info[kCGWindowLayer as String] as? Int == 0,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary else { return nil }
            return CGRect(dictionaryRepresentation: bounds)
        }
        guard let cg = rects.max(by: { $0.width * $0.height < $1.width * $1.height }), cg.width > 200,
              let primary = NSScreen.screens.first else { return nil }
        // CoreGraphics counts y down from the primary screen's top.
        return NSRect(x: cg.minX, y: primary.frame.maxY - cg.maxY, width: cg.width, height: cg.height)
    }
}

private struct PermissionDragView: View {
    let permission: MacPermission
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            AppIconDragSource()
                .frame(width: 56, height: 56)
                .padding(6)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                )
            VStack(alignment: .leading, spacing: 3) {
                Text("Drag Gizmate into the list above")
                    .font(.system(size: 13, weight: .semibold))
                Text("It is added to \(permission.title) and switched on.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(12)
        .frame(width: 400, height: 92)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
        .environment(\.colorScheme, .dark)
    }
}

/// Gizmate's icon as a real file drag of the app bundle: what Finder would
/// hand System Settings if the person dragged it from Applications.
private struct AppIconDragSource: NSViewRepresentable {
    func makeNSView(context: Context) -> DragView { DragView() }
    func updateNSView(_ nsView: DragView, context: Context) {}

    final class DragView: NSView, NSDraggingSource {
        private let url = Bundle.main.bundleURL
        private lazy var icon = NSWorkspace.shared.icon(forFile: url.path)

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override var mouseDownCanMoveWindow: Bool { false }
        override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }

        override func draw(_ dirtyRect: NSRect) { icon.draw(in: bounds) }

        override func mouseDown(with event: NSEvent) {
            let item = NSDraggingItem(pasteboardWriter: url as NSURL)
            item.setDraggingFrame(bounds, contents: icon)
            beginDraggingSession(with: [item], event: event, source: self)
        }

        func draggingSession(_ session: NSDraggingSession,
                             sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
            context == .outsideApplication ? [.copy, .generic, .link] : []
        }
    }
}
