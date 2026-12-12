import Foundation
import BigInt

/// Scoped to one quote/revalidation. Verify each network and each distinct
/// contract once, instead of doing three remote requests for every getter.
actor ContractReadSession {
    let endpoint: BridgeEndpoint
    nonisolated let chain: Chain
    private var verified = false
    private var contracts = Set<String>()
    init(_ endpoint: BridgeEndpoint) { self.endpoint = endpoint; chain = endpoint.chain }
    func verify(_ address: String) async throws {
        if !verified {
            switch endpoint { case .evm(let rpc): try await rpc.verifyChain(); case .tron(let tron): try await tron.verifyChain() }
            verified = true
        }
        let key = chain.family == .tron ? address : address.lowercased()
        if !contracts.contains(key) {
            switch endpoint { case .evm(let rpc): try await rpc.verifyContract(address); case .tron(let tron): try await tron.verifyCode(address) }
            contracts.insert(key)
        }
    }
    func readContract(_ call: ContractInvocation) async throws -> Data {
        guard case .evm(let rpc) = endpoint, chain.isEVM else { throw WalletError.invalid(L("message.invalid_contract_call_network_or_sender")) }
        try await verify(call.contract)
        return try await rpc.simulate(call, sender: nil)
    }
    func read(_ call: TronInvocation) async throws -> Data {
        guard case .tron(let tron) = endpoint else { throw WalletError.invalid(L("message.the_selected_network_is_not_tron")) }
        try await verify(call.contract)
        return try await tron.simulate(call, sender: call.contract).output
    }
    func read(_ address: String, _ signature: String, _ args: [String] = []) async throws -> Data {
        try await verify(address)
        switch endpoint {
        case .evm(let rpc): return try await rpc.simulate(ContractInvocation(contract: address, signature: signature, arguments: args), sender: nil)
        case .tron(let tron): return try await tron.simulate(TronInvocation(contract: address, signature: signature, arguments: args), sender: address).output
        }
    }
    func uint(_ address: String, _ signature: String, _ args: [String] = []) async throws -> BigUInt { try ContractABI.uint(await read(address, signature, args)) }
    func address(_ target: String, _ signature: String, _ args: [String] = []) async throws -> String {
        let evm = try ContractABI.address(await read(target, signature, args))
        return try chain.family == .tron ? TronAddress.base58(evm) : evm
    }
    func balance(_ owner: String, token: Token) async throws -> BigUInt { try await uint(token.contract, "balanceOf(address)", [BridgeEndpoint.evmAddress(owner, chain: chain)]) }
    func allowance(owner: String, token: Token, spender: String) async throws -> BigUInt { try await uint(token.contract, "allowance(address,address)", [BridgeEndpoint.evmAddress(owner, chain: chain), BridgeEndpoint.evmAddress(spender, chain: chain)]) }
}
