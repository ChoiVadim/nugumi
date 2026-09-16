import AppKit
import Darwin
import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 7 N1: a "No text selected" alert from a ring run was a modal
/// session inside a main-queue block, and for 5 min 49 s the MCP socket
/// answered nothing and the ring did not open. A modal started through
/// `AppModal` leaves the socket answering; the same modal started the old way
/// does not, which is what makes the first test mean something.
@MainActor
final class AppModalTests: XCTestCase {
    private var servers: [MCPServer] = []
    private var paths: [String] = []

    override func tearDown() async throws {
        for server in servers { server.stop() }
        servers.removeAll()
        for path in paths { unlink(path) }
    }

    private func listeningServer() -> String {
        let path = FileManager.default.temporaryDirectory.appendingPathComponent("modal-\(UUID().uuidString.prefix(8)).sock").path
        paths.append(path)
        let server = MCPServer(socketURL: URL(fileURLWithPath: path)) {
            MCPSession(serverInfo: .init(name: "gizmate", version: "t")) { _, _ in .null }
        }
        servers.append(server)
        server.start()
        return path
    }

    nonisolated private static let toolsList = #"{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}"#

    func testTheSocketAnswersToolsListWhileAModalIsUp() async throws {
        let path = listeningServer()
        let modal = StubModal()
        let session = Task { await AppModal.run { modal.run() } }
        for _ in 0..<200 where !modal.isRunning { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(modal.isRunning, "the modal session is up, and this await was served inside it")

        let reply = await Task.detached { BlockingClient.request(path, Self.toolsList, timeout: 1) }.value
        XCTAssertTrue(modal.isRunning, "and still up while the socket answered")
        XCTAssertNotNil(reply?["result"]?["tools"]?.arrayValue, "tools/list answered within a second")

        modal.end()
        await session.value
    }

    func testTheSameModalInsideAMainQueueBlockHoldsTheSocket() async throws {
        let path = listeningServer()
        let modal = StubModal()
        DispatchQueue.main.async { modal.run() }
        let (during, after) = await Task.detached { () -> (GizmoValueV2?, GizmoValueV2?) in
            while !modal.isRunning { usleep(5_000) }
            let client = BlockingClient(path: path)
            client?.send(Self.toolsList)
            let during = client?.readLine(timeout: 1)
            modal.end()
            return (during, during ?? client?.readLine(timeout: 5))
        }.value
        XCTAssertNil(during, "a modal inside a main-queue block answers nothing: the fixture discriminates")
        XCTAssertNotNil(after?["result"]?["tools"]?.arrayValue, "and the request is served once it ends")
    }

    /// The rule the two tests above hold for one modal, held for all of them.
    func testNoModalSessionStartsOutsideAppModal() throws {
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/Gizmate")
        let files = try FileManager.default.subpathsOfDirectory(atPath: sources.path).filter { $0.hasSuffix(".swift") }
        XCTAssertTrue(files.contains("App/AppModal.swift"), "the scan reads the real sources")

        var violations: [String] = []
        for file in files where file != "App/AppModal.swift" {
            let lines = try String(contentsOf: sources.appendingPathComponent(file), encoding: .utf8).components(separatedBy: .newlines)
            for (index, line) in lines.enumerated() {
                let code = line.trimmingCharacters(in: .whitespaces)
                guard !code.hasPrefix("//") else { continue }
                if code.contains("runModal(") || code.contains("showModal(") {
                    violations.append("\(file):\(index + 1)  \(code)")
                }
            }
        }
        XCTAssertTrue(violations.isEmpty, """
            A modal session started outside AppModal stops the MCP socket and the ring while it is up \
            whenever it runs inside a main-queue block or a main-actor task. Use `await alert.run()`, \
            `await panel.run()`, `await card.present()` or `AppModal.run`:
            \(violations.joined(separator: "\n"))
            """)
    }
}

/// A modal session's shape without AppKit: a run loop nested in whatever
/// called it, until `end`. A test runner has no window-server events, so a
/// real `runModal` there never returns; what one does to the main queue is
/// this, and a standalone AppKit app showed `runModal` behaving the same way
/// from a main-queue block (held) and from a perform block (served).
private final class StubModal: @unchecked Sendable {
    private let lock = NSLock()
    private var running = false
    private var ended = false

    var isRunning: Bool { lock.withLock { running } }

    func run() {
        lock.withLock { running = true }
        while !lock.withLock({ ended }) { CFRunLoopRunInMode(CFRunLoopMode.defaultMode, 0.02, false) }
        lock.withLock { running = false }
    }

    func end() { lock.withLock { ended = true } }
}

/// A client that blocks its own thread, so a stalled main queue cannot hide a
/// missing reply the way an awaited read on the main actor would.
private final class BlockingClient {
    private let descriptor: Int32
    private var buffer = Data()

    init?(path: String) {
        descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        var on: Int32 = 1
        setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var address = MCPServer.address(for: path)
        let connected = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else { Darwin.close(descriptor); return nil }
    }

    deinit { Darwin.close(descriptor) }

    static func request(_ path: String, _ line: String, timeout: TimeInterval) -> GizmoValueV2? {
        guard let client = BlockingClient(path: path) else { return nil }
        client.send(line)
        return client.readLine(timeout: timeout)
    }

    func send(_ line: String) {
        let data = Data((line + "\n").utf8)
        _ = data.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress!, data.count) }
    }

    func readLine(timeout: TimeInterval) -> GizmoValueV2? {
        let deadline = Date().addingTimeInterval(timeout)
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            if let newline = buffer.firstIndex(of: 10) {
                let line = buffer[..<newline]
                buffer.removeSubrange(...newline)
                return try? JSONDecoder().decode(GizmoValueV2.self, from: Data(line))
            }
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { return nil }
            var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            guard poll(&poller, 1, Int32(remaining * 1000)) > 0 else { return nil }
            let count = Darwin.read(descriptor, &chunk, chunk.count)
            guard count > 0 else { return nil }
            buffer.append(chunk, count: count)
        }
    }
}
