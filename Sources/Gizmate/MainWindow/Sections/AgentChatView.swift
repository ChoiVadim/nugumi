import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Home: the person's agent as a chat, laid out like Orca's and T3's: one
/// centred column (46rem), the person's messages as bubbles on the right,
/// the agent's as plain text, tools as one-line rows that open to their
/// detail, approvals as cards, and the composer pinned under the column.
struct AgentChatView: View {
    @ObservedObject private var chat = AgentChat.shared
    @State private var dropping = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            if chat.setup == .ready {
                Group {
                    if chat.items.isEmpty, chat.prompt == nil {
                        ChatWelcome(chat: chat)
                    } else {
                        VStack(spacing: 0) {
                            AgentTranscript(chat: chat)
                            ChatComposer(chat: chat)
                                .frame(maxWidth: ChatLayout.column)
                                .padding(.horizontal, 16)
                                .padding(.top, 8)
                                .padding(.bottom, 16)
                        }
                    }
                }
                .blur(radius: dropping ? 14 : 0)
                .overlay { if dropping { DropOverlay(agent: chat.agent).transition(.opacity) } }
                .animation(.easeOut(duration: 0.15), value: dropping)
                // Files dropped anywhere on the chat join the next message.
                .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in
                    for provider in providers {
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in
                            guard let url, url.isFileURL else { return }
                            DispatchQueue.main.async { if !chat.attachments.contains(url) { chat.attachments.append(url) } }
                        }
                    }
                    return true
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

/// Shown over the blurred chat while files are dragged over it.
private struct DropOverlay: View {
    let agent: CodingAgent

    var body: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            // The label must read even where the blur is weak.
            Rectangle().fill(Color(nsColor: .windowBackgroundColor).opacity(0.55))
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(FlowTheme.accent.opacity(0.8), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .padding(14)
            VStack(spacing: 12) {
                Image(systemName: "arrow.down.doc.fill")
                    .font(.system(size: 44, weight: .medium))
                    .foregroundStyle(FlowTheme.accent)
                Text("Drop files here")
                    .font(.system(size: 26, weight: .bold))
                Text("\(agent.title) gets images as pictures and other files by their path.")
                    .font(.system(size: 13))
                    .foregroundStyle(FlowTheme.inkSecondary)
            }
        }
        .allowsHitTesting(false)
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
            // No scroller: the chat scrolls by trackpad and follows the newest line itself.
            .scrollIndicators(.never)
            .onChange(of: chat.items) { _ in proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: chat.prompt?.id) { _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
        }
    }
}

/// An empty Home: one group in the middle of the pane, a little above centre.
/// The question, the composer right under it (typing is the thing to do here),
/// and three ideas under that. The first message sends the composer down under
/// the transcript, where a chat keeps it.
private struct ChatWelcome: View {
    @ObservedObject var chat: AgentChat
    @State private var page = 0

    struct Idea {
        let symbol: String
        let title: String
        let blurb: String
        let prompt: String
    }

