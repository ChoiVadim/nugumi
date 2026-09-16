import Darwin
import Foundation
import GizmateToolAgentCore

/// One accepted socket: frames lines in, owns the task per request, writes
/// replies out. Reads happen on the main queue so the session's main-actor
/// state needs no locking; writes go through a private serial queue so a
/// peer that stops reading stalls that queue and never the UI.
@MainActor
final class MCPConnection {
    private let descriptor: Int32
    private let session: MCPSession
    private let onClose: @MainActor (MCPConnection) -> Void
    private let writeQueue = DispatchQueue(label: "com.gizmate.mcp.connection")
    private var reader: DispatchSourceRead?
    private var buffer = Data()
    /// Bytes of `buffer` already searched for a newline. A large frame arrives
    /// in socket-buffer-sized chunks; rescanning from the start each time made
    /// a multi-megabyte `gizmos_stage` quadratic.
    private var scanned = 0
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var tasksByRequest: [String: UUID] = [:]
    /// The peer closed its write side but is still reading: no more requests
    /// will come, and the ones in flight still owe a reply.
    private var inputClosed = false
    private var readerSuspended = false
    private var closed = false

    init(descriptor: Int32, session: MCPSession, onClose: @escaping @MainActor (MCPConnection) -> Void) {
        self.descriptor = descriptor
        self.session = session
        self.onClose = onClose
    }

    func open() {
        let descriptor = descriptor
        let writeQueue = writeQueue
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.readable() }
        }
        // Close only once the source is fully cancelled *and* every queued
        // write has drained; a descriptor closed under a pending write would
        // be reused by the next accept and the bytes would land on a stranger.
        source.setCancelHandler { writeQueue.async { Darwin.close(descriptor) } }
        source.resume()
        reader = source
    }

    /// Idempotent. Cancels in-flight work: the host checks cancellation and a
    /// cancelled preview is recorded as failed, so nothing is left half-done.
    func close() {
        guard !closed else { return }
        closed = true
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
        tasksByRequest.removeAll()
        // A suspended source must be resumed to be cancelled; its cancel
        // handler is what closes the descriptor.
        if readerSuspended { reader?.resume() }
        reader?.cancel()
        reader = nil
        onClose(self)
    }

    /// EOF on the read side means one of two things. A peer that is gone
    /// (a harness that quit) has nothing to reply to, and its in-flight work
    /// is cancelled. A peer that only shut its write side (`printf | gizmo
    /// mcp`, or the shim after stdin EOF) is waiting for its replies, so the
    /// connection stays up until the last one is written. A zero-byte send
    /// tells them apart: a fully closed Unix peer is EPIPE, a half-closed one
    /// still accepts.
    private func inputEnded() {
        if Self.peerGone(descriptor) { close(); return }
        inputClosed = true
        // Stop the source, not the descriptor: an EOF'd socket stays
        // readable forever and would spin the main queue.
        reader?.suspend()
        readerSuspended = true
        finishIfDrained()
    }

    private func finishIfDrained() {
        if inputClosed, tasks.isEmpty { close() }
    }

    private static func peerGone(_ descriptor: Int32) -> Bool {
        var nothing: UInt8 = 0
        return send(descriptor, &nothing, 0, 0) < 0 && errno == EPIPE
    }

    // MARK: Reading

    private func readable() {
        var chunk = [UInt8](repeating: 0, count: 64 * 1024)
        // The last requests and the EOF often arrive in the same pass
        // (`printf … | gizmo mcp` writes everything and closes at once), so
        // EOF is noted here and acted on only after those lines are dispatched.
        var inputEndedNow = false
        reading: while true {
            let count = read(descriptor, &chunk, chunk.count)
            if count > 0 {
                buffer.append(chunk, count: count)
                if buffer.count > MCPServer.maximumLineBytes { close(); return }
                continue
            }
            if count == 0 { inputEndedNow = true; break reading }
            switch errno {
            case EAGAIN, EWOULDBLOCK: break reading
            case EINTR: continue
            default: close(); return
            }
        }
        while let newline = buffer[scanned...].firstIndex(of: 10) {
            let line = buffer[..<newline]
            buffer.removeSubrange(...newline)
            scanned = 0
            dispatch(Data(line))
        }
        scanned = buffer.count
        if inputEndedNow { inputEnded() }
    }

    private func dispatch(_ line: Data) {
        guard let message = MCPSession.decodeLine(line) else {
            write(MCPSession.parseErrorResponse())
            return
        }
        if MCPSession.isCancellation(message) {
            if let key = MCPSession.requestKey(message["params"]?["requestId"]), let id = tasksByRequest[key] {
                tasks[id]?.cancel()
            }
            return
        }
        let taskID = UUID()
        let requestKey = MCPSession.requestKey(message["id"])
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            let reply = await self.session.handle(message)
            // A cancelled request gets no reply, by the spec and because the
            // harness has already moved on.
            if let reply, !Task.isCancelled { self.write(reply) }
            self.tasks.removeValue(forKey: taskID)
            if let requestKey, self.tasksByRequest[requestKey] == taskID {
                self.tasksByRequest.removeValue(forKey: requestKey)
            }
            self.finishIfDrained()
        }
        tasks[taskID] = task
        if let requestKey { tasksByRequest[requestKey] = taskID }
    }

    // MARK: Writing

    private func write(_ reply: GizmoValueV2) {
        guard !closed else { return }
        let data = MCPSession.encodeLine(reply)
        let descriptor = descriptor
        writeQueue.async { [weak self] in
            guard !Self.writeFully(data, to: descriptor) else { return }
            // The reply could not be delivered: the peer is gone, and so is
            // any reason to finish what it asked for.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.close() } }
        }
    }

    /// The descriptor is non-blocking (shared with the reader), so a full
    /// send buffer means wait for `POLLOUT`, not spin. A peer that never
    /// drains gets thirty seconds, then its reply is dropped; the reader
    /// will see the disconnect that follows.
    private static func writeFully(_ data: Data, to descriptor: Int32) -> Bool {
        data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.baseAddress else { return true }
            var offset = 0
            while offset < data.count {
                let written = Darwin.write(descriptor, base + offset, data.count - offset)
                if written > 0 { offset += written; continue }
                switch errno {
                case EAGAIN, EWOULDBLOCK:
                    var descriptors = pollfd(fd: descriptor, events: Int16(POLLOUT), revents: 0)
                    guard poll(&descriptors, 1, 30_000) > 0 else { return false }
                case EINTR:
                    continue
                default:
                    return false
                }
            }
            return true
        }
    }
}
