import AppKit
import ApplicationServices
import AVFoundation
import Combine
import Foundation
import GizmateToolAgentCore
import UserNotifications

extension GizmateApp {
    /// Why dictation cannot be served on this copy right now, for
    /// capabilities_list; nil while the person has not said no.
    static var microphoneUnavailableReason: String? {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .denied, .restricted:
            return "Microphone access is off for Gizmate, so dictation cannot hear. Turn it on in System Settings › Privacy & Security › Microphone."
        default:
            return nil
        }
    }

    func makeGizmoPlatform() -> GizmoPlatform {
        let platform = GizmoPlatform(root: GizmatePaths.root.appendingPathComponent("GizmoPlatform"))
        // Environments nothing references go at launch, and so does all of
        // uv's own script cache: it is keyed by run workspace paths that no
        // longer exist (tester1 round 11 N2), and a legacy tool that still
        // runs through it builds its own again on its next run.
        let pruned = platform.prunePythonEnvironments()
        let swept = GizmoPythonEnvironments.prune(GizmatePaths.cache.appendingPathComponent("environments-v2"), keeping: [])
        GizmateLog.python.notice("python environments: removed \(pruned, privacy: .public) under \(platform.pythonEnvironments.path, privacy: .public) and \(swept, privacy: .public) under cache/environments-v2")
        platform.authorizePackage = { [weak self] package, capabilities in
            guard let self else { throw CancellationError() }
            return try await self.authorizeGizmo(package, capabilities: capabilities)
        }
        platform.approvedPackageCapabilities = { [weak platform] package in
            guard let platform, let file = try? GizmoPackagePermission.file(package, root: platform.root) else { return [] }
            return (try? GizmoDisk.read(Set<String>.self, from: file)) ?? []
        }
        platform.acquire = { [weak self] port in
            guard let self else { throw CancellationError() }
            return try await self.acquireGizmoInput(port)
        }
        // The slot the operation names, fast by default: its model and its
        // thinking level together, as the Models page pairs them.
        platform.promptExecutor = { [weak self] context in
            guard let self else { throw CancellationError() }
            let scope = GizmoPromptModelTier.tier(of: context.operation).scope
            let modelID = self.modelID(for: scope)
            return try await GizmoPromptExecutor.execute(context, backend: LLMBackendFactory.backend(for: modelID),
                                                         thinking: self.thinkingLevel(for: scope),
                                                         contextTokens: LLMModel.option(id: modelID).contextWindow)
        }
        platform.promptModel = { [weak self] tier in
            guard let self else { return nil }
            let model = LLMModel.option(id: self.modelID(for: tier.scope))
            return GizmoPromptModel(id: model.id, name: model.displayName == model.id ? model.id : "\(model.displayName) (\(model.id))",
                                    seesImages: model.supportsImages, thinking: self.thinkingLevel(for: tier.scope),
                                    contextTokens: model.contextWindow)
        }
        platform.pythonRuntimeReady = { [weak self] in
            guard let self else { return false }
            self.uvBootstrap.refresh()
            return self.uvBootstrap.executable != nil
        }
        platform.requestPythonRuntime = { [weak self] in
            Task { @MainActor in _ = try? await self?.gizmoPythonRuntime() }
        }
        platform.pythonExecutor = { [weak self, environments = platform.pythonEnvironments] context in
            guard let self else { throw CancellationError() }
            let uv = try await self.gizmoPythonRuntime()
            return try await GizmoPythonExecutor.execute(context, uv: uv, environments: environments)
        }
        platform.legacyExecutor = { [weak self] context in
            guard let self else { throw CancellationError() }
            return try await self.executeLegacyGizmo(context)
        }
        platform.nativeExecutors["capture.extract"] = { context in
            try await GizmoNativeExecutors.captureExtract(context)
        }
        platform.nativeExecutors["calendar.events"] = { context in
            try await GizmoNativeExecutors.calendarEvents(context, source: EventKitCalendarSource())
        }
        // What this copy cannot serve, and why, read at call time so a grant
        // the person flips is seen on the next capabilities_list.
        platform.nativeExecutors["calendar.createEvent"] = { context in
            try await GizmoNativeExecutors.createCalendarEvent(context, source: EventKitCalendarSource())
        }
        for capability in ["calendar.events", "calendar.createEvent"] {
            platform.unavailability[capability] = { EventKitCalendarSource.unavailableReason }
        }
        for acquisition in ["screenshot", "screenshotText", "screen", "drawnScreen", "drawnScreenshot"] {
            platform.unavailability[acquisition] = { ScreenshotCapture.unavailableReason }
        }
        platform.unavailability["dictation"] = { Self.microphoneUnavailableReason }
        platform.unavailability[FrontWindowReader.acquisition] = { FrontWindowReader.unavailableReason(accessibilityTrusted: AXIsProcessTrusted()) }
        platform.unavailability[PowerAcquisition.acquisition] = { PowerAcquisition.unavailableReason }
        platform.unavailability[WindowPlacement.capability] = { WindowPlacement.unavailableReason(accessibilityTrusted: AXIsProcessTrusted()) }
        // Always available: the one prompt it can raise is the Automation
        // prompt for System Events, Gizmate's own, once.
        // Neither raises a prompt this copy can fail to serve: app.activate
        // sends no Apple event at all, and music.control's is Gizmate's own,
        // asked once. What music.control can lack is a player to talk to.
        platform.unavailability[MusicControl.capability] = { MusicControl.unavailableReason() }
        let reminders = EventKitReminderSource()
        let contacts = SystemContactSource()
        platform.unavailability["contacts.search"] = { SystemContactSource.unavailableReason }
        platform.nativeExecutors["contacts.search"] = { context in
            try await GizmoNativeExecutors.searchContacts(context, source: contacts)
        }
        platform.unavailability["reminders.list"] = { EventKitReminderSource.unavailableReason }
        platform.unavailability["reminders.create"] = { EventKitReminderSource.unavailableReason }
        platform.nativeExecutors["reminders.list"] = { context in
            try await GizmoNativeExecutors.reminders(context, source: reminders)
        }
        platform.nativeExecutors["reminders.create"] = { context in
            try await GizmoNativeExecutors.createReminder(context, source: reminders)
        }
        platform.nativeExecutors[AppActivation.capability] = { context in
            try GizmoNativeExecutors.activateApp(context,
                                                 screenLocked: ScreenLock.current(front: FrontApplicationTracker.shared.current()),
                                                 activate: AppActivation.activate)
        }
        platform.nativeExecutors[MusicControl.capability] = { context in
            try GizmoNativeExecutors.controlMusic(context, read: MusicControl.read) {
                try MusicControl.target { try MusicControl.read(.status, in: $0) }
            }
        }
        platform.nativeExecutors[SystemAppearance.capability] = { context in
            try GizmoNativeExecutors.setAppearance(context, screenLocked: ScreenLock.current(front: FrontApplicationTracker.shared.current()),
                                                   run: SystemAppearance.run)
        }
        platform.nativeExecutors[SystemOpen.capability] = { context in
            try await GizmoNativeExecutors.open(context, open: SystemOpen.perform)
        }
        platform.nativeExecutors[WindowPlacement.capability] = { [weak self] context in
            guard let self else { throw CancellationError() }
            guard self.accessibilityIsTrusted() else {
                self.requestAccessibilityPermissionInteractively()
                throw GizmoPlatformError.permissionRequired("Accessibility")
            }
            // The front app is taken here, past Gizmate's own activation; the
            // AX reads and writes block and go off the main thread.
            let driver = AccessibilityWindowPlacementDriver(front: FrontApplicationTracker.shared.current())
            return try await Task.detached { try GizmoNativeExecutors.placeWindow(context, driver: driver) }.value
        }
        platform.nativeExecutors["delivery.clipboard"] = { context in try GizmoNativeExecutors.copy(context) }
        // UNUserNotificationCenter aborts the process outside an app bundle
        // (`swift run`): unavailable there, with the reason, never a crash.
        platform.unavailability["delivery.notification"] = { [weak self] in self?.isRunningFromAppBundle == true ? nil : Self.notificationsNeedBundleReason }
        platform.nativeExecutors["delivery.notification"] = { [weak self] context in
            guard let self else { throw CancellationError() }
            guard self.isRunningFromAppBundle else { throw GizmoPlatformError.execution(Self.notificationsNeedBundleReason) }
            return try GizmoNativeExecutors.notify(context) { title, body in Self.postGizmoNotification(title: title, body: body) }
        }
        platform.nativeExecutors["delivery.reveal"] = { context in try GizmoNativeExecutors.reveal(context) }
        platform.nativeExecutors[GizmoNativeExecutors.markupCapability] = { [weak self] context in
            guard let self else { throw CancellationError() }
            return try await GizmoNativeExecutors.markup(context) { try await self.markUpImage(at: $0) }
        }
        platform.nativeExecutors["delivery.annotate"] = { [weak self] context in
            guard let self else { throw CancellationError() }
            return try GizmoNativeExecutors.annotate(context, screenFrame: { self.gizmoCaptureProvenance.screenFrame(for: $0) },
                                                     draw: { self.drawGizmoAnnotations($0, screenFrame: $1) })
        }
        for capability in ["delivery.notes", "delivery.speak", "delivery.replace"] {
            platform.nativeExecutors[capability] = { [weak self] context in
                guard let self else { throw CancellationError() }
                return try self.executeGizmoDelivery(capability, context: context)
            }
        }
        return platform
    }

    func startGizmoPlatform() {
        FrontApplicationTracker.shared.start()
        // The other half of the launch sweep that prunes environments in
        // makeGizmoPlatform: a deleted gizmo's revisions expire a week after
        // the delete, and what only they referenced goes with them.
        let purged = gizmoLibrary.purgeExpired()
        GizmateLog.library.notice("deleted gizmos: purged \(purged.count, privacy: .public) whose revisions expired\(purged.isEmpty ? "" : ": " + purged.joined(separator: ", "), privacy: .public)")
        refreshLegacyGizmoCatalog()
        migrateLegacyUserGizmos()
        var newlyShipped: [String] = []
        do { newlyShipped = try GizmoExamples.seed(into: gizmoPlatform.packages) }
        catch { presentSelectionTranslationError(error.localizedDescription, title: "Gizmos") }
        bootstrapGizmoWorkspace()
        placeNewlyShippedGizmos(newlyShipped)
        retireUnshippedBundledGizmos()
        let trigger = GizmoClipboardTrigger(platform: gizmoPlatform, watcher: .shared) { [weak self] id in
            guard let self else { return false }
            let workspace = self.gizmoWorkspace.snapshot()
            return workspace.places(id) && !workspace.disabledBundledGizmos.contains(id)
        }
        gizmoClipboardTrigger = trigger
        trigger.refresh()
        let clock = GizmoIntervalTrigger(platform: gizmoPlatform) { [weak self] id in
            guard let self else { return false }
            let workspace = self.gizmoWorkspace.snapshot()
            return workspace.places(id) && !workspace.disabledBundledGizmos.contains(id)
        }
        gizmoIntervalTrigger = clock
        clock.refresh()
        let countdown = GizmoTimerEndTrigger(platform: gizmoPlatform) { [weak self] id in
            guard let self else { return false }
            let workspace = self.gizmoWorkspace.snapshot()
            return workspace.places(id) && !workspace.disabledBundledGizmos.contains(id)
        }
        gizmoTimerEndTrigger = countdown
        countdown.refresh()
        let schedule = GizmoScheduleTrigger(platform: gizmoPlatform) { [weak self] id in
            guard let self else { return false }
            let workspace = self.gizmoWorkspace.snapshot()
            return workspace.places(id) && !workspace.disabledBundledGizmos.contains(id)
        }
        gizmoScheduleTrigger = schedule
        schedule.refresh()
        let watcher = GizmoPathTrigger(platform: gizmoPlatform) { [weak self] id in
            guard let self else { return false }
            let workspace = self.gizmoWorkspace.snapshot()
            return workspace.places(id) && !workspace.disabledBundledGizmos.contains(id)
        }
        gizmoPathTrigger = watcher
        watcher.refresh()
        gizmoPlatform.packages.$packages.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            self.dockStore.prune(keeping: DockCatalog.placeableIDs(host: self))
            self.dockControllers.forEach { $0.rebuild() }
            ToolShortcutStore.prune(keeping: Set(self.runnableGizmoTools.map(\.id)))
            self.setupGlobalHotKeys()
            self.gizmoClipboardTrigger?.refresh()
            self.gizmoIntervalTrigger?.refresh()
            self.gizmoTimerEndTrigger?.refresh()
            self.gizmoScheduleTrigger?.refresh()
            self.gizmoPathTrigger?.refresh()
            self.mainWindowController?.bridge.refreshFromHost()
        }.store(in: &gizmoSubscriptions)
    }

    /// One-time conversion of the old tool.json records into immutable V2
    /// packages. The legacy definition and script are already embedded in the
    /// adapter manifest, so the active package remains behaviorally identical.
    /// The old record is removed only after the package pointer is durable.
    func migrateLegacyUserGizmos() {
        let legacy = gizmoPlatform.legacyPackages.filter {
            $0.manifest.origin == .user && gizmoPlatform.packages.activeRevision(for: $0.manifest.id) == nil
        }
        for snapshot in legacy {
            guard case .generated(let toolID) = GizmoPresentation.placementRef(snapshot.manifest.id) else { continue }
            do {
                let draft = try gizmoPlatform.packages.stage(snapshot.manifest, files: [:])
                _ = try gizmoPlatform.packages.save(draft.id)
                toolsStore.delete(toolID)
            } catch {
                presentSelectionTranslationError(
                    "\(snapshot.manifest.name): \(error.localizedDescription)",
                    title: "Gizmo migration"
                )
            }
        }
        if !legacy.isEmpty { refreshLegacyGizmoCatalog() }
    }

    /// A bundled package this build no longer ships (Reading Inbox left on
    /// 2026-09-17) goes the way a deleted gizmo goes, placements and disabled
    /// mark included, with its revisions purged: nothing could restore what
    /// nothing ships. A person's or an agent's replacement of a shipped
    /// gizmo keeps the shipped id, so it is never touched.
    /// A shipped gizmo that lives nowhere never runs. `DefaultTools.seed`
    /// says where the arrangement goes, but it is seed-once and every install
    /// has run it, so a gizmo this build ships for the first time arrives with
    /// nowhere to be and the person has to go find it in Home to use it at
    /// all. So a bundled gizmo is placed on the launch that installs it, at
    /// the edge the arrangement names, and never again: take it off that edge
    /// and it stays off, the way a seeded default always has.
    ///
    /// It writes the workspace rather than the dock, and after the bootstrap
    /// rather than before: the workspace is what the launch applies over the
    /// legacy stores, so a dock written first is a dock overwritten a line
    /// later (Mac Usage seeded and landed Nowhere exactly that way).
    @MainActor
    func placeNewlyShippedGizmos(_ installed: [String]) {
        guard let next = DefaultTools.placing(installed, in: gizmoWorkspace.snapshot()) else { return }
        do {
            try gizmoWorkspace.restore(next)
            applyGizmoWorkspace(next)
            GizmateLog.library.notice("shipped gizmos: placed \(installed.joined(separator: ", "), privacy: .public)")
        } catch {
            GizmateLog.library.error("shipped gizmos: could not be placed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func retireUnshippedBundledGizmos() {
        let shipped = Set(GizmoExamples.shippedRevisions.keys)
        for package in gizmoPlatform.packages.packages
        where package.manifest.origin == .bundled && !shipped.contains(package.manifest.id) {
            let id = package.manifest.id
            do {
                try gizmoLibrary.retireUnshipped(id)
                GizmateLog.library.notice("retired \(id, privacy: .public): no longer shipped")
            } catch {
                GizmateLog.library.error("could not retire \(id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Imports the existing Ring/Edges settings once, then keeps the versioned
    /// workspace document as the source of truth for agent and UI mutations.
    func bootstrapGizmoWorkspace() {
        if !FileManager.default.fileExists(atPath: gizmoWorkspace.fileURL.path) {
            let imported = GizmoWorkspaceLegacyProjection.capture(
                ring: ringLayoutStore,
                dock: dockStore,
                overrides: builtInOverridesStore,
                manifests: gizmoPlatform.catalog
            )
            do { try gizmoWorkspace.restore(imported) }
            catch {
                presentSelectionTranslationError(error.localizedDescription, title: "Gizmo workspace")
                return
            }
        }
        applyGizmoWorkspace(gizmoWorkspace.snapshot())
    }

    /// The Ring and Edges pages and the built-in editor still write the
    /// legacy stores; the workspace is what the next launch applies back. So
    /// each of their edits is captured into the workspace at once, as a
    /// revision, the way a workspace_apply is (2026-09-17: a ring Vadim
    /// arranged in the Ring page reverted at the next restart, and the agent
    /// read the old one all afternoon). Called once the docks and the
    /// built-in editor have set their own hooks, which this chains onto.
    func watchLegacyWorkspaceStores() {
        for store in [ringLayoutStore, dockStore, builtInOverridesStore] as [any LegacyWorkspaceStore] {
            let previous = store.onChange
            store.onChange = { [weak self] in
                previous?()
                self?.captureGizmoWorkspaceFromLegacyStores()
            }
        }
    }

    /// The legacy stores' ring, edges, shortcuts and overrides into the
    /// workspace, when they differ from it; an apply from the workspace round
    /// trips to the same document and writes nothing. Guarded while an apply
    /// is half done, or the ring's new state would be captured beside the
    /// dock's old one.
    func captureGizmoWorkspaceFromLegacyStores() {
        guard !isApplyingGizmoWorkspace, FileManager.default.fileExists(atPath: gizmoWorkspace.fileURL.path) else { return }
        let captured = GizmoWorkspaceLegacyProjection.capture(
            ring: ringLayoutStore, dock: dockStore, overrides: builtInOverridesStore, manifests: gizmoPlatform.catalog)
        var next = gizmoWorkspace.snapshot()
        next.ring = captured.ring
        next.edges = captured.edges
        next.shortcuts = captured.shortcuts
        next.overrides = captured.overrides
        guard next != gizmoWorkspace.snapshot() else { return }
        next.revision += 1
        do { try gizmoWorkspace.restore(next) }
        catch { GizmateLog.library.error("workspace: a Ring or Edges edit could not be kept: \(error.localizedDescription, privacy: .public)") }
    }

    func applyGizmoWorkspace(_ snapshot: GizmoWorkspaceV1) {
        isApplyingGizmoWorkspace = true
        defer { isApplyingGizmoWorkspace = false }
        GizmoWorkspaceLegacyProjection.apply(
            snapshot,
            ring: ringLayoutStore,
            dock: dockStore,
            overrides: builtInOverridesStore,
            manifests: gizmoPlatform.catalog
        )
        refreshLegacyGizmoCatalog()
        dockControllers.forEach { $0.rebuild() }
        setupGlobalHotKeys()
        gizmoClipboardTrigger?.refresh()
        gizmoIntervalTrigger?.refresh()
        gizmoScheduleTrigger?.refresh()
        gizmoPathTrigger?.refresh()
        gizmoTimerEndTrigger?.refresh()
        mainWindowController?.bridge.refreshFromHost()
    }

    func refreshLegacyGizmoCatalog() {
        gizmoPlatform.legacyPackages = RingActionID.allCases.map {
            GizmoLegacyAdapter.builtIn($0, overrides: builtInOverridesStore, root: GizmatePaths.root)
        } + toolsStore.usableTools().map { GizmoLegacyAdapter.generated($0, store: toolsStore) }
        gizmoPlatform.objectWillChange.send()
    }

    /// Projections are transient: the package remains the single definition.
    var runnableGizmoTools: [GizmateTool] {
        let packages = Self.projectedPackageTools(gizmoPlatform.packages.packages.map(\.manifest))
            + Self.projectedUnavailableTools(gizmoPlatform.packages.unavailable)
        let projected = Set(packages.map(\.id))
        return toolsStore.tools.filter { !projected.contains($0.id) && toolsStore.isRunnable($0) } + packages
    }

    /// Unavailable gizmos stay in the runnable set on purpose: that is what
    /// keeps their ring slots, shortcuts and edge tabs from being pruned as
    /// dangling, and a press on one presents the reason (tester1 F39).
    static func projectedUnavailableTools(_ stranded: [GizmoUnavailablePackage]) -> [GizmateTool] {
        stranded.map { GizmoPresentation.unavailableTool(id: $0.id, name: $0.name, reason: $0.reason) }
    }

    static func projectedPackageTools(_ manifests: [GizmoManifestV2]) -> [GizmateTool] {
        manifests.compactMap { manifest in
            // Shipped aliases keep their original placement identity.
            // Their installed revision overrides the same registry entry.
            if GizmoPresentation.legacyPlacementRef(manifest.id) != nil { return nil }
            return GizmoPresentation.tool(manifest)
        }
    }

    func gizmoPythonRuntime() async throws -> URL {
        uvBootstrap.refresh()
        if let uv = uvBootstrap.executable { return uv }
        // One card and one download, however many runs and retries ask meanwhile.
        if let pending = pythonRuntimeRequest { return try await pending.value }
        let request = Task { @MainActor [weak self] () throws -> URL in
            guard let self else { throw CancellationError() }
            defer { self.pythonRuntimeRequest = nil }
            // A harness's call can arrive while Gizmate is in the background; a
            // card nobody can see is a hang from the harness's side.
            NSApp.activate(ignoringOtherApps: true)
            let card = GizmateAlertController(title: "Install script runtime?",
                message: "Gizmate needs uv to run Python gizmos. It will download the verified runtime into Gizmate's support folder.",
                primaryButtonTitle: "Install", secondaryButtonTitle: "Cancel")
            guard await card.present() == .alertFirstButtonReturn else { throw CancellationError() }
            await self.uvBootstrap.install()
            guard let uv = self.uvBootstrap.executable else { throw GizmoPlatformError.execution("The Python runtime could not be installed.") }
            return uv
        }
        pythonRuntimeRequest = request
        return try await request.value
    }

    private func authorizeGizmo(_ package: GizmoPackageSnapshot, capabilities: Set<String>) async throws -> Bool {
        let manifest = package.manifest
        // These providers contain their own explicit picker/prompt. Consent to
        // supplying a value is the picker action, not an extra alert before it.
        let interactive: Set<String> = ["input.ask", "input.files"]
        let requested = capabilities.subtracting(interactive)
        guard !requested.isEmpty else { return true }
        let file = try GizmoPackagePermission.file(package, root: gizmoPlatform.root)
        let approved = (try? GizmoDisk.read(Set<String>.self, from: file)) ?? []
        let missing = requested.subtracting(approved)
        guard !missing.isEmpty else { return true }
        let descriptions = missing.sorted().map { capability -> String in
            switch capability {
            case "execution.trusted-local": return "Run local code with your Mac user's file and network access. This is trusted code, not a sandbox."
            case "input.selection": return "Read the text selected in the current application."
            case "input.finderSelection": return "Read which files are selected in Finder."
            case "input.screenshot", "input.screenshotText", "input.drawnScreen", "input.drawnScreenshot": return "Let you capture part of your screen."
            case "input.screen": return "Capture your whole screen as an image."
            case "input.dictation": return "Use the microphone while you dictate the input."
            case "input.frontWindow": return "Read the front application's name, its window title and, in a browser, the page address and text."
            case "input.locale": return "Read your Mac's language, region, time zone and units settings."
            case "input.power": return "Read your Mac's battery: its charge, whether it is charging, and the time remaining."
            case "watch.folder": return "Notice when \(manifest.lifecycle?.watch?.path ?? "a folder") changes, and run on its own when it does."
            case GizmoComponentCatalog.legacyCapability: return "Run one of Gizmate's shipped actions."
            default: return GizmoComponentCatalog.nativeCapabilities[capability]?.summary ?? capability
            }
        }.joined(separator: "\n\n")
        let presentingWindow = GizmoPermissionPresentation.presentingWindow { NSApp.keyWindow }
        // Same reason as the runtime prompt: consent must be seen to be given.
        NSApp.activate(ignoringOtherApps: true)
        // Awaited, never `showModal`: a modal session here would stop the MCP
        // socket and every other run until someone answers (tester1 N9).
        let card = GizmateAlertController(title: "Allow \(manifest.name)?", message: descriptions,
            primaryButtonTitle: "Allow", secondaryButtonTitle: "Cancel")
        let answer = await card.present()
        // AppKit finishes restoring its key window after the card closes.
        // Reassert the originating surface on the next main-queue turn.
        DispatchQueue.main.async { [weak presentingWindow] in
            if let presentingWindow, presentingWindow.isVisible, !presentingWindow.isMiniaturized {
                presentingWindow.makeKeyAndOrderFront(nil)
            }
        }
        guard answer == .alertFirstButtonReturn else { return false }
        try GizmoPackagePermission.approve(missing, for: package, root: gizmoPlatform.root)
        return true
    }

    private func acquireGizmoInput(_ port: GizmoPortV2) async throws -> GizmoAcquiredInput {
        switch port.acquisition.first {
        case "selection":
            guard accessibilityIsTrusted() else {
                requestAccessibilityPermissionInteractively()
                throw GizmoPlatformError.permissionRequired("Accessibility")
            }
            try await Task.sleep(nanoseconds: 50_000_000)
            let context: SelectedTextContext? = await withCheckedContinuation { continuation in
                selectionReader.readSelectedTextContext(allowClipboardFallback: true) { continuation.resume(returning: $0) }
            }
            guard let text = Self.gizmoSelection(context?.text) else { throw GizmoPlatformError.missingInput(port.name) }
            return .init(value: .string(text))
        case ClipboardAcquisition.acquisition:
            return try ClipboardAcquisition.value(for: port)
        case "ask":
            let tool = GizmateTool(name: port.label ?? port.name)
            guard let text = await promptForToolInput(tool) else { throw CancellationError() }
            return .init(value: try parseAcquiredText(text, port: port))
        case "dictation":
            guard let text = await dictateToolInput() else { throw CancellationError() }
            return .init(value: try parseAcquiredText(text, port: port))
        case "finderSelection":
            // A selected folder is a value of a file input (tester1 round 12, N5).
            let urls = ToolContext.readFiles().filter { port.type == .file || !GizmoDisk.isFolder($0) }
            let values = (port.multiple ? urls : Array(urls.prefix(1))).map { GizmoPresentation.fileValue($0).1 }
            guard let first = values.first else { throw GizmoPlatformError.missingInput(port.name) }
            return .init(value: port.multiple ? .array(values) : first, fileRoots: urls)
        case "files":
            let panel = NSOpenPanel()
            panel.canChooseDirectories = port.type == .file
            panel.allowsMultipleSelection = port.multiple
            panel.message = port.label ?? port.name
            guard await panel.run() == .OK else { throw CancellationError() }
            let values = panel.urls.map { GizmoPresentation.fileValue($0).1 }
            guard let first = values.first else { throw CancellationError() }
            return .init(value: port.multiple ? .array(values) : first, fileRoots: panel.urls)
        case "screenshot", "screenshotText":
            let textOnly = port.acquisition.first == "screenshotText"
            let shot = try await captureToolScreenshot(readingText: textOnly)
            return .init(value: textOnly ? .string(shot.text) : GizmoPresentation.fileValue(shot.imageURL).1,
                         fileRoots: textOnly ? [] : [shot.imageURL])
        case "drawnScreen", "drawnScreenshot":
            guard let capture = try await captureDrawnScreen(areaFirst: port.acquisition.first == "drawnScreenshot") else { throw CancellationError() }
            let shot = try Self.writeCaptureFile(capture, prefix: "drawn")
            gizmoCaptureProvenance.remember(image: capture.image.data, screenFrame: capture.screenFrame)
            return .init(value: GizmoPresentation.fileValue(shot.imageURL).1, fileRoots: [shot.imageURL])
        case "screen":
            let capture = try await captureWholeScreen()
            let shot = try Self.writeCaptureFile(capture, prefix: "screen")
            gizmoCaptureProvenance.remember(image: capture.image.data, screenFrame: capture.screenFrame)
            return .init(value: GizmoPresentation.fileValue(shot.imageURL).1, fileRoots: [shot.imageURL])
        case LocaleAcquisition.acquisition:
            return .init(value: LocaleAcquisition.value())
        case PowerAcquisition.acquisition:
            return .init(value: try PowerAcquisition.value())
        case FrontWindowReader.acquisition:
            guard accessibilityIsTrusted() else {
                requestAccessibilityPermissionInteractively()
                throw GizmoPlatformError.permissionRequired("Accessibility")
            }
            // The app is taken here, past Gizmate's own activation; the AX
            // reads block and go off the main thread. Finder's selection is
            // an Apple event that stays on the main actor.
            let front = FrontApplicationTracker.shared.current()
            let selection = front?.bundleID == FrontWindowReader.finderBundleID ? FinderSelection.current().map(\.path) : []
            let source = AccessibilityFrontWindowSource(front: front, finderSelectionPaths: selection)
            let value = try await Task.detached { try FrontWindowReader.value(from: source) }.value
            return .init(value: value)
        default: throw GizmoPlatformError.missingInput(port.name)
        }
    }

    private func parseAcquiredText(_ text: String, port: GizmoPortV2) throws -> GizmoValueV2 {
        if !port.multiple && [.text, .markdown].contains(port.type) { return .string(text) }
        guard let data = text.data(using: .utf8), let value = try? JSONDecoder().decode(GizmoValueV2.self, from: data) else {
            throw GizmoPlatformError.incompatibleInput(port.name)
        }
        try value.validate(for: port)
        return value
    }

    static let notificationsNeedBundleReason = "This copy of Gizmate runs outside an app bundle (swift run), and macOS shows notifications only for an app bundle, so nothing can be notified. Run the packaged Gizmate.app."

    /// A gizmo's notification: asks once when macOS has not been asked, and
    /// shows nothing when the person said no.
    nonisolated static func postGizmoNotification(title: String, body: String) {
        func show() {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(identifier: "gizmate.gizmo.\(UUID().uuidString)", content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
        }
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral: show()
            case .notDetermined:
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in if granted { show() } }
            default: break
            }
        }
    }

    private func executeGizmoDelivery(_ capability: String, context: GizmoExecutionContext) throws -> GizmoExecutionResult {
        // A picture goes only where a paste can take it: replace (2026-09-17,
        // a clipboard history's card putting its picture into the front app).
        if capability == "delivery.replace", let image = context.inputs["text"], let path = image["path"]?.stringValue {
            let target = try replacementTarget(context)
            let file = try GizmoDisk.regularFile(URL(fileURLWithPath: path), within: context.scope.fileRoots, maximumBytes: GizmoImageInputs.maximumBytes)
            let data = try Data(contentsOf: file)
            guard let bitmap = NSBitmapImageRep(data: data), let tiff = bitmap.tiffRepresentation,
                  let png = data.starts(with: [0x89, 0x50, 0x4E, 0x47]) ? data : bitmap.representation(using: .png, properties: [:])
            else { throw GizmoPlatformError.execution("input \"text\": \"\(path)\" is not an image. Pass text or an image value.") }
            lastReplacementSourcePID = target
            replaceCurrentSelection(with: [(png, .png), (tiff, .tiff)])
            return .init(outputs: Dictionary(uniqueKeysWithValues: context.operation.outputs.map { ($0.name, image) }),
                         logs: "Pasted a \(bitmap.pixelsWide)×\(bitmap.pixelsHigh) image.", receipt: ["bytes": .number(Double(png.count))])
        }
        let text = try GizmoNativeExecutors.deliveryText(context)
        var receipt: [String: GizmoValueV2] = [:]
        switch capability {
        case "delivery.notes": receipt["noteID"] = .string(notesStore.add(title: context.package.manifest.name, text: text).id.uuidString)
        case "delivery.speak":
            let speech = SpeechOut.speak(text, rate: try GizmoSpeechRate(config: context.operation.execution.config["rate"]),
                                         language: try GizmoSpeechLanguage.code(config: context.operation.execution.config["language"]))
            receipt.merge(speech?.detail ?? [:]) { $1 }
            if let reason = speech?.notRead { return GizmoNativeExecutors.undelivered(text, reason: reason, context: context, receipt: receipt) }
        case "delivery.replace":
            lastReplacementSourcePID = try replacementTarget(context)
            replaceCurrentSelection(with: text)
        default: throw GizmoPlatformError.unsupportedCapability(capability)
        }
        return GizmoNativeExecutors.delivered(text, context: context, receipt: receipt)
    }

    /// The application a replace pastes into: the one a Ring or shortcut run
    /// captured at its invocation, or, for a resident's own run (a card
    /// pressed on an edge), the application in front at that moment, since
    /// the dock's panel never activates Gizmate (2026-09-17: a clipboard
    /// history's card pasting into the field the person is typing in). A
    /// lifecycle run has nobody pressing anything, and pastes nowhere.
    private func replacementTarget(_ context: GizmoExecutionContext) throws -> pid_t {
        if let session = context.scope.sessionID, let pid = gizmoReplacementTargets[session] { return pid }
        if context.scope.sessionID == "home", !context.scope.lifecycle, !context.scope.headless,
           let front = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           front != ProcessInfo.processInfo.processIdentifier { return front }
        throw GizmoPlatformError.execution("Run Replace from the Ring, a shortcut or an edge in the application whose selection you want to change.")
    }
}

/// The three stores the Ring and Edges pages and the built-in editor write,
/// each with the same `onChange` hook, so one loop can chain a capture onto it.
@MainActor
protocol LegacyWorkspaceStore: AnyObject {
    var onChange: (() -> Void)? { get set }
}

extension RingLayoutStore: LegacyWorkspaceStore {}
extension DockStore: LegacyWorkspaceStore {}
extension BuiltInOverridesStore: LegacyWorkspaceStore {}