    /// Ideas people would show a friend, each buildable from the components Gizmate has.
    private static let ideas: [Idea] = [
        Idea(symbol: "flame.fill", title: "Roast it",
             blurb: "Select anything and get it roasted. Brutal, but funny.",
             prompt: "A ring button that roasts whatever text I selected: brutal, funny, three sentences at most."),
        Idea(symbol: "camera.viewfinder", title: "Screenshot to code",
             blurb: "Drag over any app or site and get working HTML for it.",
             prompt: "A ring button: I drag over any part of the screen and get working HTML and CSS that recreates it, with a Copy button."),
        Idea(symbol: "pawprint.fill", title: "Desk cat",
             blurb: "A tiny cat on the top edge that wakes up when you copy something.",
             prompt: "A tiny pixel cat that lives on the top edge of my screen, sleeps most of the time, and wakes up with a meow whenever I copy something."),
        Idea(symbol: "waveform", title: "Meeting notes",
             blurb: "Listens to your call and keeps notes and to-dos on the right edge.",
             prompt: "Listen to my meeting and keep live notes and action items on the right edge, then give me a short summary when I stop it."),
        Idea(symbol: "text.bubble.fill", title: "Reply like me",
             blurb: "Select a message, get three replies that sound exactly like you.",
             prompt: "A ring button: I select a message and get three replies in my own voice (short, warm, blunt), each with a Copy button."),
        Idea(symbol: "play.rectangle.fill", title: "Video in 30 seconds",
             blurb: "Turns the page or video you're on into five bullets.",
             prompt: "A ring button that turns the page or YouTube video I'm looking at into five bullet points and one line on whether it's worth my time."),
        Idea(symbol: "eye.fill", title: "What's on my screen?",
             blurb: "Ask anything about what you're looking at right now.",
             prompt: "A ring button that looks at my screen and answers a question I type about it."),
        Idea(symbol: "doc.on.clipboard.fill", title: "Clipboard memory",
             blurb: "Everything you copied today, searchable, on the right edge.",
             prompt: "Keep everything I copy today on the right edge, searchable, newest first, click to copy again."),
        Idea(symbol: "timer", title: "Focus timer",
             blurb: "25 minutes on the top edge, with confetti at the end.",
             prompt: "A 25 minute focus timer on the top edge that shows a confetti burst when it's done."),
        Idea(symbol: "lightbulb.fill", title: "Explain like I'm 5",
             blurb: "Select anything hard and get it in words a kid would get.",
             prompt: "A ring button that explains whatever I selected as if I were five, with one everyday example."),
        Idea(symbol: "music.note", title: "Now playing",
             blurb: "What's playing, with play and skip, on the top edge.",
             prompt: "Show what's playing on my Mac on the top edge, with play, pause and skip buttons."),
        Idea(symbol: "battery.100percent.bolt", title: "Battery HUD",
             blurb: "Battery, CPU and what's draining it, on the left edge.",
             prompt: "Show my battery level, CPU load and the app draining the most power on the left edge."),
    ]

    private var shown: [Idea] {
        (0..<3).map { Self.ideas[(page * 3 + $0) % Self.ideas.count] }
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    Spacer(minLength: 32)
                    VStack(spacing: 8) {
                        Text("What should we build?")
                            .font(.system(size: 26, weight: .bold))
                        Text("Describe a tool. It lands on your ring or a screen edge.")
                            .font(.system(size: 13))
                            .foregroundStyle(FlowTheme.inkSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ChatComposer(chat: chat)
                        .padding(.top, 22)
                    ideas
                        .padding(.top, 26)
                    Spacer(minLength: 32)
                    // The group sits a little above the middle, where the eye lands.
                    Color.clear.frame(height: 48)
                }
                .frame(maxWidth: ChatLayout.column)
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollIndicators(.never)
        }
    }

    private var ideas: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Or start from an idea")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(FlowTheme.inkTertiary)
                Spacer(minLength: 8)
                Button { withAnimation(.easeInOut(duration: 0.25)) { page += 1 } } label: {
                    Label("More ideas", systemImage: "arrow.triangle.2.circlepath")
                        .font(.system(size: 12))
                        .foregroundStyle(FlowTheme.inkSecondary)
                }
                .buttonStyle(GhostStyle())
            }
            .padding(.leading, 8)
            .padding(.bottom, 2)
            ForEach(shown, id: \.title) { idea in
                IdeaRow(idea: idea) { chat.send(idea.prompt) }
                    .transition(.opacity)
            }
        }
    }
}

