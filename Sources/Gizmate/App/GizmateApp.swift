import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreServices
import CoreText
import CryptoKit
import Combine
import Darwin
import Foundation
import ServiceManagement
import Sparkle
import SwiftUI
import UserNotifications
import Vision

@main
@MainActor
final class GizmateApp: NSObject, NSApplicationDelegate {
    var statusItem: NSStatusItem?
    var mouseMonitor: Any?
    var keyboardMonitor: Any?
    /// Selections made inside our own docks — see `startDockSelectionMonitor`.
    var dockSelectionObserver: Any?
    var dockSelectionTimer: Timer?
    var lastLeftMouseDownLocation: NSPoint?
    /// Pasteboard changeCount at the start of the current selection gesture.
    /// If it advances before the clipboard fallback runs, the frontmost app
    /// copied on its own (copy-on-select TUIs, click-to-copy sites) — that
    /// copy is the selection and must survive on the clipboard.
    var lastMouseDownPasteboardChangeCount: Int?
    var lastMouseDownDragPasteboardChangeCount: Int?
    var lastMouseDownWindowNumber: Int?
    var lastMouseDownWindowBounds: CGRect?
    /// Per-bundle count of consecutive selection-gesture attempts that returned
    /// no readable text. Apps like KakaoTalk expose neither AX text attributes
    /// nor a working Cmd+C path, so the floating bar silently never appears —
    /// this counter lets us surface a one-time hint pointing users at
    /// Screenshot Translation instead.
    var unreadableSelectionFailureCounts: [String: Int] = [:]
    static let unreadableSelectionFailureThreshold = 3
    static let unreadableSelectionHintShownDefaultsKey = "unreadableSelectionHintShownBundles"
    let selectionReader = SelectionReader()
    private let ollamaBaseURL = LLMBackendFactory.ollamaBaseURL
    var currentBackend: any LLMBackend {
        backend(for: textModelID)
    }
    var askBackend: any LLMBackend {
        backend(for: askGizmateModelID)
    }
    /// The heavy tier. Separate from `askBackend` because building a gizmo and
    /// holding a conversation are not the same weight of work, and because the
    /// conversation's tier is filtered to models that can read a picture — a
    /// requirement the builder does not have and was being narrowed by anyway.
    var deepBackend: any LLMBackend {
        backend(for: deepModelID)
    }

    private func backend(for modelID: String) -> any LLMBackend {
        LLMBackendFactory.backend(for: modelID)
    }

    var translateButtonController: FloatingTranslateButtonController?
    /// The capsule `gizmate.ask` borrows for one typed line.
    var toolPromptController: AskPromptController?
    let gizmoCaptureProvenance = GizmoCaptureProvenance()
    /// The red pen over the screen, for screenshot('draw') and markup.
    var gizmoDrawingOverlay: AskDrawingOverlayController?
    /// The shapes `gizmate.annotate` draws over the screen; Esc clears them.
    var gizmoAnnotationOverlay: AskAnnotationOverlayController?
    /// True while a cloud sign-in flow (ChatGPT or Claude) is on screen.
    /// Suspends the mouse/Cmd+A selection auto-readers so they don't fire
    /// synthetic ⌘+C at the sign-in page on every click — which makes macOS beep
    /// when there's nothing to copy. Set around the login alerts' `present()`.
    var isCloudSignInActive = false
    var globalHotKeys: [GlobalHotKey] = []
    lazy var dictationController: DictationController = {
        let controller = DictationController()
        controller.onMissingAPIKey = { [weak self] in self?.presentLiveTranslationAPIKeyAlert(feature: "Dictation") }
        controller.onMicrophonePermissionDenied = { [weak self] in self?.presentMicrophonePermissionAlert() }
        return controller
    }()
    var modifierDetectors: [DoubleModifierPressDetector] = []
    var mouseButtonMonitors: [MouseButtonShortcutMonitor] = []
    var trackpadTapMonitors: [TrackpadTapShortcutMonitor] = []
    /// The quick menu's transient hub: a floating button spawned at the
    /// cursor whose ring is opened immediately (see `toggleQuickMenuRing`).
    var quickMenuButton: FloatingTranslateButtonController?
    var shortcutRecorderWindowController: ShortcutRecorderWindowController?
    var lastReplacementSourcePID: pid_t?
    let analyticsClient = AnalyticsClient()
    let snippetsStore = SnippetsStore()
    let notesStore = NotesStore()
    let dockStore = DockStore()
    /// One per edge, built in `startDocks()`.
    var dockControllers: [EdgeDockController] = []
    lazy var bootstrap: OllamaBootstrap = OllamaBootstrap(
        baseURL: ollamaBaseURL,
        models: LLMModel.ollamaModels
    )
    var snippetsWindowController: SnippetsWindowController?
    var mainWindowController: MainWindowController?
    /// Ollama model whose pull the user kicked off from the Providers setup card.
    /// When it finishes we promote it to the everyday-text default once, mirroring
    /// the retired onboarding window's `onOllamaReady` behavior.
    var pendingOllamaAutoSelectID: String?
    var accessibilityTrustTimer: Timer?
    var screenRecordingTrustTimer: Timer?

