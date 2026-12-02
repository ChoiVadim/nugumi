import AppKit
import XCTest
@testable import Gizmate

/// tester1 round 12 N4: a password manager marks its copies
/// org.nspasteboard.ConcealedType so clipboard tools skip them, and
/// Gizmate's residents recorded them anyway; and Gizmate's own clipboard
/// delivery of a generated password carried no such mark, so every
/// clipboard manager on the Mac recorded it.
@MainActor
final class ClipboardConcealmentTests: XCTestCase {
    private let concealed = NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType")

    private func board() -> NSPasteboard {
        let pasteboard = NSPasteboard(name: .init("gizmate-concealed-\(UUID().uuidString)"))
        addTeardownBlock { pasteboard.releaseGlobally() }
        return pasteboard
    }

    private func copy(_ text: String, concealed mark: Bool, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        if mark { pasteboard.setData(Data(), forType: concealed) }
    }

    private func waitUntil(_ condition: @escaping () -> Bool, seconds: TimeInterval = 2) async throws {
        let deadline = Date(timeIntervalSinceNow: seconds)
        while !condition() {
            guard Date() < deadline else { return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testTheWatcherReportsAPlainCopyAndNotAConcealedOne() async throws {
        let pasteboard = board()
        let watcher = ClipboardWatcher(pasteboard: pasteboard, interval: 0.02)
        var seen: [String?] = []
        watcher.onChange = { seen.append($0.text) }
        watcher.start()
        defer { watcher.stop() }

        copy("plain", concealed: false, to: pasteboard)
        try await waitUntil { seen.count == 1 }
        copy("hunter2", concealed: true, to: pasteboard)
        try await Task.sleep(nanoseconds: 150_000_000)
        copy("plain again", concealed: false, to: pasteboard)
        try await waitUntil { seen.count == 2 }

        XCTAssertEqual(seen, ["plain", "plain again"], "the concealed copy is no change at all")
        XCTAssertTrue(ClipboardWatcher.isConcealed({ copy("x", concealed: true, to: pasteboard); return pasteboard }()))
        XCTAssertFalse(ClipboardWatcher.isConcealed({ copy("x", concealed: false, to: pasteboard); return pasteboard }()), "the fixture discriminates")
    }




}
