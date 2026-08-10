// Passphrase character-set policy.
//
// WHY THIS EXISTS
// ---------------
// BIP-39 specifies that the mnemonic and passphrase are normalized NFKD before
// PBKDF2. Maknoon normalizes NFKC on both platforms (see BIP39.swift and
// elabify-core Bip39.kt). The two forms are IDENTICAL for ASCII, so the English
// wordlist and an ASCII passphrase derive exactly the seed every other BIP-39
// wallet derives.
//
// They diverge for non-ASCII. A passphrase containing, say, "é" (which has both
// a precomposed U+00E9 and a decomposed U+0065 U+0301 representation) hashes to
// different bytes under NFKC than under NFKD, so the same 24 words plus the same
// typed passphrase would derive a DIFFERENT seed in Maknoon than in a
// spec-conformant wallet. The funds are not lost, but they are only reachable
// from Maknoon, and the user has no way to know that until they try to restore
// somewhere else and find an empty wallet.
//
// Rather than silently create that trap, refuse to create one.
//
// CREATE vs RESTORE
// -----------------
// This check BLOCKS at creation and only WARNS at restore. That asymmetry is the
// whole point: a user who already set a non-ASCII passphrase on an older build
// must still be able to get back into their own funds. Blocking them would be
// precisely the irreversible loss this policy exists to prevent.
//
// SCOPE OF "ASCII"
// ----------------
// Printable ASCII, U+0020 through U+007E: every letter, digit and special
// character, including the space, in any position and any repetition. Control
// characters (tab, newline, and the rest below U+0020) are rejected as well as
// non-ASCII: they are invisible in a password field, survive copy/paste
// unpredictably, and a user cannot reliably retype one from a paper backup.

import Foundation

enum PassphraseCharset {

    /// Inclusive bounds of printable ASCII.
    private static let lowerBound: Character = " "   // U+0020
    private static let upperBound: Character = "~"   // U+007E

    /// Characters that are not safe to carry into PBKDF2, in first-seen order
    /// and de-duplicated, so the message can name them.
    static func offendingCharacters(in passphrase: String) -> [Character] {
        var seen = Set<Character>()
        var out: [Character] = []
        for ch in passphrase where !isAllowed(ch) {
            if seen.insert(ch).inserted { out.append(ch) }
        }
        return out
    }

    static func isAllowed(_ ch: Character) -> Bool {
        // A Character is a grapheme cluster and may hold several scalars (e.g.
        // "e" + combining acute, or an emoji ZWJ sequence). Every scalar must be
        // printable ASCII, so a decomposed character cannot slip through by
        // having an ASCII base.
        ch.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value <= 0x7E }
    }

    /// An empty passphrase is valid BIP-39 ("no passphrase") and is not our
    /// concern here; strength is enforced separately.
    static func isAcceptable(_ passphrase: String) -> Bool {
        offendingCharacters(in: passphrase).isEmpty
    }

    /// Shown only when a passphrase actually contains something unsupported, so
    /// the overwhelming majority of users never see it.
    static func rejectionMessage(for passphrase: String) -> String? {
        let bad = offendingCharacters(in: passphrase)
        guard !bad.isEmpty else { return nil }
        return String(
            format: Loc.t(
                "Your password contains characters Maknoon cannot use safely: %@. "
                + "Please use only letters, numbers, spaces and punctuation from a "
                + "standard English keyboard. Other characters can be stored in more "
                + "than one way, which would make your backup impossible to restore "
                + "in another wallet."),
            describe(bad))
    }

    /// Same situation, but the user is RESTORING rather than creating, so this
    /// is advice and not a refusal.
    static func restoreWarning(for passphrase: String) -> String? {
        let bad = offendingCharacters(in: passphrase)
        guard !bad.isEmpty else { return nil }
        return Loc.t(
            "This password contains characters outside the standard English "
            + "keyboard. It will work in Maknoon, but the same words and password "
            + "may not restore the same wallet in other apps. Consider moving your "
            + "funds to a new identity with a simpler password.")
    }

    /// Render the offenders so they are visible in a message: a raw control
    /// character or zero-width space would otherwise print as nothing at all,
    /// leaving the user staring at an error naming an invisible problem.
    private static func describe(_ chars: [Character]) -> String {
        chars.map { ch -> String in
            let scalars = ch.unicodeScalars
            if scalars.count == 1, let s = scalars.first, s.value < 0x20 || s.value == 0x7F {
                return String(format: "U+%04X", s.value)
            }
            let isBlank = ch.isWhitespace || scalars.allSatisfy {
                $0.properties.isDefaultIgnorableCodePoint
            }
            if isBlank {
                return scalars.map { String(format: "U+%04X", $0.value) }
                    .joined(separator: "+")
            }
            return "\"\(ch)\""
        }
        .joined(separator: ", ")
    }
}
