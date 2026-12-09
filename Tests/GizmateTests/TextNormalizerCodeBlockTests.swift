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

    func testProseWithoutAFenceIsCleanedButKeepsALinesLeadingWhitespace() {
        XCTAssertEqual(TextNormalizer.cleanedTranslation("  a  b — c  \n\n\n\n   d ."), "a b, c\n\n   d.",
                       "runs inside a line collapse, blank lines fold, the edges go; what a line starts with stays")
    }

    /// tester1 round 13, re-checking round 12 N2: in 2 of 5 runs the model
    /// echoed the code without a fence, and those answers came back flat.
    /// The cleaner no longer strips a line's leading whitespace, so code the
    /// model did not fence keeps its shape, and the view shows it as written.
    private let unfenced = "This loop prints Fizz, Buzz or the number:\nfor n in range(1, 16):\n    if n % 15 == 0:\n        print(\"FizzBuzz\")\n    elif n % 3 == 0:\n        print(\"Fizz\")\nThat is all."

    func testCodeTheModelDidNotFenceKeepsItsIndentation() {
        XCTAssertEqual(TextNormalizer.cleanedTranslation(unfenced), unfenced)
        XCTAssertEqual(TextNormalizer.cleanedTranslation(TextNormalizer.cleanedTranslation(unfenced)), unfenced, "the view cleans the same text again")
        XCTAssertEqual(TextNormalizer.cleanedTranslation("Chained:\nlet x = a\n    .map { $0 }\n    .first"), "Chained:\nlet x = a\n    .map { $0 }\n    .first",
                       "a line that starts with punctuation is not pulled up to the one before")
    }





    /// A comma at a line's end is the writer's, not a dash's leftover (eval cx-gmail-reply-draft).
    func testDashHealingKeepsTheWritersCommas() {
        XCTAssertEqual(TextNormalizer.cleanedTranslation("Hi Maria,\n\nThanks for this.\n\nBest,\nVadim"),
                       "Hi Maria,\n\nThanks for this.\n\nBest,\nVadim")
        XCTAssertEqual(TextNormalizer.cleanedTranslation("It works \u{2014} mostly."), "It works, mostly.")
        XCTAssertEqual(TextNormalizer.cleanedTranslation("Yes, \u{2014} really."), "Yes, really.")
        XCTAssertEqual(TextNormalizer.cleanedTranslation("Done \u{2014}\nnext"), "Done\nnext")
        XCTAssertEqual(TextNormalizer.cleanedTranslation("2020\u{2013}2021 and a \u{2013} b"), "2020\u{2013}2021 and a, b")
    }
}
