import XCTest
@testable import Gizmate

/// tester1 round 5 N1: settings_apply set fastModel to gemma4 and read
/// gpt-oss:20b eight seconds later, intermittently. A model change starts a
/// refresh; the Settings window it opened started two more, each cancelling
/// the one before; a cancelled refresh recorded every model as failed; and
/// when the surviving refresh reported gpt-oss:20b ready, the Ollama preset
/// took gemma4's slot as broken. This drives the real bootstrap against a
/// stub server through overlapping refreshes, and applies the preset exactly
/// where `handleBootstrapStateChange` does, after every state change.
@MainActor
final class ModelSlotHealingTests: XCTestCase {
    override func setUp() {
        StubOllama.reset()
        URLProtocol.registerClass(StubOllama.self)
    }

    override func tearDown() {
        URLProtocol.unregisterClass(StubOllama.self)
    }

    func testAChosenModelHoldsThroughOverlappingRefreshes() async throws {
        let models = [LLMModel.option(id: "gpt-oss:20b"), LLMModel.option(id: "gemma4")]
        XCTAssertEqual(models.map(\.id), ["gpt-oss:20b", "gemma4"], "gpt-oss:20b answers first, as in the app's list")
        let bootstrap = OllamaBootstrap(baseURL: URL(string: "http://\(StubOllama.host)")!, models: models)

        var fast = "gemma4"  // what settings_apply just wrote
        var observed: [String: BootstrapStepStatus] = [:]
        var brokenSeen: [BootstrapStepStatus] = []
        bootstrap.onChange = { state in
            if state.isKnownBroken("gemma4", requiresAccount: false) { brokenSeen.append(state.modelReady(for: "gemma4")) }
            let becameReady = ModelReadyTransition.anyBecameReady(previous: observed, current: state.modelReady)
            observed = ModelReadyTransition.merge(into: observed, current: state.modelReady)
            guard becameReady else { return }
            if let taken = EngineModelPreset.ollama.takes(.fast, current: fast, untouched: false, force: false,
                                                          usable: { state.isReady(for: $0, requiresAccount: false) },
                                                          broken: { state.isKnownBroken($0, requiresAccount: false) }) {
                fast = taken
            }
        }

        // Launch: nothing observed yet, so every model reporting ready is "new".
        bootstrap.refresh()
        await bootstrap.settled()
        XCTAssertEqual(fast, "gemma4")

        // The refresh loop after the apply: the change's own refresh, then the
        // window's two, each landing while the one before waits on /api/tags.
        for _ in 0..<5 {
            StubOllama.slowNextTags()
            bootstrap.refresh()
            try await Task.sleep(nanoseconds: 50_000_000)
            bootstrap.refresh()
            bootstrap.refresh()
            await bootstrap.settled()
        }

        XCTAssertEqual(fast, "gemma4", "the chosen model holds")
        XCTAssertEqual(brokenSeen, [], "no cancelled refresh ever made gemma4 look broken")
        XCTAssertEqual(bootstrap.state.modelReady(for: "gemma4"), .ok)
        XCTAssertGreaterThan(StubOllama.cancelledTags, 0, "the loop really did cancel a refresh mid-request")
    }

    func testThePresetTakesOnlyAnUntouchedOrBrokenSlot() {
        let usable: (String) -> Bool = { _ in true }
        XCTAssertNil(EngineModelPreset.ollama.takes(.fast, current: "gemma4", untouched: false, force: false, usable: usable, broken: { _ in false }))
        XCTAssertEqual(EngineModelPreset.ollama.takes(.fast, current: "gemma4", untouched: false, force: false, usable: usable, broken: { _ in true }), "gpt-oss:20b")
        XCTAssertEqual(EngineModelPreset.ollama.takes(.fast, current: "gemma4", untouched: true, force: false, usable: usable, broken: { _ in false }), "gpt-oss:20b")
        XCTAssertNil(EngineModelPreset.ollama.takes(.fast, current: "gemma4", untouched: true, force: false, usable: { _ in false }, broken: { _ in true }), "never onto a preset that cannot serve")
    }
}

/// A local Ollama that knows two models, whose next /api/tags can be made slow
/// enough for a newer refresh to cancel it.
final class StubOllama: URLProtocol, @unchecked Sendable {
    static let host = "ollama-stub.gizmate.test"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var slowTags = false
    nonisolated(unsafe) private static var _cancelledTags = 0
    nonisolated(unsafe) private static var _installed = ["gpt-oss:20b", "gemma4"]
    private var stopped = false

    static func reset() { lock.withLock { slowTags = false; _cancelledTags = 0; _installed = ["gpt-oss:20b", "gemma4"] } }
    static func slowNextTags() { lock.withLock { slowTags = true } }
    static var cancelledTags: Int { lock.withLock { _cancelledTags } }
    static var installed: [String] { lock.withLock { _installed } }

    override class func canInit(with request: URLRequest) -> Bool { request.url?.host == host }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let path = request.url?.path ?? "/"
        let (status, body): (Int, Data) = switch path {
        case "/api/tags": (200, Data(#"{"models":[\#(Self.installed.map { #"{"name":"\#($0)"}"# }.joined(separator: ","))]}"#.utf8))
        case "/api/me": (200, Data("{}".utf8))
        case "/api/show": (404, Data())
        default: (200, Data("Ollama is running".utf8))
        }
        let delay: Double = path == "/api/tags" && Self.lock.withLock({ () -> Bool in
            defer { Self.slowTags = false }
            return Self.slowTags
        }) ? 0.4 : 0
        DispatchQueue.global().asyncAfter(deadline: .now() + delay) { [self] in
            guard Self.lock.withLock({ !stopped }) else { return }
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    override func stopLoading() {
        Self.lock.withLock {
            if !stopped, request.url?.path == "/api/tags" { Self._cancelledTags += 1 }
            stopped = true
        }
    }
}
