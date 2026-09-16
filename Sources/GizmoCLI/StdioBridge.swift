import Darwin
import Foundation

/// Two blocking pumps on two threads: stdin → socket and socket → stdout.
/// The process ends when the socket side ends — either the app closed the
/// connection, or stdin hit EOF, we sent `shutdown(SHUT_WR)`, and the app
/// answered by closing. Exit codes: 0 on a clean end, 1 when the app is not
/// running or not answering, 2 for a usage error (handled by the caller).
///
/// When Gizmate cannot be reached the reason goes to stderr and, as a
/// JSON-RPC error, to the harness's first request: a harness shows that reply,
/// and it has to say which of three things is true (tester1 round 7 N2). No
/// socket file means Gizmate is not running. A socket that refuses, or that
/// takes the connection and does not answer the handshake, belongs to a
/// Gizmate that is running and stuck, most often behind a dialog on the Mac;
/// telling an agent to open it then sends it to launch a second copy.
enum StdioBridge {
    /// How long the first request may wait for its reply. The handshake is
    /// answered at once by a Gizmate that is serving; a tool call later in the
    /// session may legitimately take minutes, so only the first is timed.
    static let handshakeSeconds = 10

    static func run(socketPath: String) -> Int32 {
        // A harness that goes away mid-write must not kill us with a signal;
        // the pump sees EPIPE and ends like any other close.
        signal(SIGPIPE, SIG_IGN)
        let socket = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard socket >= 0 else { return fail("socket: \(String(cString: strerror(errno)))") }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard socketPath.utf8.count < capacity else {
            return fail("The socket path is too long for a Unix socket: \(socketPath)")
        }
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            let bytes = UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: CChar.self)
            _ = socketPath.withCString { strncpy(bytes, $0, capacity - 1) }
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(socket, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            let reason = errno
            return unreachable(unreachableMessage(errno: reason, socketPath: socketPath,
                                                  socketFileExists: FileManager.default.fileExists(atPath: socketPath)))
        }

