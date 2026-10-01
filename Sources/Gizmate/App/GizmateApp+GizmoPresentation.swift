import AppKit
import Foundation
import SwiftUI
import GizmateToolAgentCore

extension GizmateApp {
    func makeGizmoUIContext() -> GizmoUIContext {
        let ui = GizmoUIContext()
        ui.open = { [weak self] id, inputs in self?.presentGizmo(id: id, inputs: inputs) }
        ui.preview = { [weak self] draftID in
            guard let self, let draft = self.gizmoPlatform.packages.drafts.first(where: { $0.id == draftID }) else { return }
            self.presentGizmo(manifest: draft.manifest, draftID: draftID)
        }
        return ui
    }

    func presentGizmo(id: String, inputs: [String: GizmoInputBindingV2] = [:]) {
        do { presentGizmo(manifest: try gizmoPlatform.package(id).manifest, inputs: inputs) }
        catch { presentSelectionTranslationError(error.localizedDescription, title: "Gizmo") }
    }

    func presentGizmo(manifest: GizmoManifestV2, inputs: [String: GizmoInputBindingV2] = [:],
                      draftID: String? = nil, run: GizmoRunV2? = nil) {
        let surface = GizmoSurfaceView(platform: gizmoPlatform, manifest: manifest, ui: creationUI, inputs: inputs, draftID: draftID, run: run)
        let ref = GizmoPresentation.placementRef(manifest.id)
        let resultHost = draftID == nil ? resultHost(for: ref) : nil
        // A dock holds every resident off the glass by its own margin, so the
        // view carries no inset of its own (DESIGN.md §21); a window of its
        // own has nobody to do that, so the inset is applied here and only here.
        let hosted = NSHostingView(rootView: surface.environment(\.usesEdgeSurfaceStyle, resultHost != nil).padding(resultHost == nil ? 20 : 0).background(resultHost == nil ? Color(white: 0.11) : Color.clear).preferredColorScheme(.dark))
        hosted.sizingOptions = []
        if let resultHost {
            gizmoPanels[manifest.id]?.close()
            resultHost.present(hosted)
            if let edge = dockStore.edge(of: ref.storageID) { gizmoDockResults[edge] = manifest.id }
            return
        }
        let key = draftID.map { "draft:" + $0 } ?? manifest.id
        let panel = gizmoPanel(key: key, title: manifest.name)
        panel.contentView = hosted
        panel.makeKeyAndOrderFront(nil)
        SelfActivationGuard.activate()
    }

    /// The counterpart of `presentGizmo` for an agent's `gizmos_close`: the
    /// gizmo's own window, and the dock result it was presented into, if that
    /// dock is still showing it. A resident's pinned tab is the person's and
    /// is not touched.
    func dismissGizmo(id: String) {
        gizmoPanels[id]?.close()
        gizmoPanels[id] = nil
        for (edge, shown) in gizmoDockResults where shown == id {
            dockControllers.first { $0.edge == edge }?.resultHost().dismiss()
            gizmoDockResults[edge] = nil
        }
    }

    /// What a gesture that carries no selection of its own works on: the text
    /// the selection bar armed at the last drag, read while the source app was
    /// still in front, or nothing. The ring on that bar hands its text over
    /// without a second read; the quick menu, the shortcuts and an edge run a
    /// built-in with an empty string and read again, and an app with no AX
    /// text that answers no synthetic ⌘C (cmux, 2026-09-17) turned that into
    /// "couldn't read the selected text" beside the very text the bar showed.
    /// Only a gesture with nothing armed still reads now.
    static func gestureSelection(_ selection: String, armed: String?) -> String {
        selection.isEmpty ? armed ?? "" : selection
    }

    private var armedSelection: String? { translateButtonController?.selectedText }

