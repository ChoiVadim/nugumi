import AppKit

/// Tells the docks where the pointer is.
///
/// One monitor shared by all three docks rather than one each: `.mouseMoved`
/// fires on every pixel of every pointer move, and three closures on that is
/// three times the work for the same answer.
///
/// Deliberately not a transparent catcher window along each edge — that would
/// swallow clicks meant for scrollbars and other apps' window frames. While a
/// dock is hidden there is no window on its edge at all.
@MainActor
final class DockHoverMonitor {
    static let shared = DockHoverMonitor()

    var onMove: ((NSPoint) -> Void)?

    private var monitors: [Any] = []
    private var lastFire: TimeInterval = 0
    private var pendingMove: Timer?
    private var positionPoll: Timer?
    private var lastPosition: NSPoint?
    private var heard: TimeInterval = 0
    /// ~60Hz. Fine enough that a reveal feels immediate, coarse enough that a
    /// fast diagonal drag isn't hit-testing three rects a hundred times.
    private let minimumInterval: TimeInterval = 1.0 / 60.0

    init() {}

    func start() {
        guard monitors.isEmpty else { return }
        // Global sees other apps; local sees our own windows. Global monitors
        // do not fire while Gizmate is frontmost, so both are needed.
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved], handler: {
            [weak self] _ in
            self?.heardPointer()
            self?.fire()
        }) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved], handler: {
            [weak self] event in
            self?.heardPointer()
            self?.fire()
            return event
        }) {
            monitors.append(local)
        }
        heardPointer()
    }

    /// System-owned menu-bar/notch regions do not reliably deliver mouse events
    /// to either monitor, so the position is sampled too, without a catcher
    /// window. Only while it can matter: for two seconds after the monitors
    /// last heard the pointer (a flick to the top is heard on its way), and
    /// for as long as it rests in the top band. At rest anywhere else it used
    /// to wake the app 60 times a second for nothing.
    private func heardPointer() {
        heard = ProcessInfo.processInfo.systemUptime
        guard positionPoll == nil, !monitors.isEmpty else { return }
        let poll = Timer(timeInterval: minimumInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
        positionPoll = poll
        RunLoop.main.add(poll, forMode: .common)
    }

    private func sample() {
        let point = NSEvent.mouseLocation
        if point != lastPosition { fire() }
        let nearTop = NSScreen.screens.contains { point.y >= $0.frame.maxY - 60 && point.x >= $0.frame.minX && point.x <= $0.frame.maxX }
        if !nearTop, ProcessInfo.processInfo.systemUptime - heard > 2 {
            positionPoll?.invalidate()
            positionPoll = nil
        }
    }

    func stop() {
        pendingMove?.invalidate()
        pendingMove = nil
        positionPoll?.invalidate()
        positionPoll = nil
        lastPosition = nil
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
    }

    func fire() {
        let now = ProcessInfo.processInfo.systemUptime
        let remaining = minimumInterval - (now - lastFire)
        if remaining > 0 {
            // Coalesce a fast burst, but never drop its last position: the
            // cursor may stop inside the narrow reveal zone.
            guard pendingMove == nil else { return }
            let timer = Timer(timeInterval: remaining, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.pendingMove = nil
                    self?.fire()
                }
            }
            pendingMove = timer
            RunLoop.main.add(timer, forMode: .common)
            return
        }
        pendingMove?.invalidate()
        pendingMove = nil
        lastFire = now
        // Screen coordinates, not window coordinates — the docks reason about
        // `NSScreen.frame`.
        let point = NSEvent.mouseLocation
        lastPosition = point
        onMove?(point)
    }
}
