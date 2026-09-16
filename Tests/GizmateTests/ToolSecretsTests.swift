import CryptoKit
import GizmateToolAgentCore
import XCTest

@testable import Gizmate

final class ToolSecretsTests: XCTestCase {
    func testValidNamesAreEnvironmentVariableShaped() {
        XCTAssertTrue(ToolSecrets.isValidName("OPENAI_API_KEY"))
        XCTAssertTrue(ToolSecrets.isValidName("A"))
        XCTAssertTrue(ToolSecrets.isValidName("KEY2"))
    }

    func testInvalidNamesAreRejected() {
        for name in [
            "",
            "openai_api_key",        // lowercase can't be exported predictably
            "OPENAI KEY",            // space
            "OPENAI-KEY",            // hyphen
            "2FA_TOKEN",             // leading digit is not a valid identifier
            "_PRIVATE",              // leading underscore
            "КЛЮЧ",                  // uppercase, but not ASCII
            String(repeating: "A", count: 65),
        ] {
            XCTAssertFalse(ToolSecrets.isValidName(name), "should reject \(name)")
        }
    }

    /// The name is spliced straight into a path. This is the check that stops a
    /// tool manifest — which a model writes — from reading anything on disk it
    /// likes by declaring it as a secret.
    func testNamesCannotEscapeTheSecretsDirectory() {
        for name in [
            "../../../../etc/passwd",
            "..",
            "SOME/PATH",
            ".ssh",
        ] {
            XCTAssertFalse(ToolSecrets.isValidName(name), "should reject \(name)")
            XCTAssertNil(ToolSecrets.value(for: name), "should not read \(name)")
            XCTAssertTrue(ToolSecrets.environment(for: [name]).isEmpty)
        }
    }

    /// A declared-but-unstored secret is absent rather than empty, so a script's
    /// `os.environ.get(...)` says something true about whether the user filled
    /// it in.
    func testUnstoredSecretsAreAbsentFromTheEnvironment() {
        let missing = "GIZMATE_TEST_DEFINITELY_NOT_STORED"
        XCTAssertNil(ToolSecrets.environment(for: [missing])[missing])
    }

    func testManifestDecodeDropsUnusableSecretNames() throws {
        let json = """
        {
          "id": "\(UUID().uuidString)",
          "name": "Leaky",
          "kind": "python",
          "secretNames": ["OPENAI_API_KEY", "../../../../etc/passwd", "lowercase"]
        }
        """
        let tool = try JSONDecoder().decode(GizmateTool.self, from: Data(json.utf8))
        XCTAssertEqual(tool.secretNames, ["OPENAI_API_KEY"])
    }
}

@MainActor
final class ToolSecretApprovalTests: XCTestCase {
    private func makeStore() throws -> ToolsStore {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "gizmate-secret-tests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return ToolsStore(directoryURL: directory, migrateLegacy: false)
    }

    /// The approval gate is "you approved *this* script"; handing that same
    /// script a key it did not have is a different thing to approve. If this
    /// fails, adding a secret to an already-approved tool takes effect silently.
    func testHashChangesWhenSecretsChangeAndScriptDoesNot() throws {
        let store = try makeStore()
        var tool = GizmateTool(name: "Fetch", kind: .python, brief: "Fetches.")
        store.save(tool, script: "print('hi')")
        let before = store.scriptHash(for: tool.id)
        XCTAssertNotNil(before)

        tool.secretNames = ["OPENAI_API_KEY"]
        store.save(tool, script: "print('hi')")
        let after = store.scriptHash(for: tool.id)

        XCTAssertNotNil(after)
        XCTAssertNotEqual(before, after)
        XCTAssertFalse(ToolApprovals.isApproved(tool.id, hash: after))
    }

    /// Order is not a permission change, so re-saving the same set in a different
    /// order must not re-prompt.
    func testHashIgnoresSecretOrder() throws {
        let store = try makeStore()
        var tool = GizmateTool(name: "Fetch", kind: .python, brief: "Fetches.")
        tool.secretNames = ["A_KEY", "B_KEY"]
        store.save(tool, script: "print('hi')")
        let first = store.scriptHash(for: tool.id)

        tool.secretNames = ["B_KEY", "A_KEY"]
        store.save(tool, script: "print('hi')")

        XCTAssertEqual(first, store.scriptHash(for: tool.id))
    }

    /// Every tool approved before secrets existed has none, and must keep its
    /// approval across the upgrade instead of re-prompting on next use.
    func testHashIsUnchangedForToolsWithoutSecrets() throws {
        let store = try makeStore()
        let tool = GizmateTool(name: "Fetch", kind: .python, brief: "Fetches.")
        store.save(tool, script: "print('hi')")

        let plain = SHA256.hash(data: Data("print('hi')".utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        XCTAssertEqual(store.scriptHash(for: tool.id), plain)
    }

    /// Notes are a grant like a key is: turning them on for an approved script
    /// widens what it can read, so it must re-ask. Turning them off again
    /// lands back on the plain hash, so the approval history stays coherent.
    func testHashChangesWhenNotesAreGrantedAndScriptDoesNot() throws {
        let store = try makeStore()
        var tool = GizmateTool(name: "Digest", kind: .python, brief: "Digests.")
        store.save(tool, script: "print('hi')")
        let plain = store.scriptHash(for: tool.id)

        tool.usesNotes = true
        store.save(tool, script: "print('hi')")
        let withNotes = store.scriptHash(for: tool.id)
        XCTAssertNotNil(withNotes)
        XCTAssertNotEqual(plain, withNotes)

        tool.usesNotes = false
        store.save(tool, script: "print('hi')")
        XCTAssertEqual(store.scriptHash(for: tool.id), plain)
    }

    /// Both grants fold in together, and the result depends on the set of
    /// grants rather than on which one was added last.
    func testHashFoldsSecretsAndNotesTogether() throws {
        let store = try makeStore()
        var tool = GizmateTool(name: "Digest", kind: .python, brief: "Digests.")
        tool.secretNames = ["A_KEY"]
        store.save(tool, script: "print('hi')")
        let secretsOnly = store.scriptHash(for: tool.id)

        tool.usesNotes = true
        store.save(tool, script: "print('hi')")
        let both = store.scriptHash(for: tool.id)
        XCTAssertNotEqual(secretsOnly, both)

        tool.secretNames = []
        store.save(tool, script: "print('hi')")
        let notesOnly = store.scriptHash(for: tool.id)
        XCTAssertNotEqual(notesOnly, both)
        XCTAssertNotEqual(notesOnly, secretsOnly)
    }

}
