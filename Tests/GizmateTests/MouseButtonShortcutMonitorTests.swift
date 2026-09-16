import CoreGraphics
import Darwin
import XCTest
@testable import Gizmate

/// docs/qa/reports/2026-09-16-ring-diagnosis.md, "A side finding: taps pile
/// up": a fresh launch held three middle-click taps, one live and two
/// disabled leftovers, and every hotkey rebuild added one. `stop()` disabled
/// the tap and dropped its reference; the window server kept it.
@MainActor
final class MouseButtonShortcutMonitorTests: XCTestCase {
    /// Counted the way the report counted: what the window server holds for
    /// this process, disabled taps included.
    private func tapsHeldByThisProcess() -> Int {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success else { return -1 }
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        _ = CGGetEventTapList(count, &taps, &count)
        return taps.prefix(Int(count)).filter { $0.tappingProcess == getpid() }.count
    }

    /// One shape for every owner of a tap: start, start again, stop, start,
    /// stop, and the window server's count for this process moves 0, 1, 1,
    /// 0, 1, 0. Skips when the first start adds no tap, which is this test
    /// process without Accessibility.
    private func assertTapIsReleased(start: () -> Void, stop: () -> Void, file: StaticString = #filePath, line: UInt = #line) throws {
        let baseline = tapsHeldByThisProcess()
        start()
        try XCTSkipUnless(tapsHeldByThisProcess() == baseline + 1, "no tap was created; this test process has no Accessibility")
        start()
        XCTAssertEqual(tapsHeldByThisProcess(), baseline + 1, "starting twice never creates two", file: file, line: line)
        stop()
        XCTAssertEqual(tapsHeldByThisProcess(), baseline, "a disabled leftover is still a tap the window server holds", file: file, line: line)
        start()
        XCTAssertEqual(tapsHeldByThisProcess(), baseline + 1, "a stopped one starts again with one tap", file: file, line: line)
        stop()
        XCTAssertEqual(tapsHeldByThisProcess(), baseline, file: file, line: line)
    }

    func testStopReleasesTheTapAndStartingTwiceMakesOne() throws {
        let monitor = MouseButtonShortcutMonitor(buttonNumber: 2) {}
        try assertTapIsReleased(start: monitor.start, stop: monitor.stop)
        XCTAssertFalse(monitor.holdsEventTap)
    }

    /// The report named these as sharing the pattern; the trackpad monitor
    /// and the capture overlay share it too. Same fix, same proof.
    func testTheTrackpadMonitorReleasesItsTap() throws {
        let monitor = TrackpadTapShortcutMonitor { _ in }
        try assertTapIsReleased(start: monitor.start, stop: monitor.stop)
    }

    func testTheCommandCopyInterceptorReleasesItsTap() throws {
        let interceptor = CommandCopyInterceptor {}
        try assertTapIsReleased(start: interceptor.enable, stop: interceptor.disable)
    }

    func testTheReturnKeyInterceptorReleasesItsTap() throws {
        let interceptor = ReturnKeyInterceptor(sourcePID: getpid()) {}
        try assertTapIsReleased(start: interceptor.enable, stop: interceptor.disable)
    }
}
