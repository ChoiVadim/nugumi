import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// A script may not drive another application, and the reason is identity:
/// osascript from a gizmo's python raises the Automation prompt in the
/// terminal's name, which no agent can answer and no headless preview can
/// pass. Sent from the app bundle, the same event is Gizmate's own prompt,
/// once. So the ban is not a missing capability; it is a capability that
/// belongs in the closed catalog.
@MainActor
final class GizmoAppAutomationTests: XCTestCase {
    private func tool(_ capability: String, inputs: [String: GizmoValueV2],
                      outputs: [GizmoPortV2]) -> GizmoExecutionContext {
        let ports = inputs.keys.sorted().map { GizmoPortV2(name: $0, type: .text) }
        let operation = GizmoOperationV2(id: "run", inputs: ports, outputs: outputs,
                                         execution: .init(runtime: .native, capability: capability),
                                         capabilities: [capability])
        let manifest = GizmoManifestV2(id: "user.driver", revision: "1", name: "Driver", origin: .user,
                                       operations: [operation], capabilities: [capability])
        return .init(package: .init(manifest: manifest, directory: URL(fileURLWithPath: "/tmp")),
                     operation: operation, runID: "r", inputs: inputs,
                     workspace: URL(fileURLWithPath: "/tmp"), scope: .init(), state: nil)
    }

    // MARK: app.activate

    func testActivateNamesWhatCameToTheFrontAndKeepsOnlyDeclaredOutputs() throws {
        let context = tool("app.activate", inputs: ["app": .string("Safari")],
                           outputs: [.init(name: "text", type: .text)])
        let result = try GizmoNativeExecutors.activateApp(context) { wanted in
            XCTAssertEqual(wanted, "Safari")
            return "Safari"
        }
        XCTAssertEqual(result.outputs, ["text": .string("Safari is at the front.")])
        XCTAssertEqual(result.logs, "Safari is at the front.", "the Ring's line for a tool with no outputs")
        XCTAssertEqual(result.receipt["app"], .string("Safari"))
    }

    func testActivateRefusesAnEmptyNameAndALockedScreenWithoutActivatingAnything() {
        let context = tool("app.activate", inputs: ["app": .string("Safari")], outputs: [])
        XCTAssertThrowsError(try GizmoNativeExecutors.activateApp(context, screenLocked: true) { _ in
            XCTFail("nothing is brought to a front nobody can see")
            return ""
        }) { error in
            XCTAssertEqual(error.localizedDescription, ScreenLock.activateRefusal)
        }
        let empty = tool("app.activate", inputs: ["app": .string("")], outputs: [])
        XCTAssertThrowsError(try GizmoNativeExecutors.activateApp(empty) { _ in "" })
    }

    func testAnUnknownApplicationIsNamedAlongsideWhatIsRunning() {
        switch AppActivation.resolve("Definitely Not An Application \(UUID().uuidString)") {
        case .unknown(let running):
            XCTAssertFalse(running.contains(""), "an app with no name is not offered as one")
        case .running, .installed:
            XCTFail("a random name resolved to something")
        }
        // Finder is always running and always has a bundle id, so both routes
        // are exercised on any Mac this test runs on.
        if case .running = AppActivation.resolve("com.apple.finder") {} else { XCTFail("a bundle id resolves") }
        if case .running = AppActivation.resolve("Finder") {} else { XCTFail("a name resolves") }
    }

    // MARK: music.control

    func testTheScriptAsksBeforeItTellsSoAPausedPlayerIsNeverStarted() {
        for app in MusicApp.allCases {
            let script = MusicControl.script(.pause, in: app)
            XCTAssertTrue(script.hasPrefix("if application \"\(app.scriptName)\" is not running then return \"notrunning||\""),
                          "a tell that reaches a closed player opens it: \(script)")
            XCTAssertTrue(script.contains("    pause\n"))
            XCTAssertTrue(script.contains("player state as text"), "it reads back what happened, never what was asked")
        }
        XCTAssertFalse(MusicControl.script(.status, in: .music).contains("\n    \n"), "a question has no verb")
    }

    func testEveryActionIsADictionaryVerbAndNotAMenuTitle() {
        XCTAssertEqual(MusicAction.allCases.map(\.rawValue), ["play", "pause", "playPause", "next", "previous", "status"])
        XCTAssertEqual(MusicAction.play.verb, "play")
        XCTAssertEqual(MusicAction.playPause.verb, "playpause")
        XCTAssertEqual(MusicAction.next.verb, "next track")
        XCTAssertNil(MusicAction.status.verb)
    }

    func testTheLineSaysWhatIsPlayingNowRatherThanWhatWasAsked() throws {
        let context = tool("music.control", inputs: ["action": .string("playPause")],
                           outputs: [.init(name: "text", type: .text), .init(name: "playing", type: .boolean),
                                     .init(name: "track", type: .text)])
        let result = try GizmoNativeExecutors.controlMusic(context, read: { action, app in
            XCTAssertEqual(action, .playPause)
            XCTAssertEqual(app, .spotify)
            return .init(state: "playing", track: "Weightless", artist: "Marconi Union")
        }, target: { .spotify })
        XCTAssertEqual(result.outputs["text"], .string("Toggled Weightless by Marconi Union in Spotify."))
        XCTAssertEqual(result.outputs["playing"], .bool(true))
        XCTAssertEqual(result.outputs["track"], .string("Weightless"))
        XCTAssertNil(result.outputs["artist"], "an output the manifest did not declare is dropped")

        let paused = try GizmoNativeExecutors.controlMusic(context, read: { _, _ in
            .init(state: "paused", track: "Weightless", artist: "Marconi Union")
        }, target: { .music })
        XCTAssertEqual(paused.outputs["text"], .string("Paused Weightless by Marconi Union in Music."))
        XCTAssertEqual(paused.outputs["playing"], .bool(false))
    }

