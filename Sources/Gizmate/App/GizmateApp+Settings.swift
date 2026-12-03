import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreServices
import CoreText
import CryptoKit
import Darwin
import Foundation
import ServiceManagement
import Sparkle
import SwiftUI
import UserNotifications
import Vision

extension GizmateApp {
    @MainActor
    @objc private func resetSettings() {
        Task {
            let response = await GizmateAlertController(
                title: "Reset settings?",
                message: "This restores languages, writing styles, display, models and keyboard shortcuts. Your gizmos, their arrangement, notes, snippets, dictionary and saved API keys stay unchanged.",
                primaryButtonTitle: "Reset",
                secondaryButtonTitle: "Cancel"
            ).present()
            guard response == .alertFirstButtonReturn else {
                return
            }

            resetSettingsToDefaults()
        }
    }

    @MainActor
    private func resetSettingsToDefaults() {
        let previousTextModelID = textModelID
        let previousAskModelID = askGizmateModelID
        let defaults = UserDefaults.standard
        [
            "targetLanguageID",
            "draftTargetLanguageID",
            "writingToggleAlternateID",
            "writingToggleLanguageAID",        // legacy quick-switch A/B pair
            "writingToggleLanguageBID",
            "floatingButtonDefaultMode",
            "selectionDisplayMode",
            "liveTranslationSource",            // live captions: audio source + show-original
            "liveTranslationShowSource",
            "customAppAssignmentsV1",           // per-app modes (re-synced below)
            "suppressedBuiltInAppsV1",
            ModelUseScope.fast.defaultsKey,
            ModelUseScope.standard.defaultsKey,
            ModelUseScope.deep.defaultsKey,
            ModelUseScope.fast.thinkingDefaultsKey,
            ModelUseScope.standard.thinkingDefaultsKey,
            ModelUseScope.deep.thinkingDefaultsKey,
            "selectedOllamaModel",
            "thinkingLevel",
            "cleanupLevel",              // retired Auto Cleanup; cleared so a reset
                                        // still sweeps it off old installs
            "genZMode",                         // retired global toggle; cleared so a
                                                // reset still sweeps it off old installs
            "replacementMode",
            InvisibilityState.defaultsKey,
            InvisibilityState.firstRunShownKey,
            NotesAccess.defaultsKey,
            SpeechOut.usesOpenAIKey,
        ].forEach { defaults.removeObject(forKey: $0) }

        for category in AppCategory.allCases {
            defaults.removeObject(forKey: "writingStyle.\(category.rawValue)")
        }
        syncAppClassifierOverrides()   // clear the static per-app overrides cache live

        GlobalShortcutStore.resetToDefaults(defaults: defaults)
        shortcutRecorderWindowController?.close()
        refreshStatusBarIcon()
        applySelectionDisplayMode()
        setupGlobalHotKeys()
        statusItem?.isVisible = true
        InvisibilityState.applyToAllOpenWindows()

        if textModelID != previousTextModelID {
            onModelSelectionChanged(for: .fast)
        }
        if askGizmateModelID != previousAskModelID {
            onModelSelectionChanged(for: .standard)
        }

        mainWindowController?.bridge.refreshFromHost()
    }
}

extension GizmateApp {
    /// Brings up one dock per edge and points the shared hover monitor at them.
    ///
    /// The docks are built against `self` rather than `GizmateSettingsBridge`:
    /// the bridge belongs to `MainWindowController` and dies with the main
    /// window, while a dock has to work when no window is open at all.
    @MainActor
    func startDocks() {
        dockControllers = DockEdge.allCases.map { EdgeDockController(edge: $0, store: dockStore) }
        dockStore.onChange = { [weak self] in
            self?.dockControllers.forEach { $0.rebuild() }
        }
        DockHoverMonitor.shared.onMove = { [weak self] point in
            self?.dockControllers.forEach { $0.pointerMoved(to: point) }
        }
        DockHoverMonitor.shared.start()

        guard ProcessInfo.processInfo.environment["GIZMATE_DOCK_DEBUG"] != nil else { return }
        let controllers = dockControllers
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            for controller in controllers {
                await controller.debugRevealCycle(times: 4)
            }
        }
    }
}

