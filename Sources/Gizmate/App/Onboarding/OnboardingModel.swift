import AppKit
import Combine
import Foundation

// MARK: - Onboarding state machine

/// The permissions checklist, and nothing else. Onboarding used to be an
/// intro clip, a four-feature video tour and an engine-choice finale as well;
/// all of that was Nugumi's, and the main window already does the engine
/// choice (`showMainWindowOnFirstRunIfNeeded` lands on Providers when no model
/// is ready). What remains is the one thing a window is needed for: walking
/// the user through two System Settings round-trips.
@MainActor
final class OnboardingModel: ObservableObject {
    /// `.firstRun` auto-closes once both required permissions land; `.review`
    /// (opened from Help) always shows status and never closes itself — the
    /// user looks around and leaves when they want.
    enum Mode {
        case firstRun
        case review
    }

    let mode: Mode

    @Published var axTrusted = AXIsProcessTrusted()
    @Published var scrTrusted = CGPreflightScreenCaptureAccess()
    /// Full Disk Access is optional — unlike `axTrusted`/`scrTrusted`, nothing
    /// in this model ever gates first-run completion or auto-close on it.
    @Published var fdaGranted = false

    /// Set by the window controller.
    var requestClose: (() -> Void)?
    var closeBeforeSystemDialog: (() -> Void)?
    /// Fired when the user leaves the checklist for good. `skipped` is true
    /// when they pressed "Set up later" with a required permission still
    /// missing, false when both required permissions were granted.
    var onFinished: ((_ skipped: Bool) -> Void)?

    private let fullDiskAccessProbe: @Sendable () async -> Bool
    private var fullDiskAccessProbeTask: Task<Void, Never>?

    init(
        mode: Mode,
        fullDiskAccessProbe: @escaping @Sendable () async -> Bool = {
            await FullDiskAccessProbe.isGranted()
        }
    ) {
        self.mode = mode
        self.fullDiskAccessProbe = fullDiskAccessProbe
        refreshFullDiskAccessStatus()
    }

    var nextPermission: PermissionKind? {
        if !axTrusted { return .accessibility }
        if !scrTrusted { return .screenRecording }
        if !fdaGranted { return .fullDiskAccess }
        return nil
    }

    func refreshPermissions() {
        let ax = AXIsProcessTrusted()
        let scr = CGPreflightScreenCaptureAccess()
        if ax != axTrusted { axTrusted = ax }
        if scr != scrTrusted { scrTrusted = scr }
        refreshFullDiskAccessStatus()

        // First-run auto-close once both REQUIRED permissions land; review
        // mode stays put so the user can see (and revisit) the granted state.
        // Full Disk Access is optional and deliberately excluded here — this
        // must never wait on it (it has no OS-prompted flow and many users
        // will simply never grant it).
        if mode == .firstRun, ax, scr {
            finish(skipped: false)
        }
    }

    func primaryAction() {
        refreshTrustFlags()
        switch nextPermission {
        case .accessibility:
            openAccessibilitySettings()
        case .screenRecording:
            openScreenRecordingSettings()
        case .fullDiskAccess:
            openFullDiskAccessSettings()
        case nil:
            finish(skipped: false)
        }
    }

    /// "Set up later". Permissions are optional: the clipboard path covers a
    /// missing Accessibility grant, and screen capture simply asks again when
    /// it is first used — so declining must not strand anyone here.
    func skipAction() {
        finish(skipped: !(axTrusted && scrTrusted))
    }

    private func finish(skipped: Bool) {
        onFinished?(skipped)
        requestClose?()
    }

    private func refreshTrustFlags() {
        axTrusted = AXIsProcessTrusted()
        scrTrusted = CGPreflightScreenCaptureAccess()
        refreshFullDiskAccessStatus()
    }

    /// TCC-protected directory enumeration can block inside `open(2)` for a
    /// packaged app. Keep it off the main actor and coalesce the 1-second UI
    /// poll so one slow check cannot create an unbounded queue of checks.
    private func refreshFullDiskAccessStatus() {
        guard fullDiskAccessProbeTask == nil else { return }
        let probe = fullDiskAccessProbe
        fullDiskAccessProbeTask = Task { [weak self] in
            let granted = await probe()
            guard let self, !Task.isCancelled else { return }
            self.fullDiskAccessProbeTask = nil
            if granted != self.fdaGranted {
                self.fdaGranted = granted
            }
        }
    }

    private func openAccessibilitySettings() {
        // Re-probe (prompt: false) so the Gizmate row exists in the list even
        // if permissions were reset (tccutil) while the app is running.
        let probe = [kAXTrustedCheckOptionPrompt.takeRetainedValue() as String: false] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(probe)
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        closeBeforeSystemDialog?()
        NSWorkspace.shared.open(url)
    }

    private func openFullDiskAccessSettings() {
        // Deliberately does NOT call closeBeforeSystemDialog(): that hides the
        // window in anticipation of a "trust watcher" (GizmateApp+Permissions.swift) re-presenting
        // it once the permission lands — a mechanism that only exists for
        // Accessibility/Screen Recording. Full Disk Access has no equivalent
        // watcher and never restarts the app, so closing here would leave
        // onboarding gone with nothing to bring it back. Instead, leave the
        // window open — its own 1s poll (refreshPermissions) picks up the
        // change live once the user flips the toggle in System Settings.
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        NSWorkspace.shared.open(url)
    }

    private func openScreenRecordingSettings() {
        // macOS shows the stock "would like to record" dialog only ONCE per
        // app: after that, CGRequestScreenCaptureAccess() is a silent no-op
        // and the user would be left staring at nothing. So request the
        // system prompt only the first time; afterwards open the Privacy &
        // Security pane directly so there's always visible next UI.
        let requestedOnceKey = "permissionsOnboarding.screenCaptureRequested"
        let needsSystemPrompt = !CGPreflightScreenCaptureAccess()
            && !UserDefaults.standard.bool(forKey: requestedOnceKey)
        closeBeforeSystemDialog?()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            UserDefaults.standard.set(true, forKey: requestedOnceKey)
            // Always request: beyond the one-time stock dialog, this call is
            // what REGISTERS Gizmate in the Screen Recording list. After a TCC
            // reset the UserDefaults flag still says "already asked" — without
            // re-requesting, the user opens Settings and there is no Gizmate
            // row to toggle at all.
            _ = CGRequestScreenCaptureAccess()
            if !needsSystemPrompt {
                let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!
                NSWorkspace.shared.open(url)
            }
        }
    }

    // MARK: Display strings

    var stageText: String {
        switch nextPermission {
        case .accessibility: return "Step 1 of 2"
        case .screenRecording: return "Step 2 of 2"
        case .fullDiskAccess: return "Optional"
        case nil: return "Ready"
        }
    }

    let titleText = "Give Gizmate the access it needs"
    let subtitleText = "Gizmate only reads what you explicitly select or capture."

    var primaryTitle: String {
        switch nextPermission {
        case .accessibility: return "Open Accessibility Settings"
        case .screenRecording: return "Allow Screen Capture"
        case .fullDiskAccess: return "Open Full Disk Access Settings"
        case nil: return "Continue"
        }
    }

    let skipTitle = "Set up later"
}
