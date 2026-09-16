import Darwin
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// The socket, driven by a raw BSD client the way the `gizmo` shim will drive
/// it. Socket names stay short: `sun_path` is 104 bytes and the temporary
/// directory already takes about fifty of them.
@MainActor
final class MCPServerTests: XCTestCase {
    private final class Host {
        var calls = 0
        /// When set, the next call parks here until the test resumes it.
        var gate: CheckedContinuation<Void, Never>?
        var holdNext = false
        /// Whether the held call found itself cancelled once released.
        var cancelledAfterGate = false
    }

    private var servers: [MCPServer] = []
    private var paths: [String] = []

    override func tearDown() async throws {
        for server in servers { server.stop() }
        servers.removeAll()
        for path in paths { unlink(path) }
    }

    private func socketPath() -> String {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("mcp-\(UUID().uuidString.prefix(8)).sock").path
        paths.append(path)
        return path
    }

    private func makeServer(at path: String, host: Host = Host()) -> MCPServer {
        let server = MCPServer(socketURL: URL(fileURLWithPath: path)) {
            MCPSession(serverInfo: .init(name: "gizmate", version: "t")) { _, _ in
                host.calls += 1
                if host.holdNext {
                    host.holdNext = false
                    await withCheckedContinuation { host.gate = $0 }
                    host.cancelledAfterGate = Task.isCancelled
                }
                return .array([.string("ok")])
            }
        }
        servers.append(server)
        return server
    }

    private func request(_ id: Int, _ method: String, params: String = "{}") -> String {
        #"{"jsonrpc":"2.0","id":\#(id),"method":"\#(method)","params":\#(params)}"#
    }

