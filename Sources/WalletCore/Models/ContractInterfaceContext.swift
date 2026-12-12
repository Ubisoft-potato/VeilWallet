import Foundation

/// ABI metadata is bound to the full selected network and target. It never
/// redirects a call to an implementation address or follows a proxy itself.
public struct ContractInterfaceContext: Sendable {
    public let chain: Chain
    public let contract: String
    public let interface: ContractInterface
    public init(chain: Chain, contract: String, interface: ContractInterface) throws {
        self.chain = chain; self.contract = try Self.address(contract, chain: chain); self.interface = interface
    }
    public func matches(chain: Chain, contract: String) -> Bool { self.chain == chain && (try? Self.address(contract, chain: chain)) == self.contract }
    public func function(_ signature: String, chain: Chain, contract: String) throws -> ABIFunction {
        guard matches(chain: chain, contract: contract), let function = interface.functions.first(where: { $0.id == signature }) else { throw WalletError.invalid(L("contract.abi_context_changed")) }; return function
    }
    public static func address(_ value: String, chain: Chain) throws -> String {
        if chain.family == .tron, TronAddress.validate(value) { return value }
        if chain.isEVM, Ethereum.validateAddress(value), value.lowercased() != "0x" + String(repeating: "0", count: 40) { return Ethereum.checksumAddress(value) }
        throw WalletError.invalid(L("contract.invalid_target"))
    }
}
public enum ContractPresetCatalog {
    public static func on(_ chain: Chain) -> [TokenPreset] {
        guard !chain.isTestnet, let pinned = Chain.defaults.first(where: { $0.id == chain.id }), !pinned.isTestnet, pinned.family == chain.family, pinned.symbol == chain.symbol, pinned.decimals == chain.decimals else { return [] }
        let rank = ["USDT": 0, "USDC": 1, "USDT0": 2, "DAI": 3]
        return TokenCatalog.all.filter { $0.chainID == chain.id }.sorted {
            let a = rank[$0.symbol] ?? 10, b = rank[$1.symbol] ?? 10
            return a == b ? $0.symbol < $1.symbol : a < b
        }
    }
}