extension GizmateApp: SettingsHost {
    var snippets: SnippetsStore { snippetsStore }
    var notes: NotesStore { notesStore }
    var isAppBundle: Bool { isRunningFromAppBundle }
    var appVersionString: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0"
    }
    var availableUpdateVersion: String? { availableUpdate?.displayVersionString }
    /// Resume the pending update session — Sparkle re-focuses the found update
    /// and shows its standard install dialog (release notes + Install).
    func installAvailableUpdate() { checkForUpdates() }

    func cloudProviderHasCredentials(_ provider: CloudProvider) -> Bool {
        provider.hasCredentials
    }

    var bootstrapState: BootstrapState { bootstrap.state }
    func refreshBootstrap() {
        bootstrap.refresh()
        CLIStatus.shared.refresh()
    }
    var ollamaModels: [OllamaModelOption] { bootstrap.models }

    func makeSettingsSnapshot() -> SettingsSnapshot {
        var styles: [AppCategory: WritingStyle] = [:]
        for category in AppCategory.allCases {
            styles[category] = writingStyle(for: category)
        }
        var shortcuts: [GlobalShortcutAction: GlobalShortcut] = [:]
        for action in GlobalShortcutAction.allCases {
            shortcuts[action] = shortcut(for: action)
        }
        return SettingsSnapshot(
            targetLanguage: targetLanguage,
            draftTargetLanguage: draftTargetLanguage,
            writingToggleAlternate: writingToggleAlternate,
            selectionDisplayMode: selectionDisplayMode,
            invisibilityEnabled: invisibilityModeEnabled,
            notesAccessEnabled: NotesAccess.isEnabled,
            speechUsesOpenAI: SpeechOut.usesOpenAI,
            launchAtLogin: isRunningFromAppBundle && LaunchAtLogin.isEnabled,
            writingStyles: styles,
            textModelID: textModelID,
            askGizmateModelID: askGizmateModelID,
            deepModelID: deepModelID,
            textThinkingLevel: textThinkingLevel,
            askGizmateThinkingLevel: askGizmateThinkingLevel,
            deepThinkingLevel: deepThinkingLevel,
            shortcuts: shortcuts,
            gizmoShortcuts: GizmoShortcutStore.assignments(ids: Array(WebGizmos.shared.gizmos.keys)),
            appsByCategory: appsByCategory(),
            aboutYou: UserAboutContext.text
        )
    }

    private static let appsMigratedKey = "appCategoryDefaultsMigratedV1"

    /// One-time: fold the built-in `bundleIDMap` defaults into the persisted
    /// assignment list (installed apps only, de-duplicated by name). After this the
    /// strip is built purely from the persisted list, so hardcoded defaults can no
    /// longer collide with user edits — which is what produced duplicate icons (two
    /// Telegram bundle IDs) and apps re-appearing after add/remove.
    private func migrateDefaultAppsIfNeeded() {
        guard !UserDefaults.standard.bool(forKey: Self.appsMigratedKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.appsMigratedKey)

        var list = customAppAssignments()
        var seenBundles = Set(list.map(\.bundleID))
        var seenNames = Set(list.map { $0.name.lowercased() })
        let suppressed = suppressedBuiltInApps()

        for (bundleID, category) in AppCategoryClassifier.bundleIDMap.sorted(by: { $0.key < $1.key }) {
            guard !suppressed.contains(bundleID),
                  !seenBundles.contains(bundleID),
                  let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
            else { continue }
            let name = FileManager.default.displayName(atPath: url.path)
                .replacingOccurrences(of: ".app", with: "")
            guard !seenNames.contains(name.lowercased()) else { continue }
            seenBundles.insert(bundleID)
            seenNames.insert(name.lowercased())
            list.append(CustomAppAssignment(bundleID: bundleID, name: name, category: category))
        }
        saveCustomAppAssignments(list)
    }

    /// Apps shown per category in the Style page — built purely from the persisted
    /// assignment list (defaults migrated in once), de-duplicated by app name so the
    /// same app never shows twice. Icons are resolved lazily in the UI by bundle ID.
    private func appsByCategory() -> [AppCategory: [AppRef]] {
        migrateDefaultAppsIfNeeded()
        var result: [AppCategory: [AppRef]] = [:]
        for category in AppCategory.allCases { result[category] = [] }

        var seenNames: Set<String> = []
        for assignment in customAppAssignments() {
            let nameKey = assignment.name.lowercased()
            guard !seenNames.contains(nameKey) else { continue }
            seenNames.insert(nameKey)
            result[assignment.category, default: []].append(
                AppRef(bundleID: assignment.bundleID, name: assignment.name, isBuiltIn: false)
            )
        }
        for category in result.keys {
            result[category]?.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        return result
    }

    /// Presents an open panel scoped to applications so the user can assign any
    /// installed app to a Style category.
    @MainActor
    private func presentAppPicker(for category: AppCategory) async {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.prompt = "Add"
        panel.message = "Choose an app to assign to “\(category.displayName)”."
        guard await panel.run() == .OK,
              let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier
        else { return }
        let name = FileManager.default.displayName(atPath: url.path)
            .replacingOccurrences(of: ".app", with: "")
        addCustomApp(bundleID: bundleID, name: name, category: category)
        mainWindowController?.bridge.refreshFromHost()
    }

    func performSettingsIntent(_ intent: SettingsIntent) {
        switch intent {
        case .setTargetLanguage(let language):
            targetLanguage = language
        case .setDraftTargetLanguage(let language):
            draftTargetLanguage = language
        case .setWritingToggleAlternate(let language):
            writingToggleAlternate = language
        case .setSelectionDisplayMode(let mode):
            selectionDisplayMode = mode
            applySelectionDisplayMode()
        case .setLaunchAtLogin(let enabled):
            guard isRunningFromAppBundle else { break }
            LaunchAtLogin.set(enabled)
        case .setNotesAccess(let enabled):
            // No side effects on purpose: every reader checks the key at the
            // moment a prompt is assembled or a script is launched.
            UserDefaults.standard.set(enabled, forKey: NotesAccess.defaultsKey)
        case .setSpeechUsesOpenAI(let enabled):
            // Read at the moment something is spoken, like the notes switch.
            UserDefaults.standard.set(enabled, forKey: SpeechOut.usesOpenAIKey)
        case .setWritingStyle(let style, let category):
            setWritingStyle(style, for: category)
        case .addAppToCategory(let category):
            Task { await presentAppPicker(for: category) }
        case .removeApp(let bundleID):
            removeApp(bundleID: bundleID)
        case .setThinkingLevel(let level, let scope):
            guard level != thinkingLevel(for: scope) else { return }
            setThinkingLevel(level, for: scope)
        case .chooseModel(let modelID, let scope):
            let option = LLMModel.option(id: modelID)
            guard option.id != self.modelID(for: scope) else { return }
            if let provider = option.cloudProvider, !provider.hasCredentials {
                presentCredentialPrompt(for: provider) { [weak self] saved in
                    guard let self, saved else { return }
                    self.applyModelSelection(option.id, for: scope)
                }
                return
            }
            applyModelSelection(option.id, for: scope)
        case .toggleInvisibility:
            toggleInvisibilityMode()
        case .recordShortcut(let action):
            presentShortcutRecorder(for: action)
        case .recordGizmoShortcut(let id):
            presentShortcutRecorder(forGizmo: id)
        case .clearGizmoShortcut(let id):
            GizmoShortcutStore.clear(for: id)
            setupGlobalHotKeys()
        case .setShortcut(let action, let shortcut):
            if let shortcut { GlobalShortcutStore.set(shortcut, for: action) }
            else { UserDefaults.standard.removeObject(forKey: action.defaultsKey) }
            setupGlobalHotKeys()
        case .addApp(let bundleID, let name, let category):
            addCustomApp(bundleID: bundleID, name: name, category: category)
        case .setCredential(let provider, let key):
            KeychainStore.setAPIKey(key, for: provider)
            bootstrap.refresh()
        case .setAboutYou(let text):
            UserAboutContext.text = text
        case .resetShortcuts:
            resetKeyboardShortcuts()
        case .signInCloud(let provider):
            presentCredentialPrompt(for: provider) { [weak self] saved in
                guard let self else { return }
                // Just connected from the Providers page → take the user to
                // Models so they can pick one of the newly-available models.
                if saved { self.mainWindowController?.bridge.section = .models }
                self.mainWindowController?.bridge.refreshFromHost()
            }
        case .signOutCloud(let provider):
            disconnectCloudProvider(provider)
        case .openOllamaInstall:
            bootstrap.openInstallPage()
        case .launchOllama:
            bootstrap.launchOllamaApp()
        case .openOllamaSignIn:
            bootstrap.openOllamaForSignIn()
        case .refreshBootstrap:
            bootstrap.refresh()
        case .startModelPull(let modelID):
            // Remember the model the user just requested so that when its pull
            // finishes we can auto-promote it to the everyday-text default —
            // mirroring the old onboarding window's onOllamaReady behavior.
            pendingOllamaAutoSelectID = modelID
            bootstrap.startModelPull(for: modelID)
        case .cancelModelPull(let modelID):
            if pendingOllamaAutoSelectID == modelID { pendingOllamaAutoSelectID = nil }
            bootstrap.cancelPull(for: modelID)
        case .checkForUpdates:
            checkForUpdates()
        case .contactSupport:
            contactSupport()
        case .openPermissionsHelp:
            presentPermissionsWindow(force: true)
        case .resetSettings:
            resetSettings()
        case .quit:
            quit()
        }
    }
}

// MARK: - Language toggle HUD
