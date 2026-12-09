import AppKit
import XCTest
@testable import Gizmate

/// Two captures that overlap must leave every window as it was, whichever ends first.
@MainActor
final class CaptureHidingTests: XCTestCase {
    func testOverlappingCapturesRestoreTheWindowsAsTheyWere() {
        let shown = NSWindow(), secret = NSWindow()
        shown.sharingType = .readOnly
        secret.sharingType = .none
        let windows = [shown, secret]

        CaptureHiding.begin(windows: windows)
        CaptureHiding.begin(windows: windows)
        XCTAssertEqual(shown.sharingType, .none)
        CaptureHiding.end()
        XCTAssertEqual(shown.sharingType, .none, "still hidden while the second capture runs")
        CaptureHiding.end()
        XCTAssertEqual(shown.sharingType, .readOnly)
        XCTAssertEqual(secret.sharingType, .none, "a window that was private stays private")

        // An extra end is harmless.
        CaptureHiding.end()
        XCTAssertEqual(shown.sharingType, .readOnly)
    }
}
