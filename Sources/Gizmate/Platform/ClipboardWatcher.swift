import AppKit

/// Says when the pasteboard changes.
///
/// macOS posts no notification for this; the only signal is `changeCount`,
/// so one timer reads it and one closure hears about it. One watcher for the
/// general pasteboard rather than one per resident: two residents polling is
/// twice the IPC for the same answer, and a resident polling from its own
/// script every two seconds missed copies made between polls and stopped
/// altogether when its edge collapsed (tester1 round 3, request 7). The
/// selection flow's own `changeCount` reads stay where they are: they compare
/// two snapshots around one gesture, which is not watching.
@MainActor
final class ClipboardWatcher {
    static let shared = ClipboardWatcher()

    var onChange: (() -> Void)?

    private let pasteboard: NSPasteboard
    private let interval: TimeInterval
    private var timer: Timer?
    private var lastChangeCount: Int

    /// Half a second by default: a copy is followed by a glance at the
    /// screen, a resident answering within that reads as immediate, and the
    /// check itself is one integer read. Injectable for a private pasteboard
    /// in tests.
    init(pasteboard: NSPasteboard = .general, interval: TimeInterval = 0.5) {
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

    private func tick() {
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        lastChangeCount = count
        onChange?()
    }
}
