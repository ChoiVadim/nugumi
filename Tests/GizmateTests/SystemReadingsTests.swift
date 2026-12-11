import XCTest
@testable import Gizmate

/// The readings productivity tools asked for: processes (an agent in a terminal), what the Mac is
/// (a support email), whether a call holds the microphone, a file's Spotlight attributes.
@MainActor
final class SystemReadingsTests: XCTestCase {
    func testProcessesIncludeThisOneWithItsCommand() async {
        let list = await SystemComponent.processes(all: false)
        let me = list.first { $0["pid"] as? Int == Int(getpid()) }
        XCTAssertNotNil(me, "the test runner itself should be listed")
        XCTAssertFalse((me?["command"] as? String ?? "").isEmpty)
        XCTAssertGreaterThan(me?["memory"] as? Int ?? 0, 0)
    }

    func testTheMacSaysWhatItIs() {
        XCTAssertNotNil(SystemComponent.platform("IOPlatformSerialNumber"))
        XCTAssertFalse((SystemComponent.platform("product-name") ?? "").isEmpty)
    }

    func testMicrophoneAndCameraAnswerWithoutAsking() {
        _ = CoreAudioDevice.all().filter(\.hasInput).map(\.runningSomewhere)
        _ = CameraUse.anyRunning()
    }
}
