import AppKit

/// One change of the pasteboard: its change count and the text it held at
/// the moment the change was seen, so a run fired for it gets that copy and
/// not whatever is on the pasteboard by the time it runs (tester1 round 5,
/// N2: a copy 0.3 s before the next one never reached the resident). The
/// text is nil when the pasteboard held no text, and for a copy that came
/// and went between two polls, whose count was seen and whose text was not.
/// The image is the copied picture as PNG bytes, nil when the pasteboard
/// held none; a copy carrying both (a browser's link text beside the
/// picture) reports both.
/// The file is the copied file, nil when the pasteboard holds none. A copy
/// made in Finder carries the file's URL beside its display name as text,
/// and the name alone is not the thing the person copied: a video recorded
/// as "Screen Recording.mov" pasted that word and dragged out as it.
struct ClipboardChange: Equatable, Sendable {
    let changeCount: Int
    let text: String?
    var image: Data? = nil
    var file: URL? = nil
}

/// What the watcher reads of a pasteboard: `NSPasteboard` itself, or a stub
/// in a test whose text lands after its count moves, as pbcopy's does.
protocol PasteboardReading: AnyObject {
    var changeCount: Int { get }
    var types: [NSPasteboard.PasteboardType]? { get }
    func string(forType dataType: NSPasteboard.PasteboardType) -> String?
    func data(forType dataType: NSPasteboard.PasteboardType) -> Data?
}