    private func call(_ id: Int, _ tool: String) -> String {
        request(id, "tools/call", params: #"{"name":"\#(tool)","arguments":{}}"#)
    }

    func testInitializeAndPingRoundTripOverTheSocket() async throws {
        let path = socketPath()
        let server = makeServer(at: path)
        server.start()
        XCTAssertEqual(server.state, .listening(URL(fileURLWithPath: path)))
        var mode = stat()
        XCTAssertEqual(stat(path, &mode), 0)
        XCTAssertEqual(mode.st_mode & 0o777, 0o600, "socket is private to the user")

        let client = try SocketClient(path: path)
        client.send(request(1, "initialize", params: #"{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"0"}}"#))
        let initialized = try await client.readLine()
        XCTAssertEqual(initialized["result"]?["serverInfo"]?["name"], .string("gizmate"))
        XCTAssertEqual(initialized["id"], .number(1))
        client.send(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#)
        client.send(request(2, "ping"))
        let pong = try await client.readLine()
        XCTAssertEqual(pong["id"], .number(2))
        XCTAssertEqual(pong["result"], .object([:]))
        await Task.yield()
        XCTAssertEqual(server.connectionCount, 1)
        client.close()
    }

    func testASlowCallDoesNotBlockTheNextOne() async throws {
        let path = socketPath()
        let host = Host()
        let server = makeServer(at: path, host: host)
        server.start()
        let client = try SocketClient(path: path)

        host.holdNext = true
        client.send(call(1, "gizmos_list"))
        // Give the first call time to park on the gate before the second arrives.
        try await Task.sleep(for: .milliseconds(100))
        client.send(call(2, "gizmos_list"))
        let first = try await client.readLine()
        XCTAssertEqual(first["id"], .number(2), "the unblocked call answers first")
        XCTAssertEqual(host.calls, 2)
        host.gate?.resume()
        let second = try await client.readLine()
        XCTAssertEqual(second["id"], .number(1))
        client.close()
    }

    func testCancellationDropsTheReply() async throws {
        let path = socketPath()
        let host = Host()
        let server = makeServer(at: path, host: host)
        server.start()
        let client = try SocketClient(path: path)

        host.holdNext = true
        client.send(call(1, "gizmos_list"))
        try await Task.sleep(for: .milliseconds(100))
        client.send(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":1}}"#)
        try await Task.sleep(for: .milliseconds(100))
        host.gate?.resume()
        client.send(request(2, "ping"))
        let reply = try await client.readLine()
        XCTAssertEqual(reply["id"], .number(2), "the cancelled request never answered")
        client.close()
    }

    /// `printf ... | gizmo mcp`: stdin ends before the reply exists. The peer
    /// only shut its write side; its in-flight request is still answered.
    func testHalfCloseStillDeliversTheReplyThenEnds() async throws {
        let path = socketPath()
        let host = Host()
        let server = makeServer(at: path, host: host)
        server.start()
        let client = try SocketClient(path: path)

        host.holdNext = true
        client.send(call(1, "gizmos_list"))
        try await Task.sleep(for: .milliseconds(100))
        client.shutdownWrite()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(server.connectionCount, 1, "half-close keeps the connection")
        host.gate?.resume()
        let reply = try await client.readLine()
        XCTAssertEqual(reply["id"], .number(1))
        XCTAssertFalse(host.cancelledAfterGate)
        let ended = try await client.waitForEOF()
        XCTAssertTrue(ended, "and then the server hangs up")
        await Task.yield()
        XCTAssertEqual(server.connectionCount, 0)
    }

    /// The exact shape of `printf … | gizmo mcp`: every request and the EOF
    /// land in one read. Nothing may be dropped.
    func testRequestsArrivingWithTheEOFAreStillAnswered() async throws {
        let path = socketPath()
        let server = makeServer(at: path)
        server.start()
        let client = try SocketClient(path: path)
        // Synchronous on purpose: the shutdown must follow the bytes, not race them.
        client.sendNow(Data((request(1, "ping") + "\n" + call(2, "gizmos_list") + "\n").utf8))
        client.shutdownWrite()
        let first = try await client.readLine()
        let second = try await client.readLine()
        XCTAssertEqual(Set([first["id"]?.numberValue, second["id"]?.numberValue]), [1, 2])
        let ended = try await client.waitForEOF()
        XCTAssertTrue(ended)
    }

    /// A harness that quit is gone on both sides; its work is cancelled.
    func testAPeerThatWentAwayCancelsItsWork() async throws {
        let path = socketPath()
        let host = Host()
        let server = makeServer(at: path, host: host)
        server.start()
        let client = try SocketClient(path: path)

        host.holdNext = true
        client.send(call(1, "gizmos_list"))
        try await Task.sleep(for: .milliseconds(100))
        client.close()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(server.connectionCount, 0, "a dead peer is dropped at EOF")
        host.gate?.resume()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertTrue(host.cancelledAfterGate, "the call it was waiting on was cancelled")
    }

    func testAStaleSocketFileIsReplacedAndALiveOneIsNot() async throws {
        let path = socketPath()
        // Stale: a bound-then-abandoned socket file, the way a crash leaves one.
        let orphan = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = MCPServer.address(for: path)
        _ = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(orphan, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        close(orphan)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))

        let first = makeServer(at: path)
        first.start()
        XCTAssertEqual(first.state, .listening(URL(fileURLWithPath: path)), "stale file replaced")

        let second = makeServer(at: path)
        second.start()
        guard case .failed(let reason) = second.state else { return XCTFail("a live socket must not be stolen") }
        XCTAssertTrue(reason.contains("Another Gizmate"), reason)

        let client = try SocketClient(path: path)
        client.send(request(1, "ping"))
        let pong = try await client.readLine()
        XCTAssertEqual(pong["id"], .number(1), "the first server still answers")
        client.close()
    }

    func testAPathTooLongForAUnixSocketFailsUpFront() {
        let long = "/tmp/" + String(repeating: "g", count: 120) + ".sock"
        let server = makeServer(at: long)
        server.start()
        guard case .failed(let reason) = server.state else { return XCTFail("must refuse") }
        XCTAssertTrue(reason.contains("too long"), reason)
    }

    func testAnOversizeLineClosesTheConnection() async throws {
        let path = socketPath()
        let server = makeServer(at: path)
        server.start()
        let client = try SocketClient(path: path)
        let junk = Data(repeating: UInt8(ascii: "a"), count: MCPServer.maximumLineBytes + 1024)
        client.send(junk)
        let closed = try await client.waitForEOF()
        XCTAssertTrue(closed)
    }

    func testStopUnlinksTheSocket() {
        let path = socketPath()
        let server = makeServer(at: path)
        server.start()
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
        server.stop()
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertEqual(server.state, .stopped)
    }
}

/// A blocking client on a background thread, with a line reader that yields
/// to the main actor so the server (which reads on the main queue) can run
/// while the test awaits.
private final class SocketClient {
    private let descriptor: Int32

    init(path: String) throws {
        descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = MCPServer.address(for: path)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { throw NSError(domain: "SocketClient", code: Int(errno)) }
        MCPServer.setNonBlocking(descriptor)
    }

    func send(_ line: String) { send(Data((line + "\n").utf8)) }

    func send(_ data: Data) {
        let descriptor = descriptor
        DispatchQueue.global().async {
            data.withUnsafeBytes { raw in
                var offset = 0
                while offset < data.count {
                    let written = Darwin.write(descriptor, raw.baseAddress! + offset, data.count - offset)
                    if written > 0 { offset += written; continue }
                    if errno == EAGAIN {
                        var poller = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                        _ = poll(&poller, 1, 1000)
                        continue
                    }
                    return
                }
            }
        }
    }

    private var buffer = Data()

    func readLine(timeout: Duration = .seconds(5)) async throws -> GizmoValueV2 {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if let newline = buffer.firstIndex(of: 10) {
                let line = buffer[..<newline]
                buffer.removeSubrange(...newline)
                return try JSONDecoder().decode(GizmoValueV2.self, from: Data(line))
            }
            var chunk = [UInt8](repeating: 0, count: 65536)
            let count = read(descriptor, &chunk, chunk.count)
            if count > 0 { buffer.append(chunk, count: count); continue }
            if count == 0 { throw NSError(domain: "SocketClient", code: -1, userInfo: [NSLocalizedDescriptionKey: "EOF"]) }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw NSError(domain: "SocketClient", code: -2, userInfo: [NSLocalizedDescriptionKey: "timeout"])
    }

    func waitForEOF(timeout: Duration = .seconds(10)) async throws -> Bool {
        let deadline = ContinuousClock.now + timeout
        var chunk = [UInt8](repeating: 0, count: 65536)
        while ContinuousClock.now < deadline {
            let count = read(descriptor, &chunk, chunk.count)
            if count == 0 { return true }
            if count < 0, errno != EAGAIN { return true }
            // The server drains one socket buffer per main-queue turn; a long
            // sleep here multiplies into seconds for a multi-megabyte line.
            try await Task.sleep(for: .milliseconds(1))
        }
        return false
    }

    /// For small payloads that fit the socket buffer, written before returning.
    func sendNow(_ data: Data) {
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < data.count {
                let written = Darwin.write(descriptor, raw.baseAddress! + offset, data.count - offset)
                if written > 0 { offset += written } else if errno != EAGAIN { return }
            }
        }
    }

    func shutdownWrite() { shutdown(descriptor, SHUT_WR) }

    func close() { Darwin.close(descriptor) }
}
