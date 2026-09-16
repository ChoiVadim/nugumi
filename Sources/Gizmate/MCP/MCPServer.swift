import Darwin
import Foundation
import GizmateToolAgentCore

enum MCPServerState: Equatable {
    case stopped
    case listening(URL)
    case failed(String)
}

/// Listens on a Unix domain socket and gives every accepted connection its
/// own `MCPSession`. BSD sockets rather than Network.framework: the whole
/// thing is accept, read lines, write lines, and the low-level API makes the
/// three failure modes that matter (a stale socket, a live one owned by
/// another Gizmate, a path too long for `sun_path`) explicit instead of
/// buried in an `NWError`.
@MainActor
final class MCPServer: ObservableObject {
    /// Twice the protocol's document limit: a frame carries one document plus
    /// its JSON-RPC envelope. Anything longer is not a client, it is a fault.
    static let maximumLineBytes = 2 * GizmoProtocolLimitsV2.maxDocumentBytes

    @Published private(set) var state: MCPServerState = .stopped
    @Published private(set) var connectionCount = 0

    private let socketURL: URL
    private let makeSession: @MainActor () -> MCPSession
    private var listener: DispatchSourceRead?
    private var listenDescriptor: Int32 = -1
    private var connections: [ObjectIdentifier: MCPConnection] = [:]

    init(socketURL: URL, makeSession: @escaping @MainActor () -> MCPSession) {
        self.socketURL = socketURL
        self.makeSession = makeSession
    }

    /// Never throws: a failure is a published state the settings page shows
    /// and the caller logs. Starting twice is a no-op.
    func start() {
        guard listener == nil else { return }
        let path = socketURL.path
        let capacity = MemoryLayout.size(ofValue: sockaddr_un().sun_path)
        guard path.utf8.count < capacity else {
            state = .failed("The socket path is too long for a Unix socket (\(path.utf8.count) of \(capacity - 1) bytes): \(path). Set GIZMATE_DATA_ROOT to a shorter path.")
            return
        }
        switch Self.probe(path) {
        case .live:
            state = .failed("Another Gizmate is already serving MCP at \(path). Quit it first.")
            return
        case .stale:
            unlink(path)
        case .absent:
            break
        }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { state = .failed("socket: \(Self.lastError())"); return }
        var address = Self.address(for: path)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            let reason = Self.lastError()
            close(descriptor)
            state = .failed("bind \(path): \(reason)")
            return
        }
        chmod(path, 0o600)
        guard listen(descriptor, 8) == 0 else {
            let reason = Self.lastError()
            close(descriptor)
            unlink(path)
            state = .failed("listen \(path): \(reason)")
            return
        }
        Self.setNonBlocking(descriptor)
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.acceptPending() }
        }
        source.setCancelHandler { close(descriptor) }
        source.resume()
        listener = source
        listenDescriptor = descriptor
        state = .listening(socketURL)
    }

    func stop() {
        for connection in connections.values { connection.close() }
        connections.removeAll()
        connectionCount = 0
        listener?.cancel()
        listener = nil
        if listenDescriptor >= 0 {
            unlink(socketURL.path)
            listenDescriptor = -1
        }
        state = .stopped
    }

    private func acceptPending() {
        while true {
            let descriptor = accept(listenDescriptor, nil, nil)
            guard descriptor >= 0 else { return }
            var uid: uid_t = 0
            var gid: gid_t = 0
            // The socket is 0600, so this is belt and braces; it is also the
            // check that survives a permissions mistake on the file.
            guard getpeereid(descriptor, &uid, &gid) == 0, uid == getuid() else {
                close(descriptor)
                continue
            }
            var on: Int32 = 1
            // This fails on a socket whose peer already closed before the
            // accept (another Gizmate's liveness probe, for one). Such a
            // connection has nothing to say, and without the option the first
            // send to it raises SIGPIPE and takes the app down.
            guard setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) == 0 else {
                close(descriptor)
                continue
            }
            // The Unix-socket default is 8 KiB each way; a staged package is
            // up to 2 MiB and would otherwise cross in a few hundred turns.
            var bufferSize: Int32 = 256 * 1024
            setsockopt(descriptor, SOL_SOCKET, SO_RCVBUF, &bufferSize, socklen_t(MemoryLayout<Int32>.size))
            setsockopt(descriptor, SOL_SOCKET, SO_SNDBUF, &bufferSize, socklen_t(MemoryLayout<Int32>.size))
            Self.setNonBlocking(descriptor)
            let connection = MCPConnection(descriptor: descriptor, session: makeSession()) { [weak self] closed in
                guard let self else { return }
                self.connections.removeValue(forKey: ObjectIdentifier(closed))
                self.connectionCount = self.connections.count
            }
            connections[ObjectIdentifier(connection)] = connection
            connectionCount = connections.count
            connection.open()
        }
    }

    // MARK: Socket helpers

    private enum Probe { case absent, stale, live }

    /// "Unlink stale on start" would steal the socket from a running Gizmate
    /// (a `swift run` build beside the installed app). Connecting first tells
    /// the two apart: a listener answers, a leftover file refuses.
    nonisolated private static func probe(_ path: String) -> Probe {
        guard FileManager.default.fileExists(atPath: path) else { return .absent }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return .stale }
        defer { close(descriptor) }
        var address = address(for: path)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return connected == 0 ? .live : .stale
    }

    nonisolated static func address(for path: String) -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        withUnsafeMutablePointer(to: &address.sun_path) { pointer in
            let bytes = UnsafeMutableRawPointer(pointer).assumingMemoryBound(to: CChar.self)
            _ = path.withCString { strncpy(bytes, $0, capacity - 1) }
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return address
    }

    nonisolated static func setNonBlocking(_ descriptor: Int32) {
        let flags = fcntl(descriptor, F_GETFL)
        _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)
    }

    nonisolated static func lastError() -> String {
        String(cString: strerror(errno))
    }
}
