import XCTest
@testable import Maknoon

/// Signed amounts must survive an RTL layout with the sign still attached to the
/// number. Five RTL locales ship.
///
/// The measured defect, from CoreText in an RTL paragraph:
///     logical "الرسوم: -0.05 ETH"  ->  visual "ETH 0.05: -الرسوم"
/// The minus detaches from the number and lands against the label, so an
/// outgoing amount can read as unsigned.
final class BidiIsolationTests: XCTestCase {

    func testIsolationWrapsAndUnwraps() {
        let wrapped = BidiIsolation.ltr("-0.05 ETH")
        XCTAssertEqual(wrapped, "\u{2066}-0.05 ETH\u{2069}")
        XCTAssertEqual(BidiIsolation.stripped(wrapped), "-0.05 ETH")
    }

    func testEmptyStringIsNotWrapped() {
        // Wrapping "" would put two invisible characters into an empty label.
        XCTAssertEqual(BidiIsolation.ltr(""), "")
    }

    func testStrippedRemovesEveryDirectionalControl() {
        let messy = "\u{2066}a\u{2067}b\u{2068}c\u{2069}"
        XCTAssertEqual(BidiIsolation.stripped(messy), "abc")
        XCTAssertFalse(BidiIsolation.containsIsolation(BidiIsolation.stripped(messy)))
    }

    func testDetectionCatchesIsolationCharacters() {
        XCTAssertTrue(BidiIsolation.containsIsolation(BidiIsolation.ltr("x")))
        XCTAssertFalse(BidiIsolation.containsIsolation("0xA228871E"))
    }

    /// The dangerous mistake this guards: isolation characters are REAL and must
    /// never reach the clipboard, a QR payload, a URI, or an address comparison.
    /// A pasted address carrying U+2066 will not match and may be silently
    /// corrupt.
    func testIsolationIsDisplayOnlyAndRoundTripsForCopy() {
        let address = "0xA228871E831F5AB6d220ce953c6A60D4F9a90d88"
        let shown = BidiIsolation.ltr(address)
        XCTAssertNotEqual(shown, address, "display form should carry the isolate")
        XCTAssertEqual(BidiIsolation.stripped(shown), address,
                       "copy path must recover the exact original")
        XCTAssertEqual(BidiIsolation.stripped(shown).count, address.count)
    }

    func testStrippingIsIdempotentAndSafeOnCleanInput() {
        let clean = "bc1qxy2kgdygjrsqtzq2n0yrf2493p83kkfjhx0wlh"
        XCTAssertEqual(BidiIsolation.stripped(clean), clean)
        XCTAssertEqual(BidiIsolation.stripped(BidiIsolation.stripped(clean)), clean)
    }

    /// Addresses measurably do NOT need isolation: they begin with strong-LTR
    /// characters that anchor the run. Recorded so nobody "fixes" a non-problem
    /// and pushes isolate characters into copy paths.
    func testAddressesAreNotIsolatedByDefault() {
        XCTAssertFalse(BidiIsolation.containsIsolation("0xA228…F372"))
        XCTAssertFalse(BidiIsolation.containsIsolation("bc1qxy…k4bd"))
    }
}