/// One idea as a row: a grey icon tile, its name and one line on what it does.
/// A press sends the full request, so the arrow that shows on hover says "send".
private struct IdeaRow: View {
    let idea: ChatWelcome.Idea
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: idea.symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(FlowTheme.inkSecondary)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.07)))
                VStack(alignment: .leading, spacing: 1) {
                    Text(idea.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(FlowTheme.ink)
                    Text(idea.blurb)
                        .font(.system(size: 12))
                        .foregroundStyle(FlowTheme.inkSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(FlowTheme.inkSecondary)
                    .opacity(hovering ? 1 : 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(Color.primary.opacity(hovering ? 0.06 : 0)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { over in withAnimation(.easeOut(duration: 0.12)) { hovering = over } }
        .help(idea.prompt)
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
                TextField(chat.items.isEmpty ? "Describe a tool or a change" : "Ask anything",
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
            // A request another page started (Tools' Edit with Agent), for the person to finish.
            .onReceive(chat.$draftRequest) { request in
                guard let request else { return }
                chat.draftRequest = nil
                // Focus first, text after: a field focused with text in it selects it
                // all, and the first key typed would replace the request.
                focused = true
                DispatchQueue.main.async { draft = request }
            }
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
                // Orca's icon-only permission trigger; the mode's name is in the tooltip and the popover.
                Button { permissionsOpen.toggle() } label: {
                    Image(systemName: chat.effectivePermission.symbol).font(.system(size: 13))
                }
                .buttonStyle(GhostStyle(square: 32))
                .help("Permissions: \(chat.effectivePermission.title)")
                .popover(isPresented: $permissionsOpen, arrowEdge: .top) {
                    PermissionPicker(chat: chat) { permissionsOpen = false }
                }
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Button { modelOpen.toggle() } label: {
                    HStack(spacing: 5) {
                        AgentIcon(agent: chat.agent, size: 12)
                        Text(chat.currentModel?.name ?? chat.agent.title).foregroundStyle(FlowTheme.ink)
                        if !chat.sentEffort.isEmpty { Text(chat.sentEffort.capitalized) }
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
                        .foregroundStyle(stops ? Color.primary : canSend ? Color(nsColor: .windowBackgroundColor) : FlowTheme.inkTertiary)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(stops ? Color.primary.opacity(0.1) : canSend ? Color.primary : Color.primary.opacity(0.08)))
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
        HStack(alignment: .top, spacing: 0) {
            // Orca's agent rail: one icon button per agent, down the side.
            VStack(spacing: 4) {
                ForEach(CodingAgent.allCases) { option in
                    Button { agent = option } label: { AgentIcon(agent: option, size: 16) }
                        .buttonStyle(RailStyle(selected: option == agent))
                        .help(option.title)
                }
            }
            .padding(6)
            Divider()
            list
        }
        .frame(width: 428)
        .onAppear { chat.loadModels() }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(agent.title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(FlowTheme.inkTertiary)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)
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
                EffortSlider(levels: efforts, value: chat.sentEffort.isEmpty ? AgentChat.defaultEffort : chat.sentEffort) { chat.setEffort($0) }
                    .padding(12)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(FlowTheme.inkSecondary).padding(16)
    }
}

/// Orca's effort slider: stops weakest first, with the agent's own default leading.
private struct EffortSlider: View {
    let levels: [String]
    let value: String
    let set: (String) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text("Thinking").font(.system(size: 12, weight: .medium))
            Slider(value: Binding(get: { Double(levels.firstIndex(of: value) ?? 0) },
                                  set: { set(levels[Int($0.rounded())]) }),
                   in: 0...Double(max(levels.count - 1, 1)), step: 1)
            Text(value.capitalized)
                .font(.system(size: 12))
                .foregroundStyle(FlowTheme.inkSecondary)
                .frame(width: 92, alignment: .trailing)
        }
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

private struct RailStyle: ButtonStyle {
    let selected: Bool
    func makeBody(configuration: Configuration) -> some View {
        Hover { hovering in
            configuration.label
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.primary.opacity(selected ? 0.12 : configuration.isPressed ? 0.1 : hovering ? 0.06 : 0)))
                .contentShape(Rectangle())
        }
    }
}

/// The agents' marks, as Orca draws them (`provider-icons.tsx`, MIT): Claude in
/// its own orange, OpenAI's knot in the text colour.
struct AgentIcon: View {
    let agent: CodingAgent
    var size: CGFloat = 14

    var body: some View {
        let image = Image(nsImage: Self.images[agent]!).resizable().interpolation(.high).frame(width: size, height: size)
        if agent == .codex { image.foregroundStyle(FlowTheme.ink) } else { image }
    }

    private static let images: [CodingAgent: NSImage] = {
        func svg(_ path: String, fill: String) -> NSImage {
            let text = "<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 24 24\" width=\"48\" height=\"48\"><path fill=\"\(fill)\" fill-rule=\"evenodd\" d=\"\(path)\"/></svg>"
            let image = NSImage(data: Data(text.utf8)) ?? NSImage()
            image.isTemplate = fill == "#000000"
            return image
        }
        return [
            .claude: svg("M4.709 15.955l4.72-2.647.08-.23-.08-.128H9.2l-.79-.048-2.698-.073-2.339-.097-2.266-.122-.571-.121L0 11.784l.055-.352.48-.321.686.06 1.52.103 2.278.158 1.652.097 2.449.255h.389l.055-.157-.134-.098-.103-.097-2.358-1.596-2.552-1.688-1.336-.972-.724-.491-.364-.462-.158-1.008.656-.722.881.06.225.061.893.686 1.908 1.476 2.491 1.833.365.304.145-.103.019-.073-.164-.274-1.355-2.446-1.446-2.49-.644-1.032-.17-.619a2.97 2.97 0 01-.104-.729L6.283.134 6.696 0l.996.134.42.364.62 1.414 1.002 2.229 1.555 3.03.456.898.243.832.091.255h.158V9.01l.128-1.706.237-2.095.23-2.695.08-.76.376-.91.747-.492.584.28.48.685-.067.444-.286 1.851-.559 2.903-.364 1.942h.212l.243-.242.985-1.306 1.652-2.064.73-.82.85-.904.547-.431h1.033l.76 1.129-.34 1.166-1.064 1.347-.881 1.142-1.264 1.7-.79 1.36.073.11.188-.02 2.856-.606 1.543-.28 1.841-.315.833.388.091.395-.328.807-1.969.486-2.309.462-3.439.813-.042.03.049.061 1.549.146.662.036h1.622l3.02.225.79.522.474.638-.079.485-1.215.62-1.64-.389-3.829-.91-1.312-.329h-.182v.11l1.093 1.068 2.006 1.81 2.509 2.33.127.578-.322.455-.34-.049-2.205-1.657-.851-.747-1.926-1.62h-.128v.17l.444.649 2.345 3.521.122 1.08-.17.353-.608.213-.668-.122-1.374-1.925-1.415-2.167-1.143-1.943-.14.08-.674 7.254-.316.37-.729.28-.607-.461-.322-.747.322-1.476.389-1.924.315-1.53.286-1.9.17-.632-.012-.042-.14.018-1.434 1.967-2.18 2.945-1.726 1.845-.414.164-.717-.37.067-.662.401-.589 2.388-3.036 1.44-1.882.93-1.086-.006-.158h-.055L4.132 18.56l-1.13.146-.487-.456.061-.746.231-.243 1.908-1.312-.006.006z", fill: "#D97757"),
            .codex: svg("M9.205 8.658v-2.26c0-.19.072-.333.238-.428l4.543-2.616c.619-.357 1.356-.523 2.117-.523 2.854 0 4.662 2.212 4.662 4.566 0 .167 0 .357-.024.547l-4.71-2.759a.797.797 0 00-.856 0l-5.97 3.473zm10.609 8.8V12.06c0-.333-.143-.57-.429-.737l-5.97-3.473 1.95-1.118a.433.433 0 01.476 0l4.543 2.617c1.309.76 2.189 2.378 2.189 3.948 0 1.808-1.07 3.473-2.76 4.163zM7.802 12.703l-1.95-1.142c-.167-.095-.239-.238-.239-.428V5.899c0-2.545 1.95-4.472 4.591-4.472 1 0 1.927.333 2.712.928L8.23 5.067c-.285.166-.428.404-.428.737v6.898zM12 15.128l-2.795-1.57v-3.33L12 8.658l2.795 1.57v3.33L12 15.128zm1.796 7.23c-1 0-1.927-.332-2.712-.927l4.686-2.712c.285-.166.428-.404.428-.737v-6.898l1.974 1.142c.167.095.238.238.238.428v5.233c0 2.545-1.974 4.472-4.614 4.472zm-5.637-5.303l-4.544-2.617c-1.308-.761-2.188-2.378-2.188-3.948A4.482 4.482 0 014.21 6.327v5.423c0 .333.143.571.428.738l5.947 3.449-1.95 1.118a.432.432 0 01-.476 0zm-.262 3.9c-2.688 0-4.662-2.021-4.662-4.519 0-.19.024-.38.047-.57l4.686 2.71c.286.167.571.167.856 0l5.97-3.448v2.26c0 .19-.07.333-.237.428l-4.543 2.616c-.619.357-1.356.523-2.117.523zm5.899 2.83a5.947 5.947 0 005.827-4.756C22.287 18.339 24 15.84 24 13.296c0-1.665-.713-3.282-1.998-4.448.119-.5.19-.999.19-1.498 0-3.401-2.759-5.947-5.946-5.947-.642 0-1.26.095-1.88.31A5.962 5.962 0 0010.205 0a5.947 5.947 0 00-5.827 4.757C1.713 5.447 0 7.945 0 10.49c0 1.666.713 3.283 1.998 4.448-.119.5-.19 1-.19 1.499 0 3.401 2.759 5.946 5.946 5.946.642 0 1.26-.095 1.88-.309a5.96 5.96 0 004.162 1.713z", fill: "#000000"),
        ]
    }()
}
