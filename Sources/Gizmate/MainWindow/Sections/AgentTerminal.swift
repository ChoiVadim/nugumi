import AppKit
import SwiftTerm
import SwiftUI

/// The coding agent Home runs in `~/Gizmos`. Gizmate does not own a chat:
/// this is the person's own Claude Code or Codex, with their login, their
/// models and their settings, started in the folder whose AGENTS.md, CLAUDE.md
/// and skills teach it every gizmo there.
enum CodingAgent: String, CaseIterable, Identifiable {
    case claude, codex

    var id: String { rawValue }
    var title: String { self == .claude ? "Claude Code" : "Codex" }
}

/// One terminal for the whole app, so leaving Home and coming back finds the
/// same conversation rather than a new one.
@MainActor
final class AgentTerminalSession: NSObject, ObservableObject, LocalProcessTerminalViewDelegate {
    static let shared = AgentTerminalSession()
    private static let agentKey = "com.gizmate.app.homeAgent"

    @Published var agent = CodingAgent(rawValue: UserDefaults.standard.string(forKey: agentKey) ?? "") ?? .claude
    /// Bumped for every new terminal, so the view in the window is replaced with it.
    @Published private(set) var generation = 0
    @Published private(set) var ended: String?
    private(set) var terminal: LocalProcessTerminalView?

    func view() -> LocalProcessTerminalView {
        if let terminal { return terminal }
        return start()
    }

    @discardableResult
    func start(_ next: CodingAgent? = nil) -> LocalProcessTerminalView {
        if let next { agent = next; UserDefaults.standard.set(next.rawValue, forKey: Self.agentKey) }
        terminal?.processDelegate = nil
        terminal?.terminate()
        let view = LocalProcessTerminalView(frame: NSRect(x: 0, y: 0, width: 640, height: 400))
        view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        view.nativeBackgroundColor = NSColor(white: 0.07, alpha: 1)
        view.nativeForegroundColor = NSColor(white: 0.92, alpha: 1)
        view.caretColor = NSColor(white: 0.85, alpha: 1)
        view.processDelegate = self
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["LANG"] = environment["LANG"] ?? "en_US.UTF-8"
        let shell = environment["SHELL"] ?? "/bin/zsh"
        // Through the person's login shell, so their PATH and their aliases apply
        // (a `claude` that routes through their own proxy is still that claude).
        view.startProcess(executable: shell, args: ["-l", "-i", "-c", agent.rawValue],
                          environment: environment.map { "\($0.key)=\($0.value)" },
                          execName: "-" + (shell as NSString).lastPathComponent,
                          currentDirectory: WebGizmos.shared.root.path)
        terminal = view
        ended = nil
        generation += 1
        return view
    }

    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        Task { @MainActor in
            guard source === self.terminal else { return }
            self.ended = "\(self.agent.title) ended."
        }
    }

    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {}
    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
}

/// Home: the agent, in the folder of tools, and nothing else.
struct AgentTerminal: View {
    @ObservedObject private var session = AgentTerminalSession.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Picker("", selection: Binding(get: { session.agent }, set: { session.start($0) })) {
                    ForEach(CodingAgent.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Text("in ~/Gizmos")
                    .font(.system(size: 12))
                    .foregroundStyle(FlowTheme.inkSecondary)
                Spacer()
                Button {
                    NSWorkspace.shared.open(WebGizmos.shared.root)
                } label: {
                    Image(systemName: "folder")
                }
                .buttonStyle(.plain)
                .foregroundStyle(FlowTheme.inkSecondary)
                .help("Show ~/Gizmos in Finder")
                Button {
                    session.start()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .buttonStyle(.plain)
                .foregroundStyle(FlowTheme.inkSecondary)
                .help("Start a new \(session.agent.title) session")
            }
            ZStack {
                TerminalHost(session: session).id(session.generation)
                if let ended = session.ended {
                    VStack(spacing: 10) {
                        Text(ended).font(.system(size: 13)).foregroundStyle(FlowTheme.inkSecondary)
                        SecondaryButton(title: "Start again") { session.start() }
                    }
                    .padding(18)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.55)))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(16)
    }
}

/// The terminal view itself, taken from the session so it outlives the window's views.
private struct TerminalHost: NSViewRepresentable {
    let session: AgentTerminalSession

    func makeNSView(context: Context) -> NSView {
        let box = NSView()
        let terminal = session.view()
        terminal.removeFromSuperview()
        terminal.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(terminal)
        NSLayoutConstraint.activate([
            terminal.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 8),
            terminal.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -4),
            terminal.topAnchor.constraint(equalTo: box.topAnchor, constant: 6),
            terminal.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -6),
        ])
        box.wantsLayer = true
        box.layer?.backgroundColor = NSColor(white: 0.07, alpha: 1).cgColor
        // The keyboard goes to the agent as soon as Home shows.
        DispatchQueue.main.async { terminal.window?.makeFirstResponder(terminal) }
        return box
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