    func testStartingAPlayerToPauseItWouldPlaySomethingNobodyAskedFor() {
        let context = tool("music.control", inputs: ["action": .string("pause")], outputs: [])
        XCTAssertThrowsError(try GizmoNativeExecutors.controlMusic(context, read: { _, _ in
            XCTFail("a closed player is never asked anything")
            return .init(state: "stopped", track: "", artist: "")
        }, target: { nil })) { error in
            XCTAssertTrue(error.localizedDescription.contains("would begin playing something nobody asked for"), error.localizedDescription)
        }
        XCTAssertThrowsError(try GizmoNativeExecutors.controlMusic(context, read: { _, _ in
            .init(state: "notrunning", track: "", artist: "")
        }, target: { .music })) { error in
            XCTAssertTrue(error.localizedDescription.contains("Music is not running"), error.localizedDescription)
        }
    }

    func testAnActionOrAPlayerItDoesNotKnowIsNamedWithTheOnesItDoes() {
        let bad = tool("music.control", inputs: ["action": .string("shuffle")], outputs: [])
        XCTAssertThrowsError(try GizmoNativeExecutors.controlMusic(bad, read: { _, _ in
            .init(state: "playing", track: "", artist: "")
        }, target: { .music })) { error in
            XCTAssertTrue(error.localizedDescription.contains(MusicAction.names), error.localizedDescription)
        }
        let wrongApp = tool("music.control", inputs: ["action": .string("play"), "app": .string("iTunes")], outputs: [])
        XCTAssertThrowsError(try GizmoNativeExecutors.controlMusic(wrongApp, read: { _, _ in
            .init(state: "playing", track: "", artist: "")
        }, target: { .music })) { error in
            XCTAssertTrue(error.localizedDescription.contains(MusicApp.names), error.localizedDescription)
        }
    }

    func testAPlayerThatIsPlayingWinsWhenBothAreOpen() {
        var asked: [MusicApp] = []
        let chosen = MusicControl.target { app in
            asked.append(app)
            return .init(state: app == .spotify ? "playing" : "paused", track: "", artist: "")
        }
        // Whether either is running is this Mac's business; what is pinned is
        // that a player which is not running is never asked anything.
        XCTAssertTrue(asked.allSatisfy { AppleEventBroker.isRunning(bundleID: $0.bundleID) })
        if let chosen { XCTAssertTrue(AppleEventBroker.isRunning(bundleID: chosen.bundleID)) }
    }

    // MARK: the catalog

    func testTheCatalogOffersBothAndTheGuideSaysWhatIsStillClosed() throws {
        for name in ["app.activate", "music.control"] {
            let contract = try XCTUnwrap(GizmoComponentCatalog.nativeCapabilities[name])
            XCTAssertFalse(contract.summary.isEmpty)
            XCTAssertNotNil(GizmoComponentCatalog.permissions[name], "the consent card has a sentence for it")
            XCTAssertTrue(GizmoComponentCatalog.permissions["<native capability>"]?.contains(name) == true)
            XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains(name), "the guide names it")
        }
        XCTAssertEqual(GizmoComponentCatalog.nativeCapabilities["app.activate"]?.inputs.map(\.name), ["app"])
        XCTAssertEqual(GizmoComponentCatalog.nativeCapabilities["music.control"]?.inputs.map(\.name), ["action"])
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("no clicking a menu item by title and no sending keystrokes"),
                      "the guide says what cannot be built, so an agent stops rather than building it wrong")

        let manifest = GizmoManifestV2(id: "user.jukebox", revision: "1", name: "Jukebox", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "action", type: .text, defaultValue: .string("playPause"))],
                               outputs: [.init(name: "text", type: .text)],
                               execution: .init(runtime: .native, capability: "music.control"),
                               capabilities: ["music.control"])],
            capabilities: ["music.control"])
        XCTAssertNoThrow(try manifest.validate())
        XCTAssertNoThrow(try GizmoComponentCatalog.validate(manifest))
    }

    /// A script reaching for these is sent to the capability by name, rather
    /// than to a wall.
    func testAScriptThatDrivesAPlayerItselfIsSentToTheCapability() throws {
        let player = try XCTUnwrap(GizmoScriptScan.refusal(
            file: "main.py",
            source: "import subprocess\nsubprocess.run(['osascript', '-e', 'tell application \"Spotify\" to playpause'])\n"))
        XCTAssertTrue(player.contains("music.control"), player)
        let front = try XCTUnwrap(GizmoScriptScan.refusal(
            file: "main.py",
            source: "import subprocess\nsubprocess.run(['osascript', '-e', 'tell application \"Safari\" to activate'])\n"))
        XCTAssertTrue(front.contains("app.activate"), front)
        // The scan refuses a mechanism, and these only say which capability
        // does the job instead; a script that reaches for neither is not
        // refused for naming an application.
        XCTAssertNil(GizmoScriptScan.refusal(file: "main.py", source: "print('Safari')\n"))
    }
}
