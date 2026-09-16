import AppKit
import Foundation
import GizmateToolAgentCore

extension GizmateApp {
    /// Runs a `.native` tool. No approval gate and no runtime: the action comes
    /// from a closed catalog, so there is no arbitrary code to review.
    @MainActor
    func runNativeTool(_ tool: GizmateTool, selection: String) {
        let context = ToolContext.current(selection: selection, for: tool.input)
        // Captured strongly: a `.saveToNote` run that outlives the app delegate
        // must still land the note, and the store is what owns it.
        let notes = notesStore
        Task { @MainActor [weak self] in
            do {
                let result = try await NativeToolRunner.run(tool, context: context, notes: notes)
                guard let self else { return }
                switch tool.output {
                case .clipboard where result.text != nil:
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(result.text ?? "", forType: .string)
                    ToastHUD.shared.show(text: "\(tool.name) — copied")
                case .replace where result.text != nil:
                    self.lastReplacementSourcePID = self.selectionSourcePID
                    self.replaceCurrentSelection(with: result.text ?? "")
                case .notes where result.text != nil:
                    self.keepNote(result.text ?? "", title: tool.name, tagID: self.gizmoNoteTagID)
                case .speak where result.text != nil:
                    SpeechOut.speak(result.text ?? "")
                default:
                    ToastHUD.shared.show(text: result.message)
                }
            } catch {
                self?.presentSelectionTranslationError(
                    error.localizedDescription,
                    title: tool.name
                )
            }
        }
    }

    /// Runs a `.python` tool. Three gates before anything executes: uv has to be
    /// installed, the context has to satisfy the tool's declared input, and the
    /// user has to have approved this exact script.
    @MainActor
    func runScriptTool(
        _ tool: GizmateTool,
        selection: String,
        screenshot: ToolScreenshot? = nil
    ) {
        guard let uv = uvBootstrap.executable else {
            presentSelectionTranslationError(
                ToolRunError.uvMissing.localizedDescription,
                title: tool.name
            )
            presentMainWindow(section: .home)
            return
        }
        guard let script = toolsStore.script(for: tool.id),
              !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            presentSelectionTranslationError(
                ToolRunError.scriptMissing.localizedDescription,
                title: tool.name
            )
            return
        }

        let context = ToolContext.current(selection: selection, screenshot: screenshot, for: tool.input)
        guard let arguments = context.arguments(for: tool.input) else {
            screenshot.map { try? FileManager.default.removeItem(at: $0.imageURL) }
            presentSelectionTranslationError(
                ToolRunError.noInput(tool.input).localizedDescription ?? "Nothing to work on.",
                title: tool.name
            )
            return
        }

