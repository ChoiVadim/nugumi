import AppKit
import XCTest
@testable import Gizmate

/// tester1 round 12 N2: the shipped Explain stripped every line's indentation
/// from its answer, code included, because every answer passes through the
/// translation cleaner, which drops leading whitespace and collapses runs of
/// spaces. Fenced code is the model's own whitespace and passes through; the
/// result view renders it as code.
final class TextNormalizerCodeBlockTests: XCTestCase {
    private let code = """
    def dedupe(xs):
        seen = set()
        return [x for x in xs if not (x in seen or seen.add(x))]
    """

    func testAFencedBlockKeepsItsWhitespaceAndTheProseAroundItIsCleaned() {
        let answer = "  This function removes duplicates — in order.\n\n```python\n\(code)\n```\n\n   Each  item is kept once.\n\n\n\nThat is all."
        let cleaned = TextNormalizer.cleanedTranslation(answer)
        XCTAssertEqual(cleaned, "This function removes duplicates, in order.\n```python\n\(code)\n```\nEach item is kept once.\n\nThat is all.")
        XCTAssertTrue(cleaned.contains("    seen = set()"), "the indentation is the code's meaning")
    }

    func testCodeInsideAFenceIsNeverRewritten() {
        let dashes = "```\nx = a — b  # two  spaces,  an em dash\n    y   =   1\n```"
        XCTAssertEqual(TextNormalizer.cleanedTranslation(dashes), dashes)
        let open = "Look:\n```\n    indented()\n"
        XCTAssertEqual(TextNormalizer.cleanedTranslation(open), "Look:\n```\n    indented()\n", "an unterminated fence runs to the end")
    }

    func testProseWithoutAFenceIsCleanedAsBefore() {
        XCTAssertEqual(TextNormalizer.cleanedTranslation("  a  b — c  \n\n\n\n   d ."), "a b, c\n\nd.")
    }

    @MainActor
    func testTheResultViewRendersAFencedBlockAsCodeWithItsIndentation() {
        let rendered = TranslationContentView.renderedMarkdownText("Before:\n```python\n\(code)\n```\nAfter *this*.", font: .systemFont(ofSize: 13), color: .white)
        let text = rendered.string
        XCTAssertFalse(text.contains("```"), "the fences are not text")
        XCTAssertTrue(text.contains("    seen = set()"), text)
        let range = (text as NSString).range(of: "    seen = set()")
        let font = rendered.attribute(.font, at: range.location, effectiveRange: nil) as? NSFont
        XCTAssertEqual(font?.fontName, NSFont.monospacedSystemFont(ofSize: 13 * 0.94, weight: .regular).fontName, "monospaced")
        let after = (text as NSString).range(of: "After this.")
        XCTAssertNotEqual(after.location, NSNotFound, "the prose after the block still renders its markdown")
    }

    func testTheExplainPromptAsksForCodeInAFence() {
        let prompt = TranslationMode.selection.systemPrompt(targetLanguage: TranslationLanguage.language(id: "en"), composition: nil)
        XCTAssertTrue(prompt.contains("quote it exactly as written, every line with its indentation, inside a fenced code block"), prompt)
    }
}
