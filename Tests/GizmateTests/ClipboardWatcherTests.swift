import AppKit
import XCTest
@testable import Gizmate

/// tester1 round 15, N2: the first real copy after a resident was placed
/// reached its run with a changeCount and no text, and was lost. The
/// copier's count moves when it clears the pasteboard, and its data lands
/// after; a poll between the two read the count and nothing. A change read
/// empty is read again, at 50, 150, 300 and 500 ms, until a read finds the
/// text, and reported once with it: one read at 50 ms covered a tenth of a
/// second, and a writer that set its string 0.15 s after the clear lost
/// every copy (round 16, N5).
@MainActor
final class ClipboardWatcherTests: XCTestCase {
    /// A pasteboard whose text lands only after so many reads of it, as
    /// pbcopy's does after its clear.
    private final class LatePasteboard: PasteboardReading {
        var changeCount = 0
        var types: [NSPasteboard.PasteboardType]? = nil
        private var text: String?
        private var image: Data?
        private var readsBeforeText = 0
        private(set) var reads = 0

        func copy(_ text: String?, image: Data? = nil, textAfterReads: Int) {
            changeCount += 1
            self.text = text
            self.image = image
            readsBeforeText = textAfterReads
            reads = 0
        }

        /// One read per poll: the text and the picture land together, as
        /// a copier that clears and then writes its items does.
        func string(forType dataType: NSPasteboard.PasteboardType) -> String? {
            reads += 1
            return reads > readsBeforeText ? text : nil
        }

        func data(forType dataType: NSPasteboard.PasteboardType) -> Data? {
            guard dataType == .png, reads > readsBeforeText else { return nil }
            return image
        }
    }

    /// A one-pixel PNG, what a copier that supplies .png puts there.
    private static let pixel: Data = {
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1, pixelsHigh: 1, bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return bitmap.representation(using: .png, properties: [:])!
    }()

    private func watching(_ pasteboard: LatePasteboard, interval: TimeInterval = 0.01) -> (ClipboardWatcher, () -> [ClipboardChange]) {
        let watcher = ClipboardWatcher(pasteboard: pasteboard, interval: interval)
        var changes: [ClipboardChange] = []
        watcher.onChange = { changes.append($0) }
        watcher.start()
        return (watcher, { changes })
    }

    func testACopyWhoseTextLandsAfterItsCountIsReportedOnceWithTheText() async throws {
        let pasteboard = LatePasteboard()
        let (watcher, changes) = watching(pasteboard)
        defer { watcher.stop() }
        pasteboard.copy("r15 live copy one", textAfterReads: 1)
        try await waitUntil { !changes().isEmpty }
        XCTAssertEqual(changes(), [.init(changeCount: 1, text: "r15 live copy one")])
        XCTAssertEqual(pasteboard.reads, 2, "read once when the count moved, once more after the delay")
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(changes().count, 1, "a change reported with its text is over")
    }

    /// 2026-09-17: a clipboard history showed nothing for a copied picture.
    /// A copy holding a picture and no text is reported once, with its PNG.
    func testACopyOfAPictureAloneIsReportedOnceWithItsPNG() async throws {
        let pasteboard = LatePasteboard()
        let (watcher, changes) = watching(pasteboard)
        defer { watcher.stop() }
        pasteboard.copy(nil, image: Self.pixel, textAfterReads: 0)
        try await waitUntil { !changes().isEmpty }
        XCTAssertEqual(changes(), [.init(changeCount: 1, text: nil, image: Self.pixel)])
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(changes().count, 1, "a change reported with its picture is over")
    }

    /// A picture that lands after its count moved, as text does, is found
    /// by the reread and reported once; a copy carrying both reports both.
    func testAPictureLandingOnTheSecondReadIsReportedOnceBesideItsText() async throws {
        let pasteboard = LatePasteboard()
        let (watcher, changes) = watching(pasteboard)
        defer { watcher.stop() }
        pasteboard.copy("https://example.com/cat.png", image: Self.pixel, textAfterReads: 1)
        try await waitUntil { !changes().isEmpty }
        XCTAssertEqual(changes(), [.init(changeCount: 1, text: "https://example.com/cat.png", image: Self.pixel)])
        XCTAssertEqual(pasteboard.reads, 2, "read once when the count moved, once more after the delay")
    }

