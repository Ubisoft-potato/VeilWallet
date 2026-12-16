import Foundation
import BigInt

/// One address, one response. Never persisted or used as authorization to sign.
public struct BitcoinCoins: Sendable {
    public enum State: Sendable { case available, pending, reserved, frozen, zero }
    public static let limit = 20
    public let outputs: [UnspentOutput]
    public let available: [UnspentOutput]
    public let availableValue: BigUInt
    public let fetchedAt: Date
    private let reserved: Set<String>
    private let frozen: Set<String>

    public init(outputs: [UnspentOutput], reserved: Set<String>, frozen: Set<String>, fetchedAt: Date = Date()) {
        self.outputs = outputs.sorted {
            if $0.value != $1.value { return $0.value > $1.value }
            return $0.id < $1.id
        }
        self.fetchedAt = fetchedAt
        self.reserved = reserved
        self.frozen = frozen
        available = self.outputs.filter { $0.confirmed && $0.value > 0 && !reserved.contains($0.id) && !frozen.contains($0.id) }
        availableValue = available.reduce(0) { $0 + $1.value }
    }

    public func state(of coin: UnspentOutput) -> State {
        if reserved.contains(coin.id) { return .reserved }
        if frozen.contains(coin.id) { return .frozen }
        if !coin.confirmed { return .pending }
        return coin.value == 0 ? .zero : .available
    }

    /// Only explicit automatic selection may add or skip inputs. Equality
    /// includes value and confirmation state, not just the outpoint.
    func candidates(_ selection: Set<UnspentOutput>?) throws -> [UnspentOutput] {
        guard let selection else { return available }
        guard (1...Self.limit).contains(selection.count) else { throw WalletError.invalid(L("btc.coins.limit")) }
        let matches = available.filter { selection.contains($0) }
        guard matches.count == selection.count else { throw WalletError.invalid(L("btc.coins.changed")) }
        return matches
    }

    /// Local preview only. Preparing the transfer always refetches and verifies.
    public func estimate(profile: AccountProfile, recipient: String, amount: String?, rate: String,
                         selected: Set<UnspentOutput>?) async throws -> BitcoinSelection {
        guard profile.family == .bitcoin, MultichainCrypto.validateAddress(recipient, profile: profile) else {
            throw WalletError.invalid(L("message.invalid_address"))
        }
        let value = try amount.map { try Ethereum.parseUnits($0, decimals: 8) }
        return try BitcoinSelection.select(candidates(selected), amount: value, rate: BitcoinFeeRate(custom: rate),
                                           size: BitcoinSize(profile: profile, recipient: recipient), exact: selected != nil)
    }
}

extension NativeTransferClient {
    public func bitcoinCoins(account: WalletAccount) async throws -> BitcoinCoins {
        guard chain.family == .bitcoin, chain.decimals == 8, let profile = account.profile,
              NativeTransferPlan.supports(account: account, chain: chain),
              MultichainCrypto.validateAddress(account.networkAddress, profile: profile) else {
            throw WalletError.invalid(L("message.invalid_address"))
        }
        try await verifyBitcoinNode()
        return try await loadBitcoinCoins(address: account.networkAddress)
    }

    func loadBitcoinCoins(address: String) async throws -> BitcoinCoins {
        let outputs = try await utxos(address: address, includePending: true)
        return BitcoinCoins(outputs: outputs, reserved: reservedInputs, frozen: frozenInputs)
    }
}
