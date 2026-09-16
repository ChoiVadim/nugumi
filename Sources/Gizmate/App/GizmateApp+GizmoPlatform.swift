import AppKit
import ApplicationServices
import Combine
import Foundation
import GizmateToolAgentCore

extension GizmateApp {
    func makeGizmoPlatform() -> GizmoPlatform {
        let platform = GizmoPlatform(root: GizmatePaths.root.appendingPathComponent("GizmoPlatform"))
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
        platform.promptExecutor = { [weak self] context in
            guard let self else { throw CancellationError() }
            return try await GizmoPromptExecutor.execute(context, backend: self.currentBackend, thinking: self.textThinkingLevel)
        }
        platform.pythonExecutor = { [weak self] context in
            guard let self else { throw CancellationError() }
            let uv = try await self.gizmoPythonRuntime()
            return try await GizmoPythonExecutor.execute(context, uv: uv)
        }
        platform.agentExecutor = { [weak self] context in
            guard let self else { throw CancellationError() }
            return try await self.executeAgentGizmo(context)
        }
        platform.legacyExecutor = { [weak self] context in
            guard let self else { throw CancellationError() }
            return try await self.executeLegacyGizmo(context)
        }
        platform.nativeExecutors["capture.extract"] = { context in
            try await GizmoNativeExecutors.captureExtract(context)
        }
        for capability in ["delivery.clipboard", "delivery.notes", "delivery.speak", "delivery.replace"] {
            platform.nativeExecutors[capability] = { [weak self] context in
                guard let self else { throw CancellationError() }
                return try self.executeGizmoDelivery(capability, context: context)
            }
        }
        return platform
    }

