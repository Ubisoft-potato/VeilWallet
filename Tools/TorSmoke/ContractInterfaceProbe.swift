import Foundation
import WalletCore

enum ContractInterfaceProbe {
    static func run(gate: NetworkGate, tronOnly: Bool = false) async throws {
        let transport = TorTransport(gate: gate)
        if !tronOnly {
            let evm = Chain.defaults.first { $0.id == 1 }!
            // The public Ethereum deposit contract has a known verified ABI and a
            // no-argument view. No personal wallet/address is used or printed.
            let deposit = "0x00000000219ab540356cBB839Cbe05303d7705Fa"
            let lookup = try await ContractInterfaceClient(transport: transport, isolation: UUID().uuidString).fetchResult(chain: evm, contract: deposit)
            let ethABI = lookup.interface
            guard let function = ethABI.functions.first(where: { $0.signature == "get_deposit_count()" }), function.readOnly else { throw WalletError.invalid("Missing verified deposit-count ABI") }
            let returned = try await RPCClient(transport: transport, chain: evm, isolation: UUID().uuidString).readContract(ContractInvocation(contract: deposit, signature: function.signature, arguments: []))
            guard try function.decodedOutput(returned, family: .evm).count == 1 else { throw WalletError.invalid("EVM ABI result mismatch") }
            TorSmoke.output("PASS: verified ABI lookup and typed EVM return decoding over Tor; provider=" + (lookup.source == .blockscout ? "Blockscout" : "Sourcify"))
        }
        let tron = NetworkCatalog.nativeChains.first { $0.family == .tron }!
        let preset = ContractPresetCatalog.on(tron).first { $0.symbol == "USDT" }!
        let tronABI = try await ContractInterfaceClient(transport: transport, isolation: UUID().uuidString).fetch(chain: tron, contract: preset.contract)
        guard let decimals = tronABI.functions.first(where: { $0.signature == "decimals()" }), decimals.readOnly else { throw WalletError.invalid("Missing TRON token ABI") }
        let result = try await TronContractClient(transport: transport, chain: tron, isolation: UUID().uuidString).read(TronInvocation(contract: preset.contract, signature: decimals.signature, arguments: []))
        guard try decimals.decodedOutput(result, family: .tron) == [String(preset.decimals)] else { throw WalletError.invalid("TRON ABI precision mismatch") }
        TorSmoke.output("PASS: TRON node ABI lookup and typed TRC20 return decoding over Tor")
        for signature in ["transfer(address,uint256)", "approve(address,uint256)", "transferFrom(address,address,uint256)", "decimals()"] {
            guard let item = tronABI.functions.first(where: { $0.signature == signature }), let standard = ContractInterface.token.functions.first(where: { $0.signature == signature }), item.outputs.map(\.type) == standard.outputs.map(\.type), item.mutability == standard.mutability else { throw WalletError.invalid("TRON token differs from built-in standard interface") }
        }
        TorSmoke.output("PASS: TRON USDT common write/precision interfaces match the built-in token ABI")
    }
}
