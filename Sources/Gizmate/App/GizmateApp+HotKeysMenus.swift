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
    func shortcut(for action: GlobalShortcutAction) -> GlobalShortcut {
        GlobalShortcutStore.shortcut(for: action)
    }

    func setupGlobalHotKeys() {
        GlobalShortcutStore.migrateRetiredSelectionShortcut()
        globalHotKeys.forEach { $0.unregister() }
        globalHotKeys.removeAll()
        modifierDetectors.forEach { $0.stop() }
        modifierDetectors.removeAll()
        mouseButtonMonitors.forEach { $0.stop() }
        mouseButtonMonitors.removeAll()
        trackpadTapMonitors.forEach { $0.stop() }
        trackpadTapMonitors.removeAll()

        let bindings: [(GlobalShortcutAction, @MainActor () -> Void)] = [
            (.screenshotArea, { [weak self] in self?.performBuiltIn(.capture) }),
            (.translateSelection, { [weak self] in self?.performBuiltIn(.rewrite) }),
            (.toggleInvisibility, { [weak self] in self?.toggleInvisibilityMode() }),
            (.askGizmate, { [weak self] in self?.performBuiltIn(.ask) }),
            (.toggleWritingLanguage, { [weak self] in self?.toggleWritingLanguageAction() }),
            (.liveTranslation, { [weak self] in self?.performBuiltIn(.live) }),
            (.quickMenu, { [weak self] in self?.toggleQuickMenuRing() }),
            // Each built-in owns a key of its own. These two replaced the single
            // mode-following `translateOrReply`, which could not honestly be
            // presented as belonging to either of them.
            (.explainSelection, { [weak self] in
                self?.performBuiltIn(.explain)
            }),
            (.replyToSelection, { [weak self] in
                self?.performBuiltIn(.reply)
            }),
            (.genZSelection, { [weak self] in self?.performBuiltIn(.genZ) }),
            (.dictate, { [weak self] in self?.performBuiltIn(.dictate) }),
            // The empty string routes through the read-the-selection-now branch
            // in `saveSelectionToNote`, the same way the quick menu does.
            (.saveNote, { [weak self] in self?.performBuiltIn(.saveNote) })
        ]

        for (action, handler) in bindings {
            installShortcut(shortcut(for: action), hotKeyID: action.id, handler: handler)
        }

        // Always-on ⌃⌥A alias for Ask Gizmate, in addition to its configurable
        // (default double-tap ⌃) shortcut above. Fixed id avoids colliding with
        // the action ids 1...7.
        let askGizmateAlias = GlobalHotKey(
            definition: GlobalHotKeyDefinition(id: 100, shortcut: GlobalShortcutAction.askGizmateAlias),
            onPressed: { [weak self] in self?.performBuiltIn(.ask) }
        )
        globalHotKeys.append(askGizmateAlias)
        askGizmateAlias.register()

        // Gizmos the user recorded a key for, through the same installer and
        // into the same three lists — so the teardown above and the recorder's
        // quiet-everything pass cover them with no code of their own. The
        // handler captures the id and resolves at press time: a tool edited
        // since registration runs as it now is, and a deleted one does nothing
        // until the store change rebuilds us.
        let bound = ToolShortcutStore.assignments(ids: runnableGizmoTools.map(\.id))
        let ordered = runnableGizmoTools.sorted { $0.id.uuidString < $1.id.uuidString }
        for (index, tool) in ordered.enumerated() {
            guard let shortcut = bound[tool.id] else { continue }
            let id = tool.id
            installShortcut(
                shortcut,
                hotKeyID: GlobalHotKeyDefinition.toolHotKeyIDBase + UInt32(index),
                handler: { [weak self] in self?.runToolFromShortcut(id) }
            )
        }
    }

    /// One registration per `GlobalShortcut.Kind`, shared by the built-in table
    /// and the per-gizmo loop so the two cannot drift.
    @MainActor
    private func installShortcut(
        _ shortcut: GlobalShortcut,
        hotKeyID: UInt32,
        handler: @escaping @MainActor () -> Void
    ) {
        switch shortcut.kind {
        case .combo:
            let hotKey = GlobalHotKey(
                definition: GlobalHotKeyDefinition(id: hotKeyID, shortcut: shortcut),
                onPressed: handler
            )
            globalHotKeys.append(hotKey)
            hotKey.register()
        case .doubleTap:
            let detector = DoubleModifierPressDetector(
                modifier: shortcut.modifiers,
                onDetected: handler
            )
            modifierDetectors.append(detector)
            detector.start()
        case .mouseButton:
            let monitor = MouseButtonShortcutMonitor(
                buttonNumber: Int(shortcut.keyCode),
                onPressed: handler
            )
            mouseButtonMonitors.append(monitor)
            monitor.start()
        case .trackpadTap:
            let fingers = Int(shortcut.keyCode)
            let monitor = TrackpadTapShortcutMonitor { count in
                if count == fingers { handler() }
            }
            trackpadTapMonitors.append(monitor)
            monitor.start()
        }
    }

    /// What a gizmo's key does. A resident opens where it lives — DESIGN.md's
    /// "a shortcut for a resident opens the resident" — and every other gizmo
    /// gets a headless run: `runTool` with an empty selection reads whatever
    /// the moment supplies, exactly as the quick menu's ring does.
    @MainActor
    func runToolFromShortcut(_ id: UUID) {
        guard let tool = runnableGizmoTools.first(where: { $0.id == id }) else { return }
        if tool.output == .surface {
            let storageID = ToolRef.generated(id).storageID
            guard let edge = dockStore.edge(of: storageID) else {
                runRegisteredGizmo(tool, selection: "")
                return
            }
            _ = dockControllers.first { $0.edge == edge }?.reveal(itemID: storageID)
            return
        }
        runTool(tool, selection: "")
    }

    /// The quick-menu shortcut (default Mouse 3): opens the same action ring
    /// the floating button shows, but centered on the cursor and with no
    /// selection required. Items that do need text (Explain / Rewrite) reuse
    /// the selection-grabbing shortcut handlers, which fetch whatever is
    /// selected at click time via AX/⌘C and show a hint if nothing is.
    func setupStatusItem() {
        let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.length = 24
        if let button = statusItem.button {
            button.title = ""
            button.image = makeStatusBarIcon(for: floatingDefaultMode)
            button.imagePosition = .imageOnly
            button.imageScaling = .scaleNone
            button.toolTip = "Gizmate"
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        self.statusItem = statusItem
    }

    @MainActor
    @objc private func statusItemClicked() {
        let event = NSApp.currentEvent
        let isContextClick = event?.type == .rightMouseUp
            || (event?.modifierFlags.contains(.control) ?? false)
        if isContextClick, let button = statusItem?.button {
            let menu = makeStatusBarMenu()
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 5), in: button)
        } else {
            openMainWindow()
        }
    }

    @MainActor
    private func makeStatusBarMenu() -> NSMenu {
        let menu = NSMenu()

        if isRunningFromAppBundle {
            let updates: NSMenuItem
            if let version = availableUpdate?.displayVersionString {
                updates = NSMenuItem(title: "Install update \(version)...", action: #selector(checkForUpdates), keyEquivalent: "")
                updates.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: "Update available")
            } else {
                updates = NSMenuItem(title: "Check for updates...", action: #selector(checkForUpdates), keyEquivalent: "")
            }
            updates.target = self
            menu.addItem(updates)
        }
        let contact = NSMenuItem(title: "Contact me...", action: #selector(contactSupport), keyEquivalent: "")
        contact.target = self
        menu.addItem(contact)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "Quit Gizmate", action: #selector(quit), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        return menu
    }

    /// The brand mark, plain. It used to carry a badge for
    /// the current default mode; the mode now reads from the menu itself, which
    /// keeps the status item a single template glyph that tints correctly on a
    /// light and a dark menu bar.
    private func makeStatusBarIcon(for mode: FloatingButtonDefaultMode) -> NSImage {
        // ponytail: 15pt matches the cap height of stock menu bar glyphs (Wi-Fi,
        // battery, input source) in the 22pt bar. 18 read as oversized.
        BrandMark.templateImage(height: 15) ?? NSApp.applicationIconImage
    }

    func refreshStatusBarIcon() {
        statusItem?.button?.image = makeStatusBarIcon(for: floatingDefaultMode)
    }

    func updateMenuState() {
        guard let menu = statusItem?.menu else {
            return
        }

        let trusted = accessibilityIsTrusted()
        menu.item(withTag: MenuItemTag.permissionNotice.rawValue)?.isHidden = trusted
        menu.item(withTag: MenuItemTag.accessibilitySettings.rawValue)?.isHidden = trusted
        menu.item(withTag: MenuItemTag.permissionSeparator.rawValue)?.isHidden = trusted

        let bootstrapReady = bootstrap.isReady(for: textModelID)
        menu.item(withTag: MenuItemTag.bootstrapNotice.rawValue)?.isHidden = bootstrapReady
        menu.item(withTag: MenuItemTag.bootstrapAction.rawValue)?.title = bootstrapReady
            ? "Setup..."
            : "Open setup..."
        menu.item(withTag: MenuItemTag.bootstrapSeparator.rawValue)?.isHidden = bootstrapReady
        menu.item(withTag: MenuItemTag.checkForUpdates.rawValue)?.isHidden = !isRunningFromAppBundle
        if let translateSelectionItem = menu.item(withTag: MenuItemTag.translateSelection.rawValue) {
            translateSelectionItem.title = "Rewrite my text in \(draftTargetLanguage.displayName)..."
            applyShortcut(for: .translateSelection, to: translateSelectionItem)
            translateSelectionItem.isEnabled = trusted
        }
        if let screenshotItem = menu.item(withTag: MenuItemTag.screenshotArea.rawValue) {
            let idleTitle: String
            switch floatingDefaultMode {
            case .translate:
                idleTitle = "Translate screen area to \(targetLanguage.displayName)..."
            case .smartReply:
                idleTitle = "Reply to screen area in \(draftTargetLanguage.displayName)..."
            }
            screenshotItem.title = isScreenshotTranslationRunning
                ? "Selecting screen area..."
                : idleTitle
            applyShortcut(for: .screenshotArea, to: screenshotItem)
            screenshotItem.isEnabled = !isScreenshotTranslationRunning
        }
        if let selectionItem = menu.item(withTag: MenuItemTag.translateOrReplySelection.rawValue) {
            switch floatingDefaultMode {
            case .translate:
                selectionItem.title = "Translate selected text to \(targetLanguage.displayName)..."
            case .smartReply:
                selectionItem.title = "Reply to selected text in \(draftTargetLanguage.displayName)..."
            }
            // This item still follows the default mode, so it shows the key of
            // whichever built-in it will actually run rather than a key of its
            // own — there is no longer a mode-following shortcut to show.
            applyShortcut(
                for: floatingDefaultMode == .smartReply ? .replyToSelection : .explainSelection,
                to: selectionItem
            )
            selectionItem.isEnabled = trusted
        }

        if let invisibilityItem = menu.item(withTag: MenuItemTag.invisibilityMode.rawValue) {
            invisibilityItem.state = invisibilityModeEnabled ? .on : .off
            let chord = shortcut(for: .toggleInvisibility)
            invisibilityItem.keyEquivalent = chord.menuKeyEquivalent
            invisibilityItem.keyEquivalentModifierMask = chord.keyEquivalentModifierMask
        }
    }

    private func applyShortcut(for action: GlobalShortcutAction, to item: NSMenuItem) {
        let shortcut = shortcut(for: action)
        item.keyEquivalent = shortcut.menuKeyEquivalent
        item.keyEquivalentModifierMask = shortcut.keyEquivalentModifierMask
    }

    @objc private func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    @MainActor
    @objc private func openOnboardingWindow() {
        presentEngineSetup()
    }

    @MainActor
    @objc private func openPermissionsOnboardingWindow() {
        presentPermissionsWindow(force: true)
    }

    @MainActor
    @objc private func openSnippetsWindow() {
        if let snippetsWindowController {
            snippetsWindowController.presentAndFocus()
            return
        }
        let controller = SnippetsWindowController(store: snippetsStore) { [weak self] in
            self?.snippetsWindowController = nil
        }
        snippetsWindowController = controller
        controller.presentAndFocus()
    }

    @MainActor
    @objc private func openMainWindow() {
        presentMainWindow()
    }

    /// Opens (or focuses) the main window, optionally jumping to a section.
    @MainActor
    func presentMainWindow(section: MainWindowSection? = nil) {
        let controller: MainWindowController
        if let mainWindowController {
            controller = mainWindowController
        } else {
            controller = MainWindowController(host: self) { [weak self] in
                self?.mainWindowController = nil
            }
            mainWindowController = controller
        }
        controller.presentAndFocus(section: section)
    }

    /// The entry point for "setup" — the Providers tab hosts the full backend
    /// setup flow that used to live in a standalone window. Every programmatic
    /// jump there means "set up a provider", so it lands on Providers rather
    /// than the General tab a bare `.settings` jump would show.
    @MainActor
    func presentEngineSetup() {
        presentMainWindow(section: .settings)
        mainWindowController?.bridge.settingsTab = 2
    }

    @MainActor
    @objc private func translateScreenshotAreaFromMenu() {
        startScreenshotTranslation()
    }

    @MainActor
    @objc private func translateSelectedTextFromMenu() {
        startSelectedTextTranslationForReplacement()
    }

    @objc private func translateOrReplySelectionFromMenu() {
        startSelectionTranslateOrReply()
    }

    @objc func contactSupport() {
        let metadata = supportMetadata()
        let subject = "Gizmate bug or request"
        let body = """
        Hey Vadim,

        <tell me about your bug or request>

        --

        \(metadata)
        """

        var components = URLComponents(string: "https://mail.google.com/mail/")!
        components.queryItems = [
            URLQueryItem(name: "view", value: "cm"),
            URLQueryItem(name: "fs", value: "1"),
            URLQueryItem(name: "to", value: "tsoivadim97@gmail.com"),
            URLQueryItem(name: "su", value: subject),
            URLQueryItem(name: "body", value: body)
        ]

        if let url = components.url, NSWorkspace.shared.open(url) {
            return
        }

        let errorAlert = NSAlert()
        errorAlert.messageText = "Could not open Gmail"
        errorAlert.informativeText = "Please email Vadim directly at tsoivadim97@gmail.com."
        errorAlert.alertStyle = .warning
        errorAlert.runModal()
    }

    private func supportMetadata() -> String {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = info["CFBundleVersion"] as? String ?? "unknown"
        let osVersion = ProcessInfo.processInfo.operatingSystemVersionString
        let architecture = nativeArchitecture
        let screenCount = NSScreen.screens.count

        return """
        App: Gizmate \(version)
        Build: \(build)
        macOS: \(osVersion)
        Mac: \(hardwareModel()) (\(architecture))
        Number of screens: \(screenCount)
        Triggered from: menu bar
        """
    }

    private var nativeArchitecture: String {
        #if arch(arm64)
        return "arm64"
        #elseif arch(x86_64)
        return "x86_64"
        #else
        return "unknown"
        #endif
    }

    private func hardwareModel() -> String {
        var size = 0
        guard sysctlbyname("hw.model", nil, &size, nil, 0) == 0, size > 0 else {
            return "unknown Mac"
        }

        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname("hw.model", &buffer, &size, nil, 0) == 0 else {
            return "unknown Mac"
        }

        return String(cString: buffer)
    }

    /// `forcedMode` pins the branch regardless of the user's default-mode
    /// setting — the quick-menu ring has explicit Explain and Reply items,
    /// while the ⌃⌥T shortcut (nil) keeps following `floatingDefaultMode`.
    @MainActor
    func presentShortcutRecorder(for action: GlobalShortcutAction) {
        // Every listener goes quiet while the panel is up. A registered Carbon
        // hotkey swallows its combination system-wide — the press arrives as a
        // hotkey event and never reaches the app's NSEvent queue — so recording
        // over an already-bound key used to fire that action and leave the
        // recorder seeing nothing at all. The double-tap detectors and the
        // spare-mouse-button tap eat their own inputs the same way.
        globalHotKeys.forEach { $0.unregister() }
        modifierDetectors.forEach { $0.isEnabled = false }
        mouseButtonMonitors.forEach { $0.stop() }
        trackpadTapMonitors.forEach { $0.stop() }
        shortcutRecorderWindowController?.close()
        let controller = ShortcutRecorderWindowController(
            title: action.menuTitle,
            currentShortcut: shortcut(for: action),
            onShortcut: { [weak self] shortcut in
                let didSet = self?.setKeyboardShortcut(shortcut, for: action) ?? false
                self?.mainWindowController?.bridge.refreshFromHost()
                return didSet
            },
            onClose: { [weak self] in
                // Rebuild from the store rather than re-enabling in place: OK
                // already saved the new key, Cancel changed nothing.
                self?.setupGlobalHotKeys()
                self?.shortcutRecorderWindowController = nil
            }
        )
        shortcutRecorderWindowController = controller
        controller.present()
    }

    /// The gizmo counterpart of `presentShortcutRecorder(for:)`, with the same
    /// quiet-everything choreography — the comment above explains why every
    /// listener stops while the panel is up.
    @MainActor
    func presentShortcutRecorder(forTool id: UUID) {
        guard let tool = runnableGizmoTools.first(where: { $0.id == id }) else { return }
        globalHotKeys.forEach { $0.unregister() }
        modifierDetectors.forEach { $0.isEnabled = false }
        mouseButtonMonitors.forEach { $0.stop() }
        trackpadTapMonitors.forEach { $0.stop() }
        shortcutRecorderWindowController?.close()
        let controller = ShortcutRecorderWindowController(
            title: tool.name,
            currentShortcut: ToolShortcutStore.shortcut(for: id),
            onShortcut: { [weak self] shortcut in
                let didSet = self?.setToolShortcut(shortcut, for: id) ?? false
                self?.mainWindowController?.bridge.refreshFromHost()
                return didSet
            },
            onClose: { [weak self] in
                self?.setupGlobalHotKeys()
                self?.shortcutRecorderWindowController = nil
            }
        )
        shortcutRecorderWindowController = controller
        controller.present()
    }

    /// One scan over everything that can hold a key — the reserved Ask alias,
    /// every built-in action, and every bound gizmo — so the two setters below
    /// cannot disagree about what "taken" means.
    @MainActor
    private func isShortcutTaken(
        _ shortcut: GlobalShortcut,
        excludingAction: GlobalShortcutAction? = nil,
        excludingTool: UUID? = nil
    ) -> Bool {
        if shortcut == GlobalShortcutAction.askGizmateAlias { return true }
        for action in GlobalShortcutAction.allCases where action != excludingAction {
            if self.shortcut(for: action) == shortcut { return true }
        }
        let bound = ToolShortcutStore.assignments(ids: runnableGizmoTools.map(\.id))
        for (id, taken) in bound where id != excludingTool {
            if taken == shortcut { return true }
        }
        return false
    }

    @MainActor
    private func setKeyboardShortcut(_ shortcut: GlobalShortcut, for action: GlobalShortcutAction) -> Bool {
        guard !isShortcutTaken(shortcut, excludingAction: action) else { return false }
        GlobalShortcutStore.set(shortcut, for: action)
        setupGlobalHotKeys()
        updateMenuState()
        return true
    }

    /// The gizmo counterpart of `setKeyboardShortcut`. No menu to update — a
    /// gizmo's key appears in its own editor and on its Home tile, not in the
    /// status menu.
    @MainActor
    func setToolShortcut(_ shortcut: GlobalShortcut, for id: UUID) -> Bool {
        guard !isShortcutTaken(shortcut, excludingTool: id) else { return false }
        ToolShortcutStore.set(shortcut, for: id)
        setupGlobalHotKeys()
        return true
    }

    @MainActor
    @objc func resetKeyboardShortcuts() {
        GlobalShortcutStore.resetToDefaults()
        setupGlobalHotKeys()
        updateMenuState()
    }

    @objc func quit() {
        NSApplication.shared.terminate(nil)
    }

    /// Builds the application's main menu. An accessory (LSUIElement) app gets no
    /// menu bar by default, so the standard text-editing key equivalents
    /// (⌘C / ⌘V / ⌘X / ⌘A / ⌘Z) never reach the focused text field — they are
    /// delivered through the Edit menu. The menu surfaces only while Gizmate is the
    /// active app. ⌘Q is deliberately bound to "Close Window" rather than Quit:
    /// Gizmate lives in the menu bar, so closing the window must not kill it — users
    /// quit via the status-bar "Quit Gizmate" item.
    func installMainMenu() {
        let mainMenu = NSMenu()

        // The first submenu is always treated as the application menu; the system
        // substitutes the app name for its title.
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appItem.submenu = appMenu
        appMenu.addItem(withTitle: "Hide Gizmate",
                        action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = appMenu.addItem(withTitle: "Hide Others",
                        action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(.separator())
        // ⌘Q closes the front window (routed through the responder chain) instead
        // of terminating — the accessory app keeps running in the menu bar.
        appMenu.addItem(withTitle: "Close Window",
                        action: #selector(NSWindow.performClose(_:)), keyEquivalent: "q")

        // Edit menu — actions target nil so they dispatch down the responder chain
        // to the first-responder text view, enabling copy/paste/etc. everywhere.
        let editItem = NSMenuItem()
        mainMenu.addItem(editItem)
        let editMenu = NSMenu(title: "Edit")
        editItem.submenu = editMenu
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Delete", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        NSApp.mainMenu = mainMenu
    }

    @MainActor
    @objc func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        updaterController?.checkForUpdates(nil)
    }

    /// Record (or clear) a pending update and refresh every surface that shows
    /// it — the sidebar badge (via notification) and the next menu rebuild.
    @MainActor
    func setAvailableUpdate(_ update: SUAppcastItem?) {
        availableUpdate = update
        NotificationCenter.default.post(name: .updateAvailabilityChanged, object: nil)
    }
}
