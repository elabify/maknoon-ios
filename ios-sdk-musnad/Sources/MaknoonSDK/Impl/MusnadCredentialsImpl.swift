import Foundation

#if canImport(LocalAuthentication)
import LocalAuthentication
#endif

/// ``MusnadCredentials`` over the sealed store.
struct MusnadCredentialsImpl: MusnadCredentials {

    let config: MaknoonConfig
    let store: CredentialStoreHandle
    var session: URLSession = .shared

    func listCredentials() async throws -> [CredentialSummary] {
        let metas: [StoredCredentialMeta]
        do {
            metas = try await store.store.list()
        } catch {
            throw MaknoonError.configuration(
                "Credential storage could not be read: \(error.localizedDescription)"
            )
        }
        return metas.map(Self.summary)
    }

    func credentialDetail(_ id: CredentialID) async throws -> CredentialDetail {
        let meta = try await meta(for: id)
        return CredentialDetail(
            summary: Self.summary(meta),
            claimKeys: Set(meta.claimKeys),
            // Metadata only. Reaching for the chain here would make a list
            // screen do N network round trips before it could draw; a caller
            // that wants the online answer asks `refreshStatus`.
            status: CredentialStatus(
                issuerActive: nil,
                revoked: nil,
                rootCurrent: nil,
                checkedAtSec: Int64(Date().timeIntervalSince1970),
                online: false
            )
        )
    }

    func disclose<T: Sendable>(
        _ id: CredentialID,
        keys: Set<String>,
        _ body: @Sendable ([String: ClaimValue]) async throws -> T
    ) async throws -> T {
        guard !keys.isEmpty else {
            throw MaknoonError.invalidRequest("No claim keys requested")
        }
        try await requireBiometric(reason: "Disclose credential details")

        // The store opens the envelope and drops the plaintext when its closure
        // returns, so only the requested subset is copied out of it. Extracting
        // the whole claim map first and filtering afterwards would put every
        // value in this frame, including the ones the verifier did not ask for.
        let requested = try await store.store.withOpened(cid: id.value) { envelope in
            var out: [String: ClaimValue] = [:]
            for key in keys {
                guard let value = envelope.claims[key] else { continue }
                out[key] = ClaimValue(value)
            }
            return out
        }
        // A key the credential does not carry is a caller error worth telling
        // them about: silently returning a short map reads as "the claim is
        // empty", and a verifier would treat that as a satisfied request.
        let missing = keys.subtracting(requested.keys)
        guard missing.isEmpty else {
            throw MaknoonError.invalidRequest(
                "Credential does not carry \(missing.count) of the requested claims"
            )
        }
        return try await body(requested)
    }

    func refreshStatus(_ id: CredentialID) async throws -> CredentialStatus {
        let meta = try await meta(for: id)
        let chain = MusnadChainClientImpl(config: config, session: session)
        guard let cid = Hex.decode(meta.cid) else {
            throw MaknoonError.invalidRequest("Stored credential id is not valid hex")
        }
        return try await chain.credentialStatus(issuerDID: meta.issuerDID, cid: cid)
    }

    // MARK: - internals

    private func meta(for id: CredentialID) async throws -> StoredCredentialMeta {
        do {
            return try await store.store.meta(cid: id.value)
        } catch {
            throw MaknoonError.invalidRequest("No stored credential with that id")
        }
    }

    private static func summary(_ meta: StoredCredentialMeta) -> CredentialSummary {
        CredentialSummary(
            id: CredentialID(meta.cid),
            issuerDID: meta.issuerDID,
            schema: meta.schema,
            // The credential's OWN issuance time, not when this device stored
            // it. The two differ by however long the holder waited to pick up,
            // and a listing sorted or filtered on the wrong one dates a
            // credential by when it was collected.
            issuedAtSec: meta.issuedAtSec,
            expiresAtSec: meta.expiresAtSec,
            // No title: deriving one would mean reading a claim value, and a
            // listing must not decrypt. A host renders from the schema.
            title: nil
        )
    }

    /// Class-3 biometric (or device passcode) before any claim plaintext exists.
    ///
    /// Fail-closed. When no authentication is available at all the disclosure is
    /// refused rather than allowed through, because the alternative is that a
    /// device with biometrics disabled becomes the easiest way to read claims.
    private func requireBiometric(reason: String) async throws {
        #if canImport(LocalAuthentication)
        let context = LAContext()
        // `deviceOwnerAuthentication` and not `...WithBiometrics`: a holder who
        // has no enrolled face or finger, or whose biometry is locked out after
        // failed attempts, still has a passcode, and refusing them access to
        // their own credential is not a security gain.
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            throw MaknoonError.configuration(
                "No device authentication is available, so claims cannot be disclosed"
            )
        }
        do {
            let ok = try await context.evaluatePolicy(
                .deviceOwnerAuthentication, localizedReason: reason
            )
            guard ok else { throw MaknoonError.userCancelled("Authentication was not completed") }
        } catch let maknoon as MaknoonError {
            throw maknoon
        } catch {
            throw MaknoonError.userCancelled(error.localizedDescription)
        }
        #else
        throw MaknoonError.configuration(
            "This platform has no local authentication, so claims cannot be disclosed"
        )
        #endif
    }
}

extension ClaimValue {
    /// Map an engine JSON value onto the host-facing claim value.
    ///
    /// Integers arrive as their own case from the engine and are widened to
    /// `Double` here, which is the contract's shape. Anything above 2^53 loses
    /// precision at this boundary and that is a real limit of the declared type,
    /// recorded rather than hidden.
    init(_ value: JSONValue) {
        switch value {
        case .null: self = .null
        case .bool(let b): self = .bool(b)
        case .integer(let i): self = .number(Double(i))
        case .number(let d): self = .number(d)
        case .string(let s): self = .text(s)
        case .array(let items): self = .items(items.map(ClaimValue.init))
        case .object(let fields): self = .nested(fields.mapValues(ClaimValue.init))
        }
    }
}
