import XCTest
@testable import Gizmate

/// The page text the frontWindow record carries (tester1 round 18, request
/// 1), read off a stubbed accessibility tree: no browser is in front of a
/// test, and the walk is the part that decides what a page says.
final class BrowserPageTextTests: XCTestCase {
    private final class Node {
        let role: String?
        let value: String?
        let children: [Node]
        init(_ role: String?, value: String? = nil, _ children: [Node] = []) {
            self.role = role; self.value = value; self.children = children
        }
    }

    private let tree = BrowserPageReader.Tree<Node>(role: { $0.role }, value: { $0.value }, children: { $0.children })

    private func text(_ node: Node) -> Node { Node("AXStaticText", value: node.value ?? "") }
    private func staticText(_ value: String) -> Node { Node("AXStaticText", value: value) }

    func testStaticTextIsJoinedTopToBottomTrimmedWithEmptiesSkipped() {
        let page = Node("AXWebArea", [
            Node("AXGroup", [Node("AXHeading", [staticText("  Evening hours  ")]), staticText("\n")]),
            Node("AXLink", value: "not text", [staticText("Read more")]),
            Node("AXGroup", [Node("AXGroup", [staticText("Libraries stay open until nine.")])]),
        ])
        XCTAssertEqual(BrowserPageReader.text(of: page, in: tree, characters: 1_000),
                       .init(text: "Evening hours\nRead more\nLibraries stay open until nine.", note: nil))
    }

    func testTheWebAreasOwnValueWinsWhenTheBrowserExposesThePageAsOne() {
        let page = Node("AXWebArea", value: " The whole page as one value. ", [staticText("ignored")])
        XCTAssertEqual(BrowserPageReader.text(of: page, in: tree, characters: 1_000),
                       .init(text: "The whole page as one value.", note: nil))
        let blank = Node("AXWebArea", value: "   ", [staticText("walked instead")])
        XCTAssertEqual(BrowserPageReader.text(of: blank, in: tree, characters: 1_000).text, "walked instead")
    }

    func testTheTextIsCutAtTheCharacterLimitAndTheNoteSaysSo() {
        let page = Node("AXWebArea", [staticText("first paragraph"), staticText("second paragraph"), staticText("third paragraph")])
        let reading = BrowserPageReader.text(of: page, in: tree, characters: 20)
        XCTAssertEqual(reading.text, "first paragraph\nseco")
        XCTAssertEqual(reading.note, "text is the first 20 characters of the page; the rest was cut.")
        XCTAssertEqual(BrowserPageReader.cutNote(200_000), "text is the first 200,000 characters of the page; the rest was cut.")
        let whole = BrowserPageReader.text(of: page, in: tree, characters: 48)
        XCTAssertEqual(whole.text, "first paragraph\nsecond paragraph\nthird paragraph")
        XCTAssertNil(whole.note, "a page that fits exactly is whole, not cut")
        let one = Node("AXWebArea", value: String(repeating: "x", count: 30))
        XCTAssertEqual(BrowserPageReader.text(of: one, in: tree, characters: 20), .init(text: String(repeating: "x", count: 20), note: BrowserPageReader.cutNote(20)))
    }

    func testTheNodeBudgetCutsToo() {
        let page = Node("AXWebArea", (1...6).map { Node("AXGroup", [staticText("line \($0)")]) })
        let reading = BrowserPageReader.text(of: page, in: tree, characters: 1_000, nodes: 5)
        XCTAssertEqual(reading.text, "line 1\nline 2")
        XCTAssertEqual(reading.note, BrowserPageReader.cutNote(1_000))
        XCTAssertNil(BrowserPageReader.text(of: page, in: tree, characters: 1_000, nodes: 13).note, "every node visited")
    }

    func testAPageWithNoTextHasNoneAndSaysSo() {
        let page = Node("AXWebArea", [Node("AXGroup", [Node("AXImage")]), staticText("   ")])
        XCTAssertEqual(BrowserPageReader.text(of: page, in: tree, characters: 1_000),
                       .init(text: nil, note: "The page has no readable text."))
    }

    func testTheRecordLimitIsWhatTheGuidePromises() {
        XCTAssertEqual(BrowserPageReader.recordCharacterLimit, 200_000)
        XCTAssertEqual(BrowserPageReader.recordCharacterLimitText, "200,000")
        XCTAssertTrue(GizmoComponentCatalog.authoringGuide.contains("up to 200,000 characters"))
    }
}