        // The capture is this run's own file. Whatever happens to it — approved,
        // refused, run, failed — it goes away with the run.
        let temporaryFiles = screenshot.map { [$0.imageURL] } ?? []
        let hash = toolsStore.approvalHash(for: tool)
        Task {
            var approved = ToolApprovals.isApproved(tool.id, hash: hash)
            if !approved { approved = await presentScriptApproval(tool, script: script, hash: hash) }
            guard approved else {
                temporaryFiles.forEach { try? FileManager.default.removeItem(at: $0) }
                return
            }
            execute(
                tool,
                script: script,
                arguments: arguments,
                uv: uv,
                temporaryFiles: temporaryFiles
            )
        }
    }

    /// The review gate. Shown before a script's first run and again whenever its
    /// code changes, because approval is of a specific script, not of a name.
    ///
    /// - Returns: whether the user approved, awaited, so the caller can clean
    ///   up after a refusal.
    @MainActor
    private func presentScriptApproval(
        _ tool: GizmateTool,
        script: String,
        hash: String?
    ) async -> Bool {
        // Reached only when nobody has run this exact script yet — a tool saved
        // without testing, or one whose file changed on disk. The normal path
        // (generate → Install & test → Save) approves itself and never lands here.
        //
        // Leads with what the tool says it does rather than the source: a wall of
        // Python is not something anyone reads in a modal, and burying the one
        // sentence that matters under it makes the dialog worse than useless.
        // "Show code" is there for when it does matter.
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Run “\(tool.name)” for the first time?"
        alert.informativeText = [
            tool.brief.isEmpty ? nil : tool.brief,
            "It runs code on your Mac with your access — Gizmate doesn't restrict what it can do.",
            // Its own line rather than appended to the row below: handing a
            // script a key is the one thing here the user might refuse over, and
            // it should not be the fourth item in a run-on sentence.
            tool.secretNames.isEmpty
                ? nil
                : "Reads your secrets: \(tool.secretNames.sorted().joined(separator: ", "))",
            // Same reasoning: turning notes on re-asks, and the ask names why.
            tool.usesNotes ? "Reads the notes you ticked in Notes." : nil,
            "Network: \(tool.declaresNetwork ? "yes" : "not declared")  ·  "
                + "Saves to: \(tool.resolvedOutputDirectory?.lastPathComponent ?? "a temporary folder")  ·  "
                + "Stops after \(tool.timeoutSeconds)s",
        ]
        .compactMap { $0 }
        .joined(separator: "\n\n")
        alert.addButton(withTitle: "Run")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Show code")

        NSApp.activate(ignoringOtherApps: true)
        switch await alert.run() {
        case .alertFirstButtonReturn:
            break
        case .alertThirdButtonReturn:
            guard await Self.presentCode(script, name: tool.name) else { return false }
        default:
            return false
        }
        ToolApprovals.approve(tool.id, hash: hash)
        return true
    }

    /// The source, for the one person in ten who wants it. Returns whether they
    /// still want to run after reading.
    @MainActor
    private static func presentCode(_ script: String, name: String) async -> Bool {
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 620, height: 380))
        textView.string = script
        textView.isEditable = false
        textView.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        textView.isVerticallyResizable = true
        textView.autoresizingMask = [.width]

        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 620, height: 380))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        scroll.documentView = textView

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = name
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Run")
        alert.addButton(withTitle: "Cancel")
        return await alert.run() == .alertFirstButtonReturn
    }

    @MainActor
    private func execute(
        _ tool: GizmateTool,
        script: String,
        arguments: [String],
        uv: URL,
        /// Deleted once the run is over, whatever its outcome. A screen capture
        /// belongs to the run that asked for it.
        temporaryFiles: [URL] = []
    ) {
        let screenPoint = NSEvent.mouseLocation
        let panel = tool.output == .panel ? presentGizmoResultPanel(for: tool, near: screenPoint) : nil
        let loadingBar = panel == nil ? showInstantTranslationLoading(near: screenPoint) : nil

        Task { @MainActor [weak self] in
            defer {
                self?.hideInstantTranslationLoading(loadingBar)
                temporaryFiles.forEach { try? FileManager.default.removeItem(at: $0) }
            }
            do {
                let result = try await ToolRunner.run(
                    tool: tool,
                    script: script,
                    arguments: arguments,
                    uv: uv
                )
                guard let self else { return }
                guard result.isSuccess else {
                    self.presentToolFailure(tool, detail: result.stderr.isEmpty
                        ? "The script exited with code \(result.exitCode)."
                        : result.stderr, panel: panel)
                    return
                }
                self.deliver(result, for: tool, near: screenPoint, panel: panel)
            } catch {
                self?.presentToolFailure(tool, detail: error.localizedDescription, panel: panel)
            }
        }
    }

    /// Routes a finished run by the tool's declared output.
    @MainActor
    /// - Parameter panel: the result panel already opened for a `.panel`
    ///   gizmo, showing its progress; the answer lands in it.
    private func deliver(
        _ result: ToolRunResult,
        for tool: GizmateTool,
        near screenPoint: NSPoint,
        panel: TranslationPanelController? = nil
    ) {
        switch tool.output {
        case .files:
            guard let first = result.producedFiles.first else {
                ToastHUD.shared.show(text: "\(tool.name) — nothing produced")
                return
            }
            let count = result.producedFiles.count
            ToastHUD.shared.show(
                text: count == 1
                    ? "\(tool.name) — \(first.lastPathComponent)"
                    : "\(tool.name) — \(count) files"
            )
            NSWorkspace.shared.activateFileViewerSelecting(result.producedFiles)
        case .clipboard:
            let text = result.text
            guard !text.isEmpty else {
                ToastHUD.shared.show(text: "\(tool.name) — no output")
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            ToastHUD.shared.show(text: "\(tool.name) — copied")
        case .replace:
            let text = result.text
            guard !text.isEmpty else {
                ToastHUD.shared.show(text: "\(tool.name) — no output")
                return
            }
            lastReplacementSourcePID = selectionSourcePID
            replaceCurrentSelection(with: text)
        case .panel:
            let text = result.text
            let panel = panel ?? presentGizmoResultPanel(for: tool, near: screenPoint)
            guard !text.isEmpty else {
                panel.showError("\(tool.name) produced no output.")
                return
            }
            panel.showTranslation(text, isFinal: true)
        case .notify:
            let text = result.text
            ToastHUD.shared.show(
                text: text.isEmpty ? "\(tool.name) — done" : "\(tool.name) — \(text.prefix(60))"
            )
        case .notes:
            let text = result.text
            guard !text.isEmpty else {
                ToastHUD.shared.show(text: "\(tool.name) — no output")
                return
            }
            // Titled with the gizmo rather than the answer's first line: a list
            // of notes all called "Summary" is unreadable, "Summarize page" is not.
            keepNote(text, title: tool.name, tagID: gizmoNoteTagID)
        case .speak:
            let text = result.text
            guard !text.isEmpty else {
                ToastHUD.shared.show(text: "\(tool.name) — no output")
                return
            }
            SpeechOut.speak(text)
        case .annotate:
            // A script or agent never captured a screen of its own, so the
            // shapes land on the one the user is looking at.
            let frame = NSScreen.screens.first { $0.frame.contains(screenPoint) }?.frame
                ?? NSScreen.main?.frame
                ?? .zero
            presentGizmoAnnotations(result.text, screenFrame: frame, toolName: tool.name)
        case .surface:
            // A surface has no result to deliver; its rows are already on the
            // edge, so toasting the run itself would report an answer that is
            // not one. But this run is very likely the one that just approved
            // the script — `SurfaceRefresh.outcome` cannot run an unapproved
            // surface at all, so "run it once from the ring, or test it from
            // its editor in Home" (its own failure message) is the only route
            // in, and the hover trigger that runs it from here on has nowhere
            // to put a "this worked" message. This toast is that
            // confirmation, and it names whatever is still missing — an edge
            // — since "it worked" is not true yet for a gizmo nothing will
            // ever open. Points at Edges, not Home: edge placement is Edges'
            // screen now (Task 3), and sending someone to Home to do a thing
            // Home no longer does is the exact failure the navigation
            // restructure exists to remove.
            let placed = dockStore.edge(of: ToolRef.generated(tool.id).storageID) != nil
            ToastHUD.shared.show(
                text: placed
                    ? "\(tool.name) — ready on its edge"
                    : "\(tool.name) — approved. Pick an edge for it in Edges."
            )
        }
    }

    @MainActor
    private func presentToolFailure(_ tool: GizmateTool, detail: String, panel: TranslationPanelController? = nil) {
        analyticsClient.track(.errorOccurred, properties: [
            "error_type": "script_tool",
            "error_context": "tool_run"
        ])
        // Scripts fail with tracebacks; the last lines carry the actual cause.
        let tail = detail
            .components(separatedBy: .newlines)
            .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .suffix(8)
            .joined(separator: "\n")
        let message = tail.isEmpty ? "The tool failed with no output." : tail
        // A panel already shimmering "Thinking" must not be left doing so
        // behind an alert; the failure is its answer.
        if let panel {
            panel.showError(message)
            return
        }
        presentSelectionTranslationError(message, title: "\(tool.name) failed")
    }
}
