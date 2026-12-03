import AppKit
import Combine
import Foundation

// MARK: - Onboarding state machine

/// One line on what Gizmate is, then the permissions checklist, and nothing
/// else. Onboarding used to be an intro clip, a four-feature video tour and
/// an engine-choice finale as well; all of that was Nugumi's, and a model is
/// optional now (the agent can set one over MCP). What remains is the one
/// thing a window is needed for: walking the user through two System
/// Settings round-trips. The last step is not here at all: when this window
/// closes, `showMainWindowOnFirstRunIfNeeded` opens the main window on Home,
/// where the person's agent is waiting in the terminal (DESIGN.md §17).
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

    /// Set by the window controller.
    var requestClose: (() -> Void)?
    var closeBeforeSystemDialog: (() -> Void)?
    /// Fired when the user leaves the checklist for good. `skipped` is true
    /// when they pressed "Set up later" with a required permission still
    /// missing, false when both required permissions were granted.
    var onFinished: ((_ skipped: Bool) -> Void)?

    init(mode: Mode) {
        self.mode = mode
    }

    var nextPermission: PermissionKind? {
        if !axTrusted { return .accessibility }
        if !scrTrusted { return .screenRecording }
        return nil
    }

    func refreshPermissions() {
        let ax = AXIsProcessTrusted()
        let scr = CGPreflightScreenCaptureAccess()
        if ax != axTrusted { axTrusted = ax }
        if scr != scrTrusted { scrTrusted = scr }

        // First-run auto-close once both permissions land; review mode stays
        // put so the user can see (and revisit) the granted state.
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
        case nil: return "Ready"
        }
    }

    /// What Gizmate is, in the README's one line, before anything is asked
    /// for. The permissions are the second thing on the window, and the
    /// subtitle is what joins the two: the things the agent makes act on what
    /// is in front of the person, and that is what the two grants are for.
    let titleText = "Gizmate is where the things your agent makes for you live."
    let subtitleText = "They act on what is in front of you, so Gizmate needs two permissions. It reads only what you select or capture."

    var primaryTitle: String {
        switch nextPermission {
        case .accessibility: return "Open Accessibility Settings"
        case .screenRecording: return "Allow Screen Capture"
        case nil: return "Continue"
        }
    }

    let skipTitle = "Set up later"
}
