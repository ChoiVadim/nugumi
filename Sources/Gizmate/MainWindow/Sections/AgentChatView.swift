import AppKit
import SwiftUI

/// Home: the person's agent as a chat, laid out like Orca's and T3's: one
/// centred column (46rem), the person's messages as bubbles on the right,
/// the agent's as plain text, tools as one-line rows that open to their
/// detail, approvals as cards, and the composer pinned under the column.
struct AgentChatView: View {
    @ObservedObject private var chat = AgentChat.shared

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if chat.setup == .ready {
                VStack(spacing: 0) {
                    AgentTranscript(chat: chat)
                    ChatComposer(chat: chat)
                        .frame(maxWidth: ChatLayout.column)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 16)
                }
            } else {
                ChatSetupHero(chat: chat)
            }
            // The agent and its folder are the composer's business; the corner holds only a new chat.
            if chat.setup == .ready, !chat.items.isEmpty {
                Button { chat.newChat() } label: { Image(systemName: "square.and.pencil").font(.system(size: 13)) }
                    .buttonStyle(GhostStyle(square: 28))
                    .help("New chat")
                    .padding(10)
            }
        }
        .onAppear { if chat.setup == .checking { chat.check() } }
    }
}

/// Orca's `ghost` button: no chrome until the pointer is over it.
struct GhostStyle: ButtonStyle {
    var square: CGFloat? = nil
    func makeBody(configuration: Configuration) -> some View {
        Hover { hovering in
            configuration.label
                .padding(.horizontal, square == nil ? 7 : 0)
                .frame(width: square, height: square ?? 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : hovering ? 0.07 : 0)))
                .contentShape(Rectangle())
        }
    }
}

private struct Hover<Content: View>: View {
    @ViewBuilder var content: (Bool) -> Content
    @State private var hovering = false
    var body: some View { content(hovering).onHover { hovering = $0 } }
}

enum ChatLayout {
    /// Orca's and T3's `--chat-content-max-width: 46rem`.
    static let column: CGFloat = 736
}

// MARK: - Transcript

private struct AgentTranscript: View {
    @ObservedObject var chat: AgentChat

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if chat.items.isEmpty {
                        VStack(spacing: 4) {
                            Text(chat.agent.title).font(.system(size: 15, weight: .semibold))
                            Text("in ~/Gizmos, with your own login and settings")
                                .font(.system(size: 12))
                                .foregroundStyle(FlowTheme.inkTertiary)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 160)
                    }
                    // Orca packs a run of tool rows together; everything else gets a message's gap.
                    ForEach(chat.items) { item in
                        ChatRow(item: item)
                            .padding(.vertical, item.kind == .tool ? 0 : 6)
                    }
                    if let prompt = chat.prompt, prompt.questions.isEmpty {
                        ApprovalCard(prompt: prompt)
                    } else if chat.running {
                        WorkingRow(since: chat.turnStarted)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .frame(maxWidth: ChatLayout.column)
                .padding(.horizontal, 16)
                .padding(.vertical, 20)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: chat.items) { _ in proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: chat.prompt?.id) { _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
        }
    }
}

private struct ChatRow: View {
    let item: ChatItem

    var body: some View {
        switch item.kind {
        case .user:
            HStack {
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 6) {
                    if !item.detail.isEmpty {
                        Label(item.detail, systemImage: "paperclip")
                            .font(.system(size: 12))
                            .foregroundStyle(FlowTheme.inkSecondary)
                    }
                    if !item.text.isEmpty {
                        Text(item.text)
                            .font(.system(size: 14))
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(FlowTheme.card))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(FlowTheme.hairline))
                    }
                }
                .frame(maxWidth: ChatLayout.column * 0.8, alignment: .trailing)
            }
        case .assistant:
            MarkdownText(item.text)
        case .thinking:
            Disclosure(title: "Thinking") {
                Text(item.text)
                    .font(.system(size: 13))
                    .foregroundStyle(FlowTheme.inkSecondary)
                    .textSelection(.enabled)
            }
        case .tool:
            ToolLine(item: item)
        case .error:
            Label { Text(item.text).textSelection(.enabled) } icon: { Image(systemName: "exclamationmark.triangle") }
                .font(.system(size: 13))
                .foregroundStyle(FlowTheme.danger)
        }
    }
}

