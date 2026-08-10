import XCTest
@testable import Maknoon

/// The rule the user asked for: every printable ASCII character, including
/// spaces and specials, in any position and any repetition, is acceptable.
/// Nothing else is, because NFKC and NFKD agree only on ASCII.
final class PassphraseCharsetTests: XCTestCase {

    func testEveryPrintableAsciiCharacterIsAccepted() {
        // Exhaustive over U+0020...U+007E rather than a sample, since "all ASCII
        // special characters" is the actual contract.
        for value in 0x20...0x7E {
            let ch = Character(UnicodeScalar(value)!)
            XCTAssertTrue(PassphraseCharset.isAllowed(ch),
                          "U+\(String(format: "%04X", value)) should be allowed")
        }
    }

    func testSpacesAnywhereAndRepeatedSpecialsAreAccepted() {
        let cases = [
            " leading space",
            "trailing space ",
            "   ",                       // spaces only
            "a b  c   d",                // repeated interior spaces
            "!!!!@@@@####",              // repeated specials
            "~`!@#$%^&*()_+-=[]{}|;':\",./<>?\\",
            "correct horse battery staple",
            String(repeating: "x", count: 512),
        ]
        for c in cases {
            XCTAssertTrue(PassphraseCharset.isAcceptable(c), "should accept \(c.debugDescription)")
            XCTAssertNil(PassphraseCharset.rejectionMessage(for: c))
        }
    }

    func testEmptyPassphraseIsAcceptable() {
        // "No passphrase" is valid BIP-39. Strength is a separate concern.
        XCTAssertTrue(PassphraseCharset.isAcceptable(""))
    }

    func testNonAsciiIsRejected() {
        let cases = [
            "café",            // precomposed U+00E9
            "cafe\u{0301}",    // decomposed: the exact NFKC/NFKD divergence
            "naïve",
            "пароль",
            "密码",
            "كلمة السر",
            "pass🔑word",      // emoji
            "pass\u{00A0}word", // NBSP, looks identical to a space
            "pass\u{200B}word", // zero-width space, completely invisible
        ]
        for c in cases {
            XCTAssertFalse(PassphraseCharset.isAcceptable(c), "should reject \(c.debugDescription)")
            XCTAssertNotNil(PassphraseCharset.rejectionMessage(for: c))
        }
    }

    func testControlCharactersAreRejected() {
        // ASCII but not printable: invisible in a password field and impossible
        // to retype from a paper backup.
        for value in [0x00, 0x09, 0x0A, 0x0D, 0x1F, 0x7F] {
            let s = "abc\(Character(UnicodeScalar(value)!))def"
            XCTAssertFalse(PassphraseCharset.isAcceptable(s),
                           "U+\(String(format: "%04X", value)) should be rejected")
        }
    }

    func testDecomposedGraphemeCannotSlipThroughOnItsAsciiBase() {
        // "e" + combining acute is ONE Character whose first scalar is ASCII.
        // Checking only the base scalar would wrongly accept it, and this is
        // exactly the input where NFKC and NFKD disagree.
        let decomposed: Character = "e\u{0301}"
        XCTAssertFalse(PassphraseCharset.isAllowed(decomposed))
    }

    func testOffendersAreDeduplicatedInFirstSeenOrder() {
        let bad = PassphraseCharset.offendingCharacters(in: "aéiöué")
        XCTAssertEqual(bad, ["é", "ö"])
    }

    func testInvisibleOffendersAreNamedByCodepoint() {
        // A message saying 'remove ""' helps nobody; NBSP and ZWSP must be
        // rendered as U+XXXX so the user can find them.
        let msg = PassphraseCharset.rejectionMessage(for: "pass\u{00A0}word") ?? ""
        XCTAssertTrue(msg.contains("U+00A0"), "expected the codepoint, got: \(msg)")

        let zwsp = PassphraseCharset.rejectionMessage(for: "pass\u{200B}word") ?? ""
        XCTAssertTrue(zwsp.contains("U+200B"), "expected the codepoint, got: \(zwsp)")
    }

    func testVisibleOffendersAreQuotedNotCodepointed() {
        let msg = PassphraseCharset.rejectionMessage(for: "café") ?? ""
        XCTAssertTrue(msg.contains("\"é\""), "expected the character, got: \(msg)")
    }

    func testRestoreWarnsButDoesNotClaimFailure() {
        // Restore must never block: a user who already set a non-ASCII
        // passphrase has to be able to reach their own funds.
        XCTAssertNil(PassphraseCharset.restoreWarning(for: "plain ascii"))
        XCTAssertNotNil(PassphraseCharset.restoreWarning(for: "café"))
    }
}
