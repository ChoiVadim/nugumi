import AppKit

/// One change of the pasteboard: its change count and the text it held at
/// the moment the change was seen, so a run fired for it gets that copy and
/// not whatever is on the pasteboard by the time it runs (tester1 round 5,
/// N2: a copy 0.3 s before the next one never reached the resident).
struct ClipboardChange: Equatable, Sendable {
    let changeCount: Int
    let text: String?
}

/// Says when the pasteboard changes.
///
/// macOS posts no notification for this; the only signal is `changeCount`,
/// so one timer reads it and one closure hears about it. One watcher for the
/// general pasteboard rather than one per resident: two residents polling is
/// twice the IPC for the same answer, and a resident polling from its own
/// script every two seconds missed copies made between polls and stopped
/// altogether when its edge collapsed (tester1 round 3, request 7). The
/// selection flow's own `changeCount` reads stay where they are: they compare
/// two snapshots around one gesture, which is not watching — but that flow
/// writes the pasteboard twice (a synthetic ⌘C, then the snapshot put back),
/// and it brackets those writes with `beginOwnWrites`/`endOwnWrites` so they
/// are not reported as copies (tester1 round 5, N3).
@MainActor
final class ClipboardWatcher {
    static let shared = ClipboardWatcher()

    var onChange: ((ClipboardChange) -> Void)?

    private let pasteboard: NSPasteboard
    private let interval: TimeInterval
    private var timer: Timer?
    private var lastChangeCount: Int
    private var ownWrites = 0

    /// A tenth of a second by default: two copies a third of a second apart
    /// are two copies, and the check itself is one integer read. Injectable
    /// for a private pasteboard in tests.
    init(pasteboard: NSPasteboard = .general, interval: TimeInterval = 0.1) {
        self.pasteboard = pasteboard
        self.interval = interval
        lastChangeCount = pasteboard.changeCount
    }

    var isWatching: Bool { timer != nil }

    /// Idempotent. Only changes after this call are reported: whatever is on
    /// the pasteboard when watching starts was not copied for the watcher.
    func start() {
        guard timer == nil else { return }
        lastChangeCount = pasteboard.changeCount
        let timer = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        // `.common`, so a menu or a scroll does not pause the watch.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Gizmate is about to write the pasteboard itself (a selection read's
    /// ⌘C and the restore after it). Nothing between this and `endOwnWrites`
    /// is a copy the person made. Nests.
    func beginOwnWrites() { ownWrites += 1 }

    func endOwnWrites() {
        ownWrites = max(0, ownWrites - 1)
        if ownWrites == 0 { lastChangeCount = pasteboard.changeCount }
    }

    private func tick() {
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        guard ownWrites == 0 else { return }
        onChange?(ClipboardChange(changeCount: count, text: pasteboard.string(forType: .string)))
    }
}