        let handshake = Handshake()
        let finished = DispatchSemaphore(value: 0)
        Thread {
            pump(from: STDIN_FILENO, to: socket, onLine: { handshake.sent($0, socketPath: socketPath) })
            // Tell the app we are done talking; it closes, and the other pump ends.
            shutdown(socket, SHUT_WR)
        }.start()
        Thread {
            pump(from: socket, to: STDOUT_FILENO, before: { handshake.replying() })
            finished.signal()
        }.start()
        finished.wait()
        return 0
    }

    /// The three reasons a harness can be told, from what `connect` said.
    static func unreachableMessage(errno reason: Int32, socketPath: String, socketFileExists: Bool) -> String {
        guard socketFileExists else {
            return "Gizmate is not running (no socket at \(socketPath)). Open Gizmate and try again."
        }
        switch reason {
        case ECONNREFUSED:
            return "Gizmate's socket at \(socketPath) exists but refused the connection. Either Gizmate is running and not accepting connections (it is busy, or a dialog on the Mac is waiting for the person: answer it and try again), or Gizmate quit without removing the socket (open Gizmate). Do not start a second copy while one is running."
        default:
            return "Could not connect to Gizmate at \(socketPath): \(String(cString: strerror(reason)))"
        }
    }

    static func notAnsweringMessage(socketPath: String) -> String {
        "Gizmate is running (its socket at \(socketPath) took the connection) but has not answered in \(handshakeSeconds) seconds. It is busy, or a dialog on the Mac is waiting for the person: answer it, then reconnect. Do not start a second copy of Gizmate."
    }

    /// The first request and whether anything came back for it. One lock
    /// decides between the reply and the timeout, so the harness never gets
    /// both an error and a late answer for the same id.
    private final class Handshake: @unchecked Sendable {
        private let lock = NSLock()
        private var id: String?
        private var answered = false
        private var gaveUp = false

        func sent(_ line: Data, socketPath: String) {
            lock.lock()
            defer { lock.unlock() }
            guard id == nil, let requestID = StdioBridge.requestID(line) else { return }
            id = requestID
            DispatchQueue.global().asyncAfter(deadline: .now() + .seconds(StdioBridge.handshakeSeconds)) { [self] in
                lock.lock()
                guard !answered else { lock.unlock(); return }
                gaveUp = true
                let message = StdioBridge.notAnsweringMessage(socketPath: socketPath)
                StdioBridge.writeError(id: requestID, message: message)
                FileHandle.standardError.write(Data((message + "\n").utf8))
                exit(1)
            }
        }

        /// Called before the first bytes of a reply go to stdout. false means
        /// the timeout already answered, and the late reply must not follow.
        func replying() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            answered = true
            return !gaveUp
        }
    }

    /// The `id` of a JSON-RPC request, as its JSON text, or nil for a
    /// notification or a line that is not a request.
    static func requestID(_ line: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["method"] is String, let id = object["id"], !(id is NSNull),
              let encoded = try? JSONSerialization.data(withJSONObject: [id], options: [.fragmentsAllowed]),
              let text = String(data: encoded, encoding: .utf8) else { return nil }
        return String(text.dropFirst().dropLast())
    }

    static func writeError(id: String, message: String) {
        let body = (try? JSONSerialization.data(withJSONObject: ["message": message], options: [.withoutEscapingSlashes]))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let messageField = String(body.dropFirst().dropLast())
        let line = #"{"jsonrpc":"2.0","id":\#(id),"error":{"code":-32000,\#(messageField)}}"# + "\n"
        _ = writeFully(Array(line.utf8), count: line.utf8.count, to: STDOUT_FILENO)
    }

    /// Gizmate cannot be reached: say why on stderr, and answer the harness's
    /// first request with the same words so its error shows them. A harness
    /// that sends nothing within a few seconds gets stderr only.
    private static func unreachable(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        var descriptors = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
        var pending = Data()
        let deadline = Date().addingTimeInterval(5)
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while !pending.contains(10), deadline.timeIntervalSinceNow > 0,
              poll(&descriptors, 1, Int32(deadline.timeIntervalSinceNow * 1000)) > 0 {
            let count = read(STDIN_FILENO, &chunk, chunk.count)
            guard count > 0 else { break }
            pending.append(chunk, count: count)
        }
        if let newline = pending.firstIndex(of: 10), let id = requestID(pending[..<newline]) {
            writeError(id: id, message: message)
        }
        return 1
    }

    /// `onLine` sees each complete line written, until it returns; it exists
    /// for the handshake and costs nothing after the first line. `before`
    /// runs ahead of every write and stops the pump when it returns false.
    private static func pump(from source: Int32, to sink: Int32,
                             onLine: ((Data) -> Void)? = nil, before: (() -> Bool)? = nil) {
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        var line = Data()
        var watching = onLine != nil
        while true {
            let count = read(source, &chunk, chunk.count)
            if count > 0 {
                if let before, !before() { return }
                guard writeFully(chunk, count: count, to: sink) else { return }
                if watching, let onLine {
                    line.append(chunk, count: count)
                    if let newline = line.firstIndex(of: 10) {
                        onLine(line[..<newline])
                        watching = false
                        line = Data()
                    }
                }
                continue
            }
            if count == 0 { return }
            if errno == EINTR { continue }
            return
        }
    }

    private static func writeFully(_ bytes: [UInt8], count: Int, to sink: Int32) -> Bool {
        var offset = 0
        while offset < count {
            let written = bytes.withUnsafeBufferPointer { write(sink, $0.baseAddress! + offset, count - offset) }
            if written > 0 { offset += written; continue }
            if written < 0, errno == EINTR { continue }
            return false
        }
        return true
    }

    private static func fail(_ message: String) -> Int32 {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        return 1
    }
}