/// Markdown by paragraph: inline styles from Foundation, code fences in a code block.
private struct MarkdownText: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                if block.code {
                    CodeBlock(text: block.text)
                } else {
                    Text((try? AttributedString(markdown: block.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(block.text))
                        .font(.system(size: 14))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private var blocks: [(code: Bool, text: String)] {
        var result: [(Bool, String)] = []
        for (index, part) in text.components(separatedBy: "```").enumerated() {
            if index % 2 == 1 {
                // Drop the fence's language line.
                let body = part.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
                result.append((true, body.count > 1 ? String(body[1]) : part))
            } else {
                let trimmed = part.trimmingCharacters(in: .newlines)
                if !trimmed.isEmpty { result.append((false, trimmed)) }
            }
        }
        return result
    }
}

private struct CodeBlock: View {
    let text: String
    var diff = false

    var body: some View {
        ScrollView {
            Group {
                if diff {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(text.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                            Text(line.isEmpty ? " " : line)
                                .foregroundStyle(line.hasPrefix("+") && !line.hasPrefix("+++") ? Color(nsColor: .systemGreen)
                                    : line.hasPrefix("-") && !line.hasPrefix("---") ? Color(nsColor: .systemRed)
                                    : FlowTheme.ink)
                        }
                    }
                } else {
                    Text(text.trimmingCharacters(in: .newlines))
                }
            }
            .font(.system(size: 12, design: .monospaced))
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
        .frame(maxHeight: 256)
        .fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(FlowTheme.recess))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(FlowTheme.hairline))
    }
}

/// Orca's NativeChatToolLine: icon, verb, target, chevron; the detail opens under it.
private struct ToolLine: View {
    let item: ChatItem
    @State private var open = false

    private var hasDetail: Bool { !item.detail.isEmpty || !item.output.isEmpty }
    private var isDiff: Bool { ["Edit", "MultiEdit", "Write"].contains(item.tool) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { if hasDetail { open.toggle() } } label: {
                HStack(spacing: 6) {
                    if item.running {
                        ProgressView().controlSize(.mini).frame(width: 14)
                    } else {
                        Image(systemName: icon)
                            .frame(width: 14)
                            .foregroundStyle(item.failed ? FlowTheme.danger.opacity(0.7) : FlowTheme.inkTertiary)
                    }
                    Text(item.verb)
                        .foregroundStyle(FlowTheme.inkTertiary)
                        .fixedSize()
                    Text(item.target)
                        .foregroundStyle(FlowTheme.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    if hasDetail {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .rotationEffect(.degrees(open ? 90 : 0))
                            .foregroundStyle(FlowTheme.inkTertiary)
                    }
                }
                .font(.system(size: 13))
                .frame(minHeight: 26)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                VStack(alignment: .leading, spacing: 6) {
                    if !item.detail.isEmpty && item.detail != item.target || isDiff {
                        CodeBlock(text: item.detail, diff: isDiff)
                    }
                    if !item.output.isEmpty {
                        CodeBlock(text: item.output, diff: item.tool == "Edit" && item.output.contains("\n@@"))
                    }
                }
                .padding(.leading, 20)
            }
        }
    }

    private var icon: String {
        switch item.tool {
        case "Bash": "terminal"
        case "Read", "Image": "doc.text"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": "pencil"
        case "Grep", "Glob": "magnifyingglass"
        case "LS": "folder"
        case "WebFetch", "WebSearch": "globe"
        case "TodoWrite": "checklist"
        case "Task", "Agent": "person.2"
        default: "wrench.and.screwdriver"
        }
    }
}

private struct Disclosure<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { open.toggle() } label: {
                HStack(spacing: 6) {
                    Text(title)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                .font(.system(size: 13))
                .foregroundStyle(FlowTheme.inkTertiary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open { content().padding(.leading, 12) }
        }
    }
}

/// T3's `working` row: a spinner and the turn's elapsed time.
private struct WorkingRow: View {
    let since: Date

    var body: some View {
        TimelineView(.periodic(from: since, by: 1)) { context in
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Working \(Int(context.date.timeIntervalSince(since)))s")
                    .font(.system(size: 13))
                    .foregroundStyle(FlowTheme.inkTertiary)
                    .monospacedDigit()
            }
        }
    }
}

// MARK: - Approvals and questions

