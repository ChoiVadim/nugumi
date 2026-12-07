import XCTest
@testable import Gizmate

/// `secrets.authorize`'s listener, with an HTTP request standing in for the browser
/// a service sends back with `?code=`.
final class LoopbackRedirectTests: XCTestCase {
    func testReturnsTheRedirectedURLAndIgnoresTheFavicon() async throws {
        let result = try await LoopbackRedirect.catchOne(timeout: 10) { redirect in
            XCTAssertTrue(redirect.hasPrefix("http://127.0.0.1:"))
            _ = try await URLSession.shared.data(from: URL(string: redirect + "favicon.ico")!)
            let (body, _) = try await URLSession.shared.data(from: URL(string: redirect + "?code=4%2Fabc&state=xyz")!)
            XCTAssertTrue(String(decoding: body, as: UTF8.self).contains("Signed in"))
        }
        XCTAssertEqual(result.url, result.redirect + "?code=4%2Fabc&state=xyz")
    }

    func testGivesUpWhenNobodyComesBack() async {
        do {
            _ = try await LoopbackRedirect.catchOne(timeout: 0.5) { _ in }
            XCTFail("expected a timeout")
        } catch {
            XCTAssertTrue("\(error)".contains("nobody came back"), "\(error)")
        }
    }
}
