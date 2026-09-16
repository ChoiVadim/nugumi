import Foundation

/// One run at a time for one app instance, in arrival order.
///
/// tester1 round 9, N1: an app's `onInterval` tick and its `onClipboardChange`
/// capture overlapped, both read one state revision, and whichever wrote
/// second was refused; four ticks and a copy vanished in nine minutes, and
/// nobody was told. Each trigger queued only with itself. Every trigger,
/// button and agent call reaches `GizmoPlatform.run`, so the queue lives
/// there, one lane per instance: a run waits until the previous run of the
/// same instance has finished, then reads the state that run wrote.
///
/// Main-actor isolation is the lock: nothing here suspends between reading
/// and writing `busy`, so the checks are atomic. A waiter handed the lane
/// keeps `busy` set; `leave` passes ownership rather than freeing it.
@MainActor
final class GizmoRunLane {
    private var busy = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var isIdle: Bool { !busy && waiters.isEmpty }

    /// Returns once the caller owns the lane; callers enter in the order they asked.
    func enter() async {
        if busy { await withCheckedContinuation { waiters.append($0) } }
        else { busy = true }
    }

    /// Hands the lane to the next waiter, or frees it.
    func leave() {
        if waiters.isEmpty { busy = false } else { waiters.removeFirst().resume() }
    }
}
