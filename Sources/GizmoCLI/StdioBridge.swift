import Darwin
import Foundation

/// Two blocking pumps on two threads: stdin → socket and socket → stdout.
/// The process ends when the socket side ends — either the app closed the
/// connection, or stdin hit EOF, we sent `shutdown(SHUT_WR)`, and the app
/// answered by closing. Exit codes: 0 on a clean end, 1 when the app is not
/// running, 2 for a usage error (handled by the caller).
enum StdioBridge {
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
            switch errno {
            case ENOENT, ECONNREFUSED:
                return fail("Gizmate is not running (no socket at \(socketPath)). Open Gizmate and try again.")
            default:
                return fail("Could not connect to Gizmate at \(socketPath): \(String(cString: strerror(errno)))")
            }
        }

        let finished = DispatchSemaphore(value: 0)
        Thread {
            pump(from: STDIN_FILENO, to: socket)
            // Tell the app we are done talking; it closes, and the other pump ends.
            shutdown(socket, SHUT_WR)
        }.start()
        Thread {
            pump(from: socket, to: STDOUT_FILENO)
            finished.signal()
        }.start()
        finished.wait()
        return 0
    }

    private static func pump(from source: Int32, to sink: Int32) {
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(source, &chunk, chunk.count)
            if count > 0 {
                guard writeFully(chunk, count: count, to: sink) else { return }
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