    func runRegisteredGizmo(_ tool: GizmateTool, selection: String) {
        let id: String
        if tool.target.hasPrefix("gizmo:") { id = String(tool.target.dropFirst(6)) }
        else { id = ToolRef.generated(tool.id).storageID }
        do {
            let manifest = try gizmoPlatform.package(id).manifest
            let selection = Self.gestureSelection(selection, armed: armedSelection)
            let inputs = Self.gizmoGestureInputs(manifest, selectedText: selection, option: tool.chosenOption)
            runGizmoFromGesture(manifest, inputs: inputs)
        } catch { presentSelectionTranslationError(error.localizedDescription, title: tool.name) }
    }

    func runBuiltInGizmo(_ id: RingActionID, selection: String = "") {
        do {
            let manifest = try gizmoPlatform.package(ToolRef.builtIn(id).storageID).manifest
            let inputs = Self.gizmoGestureInputs(manifest, selectedText: Self.gestureSelection(selection, armed: armedSelection))
            runGizmoFromGesture(manifest, inputs: inputs)
        } catch { presentSelectionTranslationError(error.localizedDescription, title: id.summary) }
    }

    /// A tool with no views whose every output went where its `delivery`
    /// says has nothing left to show: it confirms the way `ToolOutput.clipboard`
    /// always did rather than opening a result window over the app the person
    /// is working in.
    static func gizmoDeliveredEverything(_ manifest: GizmoManifestV2, run: GizmoRunV2) -> Bool {
        guard manifest.views.isEmpty, let operation = manifest.operation(id: run.operationID) else { return false }
        return !operation.outputs.isEmpty && operation.outputs.allSatisfy { $0.delivery != nil }
    }

    /// A tool with no views that declares no outputs did everything it does
    /// when it ran: system.open opened the page, window.place moved the
    /// window. The Ring confirms with the line its native action logged, or
    /// that it is done, rather than opening an empty result window over what
    /// it just opened (tester1 round 16 N9). Nil for every other run.
    static func gizmoActionConfirmation(_ manifest: GizmoManifestV2, run: GizmoRunV2, logs: String?) -> String? {
        guard manifest.views.isEmpty, let operation = manifest.operation(id: run.operationID), operation.outputs.isEmpty else { return nil }
        // A script's logs are its stdout, not something said to the person.
        let line = GizmoPlatform.actionConfirmationLine(name: manifest.name, logs: operation.execution.runtime == .native ? logs : nil)
        // The end names the application, so a long link loses its middle.
        return line.count > 120 ? line.prefix(80) + "…" + line.suffix(39) : line
    }

    /// Speech and a replaced selection confirm themselves.
    static let gizmoDeliveryToasts: [GizmoDeliveryV2?: String] = [.clipboard: "copied", .notes: "saved to notes", .notification: "notified"]

    /// What the Ring toasts for a tool whose every output went where its
    /// delivery says: the gizmo's name and copied, saved to notes or
    /// notified; or, when every delivery was skipped (an empty output), its
    /// name and the reason's first sentence, so a press over the wrong app
    /// never says saved when nothing was (tester1 round 19 N2). Nil when
    /// the delivery confirms itself.
    static func gizmoDeliveryToast(_ manifest: GizmoManifestV2, run: GizmoRunV2, deliveries: [GizmoDeliveryReceipt]) -> String? {
        if !deliveries.isEmpty, deliveries.allSatisfy({ !$0.delivered }), let headline = deliveries.first?.headline {
            return "\(manifest.name) — \(headline)"
        }
        guard let done = gizmoDeliveryToasts[manifest.operation(id: run.operationID)?.outputs.first?.delivery] else { return nil }
        return "\(manifest.name) — \(done)"
    }

    /// What a selection read hands a gizmo, or nil when nothing is selected:
    /// the text as selected (`TextNormalizer.selectedText`), never the prose
    /// cleaner's. A gesture's snapshot and a run's own selection acquisition
    /// both read through it, so a Ring run gets what a preview passes inline.
    static func gizmoSelection(_ read: String?) -> String? {
        let text = TextNormalizer.selectedText(read ?? "")
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }

