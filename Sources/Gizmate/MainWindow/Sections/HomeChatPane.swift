import AppKit
import SwiftUI
import GizmateToolAgentCore

enum HomeChatVisibleProjection {
    enum Item: Equatable, Identifiable {
        case message(String)
        case draft(String)
        case toolArtifacts(String)
        case toolError(String)
        case conversationError(String)

        var id: String {
            switch self {
            case .message(let id): "message:\(id)"
            case .draft(let id): "draft:\(id)"
            case .toolArtifacts(let id): "tool-artifacts:\(id)"
            case .toolError(let id): "tool-error:\(id)"
            case .conversationError(let message): "conversation-error:\(message)"
            }
        }
    }

    static func items(
        timeline: [AgentCoreTimelineItem],
        events: [AgentCoreToolEvent],
        error: String?
    ) -> [Item] {
        var visible: [Item] = []
        for entry in timeline {
            switch entry.kind {
            case .message: visible.append(.message(entry.referenceID))
            case .draft: visible.append(.draft(entry.referenceID))
            case .tool:
                guard let event = events.first(where: { $0.id == entry.referenceID }) else { continue }
                if event.status == "failed" { visible.append(.toolError(event.id)) }
                else if hasArtifacts(event.result) { visible.append(.toolArtifacts(event.id)) }
            }
        }
        if let error, !error.isEmpty { visible.append(.conversationError(error)) }
        return visible
    }

    static func hasArtifacts(_ result: GizmoValueV2?) -> Bool {
        let value = result?["details"] ?? result
        return !(value?["artifacts"]?.arrayValue?.isEmpty ?? true)
    }
}

/// The main conversation and saved agent profiles share AgentCore. A mention
/// contributes context; intent is decided by the agent within this transcript.
struct HomeChatPane: View {
    @ObservedObject var tools: ToolsStore
    @ObservedObject var conversation: AgentCoreConversation
    @ObservedObject var platform: GizmoPlatform
    @ObservedObject var ui: GizmoUIContext
    @EnvironmentObject private var bridge: GizmateSettingsBridge
    @State private var draft = ""
    @State private var problem: String?
    @State private var isDropTarget = false
    @State private var composerKeys: Any?
    @FocusState private var composerFocused: Bool
    static let column: CGFloat = 580
    private static let bottomAnchor = "home.chat.bottom"