private struct ApprovalCard: View {
    let prompt: ChatPrompt

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(prompt.title, systemImage: "hand.raised")
                .font(.system(size: 13, weight: .semibold))
            if !prompt.detail.isEmpty {
                CodeBlock(text: prompt.detail, diff: prompt.detail.contains("\n+") || prompt.detail.hasPrefix("+"))
            }
            HStack(spacing: 8) {
                ForEach(prompt.options) { option in
                    if option.deny {
                        Button(option.label) { prompt.answer(option.reply) }
                    } else {
                        Button(option.label) { prompt.answer(option.reply) }
                            .keyboardShortcut(option.id == prompt.options.first?.id ? .defaultAction : nil)
                    }
                }
            }
            .controlSize(.regular)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(FlowTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(FlowTheme.hairline))
    }
}

/// Claude's AskUserQuestion, in the composer's place (Orca's NativeChatQuestionCard).
private struct QuestionCard: View {
    let prompt: ChatPrompt
    @State private var picked: [String: Set<String>] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(prompt.questions) { question in
                VStack(alignment: .leading, spacing: 8) {
                    if !question.header.isEmpty {
                        Text(question.header.uppercased())
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(FlowTheme.inkTertiary)
                    }
                    Text(question.text).font(.system(size: 13, weight: .semibold))
                    ForEach(question.options) { option in
                        let on = picked[question.text]?.contains(option.label) == true
                        Button {
                            var set = question.multiSelect ? picked[question.text] ?? [] : []
                            if on { set.remove(option.label) } else { set.insert(option.label) }
                            picked[question.text] = set
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: question.multiSelect ? (on ? "checkmark.square.fill" : "square") : (on ? "largecircle.fill.circle" : "circle"))
                                    .foregroundStyle(on ? FlowTheme.accent : FlowTheme.inkTertiary)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(option.label).font(.system(size: 13))
                                    if !option.description.isEmpty {
                                        Text(option.description).font(.system(size: 12)).foregroundStyle(FlowTheme.inkSecondary)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            HStack {
                Spacer()
                Button("Submit") {
                    var answers: [String: String] = [:]
                    for (question, labels) in picked { answers[question] = labels.sorted().joined(separator: ", ") }
                    prompt.answer(answers)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(prompt.questions.contains { picked[$0.text]?.isEmpty ?? true })
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(FlowTheme.card))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(FlowTheme.hairline))
    }
}

// MARK: - Composer

/// Orca's composer (`NativeChatComposerField`, `NativeChatComposerActions`):
/// a rounded card holding the attachments, the message, and one toolbar:
/// attach and permissions on the left; the model with its effort and the
/// round Send (Stop while the agent works) on the right.
private struct ChatComposer: View {
    @ObservedObject var chat: AgentChat
    @State private var draft = ""
    @State private var permissionsOpen = false
    @State private var modelOpen = false
    @FocusState private var focused: Bool

    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !chat.attachments.isEmpty }
    /// As in Orca, a typed draft sends while the agent works; only an empty one turns the button into Stop.
    private var stops: Bool { chat.running && !canSend }

    var body: some View {
        if let prompt = chat.prompt, !prompt.questions.isEmpty {
            QuestionCard(prompt: prompt)
        } else {
            VStack(alignment: .leading, spacing: 2) {
                if !chat.attachments.isEmpty {
                    attachmentRow
                }
                TextField(chat.items.isEmpty ? "Ask \(chat.agent.title) to make or change a gizmo" : "Ask anything",
                          text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .lineLimit(2...8)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(minHeight: 48, alignment: .topLeading)
                    .focused($focused)
                    .onSubmit(submit)
                toolbar
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.09)))
            .shadow(color: .black.opacity(0.05), radius: 1, y: 1)
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            .onAppear { focused = true }
        }
    }

    private var attachmentRow: some View {
        HStack(spacing: 8) {
            ForEach(chat.attachments, id: \.self) { url in
                HStack(spacing: 5) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 14, height: 14)
                    Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle).frame(maxWidth: 160, alignment: .leading).fixedSize(horizontal: true, vertical: false)
                    Button { chat.attachments.removeAll { $0 == url } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                        .buttonStyle(.plain)
                        .foregroundStyle(FlowTheme.inkTertiary)
                }
                .font(.system(size: 12))
                .padding(.horizontal, 8)
                .frame(height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color.primary.opacity(0.06)))
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 2) {
                Button { chat.attach() } label: { Image(systemName: "plus").font(.system(size: 14)) }
                    .buttonStyle(GhostStyle(square: 32))
                    .help("Attach file")
                Button { permissionsOpen.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: chat.effectivePermission.symbol).font(.system(size: 12))
                        Text(chat.effectivePermission.title)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                }
                .buttonStyle(GhostStyle())
                .help("Permissions")
                .popover(isPresented: $permissionsOpen, arrowEdge: .top) {
                    PermissionPicker(chat: chat) { permissionsOpen = false }
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Button { modelOpen.toggle() } label: {
                    HStack(spacing: 4) {
                        Text(chat.currentModel?.name ?? chat.agent.title).foregroundStyle(FlowTheme.ink)
                        if !chat.effort.isEmpty { Text(chat.effort.capitalized) }
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
                    }
                    .lineLimit(1)
                }
                .buttonStyle(GhostStyle())
                .help("\(chat.agent.title), model and effort")
                .popover(isPresented: $modelOpen, arrowEdge: .top) {
                    ModelPicker(chat: chat) { modelOpen = false }
                }
                Button(action: stops ? chat.stop : submit) {
                    Image(systemName: stops ? "square.fill" : "arrow.up")
                        .font(.system(size: stops ? 11 : 14, weight: .semibold))
                        .foregroundStyle(stops ? Color.primary : Color(nsColor: .windowBackgroundColor))
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(stops ? Color.primary.opacity(0.1) : Color.primary))
                        .opacity(stops || canSend ? 1 : 0.5)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(!stops && !canSend)
                .help(stops ? "Stop the agent" : "Send")
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(FlowTheme.inkSecondary)
    }