    static func gizmoGestureInputs(_ manifest: GizmoManifestV2, selectedText: String, option: String? = nil) -> [String: GizmoInputBindingV2] {
        guard let operation = manifest.operations.first else { return [:] }
        var inputs: [String: GizmoInputBindingV2] = [:]
        if let option, operation.inputs.contains(where: { $0.name == "option" }) { inputs["option"] = .inline(.string(option)) }
        if !selectedText.isEmpty {
            for port in operation.inputs where port.acquisition.contains("selection") && !port.multiple && [.text, .markdown].contains(port.type) {
                inputs[port.name] = .inline(.string(selectedText))
            }
        }
        return inputs
    }

    /// A headless gesture must capture its selection while the source app still
    /// owns focus. The run panel becomes key, so leaving selection acquisition
    /// to `GizmoPlatform.run` makes AX and Cmd+C inspect Gizmate instead.
    static func gizmoNeedsSelectionSnapshot(
        _ manifest: GizmoManifestV2,
        inputs: [String: GizmoInputBindingV2]
    ) -> Bool {
        guard let operation = manifest.operations.first else { return false }
        return operation.inputs.contains { port in
            inputs[port.name] == nil
                && port.acquisition.first == "selection"
                && !port.multiple
                && [.text, .markdown].contains(port.type)
        }
    }

    /// What the gesture already tried before handing the run over: a
    /// selection port still unbound after `runGizmoFromGesture` was read once,
    /// with the source app still in front, and came back empty. The run must
    /// not read it again (`GizmoRunScope.triedAcquisitions`).
    static func gestureTriedAcquisitions(_ manifest: GizmoManifestV2, inputs: [String: GizmoInputBindingV2]) -> Set<String> {
        gizmoNeedsSelectionSnapshot(manifest, inputs: inputs) ? ["selection"] : []
    }

    func runContextualSummary(_ text: String, kind: String) {
        do {
            let manifest = try gizmoPlatform.package(ToolRef.builtIn(.summarize).storageID).manifest
            runGizmoFromGesture(manifest, inputs: ["source": .inline(.string(text)), "sourceKind": .inline(.string(kind))])
        } catch { presentSelectionTranslationError(error.localizedDescription, title: "Summarize") }
    }

    func runNoteGizmo(_ text: String, tag: NoteTag?) {
        do {
            let manifest = try gizmoPlatform.package(ToolRef.builtIn(.saveNote).storageID).manifest
            var inputs = Self.gizmoGestureInputs(manifest, selectedText: Self.gestureSelection(text, armed: armedSelection))
            if let tag, manifest.operations.first?.inputs.contains(where: { $0.name == "noteTag" }) == true {
                inputs["noteTag"] = .inline(.string(tag.id.uuidString))
            }
            runGizmoFromGesture(manifest, inputs: inputs)
        } catch { presentSelectionTranslationError(error.localizedDescription, title: "Notes") }
    }

    func runGizmoFromGesture(_ manifest: GizmoManifestV2, inputs: [String: GizmoInputBindingV2]) {
        if Self.gizmoNeedsSelectionSnapshot(manifest, inputs: inputs) {
            snapshotSelectionThenRunGizmo(manifest, inputs: inputs)
            return
        }
        routeGizmoFromGestureNow(manifest, inputs: inputs)
    }

