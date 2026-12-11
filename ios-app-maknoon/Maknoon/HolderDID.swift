// Holder DID shape, and the only correct way to ask "is this the same holder?".
//
// A holder DID encodes a key fingerprint and nothing else:
//     did:elabify:<network>:holder:0x<rpo256Tagged(0x03, masterPublicKey)[0..20]>
// The <network> token is inert for holders. Holders are never written on chain
// (IdentityRegistry only has registerIssuer), so the token named a chain the
// identifier had no relationship with, and it stayed "sepolia" even on Base.
//
// It is now `key`, meaning not chain-bound. Credentials already issued carry
// the old token inside their ML-DSA-signed header, where it cannot be rewritten,
// so every comparison matches on the FINGERPRINT and ignores the token. That
// grandfathers existing credentials and makes any future token change a no-op.
//
// This is not a weakening: the fingerprint is the whole of the key binding, so
// comparing fingerprints is exactly as strong as comparing full DIDs, and
// strictly more correct.

import Foundation

enum HolderDID {
    /// Current, chain-independent prefix for newly derived holder DIDs.
    static let prefix = "did:elabify:key:holder:0x"

    /// Marker that separates the inert network token from the fingerprint.
    private static let marker = ":holder:0x"

    /// The 20-byte fingerprint a holder DID encodes, lowercased; nil when the
    /// string is not a holder DID (an issuer DID, for example).
    static func fingerprint(_ did: String?) -> String? {
        guard let did, let r = did.range(of: marker) else { return nil }
        let hex = String(did[r.upperBound...]).lowercased()
        guard hex.count == 40, hex.allSatisfy({ $0.isHexDigit }) else { return nil }
        return hex
    }

    /// Same holder? Compares key fingerprints, never the network token.
    /// Falls back to exact equality for non-holder DIDs so issuer DIDs, which
    /// DO carry a meaningful chain, keep comparing strictly.
    static func same(_ a: String?, _ b: String?) -> Bool {
        if let fa = fingerprint(a), let fb = fingerprint(b) { return fa == fb }
        guard let a, let b else { return false }
        return a == b
    }
}