extension NSPasteboard: PasteboardReading {}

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

    /// The types a password manager puts beside a copy to say "do not keep
    /// this" (the nspasteboard.org convention: concealed for a secret,
    /// transient for a copy that will be gone soon). A copy so marked is no
    /// change to a resident, and the clipboard acquisition reads it as
    /// empty; Gizmate's own clipboard delivery of a sensitive output marks
    /// its copy the same way (tester1 round 12 N4).
    nonisolated static let concealedTypes: [NSPasteboard.PasteboardType] = [
        .init("org.nspasteboard.ConcealedType"), .init("org.nspasteboard.TransientType"),
    ]

    nonisolated static func isConcealed(_ pasteboard: any PasteboardReading) -> Bool {
        let types = pasteboard.types ?? []
        return concealedTypes.contains { types.contains($0) }
    }

    /// The copied text, or nil when the pasteboard holds none.
    nonisolated static func text(of pasteboard: any PasteboardReading) -> String? {
        guard let text = pasteboard.string(forType: .string), !text.isEmpty else { return nil }
        return text
    }

    /// The copied picture as PNG, or nil when the pasteboard holds none: its
    /// PNG as is when the copier put one there (most do), else its TIFF
    /// encoded, and nothing past `GizmoImageInputs.maximumBytes`.
    /// The TIFF-to-PNG encode runs on the main actor, one to three tenths of
    /// a second for a 5K screenshot; a copier that supplies PNG (Preview, the
    /// browsers, the screenshot tool) never reaches it.
    nonisolated static func png(_ pasteboard: any PasteboardReading) -> Data? {
        let ceiling = GizmoImageInputs.maximumBytes
        if let png = pasteboard.data(forType: .png), !png.isEmpty { return png.count <= ceiling ? png : nil }
        guard let tiff = pasteboard.data(forType: .tiff), !tiff.isEmpty, tiff.count <= ceiling,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]), png.count <= ceiling else { return nil }
        return png
    }

    /// The copied file, or nil when the pasteboard holds none. The first of
    /// several, since a change carries one file: two copied together are one
    /// copy, and a history row holds one thing.
    /// ponytail: the first file; an array the day a request needs all of them.
    nonisolated static func file(of pasteboard: any PasteboardReading) -> URL? {
        guard pasteboard.types?.contains(.fileURL) == true,
              let text = pasteboard.string(forType: .fileURL),
              let url = URL(string: text), url.isFileURL else { return nil }
        return url
    }

    var onChange: ((ClipboardChange) -> Void)?

    private let pasteboard: any PasteboardReading
    private let interval: TimeInterval
    private var timer: Timer?
    private var reread: Timer?
    private var lastChangeCount: Int
    private var ownWrites = 0

    /// A tenth of a second by default: two copies a third of a second apart
    /// are two copies, and the check itself is one integer read. Injectable
    /// for a private pasteboard in tests.
    init(pasteboard: any PasteboardReading = NSPasteboard.general, interval: TimeInterval = 0.1) {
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
        reread?.invalidate()
        reread = nil
    }

    /// Gizmate is about to write the pasteboard itself (a selection read's
    /// ⌘C and the restore after it). Nothing between this and `endOwnWrites`
    /// is a copy the person made. Nests.
    func beginOwnWrites() { ownWrites += 1 }

    func endOwnWrites() {
        ownWrites = max(0, ownWrites - 1)
        if ownWrites == 0 { lastChangeCount = pasteboard.changeCount }
    }

    /// Two copies inside one poll are two changes: the count passed twice.
    /// The earlier copy's text is gone from the pasteboard, so its change
    /// carries the count and no text rather than being dropped (tester1
    /// round 7, N4: a burst 50 ms apart lost one copy in five, and the gizmo
    /// saw the gap in changeCount). At most this many are reported for one
    /// jump; the trigger's queue holds no more anyway.
    static let missedChangeLimit = 32

    /// A copy's text lands after its count moves: the copier clears the
    /// pasteboard, which is the count, and writes its data next, and a poll
    /// between the two reads the new count and no text (tester1 round 15
    /// N2: the first pbcopy after a resident was placed reached it with its
    /// changeCount and no text, and the copy was lost). Apps write in
    /// steps, and the data can land anywhere up to half a second after the
    /// clear: one read 50 ms on covered a tenth of a second, and a writer
    /// that cleared, waited 0.15 s and set its string lost every copy
    /// (tester1 round 16 N5). A change read empty is read again after each
    /// of these delays in turn, half a second in all, until a read finds
    /// text or the count moves on, and reported once with what the last
    /// read found; polling waits for it, so changes stay in order.
    static let rereadDelays: [TimeInterval] = [0.05, 0.10, 0.15, 0.20]

    private func tick() {
        guard reread == nil else { return }
        let count = pasteboard.changeCount
        guard count != lastChangeCount else { return }
        let previous = lastChangeCount
        lastChangeCount = count
        guard ownWrites == 0 else { return }
        for missed in max(previous + 1, count - Self.missedChangeLimit)..<max(previous + 1, count) {
            onChange?(ClipboardChange(changeCount: missed, text: nil))
        }
        // A copy the person's password manager marked is not reported at
        // all: a resident that records copies must not record this one.
        guard !Self.isConcealed(pasteboard) else { return }
        let text = Self.text(of: pasteboard), image = Self.png(pasteboard), file = Self.file(of: pasteboard)
        if text != nil || image != nil || file != nil {
            onChange?(ClipboardChange(changeCount: count, text: text, image: image, file: file))
            return
        }
        scheduleReread(count, attempt: 0)
    }

    private func scheduleReread(_ count: Int, attempt: Int) {
        let timer = Timer(timeInterval: Self.rereadDelays[attempt], repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in self?.reread(count, attempt: attempt) }
        }
        RunLoop.main.add(timer, forMode: .common)
        reread = timer
    }

    /// A later read of a change whose first found neither text nor a
    /// picture. The count still there: the copy's text or picture once it
    /// has landed, or none after the last delay for a copy that has none of
    /// the three, or no report at all when the copier's concealed mark landed
    /// with its data. Moved on: this copy's data is gone, so it is reported
    /// with none, and the next tick reports the newer copy after it.
    private func reread(_ count: Int, attempt: Int) {
        reread = nil
        guard pasteboard.changeCount == count else {
            onChange?(ClipboardChange(changeCount: count, text: nil))
            return
        }
        guard !Self.isConcealed(pasteboard) else { return }
        let text = Self.text(of: pasteboard), image = Self.png(pasteboard), file = Self.file(of: pasteboard)
        if text != nil || image != nil || file != nil { onChange?(ClipboardChange(changeCount: count, text: text, image: image, file: file)); return }
        guard attempt + 1 < Self.rereadDelays.count else {
            onChange?(ClipboardChange(changeCount: count, text: nil))
            return
        }
        scheduleReread(count, attempt: attempt + 1)
    }
}
