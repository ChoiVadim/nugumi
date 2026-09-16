import XCTest
@testable import Gizmate

final class ModelReadyTransitionTests: XCTestCase {
    /// Regression: switching to a not-yet-installed local model (e.g. Gemma 4)
    /// used to snap back to gpt-oss:20b. Every `refresh()` cycles installed
    /// models `.ok → .checking → .ok`; recording the `.checking` blip made the
    /// trailing `.ok` look like a fresh install, re-firing the engine preset,
    /// which then healed the user's unusable pick back to the default. The blip
    /// must not be mistaken for a fresh install.
    func testCheckingBlipIsNotMistakenForFreshInstall() {
        var observed: [String: BootstrapStepStatus] = ["gpt-oss:20b": .ok]

        // refresh stamps .checking on every model
        XCTAssertFalse(ModelReadyTransition.anyBecameReady(
            previous: observed, current: ["gpt-oss:20b": .checking]))
        observed = ModelReadyTransition.merge(into: observed, current: ["gpt-oss:20b": .checking])
        XCTAssertEqual(observed["gpt-oss:20b"], .ok,
                       "the .checking blip must not erase the prior terminal memory")

        // refresh resolves the installed model back to .ok — not a new install
        XCTAssertFalse(ModelReadyTransition.anyBecameReady(
            previous: observed, current: ["gpt-oss:20b": .ok]),
            "re-confirming an already-installed model is not a fresh install")
    }

    /// A real install (not-installed → installed) must still re-apply the preset.
    func testGenuineInstallIsDetected() {
        let observed: [String: BootstrapStepStatus] = ["gemma4": .needsAction("not installed")]
        XCTAssertTrue(ModelReadyTransition.anyBecameReady(
            previous: observed, current: ["gemma4": .ok]),
            "needsAction → ok is a real install and should re-apply the preset")
    }

    /// First time an already-installed model is discovered counts as ready.
    func testFirstSightOfInstalledModelCountsAsReady() {
        XCTAssertTrue(ModelReadyTransition.anyBecameReady(
            previous: [:], current: ["gpt-oss:20b": .ok]))
    }

    /// `.working` (download progress) is preserved, so the translator-ready
    /// notification can still observe the `.working → .ok` transition.
    func testWorkingStateIsPreserved() {
        let observed = ModelReadyTransition.merge(
            into: [:], current: ["gemma4": .working("Downloading… 40%")])
        XCTAssertEqual(observed["gemma4"], .working("Downloading… 40%"))
    }

    /// tester1 round 3, request 11: an agent set fastModel to gemma4 and read
    /// gpt-oss:20b back seconds later, and every launch did the same. Each
    /// refresh sets the models' statuses one by one, and each step runs the
    /// preset; with gpt-oss:20b answered and gemma4 still `.checking`, "not
    /// usable now" gave the person's slot to the preset. A slot is healed only
    /// once its model has been checked and found wanting.
    func testAModelStillBeingCheckedIsNotBrokenSoAPresetLeavesItsSlot() {
        var state = BootstrapState()
        state.ollamaInstalled = .ok
        state.serverRunning = .ok
        state.ollamaSignedIn = .checking
        state.modelReady = ["gpt-oss:120b-cloud": .ok, "gpt-oss:20b": .ok, "gemma4": .checking]

        XCTAssertFalse(state.isReady(for: "gemma4", requiresAccount: false), "not usable yet, which is what the preset used to ask")
        XCTAssertFalse(state.isKnownBroken("gemma4", requiresAccount: false), "and not broken either: nobody has answered")
        XCTAssertFalse(state.isKnownBroken("llama3.2:3b", requiresAccount: false), "a discovered model is never checked, so never healed away")
        XCTAssertFalse(state.isKnownBroken("gpt-oss:120b-cloud", requiresAccount: true), "sign-in still being checked")

        state.modelReady["gemma4"] = .needsAction("Free and private. Several GB download, then works without internet.")
        XCTAssertTrue(state.isKnownBroken("gemma4", requiresAccount: false), "checked and not installed")
        state.modelReady["gemma4"] = .ok
        state.serverRunning = .needsAction("Ollama isn't running. Open it to start.")
        XCTAssertTrue(state.isKnownBroken("gemma4", requiresAccount: false), "no server, no local model")
        state.serverRunning = .ok
        state.ollamaSignedIn = .needsAction("Open Ollama and sign in (free).")
        XCTAssertTrue(state.isKnownBroken("gpt-oss:120b-cloud", requiresAccount: true))
        XCTAssertFalse(state.isKnownBroken("gemma4", requiresAccount: false))
    }
}
