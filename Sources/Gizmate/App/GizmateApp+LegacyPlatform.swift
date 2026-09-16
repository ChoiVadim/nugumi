import AppKit
import CryptoKit
import Foundation
import GizmateToolAgentCore
import UniformTypeIdentifiers

/// Compatibility ends here: the old definition supplies an executor and delivery
/// preference, while the platform owns acquisition, run history and artifacts.
extension GizmateApp {
    @MainActor
    func executeLegacyGizmo(_ context: GizmoExecutionContext) async throws -> GizmoExecutionResult {
        var result = try await executeLegacyGizmoBody(context)
        if let encoded = context.operation.execution.config["definition"],
           let tool = try? encoded.decode(GizmateTool.self), tool.output == .annotate,
           let text = result.outputs["result"]?.stringValue {
            let response = AskGizmateResponse.parse(text)
            result.outputs["message"] = .string(response.message)
            result.outputs["annotations"] = try .init(encoding: Self.legacyTypedAnnotations(response.annotations))
            if tool.input.isImage, let source = context.inputs["source"] { result.outputs["image"] = source }
        }
        return result
    }

    @MainActor
    private func executeLegacyGizmoBody(_ context: GizmoExecutionContext) async throws -> GizmoExecutionResult {
        try Task.checkCancellation()
        let configuration = context.operation.execution.config
        if let raw = configuration["builtIn"]?.stringValue,
           let action = RingActionID(rawValue: raw) {
            return try await executeLegacyBuiltIn(action, context: context)
        }
        guard let definition = configuration["definition"] else {
            throw GizmoPlatformError.execution("This compatibility tool has no saved definition.")
        }
        var tool = try definition.decode(GizmateTool.self)
        if let option = context.inputs["option"]?.stringValue {
            guard tool.options.contains(option) else { throw GizmoPlatformError.incompatibleInput("option") }
            tool.chosenOption = option
        }
        let input = try Self.legacyInput(tool: tool, context: context)

        switch tool.kind {
        case .prompt:
            let mode = TranslationMode.custom(tool)
            let language = tool.output == .replace ? draftTargetLanguage : targetLanguage
            let composition = compositionSettings(for: mode, appCategory: AppCategoryClassifier.frontmostCategory())
            let answer = try await currentBackend.translate(
                input.arguments.joined(separator: "\n"), images: input.images,
                to: language, mode: mode, composition: composition,
                thinkingLevel: textThinkingLevel, onPartial: { _ in })
            let result = TextNormalizer.cleanedTranslation(answer)
            guard !result.isEmpty else { throw GizmoPlatformError.execution("The model returned no result.") }
            recordTranslation(source: input.arguments.joined(separator: "\n"), result: result,
                              kind: .selection, targetLanguage: language)
            return try Self.legacyTextResult(result, tool: tool)

        case .python:
            let script = configuration["script"]?.stringValue ?? ""
            guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ToolRunError.scriptMissing }
            let hash = Self.legacyApprovalHash(tool, script: script)
            try await approveLegacyExecution(tool, script: script, hash: hash, mayRequest: context.scope.mayRequestPermission)
            guard let uv = uvBootstrap.executable else { throw ToolRunError.uvMissing }
            let result = try await ToolRunner.run(tool: tool, script: script, arguments: input.arguments,
                uv: uv, deliverOutputs: false, includeNotes: tool.usesNotes && NotesAccess.isEnabled)
            try Task.checkCancellation()
            guard result.isSuccess else {
                throw GizmoPlatformError.execution(result.stderr.isEmpty
                    ? "The script exited with code \(result.exitCode)." : result.stderr)
            }
            if tool.output == .files {
                let roots = try Set(result.producedFiles.map(Self.legacyScratchRoot))
                let files = try Self.importLegacyFiles(result.producedFiles, roots: Array(roots), into: context.workspace)
                return .init(outputs: ["result": .array(files)], logs: result.stdout + result.stderr)
            }
            var output = try Self.legacyTextResult(result.text, tool: tool)
            output.logs = result.stdout + result.stderr
            return output

        case .native:
            var nativeTool = tool
            if nativeTool.input == .screenshotText { nativeTool.input = .selection }
            let result = try await NativeToolRunner.run(nativeTool, context: input.context, notes: notesStore)
            try Task.checkCancellation()
            if tool.output == .files {
                let files = try Self.importLegacyFiles(result.files, roots: context.scope.fileRoots, into: context.workspace)
                return .init(outputs: ["result": .array(files)], logs: result.message)
            }
            // A receipt is a log, not transformed text: copying “Opened Safari”
            // would change the behavior of a native action with no text output.
            return .init(outputs: result.text.map { ["result": .string($0)] } ?? [:], logs: result.message)
        }
    }

    /// Returns false for results which belong in the standard V2 renderer.
    /// Delivery runs only for a direct user gesture; an agent calling a tool gets
    /// its artifacts back and chooses any further action explicitly.
    @MainActor @discardableResult
    func deliverLegacyGizmo(run: GizmoRunV2, manifest: GizmoManifestV2,
                            sourcePID: pid_t? = nil, near point: NSPoint? = nil,
                            preparedPanel: TranslationPanelController? = nil) throws -> Bool {
        guard run.status == .succeeded,
              let operation = manifest.operations.first(where: { $0.id == run.operationID }),
              operation.execution.capability == "legacy.execute" else { return false }
        let config = operation.execution.config
        let value = try run.outputs["result"].map(gizmoPlatform.artifacts.value) ?? .null
        if let raw = config["builtIn"]?.stringValue, let action = RingActionID(rawValue: raw) {
            let sourceKind = try legacyRunInput("sourceKind", run: run)?.stringValue
            if let mode = Self.legacyBuiltInPanelMode(action, sourceKind: sourceKind) {
                let source = try legacyRunInput("source", run: run)?.stringValue ?? ""
                let controller = preparedPanel ?? makeLegacyBuiltInResultPanel(
                    source: source, action: action, mode: mode,
                    near: point ?? NSEvent.mouseLocation
                )
                controller.showTranslation(value.platformText, isFinal: true)
                return true
            }
            switch action {
            case .rewrite, .genZ:
                try deliverLegacyReplacement(value.platformText, sourcePID: sourcePID)
                return true
            case .ask, .dictate, .live: return true
            case .saveNote:
                ToastHUD.shared.show(text: "Saved to notes")
                return true
            default: return false
            }
        }
        guard let encoded = config["definition"] else { return false }
        let tool = try encoded.decode(GizmateTool.self)
        if tool.kind == .native {
            let textDelivery: Set<ToolOutput> = [.clipboard, .replace, .notes, .speak]
            // The original native runner only routes actual returned text for
            // these four modes. Every other action already completed its effect.
            if !textDelivery.contains(tool.output) || value.stringValue == nil {
                ToastHUD.shared.show(text: gizmoPlatform.logs[run.id] ?? "\(tool.name) — done")
                return true
            }
        }
        let text = value.stringValue ?? ""
        switch tool.output {
        case .panel, .surface: return false
        case .replace:
            try deliverLegacyReplacement(text, sourcePID: sourcePID)
        case .clipboard:
            guard !text.isEmpty else { throw GizmoPlatformError.execution("The tool produced no text to copy.") }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            ToastHUD.shared.show(text: "\(tool.name) — copied")
        case .notes:
            guard !text.isEmpty else { throw GizmoPlatformError.execution("The tool produced no text to save.") }
            keepNote(text, title: tool.name, tagID: gizmoNoteTagID)
        case .speak:
            guard !text.isEmpty else { throw GizmoPlatformError.execution("The tool produced no text to read.") }
            SpeechOut.speak(text)
        case .annotate:
            guard let input = run.inputs["source"]?.artifact,
                  let imagePath = try gizmoPlatform.artifacts.value(input)["path"]?.stringValue else { return false }
            let imageFile = try GizmoDisk.regularFile(URL(fileURLWithPath: imagePath), within: [gizmoPlatform.artifacts.managedDirectory(input)])
            guard let frame = gizmoCaptureProvenance.screenFrame(for: try Data(contentsOf: imageFile, options: .mappedIfSafe)) else {
                // Imported pictures carry image-local annotations. A screen under
                // today's mouse cursor cannot stand in for their capture origin.
                return false
            }
            presentGizmoAnnotations(text, screenFrame: frame, toolName: tool.name)
        case .notify:
            ToastHUD.shared.show(text: text.isEmpty ? "\(tool.name) — done" : "\(tool.name) — \(text.prefix(100))")
        case .files:
            let files = value.arrayValue ?? []
            guard !files.isEmpty else { throw GizmoPlatformError.execution("The tool produced no files.") }
            let delivered = try Self.exportLegacyFiles(files, to: tool.resolvedOutputDirectory)
            NSWorkspace.shared.activateFileViewerSelecting(delivered)
            ToastHUD.shared.show(text: "\(tool.name) — \(delivered.count) files")
        }
        return true
    }

    static func legacyBuiltInPanelMode(
        _ action: RingActionID,
        sourceKind: String? = nil
    ) -> TranslationMode? {
        switch action {
        case .explain, .capture: return .selection
        case .reply: return .smartReply
        case .summarize: return sourceKind == "chat" ? .summarizeChat : .summarizePage
        case .rewrite, .genZ, .ask, .dictate, .live, .saveNote: return nil
        }
    }

    private func legacyRunInput(_ name: String, run: GizmoRunV2) throws -> GizmoValueV2? {
        guard let binding = run.inputs[name] else { return nil }
        if let value = binding.value { return value }
        if let artifact = binding.artifact { return try gizmoPlatform.artifacts.value(artifact) }
        return nil
    }

    /// Whether a built-in's result panel may open before its run starts:
    /// only when the run has nothing left to acquire. The panel closes
    /// itself on any click outside it (`dismissesOnOutsideClick`) and its
    /// close cancels the run it was opened for, so a panel already on
    /// screen while Capture's `screencapture -i` waits for a drag is
    /// cancelled by the drag's first click: every Capture from the Ring
    /// ended "Stopped." two seconds in, with nothing shown (tester2 round 5).
    /// The same holds for a selection port left to `ask`: the click into the
    /// ask field would have closed the panel. Those runs show the progress
    /// panel while they acquire, and the result panel opens on delivery.
    static func legacyBuiltInPanelOpensBeforeRun(_ operation: GizmoOperationV2, inputs: [String: GizmoInputBindingV2]) -> Bool {
        operation.inputs.allSatisfy { inputs[$0.name] != nil || $0.acquisition.isEmpty }
    }

    func prepareLegacyBuiltInResultPanel(
        manifest: GizmoManifestV2,
        inputs: [String: GizmoInputBindingV2],
        near point: NSPoint,
        onClose: @escaping () -> Void
    ) -> TranslationPanelController? {
        guard let operation = manifest.operations.first,
              operation.execution.capability == "legacy.execute",
              Self.legacyBuiltInPanelOpensBeforeRun(operation, inputs: inputs),
              let raw = operation.execution.config["builtIn"]?.stringValue,
              let action = RingActionID(rawValue: raw)
        else { return nil }
        let sourceKind = inputs["sourceKind"]?.value?.stringValue
        guard let mode = Self.legacyBuiltInPanelMode(action, sourceKind: sourceKind) else { return nil }
        return makeLegacyBuiltInResultPanel(
            source: inputs["source"]?.value?.stringValue ?? "",
            action: action,
            mode: mode,
            near: point,
            onClose: onClose
        )
    }

    private func makeLegacyBuiltInResultPanel(
        source: String,
        action: RingActionID,
        mode: TranslationMode,
        near point: NSPoint,
        onClose: (() -> Void)? = nil
    ) -> TranslationPanelController {
        let language = [.reply].contains(action) ? draftTargetLanguage : targetLanguage
        let controller = TranslationPanelController(
            anchor: .point(point, panelSide: .right),
            sourceText: source,
            targetLanguage: language,
            resultLabel: mode.resultLabel,
            loadingPlaceholder: mode.loadingPlaceholder,
            showsSource: false,
            showsFollowUp: true,
            onFollowUp: { [weak self] instruction in
                self?.reviseCurrentPanel(
                    instruction: instruction,
                    reviseMode: mode.revisesAsContent ? .revise : .reviseMessage
                )
            },
            dockHost: resultHost(for: .builtIn(action)),
            onClose: { [weak self] in
                self?.translationPanelController = nil
                onClose?()
            }
        )
        translationPanelController?.close()
        translationPanelController = controller
        controller.showLoading()
        return controller
    }

    @MainActor
    private func deliverLegacyReplacement(_ text: String, sourcePID: pid_t?) throws {
        guard !text.isEmpty else { throw GizmoPlatformError.execution("The tool produced no text to replace.") }
        guard let sourcePID, sourcePID != ProcessInfo.processInfo.processIdentifier, NSRunningApplication(processIdentifier: sourcePID) != nil else {
            throw GizmoPlatformError.execution("The original application is unavailable. Copy the saved result instead.")
        }
        lastReplacementSourcePID = sourcePID
        replaceCurrentSelection(with: text)
    }

    @MainActor
    private func executeLegacyBuiltIn(_ action: RingActionID, context: GizmoExecutionContext) async throws -> GizmoExecutionResult {
        // These three are a control on the screen, and a headless run shows nothing.
        if context.scope.headless, [.ask, .dictate, .live].contains(action) {
            throw GizmoPlatformError.execution("\(action.displayName) opens a control on the Mac, and a run over MCP shows nothing. The person starts it from the Ring or its shortcut.")
        }
        switch action {
        case .ask:
            startAskGizmatePrompt()
            return .init(outputs: ["result": .string("Opened Ask Gizmate.")])
        case .dictate:
            toggleDictation()
            return .init(outputs: ["result": .string("Toggled the dictation control.")])
        case .live:
            toggleLiveTranslation()
            return .init(outputs: ["result": .string("Toggled the live translation control.")])
        default: break
        }
        // The shipped prose actions clean what they read here, not where it was
        // selected, so a Ring run and an agent's run of one read the same text
        // (tester1 round 12, N1). Summarize composes its own source.
        let given = context.inputs["source"]?.stringValue ?? ""
        let source = action.promptMode != nil || action == .saveNote ? TextNormalizer.cleanedSelection(given) : given
        if action == .saveNote {
            guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw GizmoPlatformError.missingInput("source") }
            let tagID = context.inputs["noteTag"]?.stringValue.flatMap(UUID.init(uuidString:)) ?? gizmoNoteTagID
            notesStore.add(text: source, tagID: tagID)
            return .init(outputs: ["result": .string(source)])
        }
        let mode: TranslationMode
        var images: [ImageInput] = []
        if action == .capture {
            guard context.inputs["source"] != nil else { throw GizmoPlatformError.missingInput("source") }
            images = try GizmoImageInputs.collect(inputs: context.inputs,
                ports: [.init(name: "source", type: .image)], roots: context.scope.fileRoots).map(\.input)
            mode = .selection
        } else if action == .summarize {
            guard !source.isEmpty else {
                throw GizmoPlatformError.execution("Choose a chat or page from Summarize in the Ring, or supply its text as source.")
            }
            let kind = context.inputs["sourceKind"]?.stringValue
            mode = kind == "chat" ? .summarizeChat : .summarizePage
        } else if let promptMode = action.promptMode {
            mode = promptMode
        } else {
            throw GizmoPlatformError.execution("\(action.displayName) opens an interactive system session. Start it from its native control.")
        }
        guard !source.isEmpty || !images.isEmpty else { throw GizmoPlatformError.missingInput("source") }
        let language = [.rewrite, .genZ].contains(action) ? draftTargetLanguage : targetLanguage
        let system = try legacyBuiltInSystemPrompt(action == .capture ? .explain : action, mode: mode, context: context, language: language)
        let answer = try await currentBackend.complete(systemPrompt: system, userPrompt: source.isEmpty ? "Read and explain the text in this image." : source, images: images,
                                                       thinkingLevel: textThinkingLevel, onPartial: { _ in })
        let text = TextNormalizer.cleanedTranslation(answer)
        guard !text.isEmpty else { throw GizmoPlatformError.execution("The model returned no result.") }
        recordTranslation(source: source, result: text, kind: .selection, targetLanguage: language)
        return .init(outputs: ["result": .string(text)])
    }

    /// Snapshot the old prompt machinery synchronously, before awaiting the
    /// backend. A later edit of a built-in cannot alter the revision being run.
    @MainActor
    private func legacyBuiltInSystemPrompt(_ action: RingActionID, mode: TranslationMode,
                                           context: GizmoExecutionContext, language: TranslationLanguage) throws -> String {
        let saved = try context.operation.execution.config["override"]?.decode(BuiltInOverride.self) ?? BuiltInOverride()
        let prompts = TranslationMode.promptOverrides
        let voices = TranslationMode.voiceOffBuiltIns
        let notes = TranslationMode.notesOffBuiltIns
        defer {
            TranslationMode.promptOverrides = prompts
            TranslationMode.voiceOffBuiltIns = voices
            TranslationMode.notesOffBuiltIns = notes
        }
        TranslationMode.promptOverrides[action] = context.operation.execution.config["prompt"]?.stringValue ?? saved.prompt
        if saved.usesVoice { TranslationMode.voiceOffBuiltIns.remove(action) } else { TranslationMode.voiceOffBuiltIns.insert(action) }
        if saved.usesNotes { TranslationMode.notesOffBuiltIns.remove(action) } else { TranslationMode.notesOffBuiltIns.insert(action) }
        let composition = compositionSettings(for: mode, appCategory: AppCategoryClassifier.frontmostCategory())
        return mode.systemPrompt(targetLanguage: language, composition: composition)
    }

    @MainActor
    private func approveLegacyExecution(_ tool: GizmateTool, script: String?, hash: String, mayRequest: Bool) async throws {
        guard !ToolApprovals.isApproved(tool.id, hash: hash) else { return }
        guard mayRequest else { throw GizmoPlatformError.permissionRequired("the saved \(tool.kind.displayName.lowercased()) and its declared context") }
        let alert = NSAlert()
        alert.messageText = "Run “\(tool.name)”?"
        alert.informativeText = [
            tool.brief.isEmpty ? nil : tool.brief,
            script == nil ? "This agent can call approved tools and create files in its workspace." : "This script runs on your Mac with your access.",
            tool.secretNames.isEmpty ? nil : "Reads these secrets: \(tool.secretNames.sorted().joined(separator: ", ")).",
            tool.usesNotes ? "Reads the notes you enabled in Notes, while Notes access is on." : nil
        ].compactMap { $0 }.joined(separator: "\n\n")
        if let script {
            let source = NSTextView(frame: NSRect(x: 0, y: 0, width: 520, height: 240))
            source.isEditable = false
            source.string = script
            source.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
            let scroll = NSScrollView(frame: source.frame)
            scroll.documentView = source
            scroll.hasVerticalScroller = true
            alert.accessoryView = scroll
        }
        alert.addButton(withTitle: "Run")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard await alert.run() == .alertFirstButtonReturn else { throw GizmoPlatformError.cancelled }
        ToolApprovals.approve(tool.id, hash: hash)
    }

    /// Matches legacy approvals against captured bytes, never a fresh store read
    /// after an acquisition or permission sheet has suspended this run.
    static func legacyApprovalHash(_ tool: GizmateTool, script: String?) -> String {
        var hasher = SHA256()
        if let script {
            hasher.update(data: Data(script.utf8))
            if !tool.secretNames.isEmpty { hasher.update(data: Data("\nsecrets:\(tool.secretNames.sorted().joined(separator: ","))".utf8)) }
            if tool.usesNotes { hasher.update(data: Data("\nnotes:on".utf8)) }
        } else {
            hasher.update(data: Data(tool.prompt.utf8))
            hasher.update(data: Data("\nsecrets:\(tool.secretNames.sorted().joined(separator: ","))".utf8))
            // Older agent approval hashes omitted Notes. Ask once before adding
            // it to the new core, instead of inheriting that accidental grant.
            if tool.usesNotes { hasher.update(data: Data("\nnotes:on".utf8)) }
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    struct LegacyInput {
        var context: ToolContext
        var arguments: [String]
        var images: [ImageInput]
    }

    static func legacyInput(tool: GizmateTool, context: GizmoExecutionContext) throws -> LegacyInput {
        let source = context.inputs["source"]
        var input = ToolContext.empty
        var images: [ImageInput] = []
        switch tool.input {
        case .none: break
        case .files:
            input.files = try (source?.arrayValue ?? []).map { value in
                guard let path = value["path"]?.stringValue else { throw GizmoPlatformError.incompatibleInput("source") }
                return try GizmoDisk.fileOrFolder(URL(fileURLWithPath: path), within: context.scope.fileRoots, allowsFolder: true)
            }
        case .screenshot, .drawnScreen:
            guard let path = source?["path"]?.stringValue else { throw GizmoPlatformError.incompatibleInput("source") }
            let file = try GizmoDisk.regularFile(URL(fileURLWithPath: path), within: context.scope.fileRoots)
            input.screenshot = .init(imageURL: file, text: "")
            images = try GizmoImageInputs.collect(inputs: context.inputs,
                ports: [.init(name: "source", type: .image)], roots: context.scope.fileRoots).map(\.input)
        case .screenshotText:
            input.selection = source?.stringValue ?? ""
            // It is already OCR text. Do not fabricate or capture another image.
            guard !input.selection.isEmpty else { throw GizmoPlatformError.missingInput("source") }
            return .init(context: input, arguments: [input.selection], images: [])
        case .selection, .ask, .dictation:
            input.selection = source?.stringValue ?? ""
        }
        guard let arguments = input.arguments(for: tool.input) else { throw GizmoPlatformError.missingInput("source") }
        return .init(context: input, arguments: arguments, images: images)
    }

    static func legacyTextResult(_ text: String, tool: GizmateTool) throws -> GizmoExecutionResult {
        if tool.output == .surface {
            let rows = try SurfaceRows.decode(stdout: text)
            return .init(outputs: ["result": .object(["rows": .array(rows.map { row in
                .object(row.values.merging(["id": row.id], uniquingKeysWith: { _, new in new }).mapValues(GizmoValueV2.string))
            })])])
        }
        return .init(outputs: ["result": .string(text)])
    }

    static func legacyTypedAnnotations(_ annotations: [AskGizmateAnnotation]) -> [GizmoAnnotationV2] {
        annotations.filter(\.isValid).enumerated().map { index, mark in
            var geometry: [String: GizmoValueV2] = [:]
            let kind: String
            switch mark.type {
            case .rect, .ellipse:
                kind = mark.type == .rect ? "rectangle" : "ellipse"
                geometry = ["x": .number((mark.cx ?? 0) - (mark.w ?? 0) / 2), "y": .number((mark.cy ?? 0) - (mark.h ?? 0) / 2),
                    "width": .number(mark.w ?? 0), "height": .number(mark.h ?? 0)]
            case .arrow:
                kind = "arrow"
                geometry = ["fromX": .number(mark.fromX ?? 0), "fromY": .number(mark.fromY ?? 0), "toX": .number(mark.toX ?? 0), "toY": .number(mark.toY ?? 0)]
            case .label:
                kind = "label"
                geometry = ["x": .number(mark.x ?? 0), "y": .number(mark.y ?? 0)]
            }
            return .init(id: "mark-" + String(index), kind: kind, geometry: .object(geometry), label: mark.text,
                data: mark.color.map { .object(["color": .string($0)]) })
        }
    }

    static func legacyScratchRoot(_ file: URL) throws -> URL {
        let temporary = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL
        let path = file.standardizedFileURL.path
        // Resolve /var's system alias without resolving a script-created symlink.
        let prefix = temporary.path.hasSuffix("/") ? temporary.path : temporary.path + "/"
        let alternate = FileManager.default.temporaryDirectory.standardizedFileURL.path
        let relative: String
        if path.hasPrefix(prefix) { relative = String(path.dropFirst(prefix.count)) }
        else if path.hasPrefix(alternate + "/") { relative = String(path.dropFirst(alternate.count + 1)) }
        else { throw GizmoPlatformError.fileOutsideRun }
        guard let first = relative.split(separator: "/").first,
              first.hasPrefix("gizmate-tool-"), UUID(uuidString: String(first.dropFirst("gizmate-tool-".count))) != nil else {
            throw GizmoPlatformError.fileOutsideRun
        }
        return temporary.appendingPathComponent(String(first), isDirectory: true)
    }

    static func importLegacyFiles(_ files: [URL], roots: [URL], into workspace: URL) throws -> [GizmoValueV2] {
        let destination = try GizmoDisk.ensure(workspace.appendingPathComponent("legacy-results", isDirectory: true))
        var outputs: [GizmoValueV2] = []
        for file in files {
            let attributes = try file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard attributes.isSymbolicLink != true else { throw GizmoPlatformError.fileOutsideRun }
            if attributes.isDirectory == true { continue }
            let source = try GizmoDisk.regularFile(file, within: roots)
            let copy = destination.appendingPathComponent(UUID().uuidString + "-" + source.lastPathComponent)
            try FileManager.default.copyItem(at: source, to: copy)
            outputs.append(.object(["path": .string(copy.path), "name": .string(source.lastPathComponent),
                "mediaType": .string(UTType(filenameExtension: source.pathExtension)?.preferredMIMEType ?? "application/octet-stream")]))
        }
        return outputs
    }

    /// Export copies; the artifact's managed file remains intact for reuse.
    static func exportLegacyFiles(_ files: [GizmoValueV2], to directory: URL?) throws -> [URL] {
        if let directory { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        return try files.map { value in
            guard let path = value["path"]?.stringValue else { throw GizmoPlatformError.incompatibleInput("result") }
            let source = URL(fileURLWithPath: path)
            guard let directory else { return source }
            let name = ((value["name"]?.stringValue ?? source.lastPathComponent) as NSString).lastPathComponent
            guard !name.isEmpty, name != ".", name != ".." else { throw GizmoPlatformError.invalidPackagePath(name) }
            let named = URL(fileURLWithPath: name)
            var candidate = directory.appendingPathComponent(name)
            var suffix = 2
            while FileManager.default.fileExists(atPath: candidate.path) {
                let ext = named.pathExtension
                candidate = directory.appendingPathComponent(named.deletingPathExtension().lastPathComponent + "-\(suffix)" + (ext.isEmpty ? "" : "." + ext))
                suffix += 1
            }
            try FileManager.default.copyItem(at: source, to: candidate)
            return candidate
        }
    }
}
