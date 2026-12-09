import AppKit
import SwiftUI

/// Home: the person's agent as a chat, laid out like Orca's and T3's: one
/// centred column (46rem), the person's messages as bubbles on the right,
/// the agent's as plain text, tools as one-line rows that open to their
/// detail, approvals as cards, and the composer pinned under the column.
struct AgentChatView: View {
    @ObservedObject private var chat = AgentChat.shared

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            Divider()
            if chat.setup == .ready {
                AgentTranscript(chat: chat)
                ChatComposer(chat: chat)
                    .frame(maxWidth: ChatLayout.column)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
            } else {
                ChatSetupHero(chat: chat)
            }
        }
        .onAppear { if chat.setup == .checking { chat.check() } }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Picker("", selection: Binding(get: { chat.agent }, set: { chat.switchAgent($0) })) {
                ForEach(CodingAgent.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Text("in ~/Gizmos")
                .font(.system(size: 12))
                .foregroundStyle(FlowTheme.inkSecondary)
            Spacer()
            Button { NSWorkspace.shared.open(chat.folder) } label: { Image(systemName: "folder") }
                .plainButton()
                .foregroundStyle(FlowTheme.inkSecondary)
                .help("Show ~/Gizmos in Finder")
            Button { chat.newChat() } label: { Image(systemName: "square.and.pencil") }
                .plainButton()
                .foregroundStyle(FlowTheme.inkSecondary)
                .help("New chat")
        }
    }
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
                        Text("Ask \(chat.agent.title) to make or change a gizmo.")
                            .font(.system(size: 13))
                            .foregroundStyle(FlowTheme.inkTertiary)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 120)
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
                Text(item.text)
                    .font(.system(size: 14))
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(FlowTheme.card))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(FlowTheme.hairline))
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

private struct ChatComposer: View {
    @ObservedObject var chat: AgentChat
    @State private var draft = ""
    @FocusState private var focused: Bool

    /// Claude's own aliases; `--model` takes them as they are.
    private let claudeModels = ["", "opus", "sonnet", "haiku"]

    var body: some View {
        if let prompt = chat.prompt, !prompt.questions.isEmpty {
            QuestionCard(prompt: prompt)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Ask anything", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .lineLimit(1...10)
                    .focused($focused)
                    .onSubmit(submit)
                HStack(spacing: 12) {
                    Menu {
                        Picker("", selection: $chat.permission) {
                            ForEach(ChatPermission.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                    } label: {
                        Label(chat.permission.title, systemImage: chat.permission.symbol)
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .help("What \(chat.agent.title) may do without asking")
                    if chat.agent == .claude {
                        Menu {
                            Picker("", selection: $chat.model) {
                                ForEach(claudeModels, id: \.self) { Text($0.isEmpty ? "Default" : $0.capitalized).tag($0) }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        } label: {
                            Text(chat.model.isEmpty ? "Default model" : chat.model.capitalized)
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                    }
                    Spacer()
                    Button(action: chat.running ? chat.stop : submit) {
                        Image(systemName: chat.running ? "stop.fill" : "arrow.up")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(Circle().fill(chat.running || !draft.isEmpty ? FlowTheme.accent : FlowTheme.inkTertiary))
                    }
                    .plainButton()
                    .help(chat.running ? "Stop" : "Send")
                }
                .font(.system(size: 12))
                .foregroundStyle(FlowTheme.inkSecondary)
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(FlowTheme.card))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(FlowTheme.hairline))
            .onAppear { focused = true }
        }
    }

    private func submit() {
        guard !chat.running else { return }
        let text = draft
        draft = ""
        chat.send(text)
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
