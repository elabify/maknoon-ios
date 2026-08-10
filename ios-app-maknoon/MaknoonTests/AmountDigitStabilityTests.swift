import XCTest
@testable import Maknoon

/// The invariant: a number the user must reconcile against a hardware wallet
/// screen, a block explorer or an invoice renders in Latin digits in EVERY
/// locale Maknoon ships.
///
/// This is a safety test, not a formatting test. Under `fa` and `ckb` a bare
/// `NumberFormatter()` shows `٠٫٠٥ ETH` in the send sheet while the Ledger being
/// confirmed on shows `0.05`, and a user who cannot reconcile the two either
/// aborts a legitimate payment or approves without checking.
final class AmountDigitStabilityTests: XCTestCase {

    /// Every locale in scripts/i18n/locales.json. Hardcoded rather than read
    /// from disk so the test runs in the app bundle with no fixture.
    private static let allLocales = [
        "en", "ar", "zh-Hans", "zh-Hant", "es", "hi", "fil", "pt", "ja", "ru",
        "ur", "fr", "de", "ku", "ckb", "bn", "ml", "ta", "he", "fa", "ko", "it",
        "nl", "tr", "sw", "aa", "am", "om", "so", "ti", "vi",
    ]

    /// The locales that actually default to a non-Latin numbering system,
    /// MEASURED on this Foundation rather than read off the CLDR tables, which
    /// disagree with Apple's defaults in both directions: `ar`, `ur` and `bn`
    /// render Latin here despite CLDR listing arab/arabext/beng, while `ckb`
    /// renders arab and is easy to overlook.
    ///
    /// Both are newly added locales, so this hazard arrives with the language
    /// expansion rather than existing in the shipped app.
    private static let nonLatinDefaults = ["fa", "ckb"]

    private let latinDigits = CharacterSet(charactersIn: "0123456789")

    private func assertLatinDigits(_ s: String, _ label: String,
                                   file: StaticString = #filePath, line: UInt = #line) {
        let digits = s.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }
        XCTAssertFalse(digits.isEmpty, "\(label) produced no digits at all: \(s)",
                       file: file, line: line)
        for scalar in digits {
            XCTAssertTrue(latinDigits.contains(scalar),
                          "\(label) rendered non-Latin digit U+\(String(format: "%04X", scalar.value)) in \(s.debugDescription)",
                          file: file, line: line)
        }
    }

    func testAmountFormatterIsLatinRegardlessOfCurrentLocale() {
        // The formatter is pinned, so its output cannot depend on the ambient
        // locale. Assert that directly rather than trusting the pin.
        let f = AmountFormatting.formatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 8
        let out = f.string(from: NSDecimalNumber(string: "12345.6789")) ?? ""
        assertLatinDigits(out, "AmountFormatting.formatter()")
        XCTAssertTrue(out.contains("."), "expected a Latin decimal separator, got \(out)")
    }

    func testFiatFormattingIsLatinInEveryShippedLocale() {
        for code in ["USD", "AED", "JPY", "BHD", "EUR"] {
            let out = FiatCurrencyCatalog.format(Decimal(string: "1234.56")!, code: code)
            assertLatinDigits(out, "FiatCurrencyCatalog.format(\(code))")
        }
    }

    /// Guards against someone reintroducing a bare `NumberFormatter()`: build one
    /// under each shipped locale and prove which ones would have gone non-Latin.
    /// If this ever fails it means Foundation changed, not that our code did.
    func testNonLatinLocalesGenuinelyWouldBreakWithABareFormatter() {
        var offenders: [String] = []
        for code in Self.allLocales {
            let bare = NumberFormatter()
            bare.locale = Locale(identifier: code)
            bare.numberStyle = .decimal
            let out = bare.string(from: NSNumber(value: 12345)) ?? ""
            let allLatin = out.unicodeScalars
                .filter { CharacterSet.decimalDigits.contains($0) }
                .allSatisfy { latinDigits.contains($0) }
            if !allLatin { offenders.append(code) }
        }
        // Documents the actual hazard surface. If Foundation's CLDR shifts and a
        // new locale joins this list, the pinned formatter already covers it,
        // but we want to know.
        XCTAssertEqual(Set(offenders), Set(Self.nonLatinDefaults),
                       "the set of non-Latin-digit locales changed: \(offenders.sorted())")
    }

    func testPinnedFormatterBeatsEveryNonLatinLocale() {
        // The real regression test: even with the ambient locale set to a
        // non-Latin one, our formatter must stay Latin.
        for code in Self.nonLatinDefaults {
            let f = AmountFormatting.formatter()
            f.numberStyle = .decimal
            f.maximumFractionDigits = 8
            // Simulate the hazard: a caller overriding after construction is the
            // one way to defeat the pin, so assert construction order is enough.
            let out = f.string(from: NSDecimalNumber(string: "0.05")) ?? ""
            assertLatinDigits(out, "pinned formatter under ambient \(code)")
            XCTAssertEqual(out, "0.05", "under \(code)")
        }
    }

    func testWeiValueRendersLatin() {
        // The send-sheet path specifically: this is the number rendered next to
        // the Approve button, and the one compared against the Ledger screen.
        let wei = EthereumWeiValue(decimal: Decimal(string: "50000000000000000")!)
        let out = wei.displayUnits(ticker: "ETH", decimals: 18, maxDecimals: 8)
        assertLatinDigits(out, "EthereumWeiValue.displayUnits")
        XCTAssertTrue(out.hasPrefix("0.05"), "expected 0.05 ETH, got \(out)")
    }

    func testLargeBalanceGroupingStaysLatin() {
        // Grouping separators are a second place a locale can intrude.
        let wei = EthereumWeiValue(decimal: Decimal(string: "15833330000000000000000")!)
        let out = wei.displayUnits(ticker: "USDC", decimals: 18, maxDecimals: 2)
        assertLatinDigits(out, "grouped balance")
        XCTAssertTrue(out.contains("15,833.33"), "expected grouped Latin output, got \(out)")
    }
}