    func testACopyReadWithTextAtOnceIsNotReadAgain() async throws {
        let pasteboard = LatePasteboard()
        let (watcher, changes) = watching(pasteboard)
        defer { watcher.stop() }
        pasteboard.copy("probe", textAfterReads: 0)
        try await waitUntil { !changes().isEmpty }
        XCTAssertEqual(changes(), [.init(changeCount: 1, text: "probe")])
        XCTAssertEqual(pasteboard.reads, 1)
    }

    /// An app that writes in steps: the text lands on the third read, 150 ms
    /// after the count moved, and the copy is reported once with it.
    func testACopyWhoseTextLandsOnTheThirdReadIsReportedOnceWithTheText() async throws {
        let pasteboard = LatePasteboard()
        let (watcher, changes) = watching(pasteboard)
        defer { watcher.stop() }
        pasteboard.copy("r16 slow copy", textAfterReads: 2)
        try await waitUntil { !changes().isEmpty }
        XCTAssertEqual(changes(), [.init(changeCount: 1, text: "r16 slow copy")])
        XCTAssertEqual(pasteboard.reads, 3, "read when the count moved, then after 50 ms and 100 ms more")
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(changes().count, 1, "a change reported with its text is over")
    }

    /// Half a second is the whole wait: text that lands on the last read is
    /// still the copy's, and text that lands after it is not waited for.
    func testTheReadsStopHalfASecondAfterTheCount() async throws {
        let pasteboard = LatePasteboard()
        let (watcher, changes) = watching(pasteboard)
        defer { watcher.stop() }
        XCTAssertEqual(ClipboardWatcher.rereadDelays.reduce(0, +), 0.5, accuracy: 0.0001)
        pasteboard.copy("last read", textAfterReads: ClipboardWatcher.rereadDelays.count)
        try await waitUntil { !changes().isEmpty }
        XCTAssertEqual(changes(), [.init(changeCount: 1, text: "last read")])
        XCTAssertEqual(pasteboard.reads, ClipboardWatcher.rereadDelays.count + 1)

        let started = Date()
        pasteboard.copy("too late", textAfterReads: ClipboardWatcher.rereadDelays.count + 1)
        try await waitUntil { changes().count == 2 }
        XCTAssertEqual(changes().last, .init(changeCount: 2, text: nil), "the count is reported, the text that never came is not")
        XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(started), 0.45, "every read was tried")
        XCTAssertEqual(pasteboard.reads, ClipboardWatcher.rereadDelays.count + 1)
    }

    /// An image copy has no text at any read: reported once, with none,
    /// after the last read.
    func testACopyWithNoTextIsReportedOnceWithNone() async throws {
        let pasteboard = LatePasteboard()
        let (watcher, changes) = watching(pasteboard)
        defer { watcher.stop() }
        pasteboard.copy(nil, textAfterReads: 0)
        try await waitUntil { !changes().isEmpty }
        XCTAssertEqual(changes(), [.init(changeCount: 1, text: nil)])
        XCTAssertEqual(pasteboard.reads, ClipboardWatcher.rereadDelays.count + 1)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(changes().count, 1)
    }

    /// A second copy inside the wait: the first is reported with no text,
    /// since its text is gone, and the second after it, with its own.
    func testACopyThatMovedOnDuringTheSecondReadKeepsItsPlaceInOrder() async throws {
        let pasteboard = LatePasteboard()
        let (watcher, changes) = watching(pasteboard)
        defer { watcher.stop() }
        pasteboard.copy("gone", textAfterReads: 99)
        try await Task.sleep(nanoseconds: 25_000_000)  // past the first poll, inside the delay
        pasteboard.copy("kept", textAfterReads: 0)
        try await waitUntil { changes().count == 2 }
        XCTAssertEqual(changes(), [.init(changeCount: 1, text: nil), .init(changeCount: 2, text: "kept")])
    }

    /// A password manager's concealed mark lands with its data, after the
    /// clear: no report at all, and the real copy after it is still seen.
    func testAConcealedMarkThatLandsWithTheTextIsNoChange() async throws {
        let pasteboard = LatePasteboard()
        let (watcher, changes) = watching(pasteboard)
        defer { watcher.stop() }
        pasteboard.copy("hunter2", textAfterReads: 1)
        pasteboard.types = [ClipboardWatcher.concealedTypes[0]]
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertEqual(changes(), [])
        pasteboard.types = nil
        pasteboard.copy("probe D", textAfterReads: 1)
        try await waitUntil { !changes().isEmpty }
        XCTAssertEqual(changes(), [.init(changeCount: 2, text: "probe D")])
    }

    private func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            guard Date() < deadline else { return XCTFail("timed out") }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}