    struct WindowSharingSnapshot {
        let window: NSWindow
        let sharingType: NSWindow.SharingType
    }
    var onboardingWindowController: OnboardingWindowController?
    private var lastObservedModelReadyState: [String: BootstrapStepStatus] = [:]
    lazy var updaterController: SPUStandardUpdaterController? = {
        guard isRunningFromAppBundle else { return nil }
        return SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: self
        )
    }()
    /// Set by Sparkle's gentle-reminder path when a *scheduled* background check
    /// finds an update. Drives the sidebar badge + menu-bar item instead of the
    /// modal. nil = no pending update. Cleared once the user acts on it.
    var availableUpdate: SUAppcastItem?

    // MARK: - Custom app → category assignments

    private static let customAppAssignmentsKey = "customAppAssignmentsV1"
    private static let suppressedBuiltInAppsKey = "suppressedBuiltInAppsV1"

    func customAppAssignments() -> [CustomAppAssignment] {
        guard let data = UserDefaults.standard.data(forKey: Self.customAppAssignmentsKey),
              let list = try? JSONDecoder().decode([CustomAppAssignment].self, from: data)
        else { return [] }
        return list
    }

    func saveCustomAppAssignments(_ list: [CustomAppAssignment]) {
        if let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: Self.customAppAssignmentsKey)
        }
        syncAppClassifierOverrides()
    }

    func suppressedBuiltInApps() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: Self.suppressedBuiltInAppsKey) ?? [])
    }

    private func saveSuppressedBuiltInApps(_ ids: Set<String>) {
        UserDefaults.standard.set(Array(ids), forKey: Self.suppressedBuiltInAppsKey)
        syncAppClassifierOverrides()
    }

    /// Push persisted assignments into the classifier's static lookup so the live
    /// rewrite path (`AppCategoryClassifier.category(for:)`) honors them.
    func syncAppClassifierOverrides() {
        var overrides: [String: AppCategory] = [:]
        for assignment in customAppAssignments() {
            overrides[assignment.bundleID] = assignment.category
        }
        AppCategoryClassifier.userOverrides = overrides
        AppCategoryClassifier.suppressedBuiltIns = suppressedBuiltInApps()
    }

    func addCustomApp(bundleID: String, name: String, category: AppCategory) {
        var list = customAppAssignments().filter { $0.bundleID != bundleID }
        list.append(CustomAppAssignment(bundleID: bundleID, name: name, category: category))
        saveCustomAppAssignments(list)
        // If the user re-adds a previously-removed built-in, un-suppress it.
        if AppCategoryClassifier.bundleIDMap[bundleID] != nil {
            var suppressed = suppressedBuiltInApps()
            suppressed.remove(bundleID)
            saveSuppressedBuiltInApps(suppressed)
        }
    }

    /// Removes an app from its category. Built-in mapped apps are suppressed (so they
    /// stop auto-classifying); user-added apps are deleted outright.
    func removeApp(bundleID: String) {
        if customAppAssignments().contains(where: { $0.bundleID == bundleID }) {
            saveCustomAppAssignments(customAppAssignments().filter { $0.bundleID != bundleID })
        }
        if AppCategoryClassifier.bundleIDMap[bundleID] != nil {
            var suppressed = suppressedBuiltInApps()
            suppressed.insert(bundleID)
            saveSuppressedBuiltInApps(suppressed)
        }
    }

    static func main() {
        let app = NSApplication.shared
        let delegate = GizmateApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Gizmate is a dark-only design (white ink on dark glass everywhere). Pin
        // the whole app to dark so windows/panels render correctly even when macOS
        // is in light mode — otherwise the system serves a light material and the
        // white text on the floating Ask Gizmate panels becomes invisible. This is
        // the single source of truth; the per-window .darkAqua pins are redundant.
        NSApp.appearance = NSAppearance(named: .darkAqua)

        // A picture dropped on a note's title lands on the card, not as a path
        // in the title. See `PlainTextView.trimFieldEditorDrops`.
        PlainTextView.trimFieldEditorDrops()

        // Every dialog AppKit draws for us — NSAlert, the About panel, user
        // notifications — falls back to the application icon. Under `swift run`
        // there is no bundle, so that fallback is the generic placeholder, which
        // AppKit renders as a blue folder. Point it at the shipped artwork once
        // and all of them are branded, instead of setting `.icon` per alert.
        if let icon = BrandMark.appIcon {
            NSApp.applicationIconImage = icon
        }

        // Developer switch: GIZMATE_FIRST_RUN=1 clears the first-run flags so
        // the install experience (permissions → main window on Providers)
        // replays on this launch. TCC permissions can't be revoked from here —
        // use `tccutil reset` for full fidelity.
        // Developer switch: GIZMATE_OPEN_WINDOW=tools (any section's raw value)
        // opens the main window on that page, so a page can be checked with a
        // screenshot and no pointer.
        if let raw = ProcessInfo.processInfo.environment["GIZMATE_OPEN_WINDOW"], let section = MainWindowSection(rawValue: raw) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.presentMainWindow(section: section) }
        }
        // And GIZMATE_OPEN_URL=gizmate://run/<id> presses a gizmo once its library has loaded.
        if let raw = ProcessInfo.processInfo.environment["GIZMATE_OPEN_URL"], let url = URL(string: raw) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { WebGizmos.shared.openURL(url) }
        }
        if ProcessInfo.processInfo.environment["GIZMATE_FIRST_RUN"] == "1" {
            for key in [
                "mainWindowAutoShownV1",
                "permissionsOnboarding.screenCaptureRequested",
                "didSetDefaultLoginItemV1",
            ] {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        // AX default messaging timeout is 6s. Parameterized calls (e.g.
        // kAXBoundsForRangeParameterizedAttribute) can stall the main thread
        // when an unsupported app responds slowly. Cap it.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 1.5)
        setupStatusItem()
        installMainMenu()
        statusItem?.isVisible = !invisibilityModeEnabled
        InvisibilityState.applyToAllOpenWindows()
        requestAccessibilityPermissionIfNeeded()
        requestScreenRecordingPermissionIfNeeded()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            self?.presentPermissionsWindowIfNeeded()
        }
        startMouseMonitor()
        startKeyboardMonitor()
        startDockSelectionMonitor()
        applySelectionDisplayMode()
        syncAppClassifierOverrides()
        startDocks()
        WebGizmos.shared.start(app: self)
        // After the gizmos load: a gizmo's own key is registered only for gizmos already in the list.
        setupGlobalHotKeys()
        SettingsFile.shared.start(app: self)
        setupBootstrap()
        // Refresh the API-key providers' + Claude Code model catalogs and the
        // ChatGPT/Codex catalog (best-effort, cached). Codex previously only
        // refreshed on fresh login, so an existing session never saw catalog
        // changes until re-login — mirror the cloud refresh at every launch.
        Task.detached {
            // The CLIs are found through the login shell's PATH; read it first.
            CLITools.readShellPATH()
            await MainActor.run { CLIStatus.shared.refresh() }
            await CloudModelDiscovery.refreshAll()
        }
        Task.detached { await CodexModelDiscovery.refreshFromAPI() }
        _ = updaterController
        analyticsClient.trackInstallIfNeeded()
        analyticsClient.track(.appLaunched, properties: permissionStatusProperties(
            accessibilityTrusted: AXIsProcessTrusted(),
            screenRecordingTrusted: CGPreflightScreenCaptureAccess()
        ))
        reconcilePermissionAnalyticsAtLaunch()
        enableLaunchAtLoginByDefaultIfNeeded()
        showMainWindowOnFirstRunIfNeeded()
    }

    /// First launch from the app bundle registers Gizmate as a login item so the
    /// user never has to re-open it from Applications. One-time and flag-guarded,
    /// so a later manual toggle-off in Settings sticks (we never re-enable).
    @MainActor
    private func enableLaunchAtLoginByDefaultIfNeeded() {
        guard isRunningFromAppBundle else { return }
        let key = "didSetDefaultLoginItemV1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        LaunchAtLogin.set(true)
    }

    /// Opens the main window once after install, on Home: the person's own
    /// agent in ~/Gizmos is where tools get made. While the onboarding window is up this
    /// defers WITHOUT consuming the flag — the onboarding close handler calls
    /// it again, so the main window appears only after the permissions, never
    /// side by side with them.
    @MainActor
    func showMainWindowOnFirstRunIfNeeded() {
        let key = "mainWindowAutoShownV1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard let self,
                  self.onboardingWindowController == nil
            else { return }
            UserDefaults.standard.set(true, forKey: key)
            self.presentMainWindow(section: .home)
        }
    }

    /// Wires the engine checks and nothing more. This used to also open the
    /// main window on Providers 800 ms into every launch that had no model
    /// ready, the same finale as above on every launch instead of the first;
    /// Settings › Models states the engine's status for whoever goes looking.
    private func setupBootstrap() {
        wireBootstrap()
    }

    private func wireBootstrap() {
        bootstrap.onChange = { [weak self] state in
            self?.handleBootstrapStateChange(state)
        }
        bootstrap.refresh()
    }

    @MainActor
    func onModelSelectionChanged(for scope: ModelUseScope) {
        bootstrap.refresh()
        guard scope == .fast else { return }
        Task { @MainActor [weak self] in
            // After the check, not 0.8 s into it: a refresh still probing every
            // installed model reads a ready model as not ready, and the Settings
            // window this opened started the refreshes that cancelled it (N1).
            await self?.bootstrap.settled()
            guard let self else { return }
            if !self.bootstrap.isReady(for: self.textModelID) {
                self.presentEngineSetup()
            }
        }
    }

    @MainActor
    private func handleBootstrapStateChange(_ state: BootstrapState) {
        let currentID = textModelID
        let previous = lastObservedModelReadyState[currentID] ?? .unknown
        let current = state.modelReady(for: currentID)
        if case .working = previous, case .ok = current {
            postTranslatorReadyNotification()
        }
        // Any model that just became ready can satisfy an engine preset —
        // e.g. a slot stuck on a broken factory default heals the moment
        // gpt-oss:20b / Gemma finishes installing (or is discovered already
        // installed on first refresh).
        let anyBecameReady = ModelReadyTransition.anyBecameReady(
            previous: lastObservedModelReadyState, current: state.modelReady)
        lastObservedModelReadyState = ModelReadyTransition.merge(
            into: lastObservedModelReadyState, current: state.modelReady)
        // A pull the user started from the Providers setup card just finished —
        // promote it to the everyday-text default, once. Runs before the
        // preset so an explicit pull wins the text slot.
        if let pendingID = pendingOllamaAutoSelectID,
           case .ok = state.modelReady(for: pendingID) {
            pendingOllamaAutoSelectID = nil
            applyModelSelection(pendingID, for: .fast)
        }
        if anyBecameReady {
            applyEnginePreset(.ollama)
        }
        mainWindowController?.bridge.refreshFromHost()
    }

    @MainActor
    private func postTranslatorReadyNotification() {
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                Self.deliverTranslatorReadyNotification()
            case .notDetermined:
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    if granted {
                        Self.deliverTranslatorReadyNotification()
                    }
                }
            case .denied:
                break
            @unknown default:
                break
            }
        }
    }

    nonisolated private static func deliverTranslatorReadyNotification() {
        let content = UNMutableNotificationContent()
        content.title = "Gizmate is ready"
        content.body = "The translator finished downloading. Press your shortcut or select text to start."
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "gizmate.translator.ready.\(Date().timeIntervalSince1970)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }

    /// Launching the app again from /Applications while it's already running
    /// lands here (macOS sends a reopen event to the running instance). With
    /// the menu bar icon hidden this is the only way back into the app, so
    /// always surface a window: onboarding if the tour is still up, otherwise
    /// the main window.
    @MainActor
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Ignore the reopen our own panels trigger when they activate the app to
        // take focus — only a genuine Dock/Finder relaunch should surface a window.
        if SelfActivationGuard.isSuppressing { return false }
        if let onboardingWindowController {
            onboardingWindowController.presentAndActivate()
        } else {
            presentMainWindow()
        }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let mouseMonitor {
            NSEvent.removeMonitor(mouseMonitor)
        }
        if let keyboardMonitor {
            NSEvent.removeMonitor(keyboardMonitor)
        }
        modifierDetectors.forEach { $0.stop() }
        modifierDetectors.removeAll()
        globalHotKeys.forEach { $0.unregister() }
        accessibilityTrustTimer?.invalidate()
        accessibilityTrustTimer = nil
        screenRecordingTrustTimer?.invalidate()
        screenRecordingTrustTimer = nil
    }

    var lastAccessibilitySelectionPromptAt: Date?
}
