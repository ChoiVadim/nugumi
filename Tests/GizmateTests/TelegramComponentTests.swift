import XCTest
import TDLibFramework
@testable import Gizmate

final class TelegramComponentTests: XCTestCase {
    /// TDLib is linked and answers JSON: the version gizmate.telegram runs.
    func testTDLibAnswers() throws {
        let raw = try XCTUnwrap(td_execute(#"{"@type":"getOption","name":"version"}"#))
        XCTAssertTrue(String(cString: raw).contains("\"1.8.71\""), String(cString: raw))
    }

    /// The client loop end to end: start, TDLib asks for its parameters, gets them, and waits for a
    /// phone number. GIZMATE_LIVE_TDLIB=1 GIZMATE_DATA_ROOT=/tmp/gizmate-tdlib swift test --filter TelegramComponentTests
    func testLiveClientReachesPhoneStep() async throws {
        let env = ProcessInfo.processInfo.environment
        try XCTSkipUnless(env["GIZMATE_LIVE_TDLIB"] == "1" && env["GIZMATE_DATA_ROOT"] != nil, "live TDLib, in an isolated data root")
        TDClient.shared.start(apiId: 1, apiHash: String(repeating: "0", count: 32))
        var state = ""
        for _ in 0..<50 {
            state = try await TDClient.shared.send(["@type": "getAuthorizationState"])["@type"] as? String ?? ""
            if state == "authorizationStateWaitPhoneNumber" { return }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTFail("stuck at \(state)")
    }
}