    var body: some View {
        VStack(spacing: 0) {
            if conversation.timeline.isEmpty {
                Spacer(minLength: 24)
                VStack(spacing: 8) {
                    Text("What would you like to create?").font(FlowTheme.serif(26))
                    Text("An app, a tool, or an agent. Describe it, or start with something you have.")
                        .font(.system(size: 12.5)).foregroundStyle(FlowTheme.inkTertiary)
                        .multilineTextAlignment(.center)
                }.padding(.horizontal, 24)
                composer
                HStack(spacing: 8) {
                    starter("Explain something", prompt: "Create a tool that explains selected text in a language I choose.")
                    starter("Work with images", prompt: "Create a tool that resizes images and shows the results in a gallery.")
                    starter("Build a reading app", prompt: "Create a reading inbox with a list, search, editing, and summaries.")
                }
                Spacer(minLength: 24)
            } else {
                transcript
                if conversation.isRunning {
                    HomeRunStatus(runningSince: conversation.runningSince, stop: conversation.cancel)
                        .padding(.horizontal, 20)
                        .padding(.top, 8)
                }
                if let question = conversation.pendingQuestion {
                    CoreQuestionView(question: question) { answers in Task { await conversation.answer(answers) } }
                        .id(question.id)
                        .padding(20)
                } else { composer }
            }
        }
        .frame(maxWidth: Self.column).frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(FlowTheme.ink)
        .dropDestination(for: URL.self) { urls, _ in importFiles(urls); return !urls.isEmpty } isTargeted: { isDropTarget = $0 }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(HomeChatVisibleProjection.items(timeline: conversation.timeline, events: conversation.events, error: conversation.error)) { entry in
                        switch entry {
                        case .message(let id):
                            if let message = conversation.messages.first(where: { $0.id == id }) { messageView(message) }
                        case .toolArtifacts(let id), .toolError(let id):
                            if let event = conversation.events.first(where: { $0.id == id }) { CoreToolEventView(event: event, platform: platform, ui: ui) }
                        case .draft(let id):
                            if let draft = conversation.drafts.first(where: { $0.id == id }) {
                                CoreDraftCard(draft: draft, packages: platform.packages, platform: platform, ui: ui)
                            }
                        case .conversationError(let message): ChatProblemText(message: message)
                        }
                    }
                    Color.clear.frame(height: 1).id(Self.bottomAnchor)
                }.padding(20)
            }
            .scrollIndicators(.never)
            .onAppear { Task { @MainActor in await Task.yield(); proxy.scrollTo(Self.bottomAnchor, anchor: .bottom) } }
            .onChange(of: conversation.timeline.count) { _, _ in Task { @MainActor in await Task.yield(); proxy.scrollTo(Self.bottomAnchor, anchor: .bottom) } }
            .onChange(of: conversation.messages.last?.text) { _, _ in proxy.scrollTo(Self.bottomAnchor, anchor: .bottom) }
            .onChange(of: conversation.events.last) { _, _ in Task { @MainActor in await Task.yield(); proxy.scrollTo(Self.bottomAnchor, anchor: .bottom) } }
            .onChange(of: conversation.pendingQuestion?.id) { _, _ in proxy.scrollTo(Self.bottomAnchor, anchor: .bottom) }
        }
    }

    @ViewBuilder private func messageView(_ message: AgentCoreMessage) -> some View {
        if message.role == "user" {
            VStack(alignment: .trailing, spacing: 6) {
                ChatQuestionBubble(text: message.text, images: [])
                ForEach(message.attachments) { attachment in
                    if let ref = attachment.artifactReference ?? attachment.artifactID.map({ GizmoArtifactReferenceV2(id: $0) }),
                       let value = try? platform.artifacts.value(ref), let path = value["path"]?.stringValue,
                       let image = ChatImage(contentsOf: URL(fileURLWithPath: path)) {
                        ChatImageThumb(image: image, side: 96)
                    } else {
                        Label(attachment.name, systemImage: attachment.gizmoID == nil ? "paperclip" : "sparkles")
                            .font(.system(size: 11)).foregroundStyle(FlowTheme.inkSecondary)
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .trailing)
        } else { ChatAnswerText(markdown: message.text).frame(maxWidth: .infinity, alignment: .leading) }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem { ChatProblemText(message: problem) }
            if let fragment = ToolMentionCompletion.activeFragment(in: draft) { mentionList(fragment) }
            if !ui.attachments.isEmpty || !ui.mentions.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(ui.mentions, id: \.self) { id in
                            attachmentChip(platform.catalog.first(where: { $0.id == id })?.name ?? id, symbol: "sparkles") { ui.mentions.removeAll { $0 == id } }
                        }
                        ForEach(Array(ui.attachments.enumerated()), id: \.offset) { index, ref in
                            attachmentChip(attachmentName(ref), symbol: "paperclip") { ui.attachments.remove(at: index) }
                        }
                    }
                }.scrollIndicators(.never)
            }
            TextField(conversation.isRunning ? "Add a direction while Gizmate works" : "Ask, or describe what you want to create", text: $draft, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 13)).lineLimit(1...6)
                .focused($composerFocused).onSubmit(send)
            HStack(spacing: 12) {
                Button {
                    let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = false
                    if panel.runModal() == .OK { importFiles(panel.urls) }
                    composerFocused = true
                } label: { Image(systemName: "paperclip").frame(width: 22, height: 22) }
                    .plainButton().help("Attach files or images. You can also drag or paste them.")
                Spacer()
                ChatSendDisc(idle: draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && ui.attachments.isEmpty && ui.mentions.isEmpty, action: send)
            }.foregroundStyle(FlowTheme.inkSecondary)
        }
        .padding(12)
        .background(FlowTheme.subtleFill, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(isDropTarget ? FlowTheme.ink.opacity(0.5) : FlowTheme.hairline, lineWidth: 1))
        .padding(20)
        .onAppear { if composerFocused { startWatchingComposerKeys() } }
        .onChange(of: composerFocused) { _, focused in if focused { startWatchingComposerKeys() } else { stopWatchingComposerKeys() } }
        .onDisappear(perform: stopWatchingComposerKeys)
    }

    private func starter(_ title: String, prompt: String) -> some View {
        Button { draft = prompt; send() } label: {
            Text(title).font(.system(size: 11.5)).foregroundStyle(FlowTheme.inkSecondary)
                .padding(.horizontal, 10).padding(.vertical, 8).background(FlowTheme.subtleFill, in: Capsule())
        }.plainButton()
    }
    private func attachmentChip(_ title: String, symbol: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Label(title, systemImage: symbol).lineLimit(1)
            Button(action: remove) { Image(systemName: "xmark") }.plainButton()
        }.font(.system(size: 11)).padding(6).background(FlowTheme.subtleFill, in: RoundedRectangle(cornerRadius: 5))
    }
    private func attachmentName(_ reference: GizmoArtifactReferenceV2) -> String {
        guard let artifact = try? platform.artifacts.artifact(reference), let value = try? platform.artifacts.value(reference) else { return "Saved result" }
        return value["name"]?.stringValue ?? artifact.producer.outputName
    }
    @ViewBuilder private func mentionList(_ fragment: String) -> some View {
        let matches = platform.catalog.filter { fragment.isEmpty || $0.name.localizedCaseInsensitiveContains(fragment) }.prefix(6)
        ForEach(Array(matches), id: \.id) { manifest in
            Button {
                draft = ToolMentionCompletion.completing(draft, with: GizmoPresentation.tool(manifest))
                if !ui.mentions.contains(manifest.id) { ui.mentions.append(manifest.id) }
                composerFocused = true
            } label: {
                Label(manifest.name, systemImage: manifest.icon ?? "sparkles").font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
            }.plainButton()
        }
    }

    private func importFiles(_ urls: [URL]) {
        do {
            for url in urls {
                let (type, value) = GizmoPresentation.fileValue(url)
                let artifact = try platform.artifacts.publish(type: type, value: value,
                    producer: .init(runID: UUID().uuidString, gizmoID: "home.attachment", gizmoRevision: "1", outputName: url.lastPathComponent), fileRoots: [url])
                ui.attachments.append(.init(id: artifact.id, revision: artifact.revision))
            }
            problem = nil
        } catch { problem = error.localizedDescription }
    }
    private func takePastedPictures() -> Bool {
        let paste = ChatImage.pasted()
        guard !paste.pictures.isEmpty else { return false }
        do {
            for image in paste.pictures {
                let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".jpg")
                try image.input.data.write(to: temp)
                defer { try? FileManager.default.removeItem(at: temp) }
                importFiles([temp])
            }
        } catch { problem = error.localizedDescription }
        return !paste.keepsText
    }
    private func startWatchingComposerKeys() {
        guard composerKeys == nil else { return }
        composerKeys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            switch HomeComposerKey.of(event) {
            case .newline:
                guard let editor = NSApp.keyWindow?.firstResponder as? NSTextView else { return event }
                editor.insertNewlineIgnoringFieldEditor(nil); return nil
            case .pastePicture: return takePastedPictures() ? nil : event
            case .passThrough: return event
            }
        }
    }
    private func stopWatchingComposerKeys() {
        if let monitor = composerKeys { NSEvent.removeMonitor(monitor); composerKeys = nil }
    }
    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !ui.attachments.isEmpty || !ui.mentions.isEmpty else { return }
        do {
            let references = ui.attachments
            var attachments = try references.map { ref -> AgentCoreAttachment in
                let value = try platform.artifacts.value(ref)
                let image = value["path"]?.stringValue.flatMap { ChatImage(contentsOf: URL(fileURLWithPath: $0)) }
                return .init(name: attachmentName(ref), artifactID: ref.id, mimeType: image?.input.mediaType,
                             dataBase64: image?.input.data.base64EncodedString(), artifactReference: ref)
            }
            let mentions = Set(ui.mentions + platform.catalog.filter { text.localizedCaseInsensitiveContains("@" + $0.name) }.map(\.id))
            attachments += mentions.sorted().map { id in .init(name: platform.catalog.first(where: { $0.id == id })?.name ?? id, gizmoID: id) }
            if conversation.isRunning, !attachments.isEmpty {
                problem = "Keep these attachments for the next message, or stop the current run to send them."
                return
            }
            try ui.grantAttachments(references)
            draft = ""; ui.attachments = []; ui.mentions = []; problem = nil
            Task {
                if conversation.isRunning { await conversation.steer(text) }
                else { await conversation.send(text.isEmpty ? "Use the attached context." : text, modelID: bridge.settings.askGizmateModelID, attachments: attachments, reasoning: bridge.settings.askGizmateThinkingLevel.rawValue) }
            }
        } catch { problem = error.localizedDescription }
    }
}

