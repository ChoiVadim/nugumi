import Foundation

/// Where the vendors' own command-line tools are, and the PATH to run them
/// with. A Dock-launched app inherits launchd's PATH, which has neither
/// Homebrew nor ~/.local/bin, so the login shell's PATH is read once
/// (between markers: rc files print what they like) and added to the usual
/// install places.
enum CLITools {
    private static let lock = NSLock()
    private nonisolated(unsafe) static var shellPATH: [String]?

    private static var directories: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let known = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.npm-global/bin", "\(home)/.bun/bin"]
        lock.lock()
        let shell = shellPATH ?? []
        lock.unlock()
        var seen = Set<String>()
        return (known + shell + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]).filter { seen.insert($0).inserted }
    }

    /// Reads the login shell's PATH. Call off the main thread; it runs the person's rc files.
    static func readShellPATH() {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-ilc", "echo __GIZMATE_PATH__; /usr/bin/printenv PATH"]
        let out = Pipe()
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return }
        let deadline = DispatchTime.now() + 5
        DispatchQueue.global().asyncAfter(deadline: deadline) { if process.isRunning { process.terminate() } }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(decoding: data, as: UTF8.self)
        guard let marker = text.range(of: "__GIZMATE_PATH__\n") else { return }
        let path = text[marker.upperBound...].split(separator: "\n").first.map(String.init) ?? ""
        lock.lock()
        shellPATH = path.split(separator: ":").map(String.init)
        lock.unlock()
    }

    /// The executable named `name`, or nil when it is not installed.
    static func path(_ name: String) -> URL? {
        directories.lazy
            .map { URL(fileURLWithPath: $0).appending(path: name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }

    /// The app's environment with that PATH, and without the `ANTHROPIC_*` /
    /// `CLAUDE_*` a parent harness may have set (a `swift run` from inside
    /// Claude Code has them): those would send the CLI to someone else's
    /// endpoint instead of the person's own login.
    static var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment.filter { !$0.key.hasPrefix("ANTHROPIC_") && !$0.key.hasPrefix("CLAUDE_") }
        env["PATH"] = directories.joined(separator: ":")
        return env
    }
}

/// A vendor CLI as a child process speaking JSON lines: one object per line
/// on stdin, one per line on stdout. Lines arrive on a background queue.
final class CLIProcess: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let errors = Pipe()
    private let lock = NSLock()
    private var buffer = Data()
    private var errorTail = Data()

    var onLine: ((String) -> Void)?
    /// Exit status and the end of what it wrote to stderr.
    var onExit: ((Int32, String) -> Void)?

    init(_ executable: URL, _ arguments: [String], environment: [String: String] = CLITools.environment, directory: URL? = nil) {
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory ?? FileManager.default.temporaryDirectory
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
    }

    var isRunning: Bool { process.isRunning }

    func start() throws {
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, !data.isEmpty else { return }
            self.lock.lock()
            self.buffer.append(data)
            var lines: [String] = []
            while let newline = self.buffer.firstIndex(of: 0x0A) {
                lines.append(String(decoding: self.buffer[self.buffer.startIndex..<newline], as: UTF8.self))
                self.buffer.removeSubrange(self.buffer.startIndex...newline)
            }
            self.lock.unlock()
            lines.filter { !$0.isEmpty }.forEach { self.onLine?($0) }
        }
        errors.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self, !data.isEmpty else { return }
            self.lock.lock()
            self.errorTail = (self.errorTail + data).suffix(4000)
            self.lock.unlock()
        }
        process.terminationHandler = { [weak self] process in
            guard let self else { return }
            self.output.fileHandleForReading.readabilityHandler = nil
            self.errors.fileHandleForReading.readabilityHandler = nil
            self.lock.lock()
            let tail = String(decoding: self.errorTail, as: UTF8.self)
            self.lock.unlock()
            self.onExit?(process.terminationStatus, tail.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        try process.run()
    }

    func send(_ object: Any) {
        guard process.isRunning, var data = try? JSONSerialization.data(withJSONObject: object) else { return }
        data.append(0x0A)
        try? input.fileHandleForWriting.write(contentsOf: data)
    }

    func closeInput() { try? input.fileHandleForWriting.close() }

    func terminate() { if process.isRunning { process.terminate() } }

    /// Runs a CLI to the end and returns its exit status and stdout.
    static func run(_ executable: URL, _ arguments: [String], environment: [String: String] = CLITools.environment,
                    timeout: TimeInterval = 20) async -> (status: Int32, output: String) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                let process = Process()
                process.executableURL = executable
                process.arguments = arguments
                process.environment = environment
                process.currentDirectoryURL = FileManager.default.temporaryDirectory
                let out = Pipe()
                process.standardOutput = out
                process.standardError = FileHandle.nullDevice
                process.standardInput = FileHandle.nullDevice
                guard (try? process.run()) != nil else { return continuation.resume(returning: (-1, "")) }
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if process.isRunning { process.terminate() } }
                let data = out.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: (process.terminationStatus, String(decoding: data, as: UTF8.self)))
            }
        }
    }
}

/// Whether each CLI-run subscription is usable, kept current so
/// `CloudProvider.hasCredentials` can answer without spawning anything.
@MainActor
final class CLIStatus: ObservableObject {
    enum State: Equatable { case unknown, notInstalled, signedOut, signedIn }

    static let shared = CLIStatus()
    @Published private(set) var states: [CloudProvider: State] = [:]
    /// A sign-in or install in progress, and what to tell the person meanwhile.
    @Published var working: [CloudProvider: String] = [:]

    nonisolated(unsafe) private static var signedIn: Set<CloudProvider> = []
    nonisolated static func isSignedIn(_ provider: CloudProvider) -> Bool { signedIn.contains(provider) }

    func state(_ provider: CloudProvider) -> State { states[provider] ?? .unknown }

    func refresh() {
        Task {
            async let claude = ClaudeCLI.status()
            async let agy = AntigravityCLI.status()
            set(.anthropicClaudeCode, await claude)
            set(.antigravity, await agy)
        }
    }

    func set(_ provider: CloudProvider, _ state: State) {
        NSLog("[Gizmate/CLI] %@: %@", provider.rawValue, "\(state)")
        states[provider] = state
        if state == .signedIn { Self.signedIn.insert(provider) } else { Self.signedIn.remove(provider) }
        SettingsFile.shared.scheduleWrite()
    }
}