    private func submit() {
        guard canSend else { return }
        if chat.running { chat.stop() }
        let text = draft
        draft = ""
        // A message sent over a running turn waits for the stop to land.
        if chat.running {
            Task { while chat.running { try? await Task.sleep(nanoseconds: 100_000_000) }; chat.send(text) }
        } else {
            chat.send(text)
        }
    }
}

/// A row in one of the composer's popovers: icon, name, a line under it, a check when chosen.
private struct PickerRow: View {
    var symbol: String? = nil
    let title: String
    var detail = ""
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 12)).frame(width: 16).padding(.top, 1)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13)).foregroundStyle(FlowTheme.ink)
                    if !detail.isEmpty {
                        Text(detail).font(.system(size: 11)).foregroundStyle(FlowTheme.inkSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if selected { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).padding(.top, 2) }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(RowStyle())
    }
}

private struct RowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Hover { hovering in
            configuration.label
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : hovering ? 0.07 : 0)))
                .contentShape(Rectangle())
        }
    }
}

/// Orca's NativeChatPermissionModePicker.
struct PermissionPicker: View {
    @ObservedObject var chat: AgentChat
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Permissions")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(FlowTheme.inkTertiary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            ForEach(chat.permissions) { mode in
                PickerRow(symbol: mode.symbol, title: mode.title, detail: mode.detail(chat.agent),
                          selected: chat.effectivePermission == mode) {
                    chat.permission = mode
                    close()
                }
            }
        }
        .padding(4)
        .frame(width: 288)
    }
}

/// Orca's model popover with its agent switcher (`NativeChatHarnessSwitcherPopover`,
/// `NativeChatModelCombobox`, `NativeChatEffortSlider`): pick the agent, search its
/// models as the CLI reports them, then set the effort.
struct ModelPicker: View {
    @ObservedObject var chat: AgentChat
    let close: () -> Void
    @State private var agent: CodingAgent = AgentChat.shared.agent
    @State private var search = ""