    private func snapshotSelectionThenRunGizmo(
        _ manifest: GizmoManifestV2,
        inputs: [String: GizmoInputBindingV2]
    ) {
        guard accessibilityIsTrusted() else {
            requestAccessibilityPermissionInteractively()
            return
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
            let started = Date()
            GizmateLog.selection.notice("snapshot for \(manifest.id, privacy: .public): reading \(front, privacy: .public)")
            self.selectionReader.readSelectedTextContext(allowClipboardFallback: true) { [weak self] context in
                guard let self else { return }
                let elapsed = Int(Date().timeIntervalSince(started) * 1000)
                guard let text = Self.gizmoSelection(context?.text) else {
                    let missingSelectionPorts = manifest.operations.first?.inputs.filter {
                        inputs[$0.name] == nil && $0.acquisition.first == "selection"
                    } ?? []
                    if missingSelectionPorts.allSatisfy({ $0.acquisition.dropFirst().isEmpty == false }) {
                        GizmateLog.selection.notice("snapshot for \(manifest.id, privacy: .public): empty after \(elapsed, privacy: .public) ms; running with the next provider")
                        self.routeGizmoFromGestureNow(manifest, inputs: inputs)
                    } else {
                        GizmateLog.selection.notice("snapshot for \(manifest.id, privacy: .public): empty after \(elapsed, privacy: .public) ms; nothing else supplies it")
                        self.presentSelectionTranslationError(
                            "Gizmate couldn’t read the selected text. Select text in the source app and try again.",
                            title: manifest.name
                        )
                    }
                    return
                }

                GizmateLog.selection.notice("snapshot for \(manifest.id, privacy: .public): \(text.count, privacy: .public) characters after \(elapsed, privacy: .public) ms")
                var captured = Self.gizmoGestureInputs(manifest, selectedText: text)
                captured.merge(inputs) { _, explicit in explicit }
                self.routeGizmoFromGestureNow(manifest, inputs: captured)
            }
        }
    }

    private func routeGizmoFromGestureNow(_ manifest: GizmoManifestV2, inputs: [String: GizmoInputBindingV2]) {
        Self.routeGizmoGesture(manifest, inputs: inputs,
            present: { self.presentGizmo(manifest: $0, inputs: $1) },
            execute: { self.executeGizmoFromGesture($0, inputs: $1) })
    }

    /// All launch paths use the manifest's experience, including replacements
    /// installed under a shipped built-in's identity.
    static func routeGizmoGesture(_ manifest: GizmoManifestV2, inputs: [String: GizmoInputBindingV2],
        present: (GizmoManifestV2, [String: GizmoInputBindingV2]) -> Void,
        execute: (GizmoManifestV2, [String: GizmoInputBindingV2]) -> Void) {
        if manifest.experience == .app { present(manifest, inputs) }
        else { execute(manifest, inputs) }
    }