struct CoreQuestionView: View {
    let question: AgentCoreQuestion
    var onAnswer: ([String]) -> Void
    @State private var answers: [String] = []

    var body: some View {
        if let current = question.items.dropFirst(answers.count).first {
            ChatChoiceCard(
                step: answers.count + 1,
                total: question.items.count,
                question: current.question,
                options: current.options,
                onAnswer: append,
                onDecide: { append("Use your best judgment and continue.") }
            )
        }
    }

    private func append(_ answer: String) {
        let updated = answers + [answer]
        if updated.count == question.items.count { onAnswer(updated) }
        else { answers = updated }
    }
}

private struct HomeRunStatus: View {
    let runningSince: Date?
    let stop: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            HStack(spacing: 8) {
                ProgressView().controlSize(.mini)
                Text("Working \(elapsed(at: context.date))")
                    .font(.system(size: 11))
                    .foregroundStyle(FlowTheme.inkSecondary)
                Spacer()
                Button("Stop", action: stop).plainButton().font(.system(size: 12))
            }
        }
    }

    private func elapsed(at date: Date) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(runningSince ?? date)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

private struct CoreToolEventView: View {
    let event: AgentCoreToolEvent
    let platform: GizmoPlatform
    let ui: GizmoUIContext
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let artifacts = (event.result?["details"] ?? event.result)?["artifacts"]?.arrayValue {
                ForEach(artifacts.compactMap { try? $0.decode(GizmoArtifactV2.self) }, id: \.id) { artifact in
                    GizmoArtifactView(artifact: artifact, platform: platform, ui: ui)
                }
            }
            if event.status == "failed", let result = event.result {
                ChatProblemText(message: result["content"]?.arrayValue?.compactMap { $0["text"]?.stringValue }.joined(separator: "\n") ?? result.platformText)
            }
        }
    }
}