    private var models: [ChatModel]? { chat.models[agent] }
    private var shown: [ChatModel] {
        guard let models else { return [] }
        let query = search.trimmingCharacters(in: .whitespaces).lowercased()
        return query.isEmpty ? models : models.filter { "\($0.name) \($0.id) \($0.detail)".lowercased().contains(query) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Picker("", selection: $agent) {
                ForEach(CodingAgent.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(8)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(FlowTheme.inkTertiary)
                TextField("Search models\u{2026}", text: $search).textFieldStyle(.plain)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            Divider()
            ScrollView {
                VStack(spacing: 0) {
                    if agent.executable == nil {
                        note("\(agent.title) is not installed.")
                        Button("Set up \(agent.title)") { chat.switchAgent(agent); close() }
                            .padding(.bottom, 8)
                    } else if models?.isEmpty != false {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Loading models\u{2026}") }
                            .font(.system(size: 12))
                            .foregroundStyle(FlowTheme.inkSecondary)
                            .padding(16)
                    } else if shown.isEmpty {
                        note("No models match your search.")
                    }
                    ForEach(shown) { model in
                        PickerRow(title: model.name, detail: model.detail,
                                  selected: agent == chat.agent && model.id == chat.model) {
                            chat.pick(agent, model: model.id)
                            if agent != chat.agent || chat.currentModel?.efforts.isEmpty != false { close() }
                        }
                    }
                }
                .padding(4)
            }
            .frame(maxHeight: 300)
            .fixedSize(horizontal: false, vertical: true)
            if agent == chat.agent, let efforts = chat.currentModel?.efforts, !efforts.isEmpty {
                Divider()
                EffortSlider(levels: [""] + efforts, value: chat.effort, fallback: chat.currentModel?.defaultEffort ?? "") { chat.setEffort($0) }
                    .padding(12)
            }
        }
        .frame(width: 384)
        .onAppear { chat.loadModels() }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(FlowTheme.inkSecondary).padding(16)
    }
}

/// Orca's effort slider: stops weakest first, with the agent's own default leading.
private struct EffortSlider: View {
    let levels: [String]
    let value: String
    let fallback: String
    let set: (String) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text("Effort").font(.system(size: 12, weight: .medium))
            Slider(value: Binding(get: { Double(levels.firstIndex(of: value) ?? 0) },
                                  set: { set(levels[Int($0.rounded())]) }),
                   in: 0...Double(max(levels.count - 1, 1)), step: 1)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(FlowTheme.inkSecondary)
                .frame(width: 92, alignment: .trailing)
        }
    }

    private var label: String {
        value.isEmpty ? (fallback.isEmpty ? "Default" : "Default (\(fallback.capitalized))") : value.capitalized
    }
}

// MARK: - Install and sign-in

/// Orca's NativeChatInstallHero and T3's WelcomeAgentSetup: install with the
/// vendor's own script, then sign in through the CLI's own login.
private struct ChatSetupHero: View {
    @ObservedObject var chat: AgentChat
    @State private var showCommand = false

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 28))
                .foregroundStyle(FlowTheme.inkSecondary)
                .frame(height: 36)
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(detail)
                .font(.system(size: 13))
                .foregroundStyle(FlowTheme.inkSecondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if busy {
                ProgressView().controlSize(.small).padding(.top, 4)
            }
            HStack(spacing: 8) {
                switch chat.setup {
                case .missing:
                    Button("Install") { chat.install() }.keyboardShortcut(.defaultAction)
                    Button(showCommand ? "Hide command" : "Show command") { showCommand.toggle() }
                case .signedOut:
                    Button("Sign in") { chat.signIn() }.keyboardShortcut(.defaultAction)
                case .failed:
                    Button("Check again") { chat.check() }.keyboardShortcut(.defaultAction)
                default:
                    EmptyView()
                }
            }
            .padding(.top, 6)
            if showCommand, chat.setup == .missing {
                CodeBlock(text: chat.agent.installCommand)
            }
        }
        .frame(maxWidth: 380)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var busy: Bool {
        [.checking, .installing, .signingIn].contains(chat.setup)
    }

    private var icon: String {
        switch chat.setup {
        case .missing, .installing: "arrow.down.circle"
        case .signedOut, .signingIn: "person.crop.circle"
        case .failed: "exclamationmark.triangle"
        default: "ellipsis"
        }
    }

    private var title: String {
        let name = chat.agent.title
        switch chat.setup {
        case .checking, .ready: return "Looking for \(name)"
        case .missing: return "Install \(name)"
        case .installing: return "Installing \(name)"
        case .signedOut: return "Sign in to \(name)"
        case .signingIn: return "Finish signing in in your browser"
        case .failed: return "\(name) is not ready"
        }
    }

    private var detail: String {
        switch chat.setup {
        case .missing: return "Installs with the official installer. Home runs your own \(chat.agent.title), with your login and your settings."
        case .installing: return "This takes a minute."
        case .signedOut: return "Use the plan you already have. The login stays with \(chat.agent.title)."
        case .failed(let message): return message
        default: return ""
        }
    }
}
