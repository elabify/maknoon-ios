import Foundation

/// Which claims distinguish two credentials of the SAME schema from the same
/// issuer about the same subject.
///
/// `HolderStore.addCredential` supersedes an older credential with the same
/// (issuer, subject, schema), so a reissued passport replaces the stale copy
/// instead of piling up beside it. That is right for a credential describing
/// one fixed thing: you have one passport, and a refreshed one is the same
/// passport.
///
/// It is wrong for a credential describing one of MANY things. Two
/// `walletControlEth/v1` credentials for two different wallets share issuer,
/// subject and schema and differ only in a claim, so binding a second wallet
/// silently destroyed the attestation for the first. Same for an officer of two
/// corporations.
///
/// So a schema may declare the claims that identify WHICH instance it is.
/// Supersede then requires those to match too. A schema with no entry keeps the
/// old behaviour, which is the safe default for identity documents.
enum CredentialInstanceKey {
    /// Claims that identify the instance, for schemas that can have several.
    /// Empty means "one per issuer+subject", the superseding case.
    static func claims(forSchema schema: String) -> [String] {
        switch schema {
        // A wallet attestation is about one address on one chain.
        case "elabify://schema/global/walletControlEth/v1":
            return ["chain", "walletAddress"]
        // The Bitcoin attestation covers a SET of addresses, so the set itself
        // is the discriminator: re-attesting the same set supersedes, attesting
        // a different set is a new credential.
        case "elabify://schema/global/walletControlBtc/v1":
            return ["chain", "addressList"]
        // Someone can be an officer of more than one corporation.
        case "elabify://schema/global/corporateOfficer/v1":
            return ["corporationDid"]
        // A wallet holds more than one passport: your own, a child's, a
        // renewed one alongside the expired original. All of them match on
        // issuer, subject and schema, so without this a credential for one
        // passport silently destroyed the credential for another. The tuple is
        // the same one PassportPairing uses to pair a credential with the
        // scanned document.
        case passportSchemaURI:
            return ["passportNumber", "dateOfBirth", "expiryDate"]
        default:
            return []
        }
    }

    /// True when `a` and `b` describe the same instance and may supersede one
    /// another. Callers have already matched issuer, subject and schema.
    ///
    /// A claim missing from BOTH counts as matching; missing from only one does
    /// not. That keeps a malformed or partial credential from silently
    /// replacing a good one.
    static func sameInstance(_ a: Credential, _ b: Credential, schema: String) -> Bool {
        let keys = claims(forSchema: schema)
        if keys.isEmpty { return true }
        for key in keys {
            let lhs = a.claims[key]?.displayText
            let rhs = b.claims[key]?.displayText
            if lhs != rhs { return false }
        }
        return true
    }
}
