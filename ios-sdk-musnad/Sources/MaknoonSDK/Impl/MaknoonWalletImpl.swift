import Foundation

/// ``MaknoonWallet``.
///
/// `chains(kind:)` is wired, because the chain catalogue is data rather than
/// engine: it is the list a host needs in order to build a ``Network`` at all,
/// and it needs no keys, no RPC and no signing. Returning nothing from it would
/// make every other method uncallable for a reason that has nothing to do with
/// why they are deferred.
///
/// The account and send surface is deferred. It sits on five wallet engines
/// (BDK for Bitcoin, WalletCore for the account-based trio, an LNDHub client for
/// Lightning) plus the seed those engines derive from, all of which live in the
/// reference app. Extracting them is a larger piece of work than this package
/// and it moves the holder's spending keys, so it is its own increment with its
/// own device regression rather than a side effect of shipping a facade.
struct MaknoonWalletImpl: MaknoonWallet {

    let config: MaknoonConfig

    private static let deferral =
        "MaknoonWallet account and send operations are wired when the five wallet engines "
        + "(BDK, WalletCore, LNDHub) and the seed store are extracted from the reference app"

    private func unwired() -> MaknoonError { .configuration(Self.deferral) }

    func accounts(network: Network) async throws -> [WalletAccount] { throw unwired() }

    func assets(_ account: WalletAccount) async throws -> [Asset] { throw unwired() }

    func receiveAddress(_ account: WalletAccount) async throws -> ReceiveAddress { throw unwired() }

    func buildSend(_ request: SendRequest) async throws -> UnsignedTx { throw unwired() }

    func signAndBroadcast(_ tx: UnsignedTx, signer: Signer) async throws -> TxHash {
        throw unwired()
    }

    /// The concrete chains for an ecosystem.
    ///
    /// EVM's list is the app's catalogue as of this release; the others are their
    /// fixed sets. Testnets are included, which is the contract's shape: hiding
    /// them here would make a host unable to build a testnet ``Network`` at all,
    /// and whether to OFFER a testnet is a host's product decision rather than
    /// an SDK's.
    func chains(kind: NetworkKind) async throws -> [Chain] {
        switch kind {
        case .ethereum:
            return [
                Chain(id: "1", label: "Ethereum", isTestnet: false),
                Chain(id: "8453", label: "Base", isTestnet: false),
                Chain(id: "42161", label: "Arbitrum One", isTestnet: false),
                Chain(id: "10", label: "OP Mainnet", isTestnet: false),
                Chain(id: "11155111", label: "Sepolia", isTestnet: true),
                Chain(id: "84532", label: "Base Sepolia", isTestnet: true),
                Chain(id: "688689", label: "Pharos Atlantic Testnet", isTestnet: true),
                Chain(id: "133", label: "HashKey Testnet", isTestnet: true),
            ]
        case .bitcoin:
            return [
                Chain(id: "mainnet", label: "Bitcoin", isTestnet: false),
                Chain(id: "testnet3", label: "Testnet3", isTestnet: true),
                Chain(id: "signet", label: "Signet", isTestnet: true),
            ]
        case .solana:
            return [
                Chain(id: "mainnet", label: "Solana", isTestnet: false),
                Chain(id: "devnet", label: "Devnet", isTestnet: true),
            ]
        case .tron:
            return [
                Chain(id: "mainnet", label: "Tron", isTestnet: false),
                Chain(id: "nile", label: "Nile", isTestnet: true),
            ]
        case .lightning:
            // One entry, and it still carries a chain rather than being a
            // special case, so a caller's switch does not need a Lightning arm.
            return [Chain(id: "mainnet", label: "Lightning", isTestnet: false)]
        }
    }
}