    func startGizmoPlatform() {
        refreshLegacyGizmoCatalog()
        migrateLegacyUserGizmos()
        do { try GizmoExamples.seed(into: gizmoPlatform.packages) }
        catch { presentSelectionTranslationError(error.localizedDescription, title: "Gizmos") }
        bootstrapGizmoWorkspace()
        gizmoPlatform.packages.$packages.dropFirst().receive(on: RunLoop.main).sink { [weak self] _ in
            guard let self else { return }
            self.dockStore.prune(keeping: DockCatalog.placeableIDs(host: self))
            self.dockControllers.forEach { $0.rebuild() }
            ToolShortcutStore.prune(keeping: Set(self.runnableGizmoTools.map(\.id)))
            self.setupGlobalHotKeys()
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

    func applyGizmoWorkspace(_ snapshot: GizmoWorkspaceV1) {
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
        let projected = Set(packages.map(\.id))
        return toolsStore.tools.filter { !projected.contains($0.id) && toolsStore.isRunnable($0) } + packages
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
        // A harness's call can arrive while Gizmate is in the background; an
        // app-modal alert nobody can see is a hang from the harness's side.
        NSApp.activate(ignoringOtherApps: true)
        let answer = GizmateAlertController(title: "Install script runtime?",
            message: "Gizmate needs uv to run Python gizmos. It will download the verified runtime into Gizmate's support folder.",
            primaryButtonTitle: "Install", secondaryButtonTitle: "Cancel").showModal()
        guard answer == .alertFirstButtonReturn else { throw CancellationError() }
        await uvBootstrap.install()
        guard let uv = uvBootstrap.executable else { throw GizmoPlatformError.execution("The Python runtime could not be installed.") }
        return uv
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
            case "input.screenshot", "input.screenshotText", "input.drawnScreen": return "Let you capture part of your screen."
            case "input.dictation": return "Use the microphone while you dictate the input."
            default: return GizmoComponentCatalog.nativeCapabilities[capability] ?? capability
            }
        }.joined(separator: "\n\n")
        let presentingWindow = GizmoPermissionPresentation.presentingWindow { NSApp.keyWindow }
        // Same reason as the runtime prompt: consent must be seen to be given.
        NSApp.activate(ignoringOtherApps: true)
        let answer = GizmateAlertController(title: "Allow \(manifest.name)?", message: descriptions,
            primaryButtonTitle: "Allow", secondaryButtonTitle: "Cancel").showModal()
        // AppKit finishes restoring its key window after runModal returns.
        // Reassert the originating surface on the next main-queue turn.
        DispatchQueue.main.async { [weak presentingWindow] in
            if let presentingWindow, presentingWindow.isVisible, !presentingWindow.isMiniaturized {
                presentingWindow.makeKeyAndOrderFront(nil)
            }
        }
        guard answer == .alertFirstButtonReturn else { return false }
        try GizmoDisk.write(approved.union(missing), to: file)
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
            let text = TextNormalizer.cleanedSelection(context?.text ?? "")
            guard !text.isEmpty else { throw GizmoPlatformError.missingInput(port.name) }
            return .init(value: .string(text))
        case "ask":
            let tool = GizmateTool(name: port.label ?? port.name)
            guard let text = await promptForToolInput(tool) else { throw CancellationError() }
            return .init(value: try parseAcquiredText(text, port: port))
        case "dictation":
            guard let text = await dictateToolInput() else { throw CancellationError() }
            return .init(value: try parseAcquiredText(text, port: port))
        case "files":
            let panel = NSOpenPanel()
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = port.multiple
            panel.message = port.label ?? port.name
            guard panel.runModal() == .OK else { throw CancellationError() }
            let values = panel.urls.map { GizmoPresentation.fileValue($0).1 }
            guard let first = values.first else { throw CancellationError() }
            return .init(value: port.multiple ? .array(values) : first, fileRoots: panel.urls)
        case "screenshot", "screenshotText":
            let textOnly = port.acquisition.first == "screenshotText"
            let shot = try await captureToolScreenshot(readingText: textOnly)
            return .init(value: textOnly ? .string(shot.text) : GizmoPresentation.fileValue(shot.imageURL).1,
                         fileRoots: textOnly ? [] : [shot.imageURL])
        case "drawnScreen":
            guard let capture = try await captureDrawnScreen() else { throw CancellationError() }
            let shot = try Self.writeDrawnScreenFile(capture)
            gizmoCaptureProvenance.remember(image: capture.image.data, screenFrame: capture.screenFrame)
            return .init(value: GizmoPresentation.fileValue(shot.imageURL).1, fileRoots: [shot.imageURL])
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

    func executeAgentGizmo(_ context: GizmoExecutionContext) async throws -> GizmoExecutionResult {
        let presentationOwner = GizmoPermissionPresentation.owner
        let execution = context.operation.execution
        let instruction: String
        if let inline = execution.instruction { instruction = inline }
        else if let entry = execution.entry { instruction = try String(contentsOf: context.package.file(entry), encoding: .utf8) }
        else { throw GizmoPlatformError.execution("The agent needs an instruction.") }
        // Each operation has its own durable conversation, including overlapping
        // calls. A cancelled/failed run can be inspected independently in history.
        let sessionID = "gizmo:" + context.package.manifest.id + ":" + context.package.manifest.revision + ":" + context.runID
        gizmoAgentPermissionOwners.register(presentationOwner, for: sessionID)
        defer { gizmoAgentPermissionOwners.remove(sessionID) }
        let conversation = agentCore.conversation(id: sessionID, instruction: instruction)
        let workspace = conversation.workspaceURL
        let inputIDs = Set(gizmoPlatform.runs.runs.first(where: { $0.id == context.runID })?.inputs.values.compactMap { $0.artifact?.id } ?? [])
        let scope = Self.agentScope(context.scope, inputArtifactIDs: inputIDs, workspace: workspace)
        try gizmoHostTools.setScope(scope, for: sessionID)
        let attachments = try Self.agentImageAttachments(context.inputs, operations: context.operation.inputs, roots: context.scope.fileRoots)
        var answered: Set<String> = []
        var activeSheet: AgentCoreQuestionSheet?
        let questionSubscription = conversation.$pendingQuestion.sink { [weak self, weak conversation, presentationOwner] question in
            guard let self, let conversation else { return }
            guard let question else {
                activeSheet?.dismiss()
                activeSheet = nil
                return
            }
            guard answered.insert(question.id).inserted else { return }
            guard context.scope.mayRequestPermission else {
                // @Published emits before assigning. Cancel after the setter so
                // it cannot restore a stale pending question over cancel().
                Task { @MainActor in
                    guard conversation.pendingQuestion?.id == question.id else { return }
                    conversation.cancel()
                }
                return
            }
            Task { @MainActor in
                for index in question.answers.count..<question.items.count {
                    guard conversation.pendingQuestion?.id == question.id else { return }
                    let parent: NSWindow
                    if let presentationOwner {
                        guard let window = presentationOwner.window, window.isVisible, !window.isMiniaturized else {
                            conversation.cancel()
                            return
                        }
                        parent = window
                    } else {
                        if NSApp.keyWindow == nil { self.presentMainWindow(section: .home) }
                        guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { conversation.cancel(); return }
                        parent = window
                    }
                    let sheet = AgentCoreQuestionSheet(title: context.package.manifest.name, question: question, index: index)
                    activeSheet = sheet
                    let answer = await sheet.present(on: parent)
                    activeSheet = nil
                    guard conversation.pendingQuestion?.id == question.id else { return }
                    guard let answer else { conversation.cancel(); return }
                    await conversation.selectAnswer(answer, questionID: question.id, index: index)
                }
            }
        }
        defer {
            questionSubscription.cancel()
            activeSheet?.dismiss()
        }
        let configuredTimeout = execution.config["timeoutSeconds"]?.numberValue ?? 300
        let timeout = configuredTimeout.isFinite ? min(900, max(5, configuredTimeout)) : 300
        let configuredSteps = execution.config["maxSteps"]?.numberValue ?? 20
        let steps = configuredSteps.isFinite ? Int(min(100, max(1, configuredSteps))) : 20
        let outputs = try await withTaskCancellationHandler {
            try await withThrowingTaskGroup(of: [String: GizmoValueV2].self) { group in
                group.addTask { @MainActor in
                    try await self.agentCore.runAgent(sessionID: sessionID, instruction: instruction,
                        input: .object(context.inputs), modelID: self.deepModelID, outputs: context.operation.outputs,
                        attachments: attachments, maxSteps: steps, reasoning: self.deepThinkingLevel.rawValue)
                }
                group.addTask {
                    try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                    throw GizmoPlatformError.execution("The agent reached its time limit. Its completed results remain in run history.")
                }
                defer { group.cancelAll() }
                // Leaving the group awaits cancellation of its other child;
                // no live agent is abandoned after returning a timeout.
                guard let result = try await group.next() else { throw CancellationError() }
                return result
            }
        } onCancel: {
            Task { @MainActor in conversation.cancel() }
        }

        var roots = context.scope.fileRoots + [workspace]
        var descendants: Set<String> = [context.runID]
        var changed = true
        while changed {
            let previous = descendants.count
            for run in gizmoPlatform.runs.runs where run.parentRunID.map(descendants.contains) == true { descendants.insert(run.id) }
            changed = descendants.count != previous
        }
        for artifact in gizmoPlatform.artifacts.artifacts where descendants.contains(artifact.producer.runID) {
            roots.append(try gizmoPlatform.artifacts.managedDirectory(.init(id: artifact.id, revision: artifact.revision)))
        }
        guard Set(outputs.keys).isSubset(of: Set(context.operation.outputs.map(\.name))) else { throw GizmoPlatformError.execution("The agent returned an undeclared output.") }
        var imported: [String: GizmoValueV2] = [:]
        for port in context.operation.outputs {
            if let value = outputs[port.name] {
                try value.validate(for: port)
                imported[port.name] = try Self.copyAgentResult(value, type: port.type, multiple: port.multiple, roots: roots, destination: context.workspace, relativeRoot: workspace)
            }
        }
        return .init(outputs: imported)
    }

    static func agentScope(_ parent: GizmoRunScope, inputArtifactIDs: Set<String>, workspace: URL) -> GizmoRunScope {
        var scope = parent
        scope.artifactIDs = inputArtifactIDs
        // Files authored by this exact conversation can be supplied to its
        // child tools; sibling sessions and the AgentCore root stay private.
        scope.fileRoots.append(workspace)
        return scope
    }

    static func agentImageAttachments(_ values: [String: GizmoValueV2], operations: [GizmoPortV2], roots: [URL]) throws -> [AgentCoreAttachment] {
        try GizmoImageInputs.collect(inputs: values, ports: operations, roots: roots).map { image in
            .init(name: image.name, mimeType: image.input.mediaType, dataBase64: image.input.data.base64EncodedString())
        }
    }

    static func copyAgentResult(_ value: GizmoValueV2, type: GizmoDataTypeV2, multiple: Bool, roots: [URL], destination: URL, relativeRoot: URL) throws -> GizmoValueV2 {
        if multiple { return .array(try (value.arrayValue ?? []).map { try copyAgentResult($0, type: type, multiple: false, roots: roots, destination: destination, relativeRoot: relativeRoot) }) }
        if [.file, .image, .audio, .video].contains(type), var object = value.objectValue, let path = object["path"]?.stringValue {
            let candidate = path.hasPrefix("/") ? URL(fileURLWithPath: path) : relativeRoot.appendingPathComponent(path)
            let source = try GizmoDisk.regularFile(candidate, within: path.hasPrefix("/") ? roots : [relativeRoot])
            let target = destination.appendingPathComponent(UUID().uuidString + "-" + source.lastPathComponent)
            try FileManager.default.copyItem(at: source, to: target)
            object["path"] = .string(target.path)
            if object["name"] == nil { object["name"] = .string(source.lastPathComponent) }
            return .object(object)
        }
        if type == .collection {
            return .array(try (value.arrayValue ?? []).map { item in
                guard var object = item.objectValue, let name = object["type"]?.stringValue,
                      let kind = GizmoDataTypeV2(rawValue: name), let payload = object["value"] else { return item }
                object["value"] = try copyAgentResult(payload, type: kind, multiple: false, roots: roots, destination: destination, relativeRoot: relativeRoot)
                return .object(object)
            })
        }
        if type == .table {
            var table = try value.decode(GizmoTableValueV2.self)
            for index in table.rows.indices { for column in table.columns {
                if let cell = table.rows[index].values[column.name] { table.rows[index].values[column.name] = try copyAgentResult(cell, type: column.type, multiple: false, roots: roots, destination: destination, relativeRoot: relativeRoot) }
            } }
            return try .init(encoding: table)
        }
        return value
    }

    private func executeGizmoDelivery(_ capability: String, context: GizmoExecutionContext) throws -> GizmoExecutionResult {
        guard let text = context.inputs["text"]?.stringValue ?? context.inputs["source"]?.stringValue,
              context.operation.outputs.allSatisfy({ [.text, .markdown].contains($0.type) && !$0.multiple }) else {
            throw GizmoPlatformError.execution("This action expects text or source and text outputs.")
        }
        switch capability {
        case "delivery.clipboard": NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        case "delivery.notes": notesStore.add(title: context.package.manifest.name, text: text)
        case "delivery.speak": SpeechOut.speak(text)
        case "delivery.replace":
            guard let session = context.scope.sessionID, let pid = gizmoReplacementTargets[session] else {
                throw GizmoPlatformError.execution("Run Replace from the Ring or a shortcut in the application whose selection you want to change.")
            }
            lastReplacementSourcePID = pid
            replaceCurrentSelection(with: text)
        default: throw GizmoPlatformError.unsupportedCapability(capability)
        }
        return .init(outputs: Dictionary(uniqueKeysWithValues: context.operation.outputs.map { ($0.name, .string(text)) }))
    }
}

/// Approval follows exact package bytes, including staged files. A revision
/// label alone is not immutable until installation finishes.
@MainActor
enum GizmoPackagePermission {
    static func file(_ package: GizmoPackageSnapshot, root: URL) throws -> URL {
        let encoded = try GizmoDisk.encode(package.manifest)
        let hasLegacy = package.manifest.operations.allSatisfy { $0.execution.runtime == .native && $0.execution.capability == "legacy.execute" && $0.execution.entry == nil }
        let files = hasLegacy ? "" : try GizmoPackageStore.fingerprint(package.directory)
        let key = GizmoDisk.key(String(decoding: encoded, as: UTF8.self) + "\n" + files)
        return root.appendingPathComponent("Permissions/" + key + ".json")
    }
}
