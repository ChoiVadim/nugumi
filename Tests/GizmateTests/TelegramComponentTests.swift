import XCTest
import TDLibFramework
import CoreImage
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
            if state == "authorizationStateWaitPhoneNumber" { break }
            try await Task.sleep(for: .milliseconds(200))
        }
        XCTAssertEqual(state, "authorizationStateWaitPhoneNumber")
        let key = try XCTUnwrap(TelegramKeychain.read(), "the database key is in the Keychain")

        // A new Keychain key for a folder that exists still reaches sign-in. (A signed-in folder answers a
        // wrong key with TDLib's 401, which configure() meets by starting over; this one is not signed in.)
        _ = try TelegramKeychain.create()
        XCTAssertNotEqual(TelegramKeychain.read(), key)
        _ = try await TDClient.shared.send(["@type": "close"])
        state = ""
        for _ in 0..<50 {
            try await Task.sleep(for: .milliseconds(200))
            state = (try? await TDClient.shared.send(["@type": "getAuthorizationState"]))?["@type"] as? String ?? ""
            if state == "authorizationStateWaitPhoneNumber" { break }
        }
        XCTAssertEqual(state, "authorizationStateWaitPhoneNumber")
        SecItemDelete(TelegramKeychain.query as CFDictionary)
    }
}

final class ImageQRTests: XCTestCase {
    /// image.qr draws a code a camera reads back as the same link.
    func testQRReadsBack() throws {
        let link = "tg://login?token=AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA"
        let url = try ImageComponent.qr(link)
        let data = try XCTUnwrap(Data(base64Encoded: String(url.dropFirst("data:image/png;base64,".count))))
        let image = try XCTUnwrap(CIImage(data: data)).transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let found = CIDetector(ofType: CIDetectorTypeQRCode, context: nil)?.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        XCTAssertEqual(found, [link])
    }
}
