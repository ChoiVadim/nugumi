import XCTest
import GizmateToolAgentCore
@testable import Gizmate

/// tester1 round 12, N1: on the Mac a selection went through the
/// translation-era prose cleaner, which joins lines and strips indentation,
/// while an agent's preview passed its inline text as written. A Markdown
/// table became a paragraph of pipes and a Python function one line, and
/// no preview could show it. A gizmo now gets the selection as selected on
/// both paths; the cleaner is the shipped prose actions', and it leaves code
/// and Markdown alone.
@MainActor
final class GizmoSelectionTextTests: XCTestCase {
    private let python = "def dedupe(xs):\n    seen = set()\n    return [x for x in xs if not (x in seen or seen.add(x))]"
    private let javascript = """
    const debounce = (fn, ms) => {
      let t;
      return (...args) => {
        clearTimeout(t);
        t = setTimeout(() => fn(...args), ms);
      };
    };
    """
    private let markdown = "# Release notes\n\n**Bold** text\n\n- one\n- two\n\n| Port | Type |\n| ---- | ---- |\n| text | text |\n\n```swift\nlet x = 1 < 2\n```"

    func testAGizmoGetsTheSelectionAsSelected() {
        XCTAssertEqual(TextNormalizer.selectedText(python), python)
        XCTAssertEqual(TextNormalizer.selectedText(markdown), markdown)
        XCTAssertEqual(TextNormalizer.selectedText("a\r\nb\rc\n"), "a\nb\nc\n", "only line endings change")
    }

    func testTheProseCleanerLeavesCodeAndMarkdownAsSelected() {
        XCTAssertEqual(TextNormalizer.cleanedSelection(python), python)
        XCTAssertEqual(TextNormalizer.cleanedSelection(javascript), javascript)
        XCTAssertEqual(TextNormalizer.cleanedSelection(markdown), markdown)
        XCTAssertEqual(TextNormalizer.cleanedSelection("\n  \n" + python + "\n\n"), python, "only blank edge lines go")
        XCTAssertEqual(TextNormalizer.cleanedSelection("Steps\n- open it\n  - then this\n- close it"), "Steps\n- open it\n  - then this\n- close it", "a nested list stays nested")
    }

    func testTheProseCleanerStillJoinsWrappedProse() {
        XCTAssertFalse(TextNormalizer.looksStructured("The quick brown fox jumps over the\nlazy dog. It was a de-\nlightful day."))
        XCTAssertEqual(TextNormalizer.cleanedSelection("The quick brown fox jumps over the\nlazy dog. It was a de-\nlightful day."),
                       "The quick brown fox jumps over the lazy dog. It was a delightful day.")
        XCTAssertFalse(TextNormalizer.looksStructured("    one indented line"), "one line is not structure")
    }

    /// tester1 round 12 N2, the input side: a four-line snippet with one
    /// indented line (a brace language's bodies are short and its closers
    /// are not indented) fell under the half-indented rule and reached the
    /// model as one line, so the fence the prompt asks for held flat code.
    func testAShortBraceSnippetStaysCodeOnItsWayToTheModel() {
        let snippet = "if (ready) {\n    send(payload);\n}\nlog(\"done\");"
        XCTAssertTrue(TextNormalizer.looksStructured(snippet))
        XCTAssertEqual(TextNormalizer.cleanedSelection(snippet), snippet)
        let python = "def f(x):\n    return x\nprint(f(1))\nprint(f(2))"
        XCTAssertEqual(TextNormalizer.cleanedSelection(python), python, "a colon opens a body too")
        XCTAssertFalse(TextNormalizer.looksStructured("Dear all,\n    the meeting moved to\nThursday. See you there."),
                       "a letter's indented first line follows no opener, and still joins")
    }

    func testACodeSelectionReachesAPythonPortWithItsLinesOnBothPaths() async throws {
        let directory = try GizmoDisk.ensure(FileManager.default.temporaryDirectory.appendingPathComponent("gizmo-selection-\(UUID().uuidString)"))
        defer { try? FileManager.default.removeItem(at: directory) }
        let platform = GizmoPlatform(root: directory)
        let manifest = GizmoManifestV2(id: "user.explain-code", revision: "1", name: "Explain code", origin: .user,
            operations: [.init(id: "run", inputs: [.init(name: "code", type: .text, acquisition: ["selection"])],
                               outputs: [.init(name: "result", type: .text)], execution: .init(runtime: .python, entry: "main.py"))])
        _ = try platform.packages.save(try platform.packages.stage(manifest, files: ["main.py": Data("print('x')".utf8)]).id)
        var received: [String] = []
        platform.pythonExecutor = { context in
            received.append(context.inputs["code"]?.stringValue ?? "")
            return .init(outputs: ["result": .string("ok")])
        }
        platform.authorize = { _, _ in true }

        // The Ring and a shortcut: the snapshot, then the gesture's inputs.
        let read = python.replacingOccurrences(of: "\n", with: "\r\n")
        XCTAssertNil(GizmateApp.gizmoSelection(" \n\t"), "nothing selected")
        let gesture = GizmateApp.gizmoGestureInputs(manifest, selectedText: try XCTUnwrap(GizmateApp.gizmoSelection(read)))
        _ = try await platform.run(gizmoID: manifest.id, inputs: gesture,
                                   scope: .init(capabilities: ["execution.trusted-local", "input.selection"], sessionID: "gesture:" + UUID().uuidString))

        // An agent's preview over MCP.
        let host = GizmoHostTools(platform: platform, library: GizmoLibraryService(
            packages: platform.packages, workspace: GizmoWorkspaceStore(root: directory)))
        _ = try await host.handle("gizmos.run", params: .object([
            "gizmoID": .string(manifest.id),
            "inputs": .object(["code": .object(["kind": .string("inline"), "value": .string(python)])]),
        ]), sessionID: "mcp")

        XCTAssertEqual(received, [python, python])
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("selection = the text selected in the front app, exactly as selected"))
    }
}
