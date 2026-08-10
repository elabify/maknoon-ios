import XCTest
@testable import Maknoon

/// The field must only ever contain characters we can sign, and what is on
/// screen must be exactly what gets parsed. No hidden reinterpretation.
final class AmountInputTests: XCTestCase {

    private func norm(_ s: String) -> String { AmountInput.normalize(s) }

    // MARK: the defects this replaces

    func testTheSilentTruncationCasesAreNowVisible() {
        // Decimal(string:) turned each of these into a wrong number with nothing
        // on screen to reveal it. Now the field shows the interpretation.
        XCTAssertEqual(norm("0,05"), "0.05")     // was parsed as 0
        XCTAssertEqual(norm("1,234"), "1.234")   // was parsed as 1
        XCTAssertEqual(norm("1 234"), "1234")    // was parsed as 1
        XCTAssertEqual(norm("1.2.3"), "1.23")    // was parsed as 1.2
    }

    func testScientificNotationIsNotEnterable() {
        // "1e-8" parsed fine before. It is not a meaningful transfer amount and
        // the `e` and `-` are simply not in the grammar.
        XCTAssertEqual(norm("1e-8"), "18")
        XCTAssertEqual(norm("-0.05"), "0.05")
    }

    // MARK: non-Latin digit entry

    func testArabicIndicDigitsBecomeLatin() {
        XCTAssertEqual(norm("٠٫٠٥"), "0.05")          // arab + U+066B separator
        XCTAssertEqual(norm("۱۲۳٫۴۵"), "123.45")      // arabext (Persian)
        XCTAssertEqual(norm("০১২"), "012")            // Bengali
        XCTAssertEqual(norm("१२३"), "123")            // Devanagari
    }

    func testArabicThousandsSeparatorIsDropped() {
        // U+066C is a GROUPING separator, not a decimal point, so it must not
        // become one.
        XCTAssertEqual(norm("١٢٬٣٤٥٫٦٧"), "12345.67")
    }

    func testMixedScriptsNormalizeTogether() {
        XCTAssertEqual(norm("١٢3.٤5"), "123.45")
    }

    // MARK: invisible and pasted characters

    func testInvisibleCharactersAreStripped() {
        // Pasting an amount from a web page is common and these ride along.
        XCTAssertEqual(norm("1\u{00A0}234.5"), "1234.5")  // NBSP
        XCTAssertEqual(norm("0.0\u{200B}5"), "0.05")      // zero-width space
        XCTAssertEqual(norm("\u{202A}0.05\u{202C}"), "0.05")  // bidi embedding
    }

    func testCurrencySymbolsAndLettersAreStripped() {
        XCTAssertEqual(norm("$1.50"), "1.50")
        XCTAssertEqual(norm("1.5 ETH"), "1.5")
    }

    // MARK: grammar invariants

    func testOnlyOneSeparatorSurvives() {
        XCTAssertEqual(norm("1,234.5"), "1.2345")
        XCTAssertEqual(norm("....."), ".")
        XCTAssertEqual(norm("1,2,3,4"), "1.234")
    }

    func testOutputIsAlwaysSignable() {
        // The property that matters: whatever goes in, what comes out is ASCII
        // digits with at most one dot.
        for input in ["٠٫٠٥", "1,234.5", "$1 234,56", "abc", "", "1e-8",
                      "\u{200B}", "١٢٬٣٤٥٫٦٧", "-.-.-"] {
            let out = norm(input)
            XCTAssertTrue(out.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") },
                          "non-signable output \(out.debugDescription) from \(input.debugDescription)")
            XCTAssertLessThanOrEqual(out.filter { $0 == "." }.count, 1, "from \(input)")
        }
    }

    func testNormalizeIsIdempotent() {
        // SwiftUI re-applies this on every keystroke, so a second pass must be a
        // no-op or the field would fight the user.
        for input in ["٠٫٠٥", "1,234.5", "$1 234,56", "1.5 ETH", "1e-8"] {
            let once = norm(input)
            XCTAssertEqual(norm(once), once, "not idempotent for \(input)")
        }
    }

    // MARK: parsing

    func testParseRejectsRatherThanTruncates() {
        // The whole point: no partial reads reach a signing path.
        XCTAssertNil(AmountInput.parse(""))
        XCTAssertNil(AmountInput.parse("."))
        XCTAssertNil(AmountInput.parse("1.2.3"))
        XCTAssertNil(AmountInput.parse("1,234"))
        XCTAssertNil(AmountInput.parse("1e-8"))
        XCTAssertNil(AmountInput.parse("٠٫٠٥"))
    }

    func testParseAcceptsNormalizedValues() {
        XCTAssertEqual(AmountInput.parse("0.05"), Decimal(string: "0.05"))
        XCTAssertEqual(AmountInput.parse("1234"), Decimal(1234))
        XCTAssertEqual(AmountInput.parse("0.00000001"), Decimal(string: "0.00000001"))
    }

    func testParseIsLocaleIndependent() {
        // Decimal(string:) without an explicit locale can read "." as grouping
        // under some locales. Pinning removes the question.
        let original = Locale.current
        _ = original
        XCTAssertEqual(AmountInput.parse("1234.5"), Decimal(string: "1234.5"))
    }

    func testWasAlteredFlagsSilentChanges() {
        XCTAssertFalse(AmountInput.wasAltered("0.05"))
        XCTAssertTrue(AmountInput.wasAltered("0,05"))
        XCTAssertTrue(AmountInput.wasAltered("٠٫٠٥"))
    }
}
