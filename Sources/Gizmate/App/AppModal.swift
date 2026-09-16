import AppKit

/// The one place a modal session starts.
///
/// Swift's main actor is the main dispatch queue, and the main queue does not
/// re-enter from a run loop nested inside one of its own blocks: `runModal`
/// called from a main-queue block or a main-actor task stops every other task,
/// the MCP socket and the ring until someone answers. A "No text selected"
/// alert from a ring run held all three for 5 min 49 s (tester1 round 7 N1),
/// as a consent card had before it (N9, 778349a).
///
/// A run-loop perform block is not a main-queue block, so a modal loop started
/// from one keeps serving the main queue: the caller awaits the answer and
/// everything else goes on. `AppModalTests` holds both halves of that.
/// `runModal(` appears in this file and nowhere else in `Sources/Gizmate`.
@MainActor
enum AppModal {
    static func run<Response>(_ session: @escaping @MainActor () -> Response) async -> Response {
        await withCheckedContinuation { continuation in
            CFRunLoopPerformBlock(CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue) {
                MainActor.assumeIsolated { continuation.resume(returning: session()) }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
    }
}

extension NSAlert {
    /// `runModal`, answered without stopping the main queue. `starting` runs
    /// just before the session begins, for what has to follow the alert's
    /// own ordering (a main-queue block queued there runs inside the session).
    @MainActor
    func run(starting: (@MainActor () -> Void)? = nil) async -> NSApplication.ModalResponse {
        await AppModal.run {
            starting?()
            return self.runModal()
        }
    }
}

extension NSSavePanel {
    /// `runModal` for a save or open panel, answered without stopping the main queue.
    @MainActor
    func run() async -> NSApplication.ModalResponse {
        await AppModal.run { self.runModal() }
    }
}