    /// Gesture context stays with this run even if a prompt temporarily focuses
    /// Gizmate, or another tool starts before a replacement result arrives.
    private func executeGizmoFromGesture(_ manifest: GizmoManifestV2, inputs: [String: GizmoInputBindingV2]) {
        let sourcePID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let sessionID = "gesture:" + UUID().uuidString
        if let sourcePID, sourcePID != ProcessInfo.processInfo.processIdentifier { gizmoReplacementTargets[sessionID] = sourcePID }
        translateButtonController?.close()
        translateButtonController = nil
        usageStatsStore.recordGizmoRun(name: manifest.name)
        let key = manifest.id
        gizmoForegroundTasks[key]?.cancel()
        let token = UUID()
        gizmoForegroundTokens[key] = token
        let invocationPoint = NSEvent.mouseLocation
        let nativePanel = prepareLegacyBuiltInResultPanel(
            manifest: manifest,
            inputs: inputs,
            near: invocationPoint
        ) { [weak self] in
            self?.gizmoForegroundTasks[key]?.cancel()
        }
        // No window until there is something to show (2026-09-17: a
        // "Waiting for input…" panel, 620pt of nothing, opened over the app
        // for every run and sat there while the person drew). What the run
        // acquires is its own signal; a script still working after a moment
        // gets a held toast; the result, a toast or a window, comes at the
        // end. ponytail: nothing stops a running script, which ends at its
        // timeout (120 s); an Esc that cancels the run if it is asked for.
        let working: Task<Void, Never>? = nativePanel == nil ? Task { @MainActor [weak self] in
            var runningSince: Date?
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, !Task.isCancelled, self.gizmoForegroundTokens[key] == token else { return }
                let running = self.gizmoPlatform.runs.runs.last { $0.sessionID == sessionID }?.status == .running
                runningSince = running ? (runningSince ?? Date()) : nil
                if let since = runningSince, Date().timeIntervalSince(since) >= 0.8 {
                    ToastHUD.shared.show(text: manifest.name + "…", held: true)
                    return
                }
            }
        } : nil
        // Selection must be acquired before showing a panel that takes focus.
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                working?.cancel()
                ToastHUD.shared.release()
                if self.gizmoForegroundTokens[key] == token {
                    self.gizmoForegroundTasks[key] = nil
                    self.gizmoForegroundTokens[key] = nil
                }
                self.gizmoReplacementTargets[sessionID] = nil
            }
            do {
                let snapshot = try self.gizmoPlatform.package(manifest.id, revision: manifest.revision)
                var scope = GizmoRunScope(capabilities: self.gizmoPlatform.approvedPackageCapabilities(snapshot), sessionID: sessionID)
                scope.triedAcquisitions = Self.gestureTriedAcquisitions(manifest, inputs: inputs)
                // Choosing a built-in/legacy tool is consent to its visible Mac
                // action. Script execution still has its separate exact hash gate.
                if manifest.operations.first?.execution.capability == "legacy.execute" {
                    scope.capabilities.formUnion(["legacy.execute", "input.selection"])
                }
                let operationID = manifest.operations.first?.id ?? "run"
                var run = try await self.gizmoPlatform.run(gizmoID: manifest.id, operationID: operationID,
                    inputs: inputs, scope: scope, revision: manifest.revision)
                // A background operation answers queued, so the Ring watches it
                // here: the held toast carries the fraction the script writes,
                // and a failure reaches the person instead of only the run log.
                while [.queued, .awaitingInput, .running].contains(run.status) {
                    let fraction = self.gizmoPlatform.progress(of: run.id)?["fraction"]?.numberValue
                    ToastHUD.shared.show(text: manifest.name + "…" + (fraction.map { " \(Int($0 * 100))%" } ?? ""), held: true)
                    try await Task.sleep(nanoseconds: 500_000_000)
                    run = self.gizmoPlatform.runs.runs.first { $0.id == run.id } ?? run
                }
                if run.status == .cancelled { return }
                if run.status == .failed { throw GizmoPlatformError.execution(run.error ?? "\(manifest.name) failed.") }
                guard self.gizmoForegroundTokens[key] == token else { return }
                if try !self.deliverLegacyGizmo(
                    run: run,
                    manifest: manifest,
                    sourcePID: sourcePID,
                    near: invocationPoint,
                    preparedPanel: nativePanel
                ) {
                    if Self.gizmoDeliveredEverything(manifest, run: run) {
                        if let toast = Self.gizmoDeliveryToast(manifest, run: run, deliveries: self.gizmoPlatform.deliveries[run.id] ?? []) {
                            ToastHUD.shared.show(text: toast)
                        }
                    } else if let confirmation = Self.gizmoActionConfirmation(manifest, run: run, logs: self.gizmoPlatform.logs[run.id]) {
                        ToastHUD.shared.show(text: confirmation)
                    } else {
                        self.presentGizmo(manifest: manifest, inputs: run.inputs, run: run)
                    }
                }
            } catch {
                guard self.gizmoForegroundTokens[key] == token else { return }
                guard !(error is CancellationError), error as? GizmoPlatformError != .cancelled else { return }
                if let nativePanel {
                    nativePanel.showError(error.localizedDescription)
                } else {
                    self.presentSelectionTranslationError(error.localizedDescription, title: manifest.name)
                }
            }
        }
        gizmoForegroundTasks[key] = task
    }

    private func gizmoPanel(key: String, title: String) -> NSPanel {
        if let panel = gizmoPanels[key] { panel.title = title; return panel }
        let panel = GizmoRunPanel(contentRect: NSRect(x: 0, y: 0, width: 620, height: 650),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = title
        panel.titlebarAppearsTransparent = true
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.minSize = NSSize(width: 420, height: 300)
        panel.backgroundColor = NSColor(Color(white: 0.11))
        panel.center()
        gizmoPanels[key] = panel
        return panel
    }
}

private final class GizmoRunPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { close() }
    override func close() {
        // Remove the host so SwiftUI cancels lifecycle tasks for a hidden app.
        contentView = nil
        super.close()
    }
}
