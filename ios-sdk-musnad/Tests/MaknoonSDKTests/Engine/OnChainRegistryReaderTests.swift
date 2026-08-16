import Foundation
import Testing

@testable import MaknoonSDK

@Suite("On-chain registry reader")
struct OnChainRegistryReaderTests {

    private static let did = "did:elabify:sepolia:issuer:musnad"
    private static let revocationRegistry = "0x2dC725379FCEb2611a646ED0b163c1E8E28E3579"
    private static let root = "0x" + String(repeating: "7", count: 64)

    private func config(rpc: String = "https://rpc.test") -> RegistryConfig {
        RegistryConfig.sepolia(rpcURL: rpc)
    }

    private func word(_ value: UInt64) -> String { Hex.encode(ChainABI.word(value)) }

    /// Answers `eth_call` by matching the selector, which is how a test can tell
    /// the three reads apart: they all go to the same endpoint.
    private func rpcSession(
        isActive: Bool? = nil,
        isRevoked: Bool? = nil,
        pubkey: Data? = nil,
        receiptLogs: [(address: String, topics: [String])]? = nil
    ) -> URLSession {
        StubURLProtocol.session { request in
            let body = request.httpBody
                ?? request.httpBodyStream.flatMap { stream -> Data? in
                    stream.open()
                    var data = Data()
                    var buffer = [UInt8](repeating: 0, count: 4096)
                    while stream.hasBytesAvailable {
                        let read = stream.read(&buffer, maxLength: buffer.count)
                        if read <= 0 { break }
                        data.append(contentsOf: buffer[0..<read])
                    }
                    stream.close()
                    return data
                }
                ?? Data()
            let text = String(decoding: body, as: UTF8.self)

            if text.contains("eth_getTransactionReceipt") {
                guard let receiptLogs else { return .json(#"{"jsonrpc":"2.0","id":1,"result":null}"#) }
                let logs = receiptLogs.map { log in
                    let topics = log.topics.map { "\"\($0)\"" }.joined(separator: ",")
                    return #"{"address":"\#(log.address)","topics":[\#(topics)]}"#
                }.joined(separator: ",")
                return .json(#"{"jsonrpc":"2.0","id":1,"result":{"logs":[\#(logs)]}}"#)
            }

            func result(_ hex: String) -> StubURLProtocol.Response {
                .json(#"{"jsonrpc":"2.0","id":1,"result":"\#(hex)"}"#)
            }
            func missing() -> StubURLProtocol.Response {
                .json(#"{"jsonrpc":"2.0","id":1,"error":{"code":-32000,"message":"execution reverted"}}"#)
            }

            if text.contains("c8902a21") {
                guard let isActive else { return missing() }
                return result(word(isActive ? 1 : 0))
            }
            if text.contains("e6b77dd5") {
                guard let isRevoked else { return missing() }
                return result(word(isRevoked ? 1 : 0))
            }
            if text.contains("4b5300cc") {
                guard let pubkey else { return missing() }
                var encoded = ChainABI.word(0x40)
                encoded += ChainABI.word(0x80)
                encoded += ChainABI.word(UInt64(pubkey.count))
                let padding = (32 - pubkey.count % 32) % 32
                encoded += pubkey + Data(repeating: 0, count: padding)
                return result(Hex.encode(encoded))
            }
            return missing()
        }
    }

    // MARK: - reads

    @Test("an active issuer passes and its key comes back")
    func activeIssuer() async {
        let reader = OnChainRegistryReader(
            config: config(),
            session: rpcSession(isActive: true, pubkey: Data(repeating: 0xAB, count: 40))
        )
        let result = await reader.read(did: Self.did)
        #expect(result.issuerRegistered == .pass)
        #expect(result.reachedChain)
        #expect(result.issuerPublicKey?.count == 40)
    }

    /// A deactivated issuer is a definite FAIL, not unknown. ADR-0072's finding
    /// was that deactivation invalidates every credential that issuer issued, so
    /// this tier has to be able to say no.
    @Test("a deactivated issuer fails rather than reading as unknown")
    func deactivatedIssuer() async {
        let reader = OnChainRegistryReader(
            config: config(), session: rpcSession(isActive: false, pubkey: Data([0x01]))
        )
        let result = await reader.read(did: Self.did)
        guard case .fail = result.issuerRegistered else {
            Issue.record("expected fail, got \(result.issuerRegistered)")
            return
        }
    }

    /// The distinction the whole tier system exists for. An unreachable chain
    /// must be `unknown`, never `fail`: a holder on a train has not had their
    /// credential revoked.
    @Test("an unreachable chain is unknown, never fail")
    func unreachableIsUnknown() async {
        let session = StubURLProtocol.session { _ in
            StubURLProtocol.Response(transportError: URLError(.notConnectedToInternet))
        }
        let reader = OnChainRegistryReader(config: config(), session: session)
        let result = await reader.read(did: Self.did, cid: "0xabc")
        #expect(!result.reachedChain)
        guard case .unknown = result.issuerRegistered else {
            Issue.record("expected unknown, got \(result.issuerRegistered)")
            return
        }
        guard case .unknown = result.notRevoked else {
            Issue.record("expected unknown, got \(result.notRevoked)")
            return
        }
    }

    @Test("a bad RPC URL is unreachable rather than a crash")
    func badRPCURL() async {
        let reader = OnChainRegistryReader(config: config(rpc: "not a url"))
        let result = await reader.read(did: Self.did)
        #expect(!result.reachedChain)
    }

    @Test("revocation reads on the anchor chain")
    func revocation() async {
        let reader = OnChainRegistryReader(
            config: config(), session: rpcSession(isActive: true, isRevoked: false)
        )
        let result = await reader.read(
            did: Self.did, cid: "0x" + String(repeating: "1", count: 64),
            anchor: AnchorTarget(rpcURL: "https://anchor.test")
        )
        #expect(result.notRevoked == .pass)

        let revoked = OnChainRegistryReader(
            config: config(), session: rpcSession(isActive: true, isRevoked: true)
        )
        let revokedResult = await revoked.read(
            did: Self.did, cid: "0x" + String(repeating: "1", count: 64),
            anchor: AnchorTarget(rpcURL: "https://anchor.test")
        )
        guard case .fail = revokedResult.notRevoked else {
            Issue.record("expected fail")
            return
        }
    }

    /// The `bytes32` guard, end to end. A cid that will not decode must not
    /// become the zero word: the chain would answer "not revoked" about
    /// credential zero and the holder would be told their credential is fine.
    @Test("an unparseable credential id is unknown, not not-revoked")
    func malformedCID() async {
        let reader = OnChainRegistryReader(
            config: config(), session: rpcSession(isActive: true, isRevoked: false)
        )
        let result = await reader.read(
            did: Self.did, cid: "not-hex",
            anchor: AnchorTarget(rpcURL: "https://anchor.test")
        )
        #expect(result.notRevoked != .pass)
        guard case .unknown = result.notRevoked else {
            Issue.record("expected unknown, got \(result.notRevoked)")
            return
        }
    }

    /// ADR-0022's amendment. `rootCurrent` is provenance, not freshness, so it
    /// needs the anchor TRANSACTION. Pass only the root and the tier silently
    /// stops running while nothing reports a failure.
    @Test("rootCurrent does not run without a transaction hash")
    func rootNeedsTxHash() async {
        let reader = OnChainRegistryReader(
            config: config(), session: rpcSession(isActive: true, isRevoked: false)
        )
        let result = await reader.read(
            did: Self.did, cid: "0x" + String(repeating: "1", count: 64),
            anchor: AnchorTarget(
                rpcURL: "https://anchor.test",
                revocationRegistry: Self.revocationRegistry,
                batchRoot: Self.root,
                batchTxHash: nil
            )
        )
        guard case .unknown(let why) = result.rootCurrent else {
            Issue.record("expected unknown, got \(result.rootCurrent)")
            return
        }
        // And the reason names the missing INPUT rather than saying "no anchor",
        // which would read as a problem with the credential.
        #expect(why.lowercased().contains("transaction"))
    }

    @Test("rootCurrent passes when the anchor transaction published the root")
    func rootAnchored() async {
        let topic0 = Hex.encode(
            Keccak256.hash("RootUpdated(string,string,bytes32,uint256,uint256)")
        )
        let topic1 = Hex.encode(Keccak256.hash(Self.did))
        let reader = OnChainRegistryReader(
            config: config(),
            session: rpcSession(
                isActive: true,
                isRevoked: false,
                receiptLogs: [(Self.revocationRegistry, [topic0, topic1, Self.root])]
            )
        )
        let result = await reader.read(
            did: Self.did, cid: "0x" + String(repeating: "1", count: 64),
            anchor: AnchorTarget(
                rpcURL: "https://anchor.test",
                revocationRegistry: Self.revocationRegistry,
                batchRoot: Self.root,
                batchTxHash: "0xtx"
            )
        )
        #expect(result.rootCurrent == .pass)
    }

    // MARK: - the log matcher, directly

    /// Each of these is a way a log can nearly match. Any one of them passing
    /// would let an unrelated transaction stand in as proof of anchoring.
    @Test("the log matcher rejects every near miss")
    func rootWasAnchoredNearMisses() {
        let topic0 = Hex.encode(
            Keccak256.hash("RootUpdated(string,string,bytes32,uint256,uint256)")
        )
        let topic1 = Hex.encode(Keccak256.hash(Self.did))

        func matches(_ logs: [(address: String, topics: [String])], did: String = Self.did) -> Bool {
            OnChainRegistryReader.rootWasAnchored(
                receipt(logs), registry: Self.revocationRegistry, did: did, batchRoot: Self.root
            )
        }

        #expect(matches([(Self.revocationRegistry, [topic0, topic1, Self.root])]))
        #expect(!matches([]), "no logs")
        #expect(
            !matches([("0x0000000000000000000000000000000000000001", [topic0, topic1, Self.root])]),
            "right event from the wrong contract"
        )
        #expect(
            !matches([(Self.revocationRegistry, [topic1, topic1, Self.root])]),
            "wrong event signature"
        )
        #expect(
            !matches([(Self.revocationRegistry, [topic0, topic0, Self.root])]),
            "wrong issuer"
        )
        #expect(
            !matches([(Self.revocationRegistry, [topic0, topic1, "0x" + String(repeating: "8", count: 64)])]),
            "different root"
        )
        #expect(
            !matches([(Self.revocationRegistry, [topic0, topic1])]),
            "truncated topics"
        )
        #expect(
            !matches([(Self.revocationRegistry, [topic0, topic1, Self.root])], did: "did:other"),
            "a matching log proves nothing for a different issuer"
        )
    }

    /// Addresses and topics come back from nodes in inconsistent case, so a
    /// case-sensitive comparison would reject genuine proof from some providers
    /// and accept it from others.
    @Test("the log matcher is case-insensitive")
    func rootWasAnchoredCaseInsensitive() {
        let topic0 = Hex.encode(
            Keccak256.hash("RootUpdated(string,string,bytes32,uint256,uint256)")
        ).uppercased().replacingOccurrences(of: "0X", with: "0x")
        let topic1 = Hex.encode(Keccak256.hash(Self.did)).uppercased()
            .replacingOccurrences(of: "0X", with: "0x")
        #expect(
            OnChainRegistryReader.rootWasAnchored(
                receipt([(Self.revocationRegistry.uppercased(), [topic0, topic1, Self.root])]),
                registry: Self.revocationRegistry.lowercased(),
                did: Self.did,
                batchRoot: Self.root
            )
        )
    }

    /// A root written without leading zeros must still match. Padding is the
    /// difference between a topic and the value it holds.
    @Test("the log matcher normalises topic padding")
    func rootWasAnchoredPadding() {
        let topic0 = Hex.encode(
            Keccak256.hash("RootUpdated(string,string,bytes32,uint256,uint256)")
        )
        let topic1 = Hex.encode(Keccak256.hash(Self.did))
        let padded = "0x" + String(repeating: "0", count: 63) + "5"
        #expect(
            OnChainRegistryReader.rootWasAnchored(
                receipt([(Self.revocationRegistry, [topic0, topic1, padded])]),
                registry: Self.revocationRegistry, did: Self.did, batchRoot: "0x5"
            )
        )
    }

    private func receipt(_ logs: [(address: String, topics: [String])]) -> EvmRpcClient.TxReceipt {
        let entries = logs.map { log in
            let topics = log.topics.map { JSONValue.string($0) }
            return JSONValue.object(["address": .string(log.address), "topics": .array(topics)])
        }
        return EvmRpcClient.TxReceipt(["logs": .array(entries)])
    }

    /// The bundled addresses have to stay in step with
    /// `the smart contracts`. The retired ADR-0072
    /// originals are still deployed and still answer, so a stale address does not
    /// error: it reports a deactivated issuer as active.
    @Test("bundled Sepolia addresses are the hardened ADR-0072 registries")
    func bundledAddresses() {
        let config = RegistryConfig.sepolia(rpcURL: "https://rpc.test")
        #expect(config.identityRegistry == "0xA228871E831F5AB6d220ce953c6A60D4F9a90d88")
        #expect(config.revocationRegistry == "0x2dC725379FCEb2611a646ED0b163c1E8E28E3579")
        // And explicitly NOT the retired non-upgradeable originals, taken
        // verbatim from that deployment file's own note. They still answer, so
        // pointing at one is not an error a build or a run would surface.
        #expect(config.identityRegistry != "0x8ca4260A49F4B05c652F926Cc402D909CA0881dB")
        #expect(config.revocationRegistry != "0x56CCaCEf210fc24007a8C327C10540Ea0d5ac52A")
        #expect(config.cscaRegistry == nil, "CSCA is opt-in; an empty registry answers false")
    }
}
