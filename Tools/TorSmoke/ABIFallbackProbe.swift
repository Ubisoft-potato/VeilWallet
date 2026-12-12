import Foundation
import WalletCore

private actor PrimaryDeniedABITransport: PrivateRequesting {
    let tor: TorTransport
    var denied = 0
    var secondary = 0
    init(gate: NetworkGate) { tor = TorTransport(gate: gate) }
    func execute(_ request: PrivateRequest) async throws -> Data {
        // Deliberately reproduce a primary denial. Every real request still
        // uses the unmodified Tor transport, including RPC/code verification.
        if request.url.host == "sourcify.dev" { denied += 1; throw WalletError.http(403) }
        if request.url.host == "eth.blockscout.com" { secondary += 1 }
        return try await tor.execute(request)
    }
}
enum ABIFallbackProbe {
    static func run(gate: NetworkGate) async throws {
        let chain = Chain.defaults.first { $0.id == 1 }!
        let preset = ContractPresetCatalog.on(chain).first { $0.symbol == "USDT" }!
        let transport = PrimaryDeniedABITransport(gate: gate), cache = ContractInterfaceCache()
        let client = ContractInterfaceClient(transport: transport, isolation: UUID().uuidString, cache: cache)
        let result = try await client.fetchResult(chain: chain, contract: preset.contract)
        guard result.source == .blockscout, !result.cached, result.interface.functions.count > 9,
              result.interface.functions.contains(where: { $0.signature == "owner()" }),
              let transfer = result.interface.functions.first(where: { $0.signature == "transfer(address,uint256)" }), transfer.outputs.isEmpty,
              let decimals = result.interface.functions.first(where: { $0.signature == "decimals()" }), decimals.readOnly else { throw WalletError.invalid("Full USDT ABI fallback failed") }
        let returned = try await RPCClient(transport: transport, chain: chain, isolation: UUID().uuidString).readContract(ContractInvocation(contract: preset.contract, signature: decimals.signature, arguments: []))
        guard try decimals.decodedOutput(returned, family: .evm) == [String(preset.decimals)] else { throw WalletError.invalid("USDT ABI read decoding failed") }
        guard try await client.fetchResult(chain: chain, contract: preset.contract).cached,
              await transport.denied == 1, await transport.secondary == 1 else { throw WalletError.invalid("USDT session ABI cache failed") }
        TorSmoke.output("PASS: forced Sourcify 403 recovered via real Tor-routed Blockscout, selected-RPC bytecode matched")
        TorSmoke.output("PASS: full Ethereum USDT ABI includes owner and legacy void transfer, typed precision read succeeded")
        TorSmoke.output("PASS: repeated lookup used session cache after rechecking chain/code, without repeating provider requests")
        cache.clear()
    }
}