private struct CoreDraftCard: View {
    let draft: AgentCoreDraft
    @ObservedObject var packages: GizmoPackageStore
    let platform: GizmoPlatform
    let ui: GizmoUIContext
    @EnvironmentObject private var bridge: GizmateSettingsBridge
    @State private var problem: String?
    @State private var placement: ToolPlacementStage?
    private var manifest: GizmoManifestV2? { try? draft.value["manifest"]?.decode(GizmoManifestV2.self) }
    private var staged: GizmoStagedPackage? { packages.drafts.first { $0.id == draft.id } }
    private var installed: Bool { GizmoDraftPresentation.isInstalled(draft, in: packages) }
    var body: some View {
        if let manifest {
            VStack(alignment: .leading, spacing: 10) {
                Label(manifest.name, systemImage: manifest.icon ?? "sparkles").font(.system(size: 14, weight: .semibold))
                Text(manifest.summary).font(.system(size: 12)).foregroundStyle(FlowTheme.inkSecondary)
                if let problem { ChatProblemText(message: problem) }
                HStack(spacing: 8) {
                    if installed {
                        SecondaryButton(title: "Open") { ui.open(manifest.id, [:]) }
                        Text("Saved").font(.system(size: 11)).foregroundStyle(FlowTheme.inkTertiary)
                    } else if let staged {
                        SecondaryButton(title: "Preview") { ui.preview(draft.id) }
                        SecondaryButton(title: "Save") {
                            do {
                                let saved = try packages.save(draft.id, requiringPreview: true)
                                if GizmoPresentation.legacyPlacementRef(saved.manifest.id) != nil { placement = nil }
                                else { placement = .choosing(GizmoPresentation.tool(saved.manifest)) }
                                problem = nil
                            } catch { problem = error.localizedDescription }
                        }.disabled(!staged.previewSucceeded)
                        Text(staged.previewSucceeded ? "Preview passed" : "Run a preview to save").font(.system(size: 11)).foregroundStyle(FlowTheme.inkTertiary)
                    } else { Text("This draft is no longer available.").font(.system(size: 11)) }
                }
                if let placement {
                    ChatPlacementCard(stage: placement, ringLayout: bridge.ringLayout,
                        tools: platform.catalog.map(GizmoPresentation.tool), onChoose: { place($0) }, onPickSlot: { place(.ring, slot: $0) },
                        onOpen: { bridge.host?.presentMainWindow(section: $0) })
                }
            }.padding(14).background(FlowTheme.subtleFill, in: RoundedRectangle(cornerRadius: 10))
        }
    }
    private func place(_ home: ToolHome, slot: RingSlotAddress? = nil) {
        guard case .choosing(let tool) = placement else { return }
        let id = ToolRef.generated(tool.id).storageID
        switch home {
        case .ring:
            guard let slot else { return }; bridge.ringLayout.assign(.tool(tool.id), to: slot.index, in: slot.path)
        case .edge(.top): EdgesSection.placeOnTop(id, dock: bridge.dock, residentIDs: bridge.host.map { DockCatalog.knownIDs(host: $0) } ?? [])
        case .edge(let edge): bridge.dock.dock(id, to: edge)
        case .shortcut: bridge.perform(.recordToolShortcut(tool.id))
        case .nowhere: break
        }
        placement = nil
    }
}

/// A version label is not a proof that these exact draft bytes were installed.
enum GizmoDraftPresentation {
    @MainActor static func isInstalled(_ draft: AgentCoreDraft, in packages: GizmoPackageStore) -> Bool {
        guard !packages.drafts.contains(where: { $0.id == draft.id }),
              let manifest = try? draft.value["manifest"]?.decode(GizmoManifestV2.self),
              let expected = draft.value["fingerprint"]?.stringValue,
              let snapshot = packages.packages.first(where: { $0.manifest.id == manifest.id && $0.manifest.revision == manifest.revision }),
              let metadata = try? GizmoDisk.read(GizmoValueV2.self, from: snapshot.directory.appendingPathComponent(".revision.json")) else { return false }
        return metadata["fingerprint"]?.stringValue == expected
    }
}
