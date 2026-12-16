import Foundation
import WalletCore

private actor PreparationReadTransport: PrivateRequesting {
    let tor: TorTransport
    var quoteRequests = 0
    init(gate: NetworkGate) { tor = TorTransport(gate: gate) }
    func execute(_ request: PrivateRequest) async throws -> Data {
        if request.url.host == "open.sun.io" { quoteRequests += 1; throw WalletError.invalid("Unexpected quote during authorization preparation") }
        guard !request.url.path.contains("broadcast") else { throw WalletError.invalid("Broadcast forbidden in read-only preparation probe") }
        return try await tor.execute(request)
    }
}
enum TronPreparationProbe {
    static func run(gate: NetworkGate, bridge: Bool = false) async throws {
        let chain = NetworkCatalog.nativeChains.first { $0.family == .tron }!
        let token = ContractPresetCatalog.on(chain).first { $0.symbol == "USDT" }!.token
        let publicBurn = try TronAddress.base58("0x000000000000000000000000000000000000dEaD")
        let transport = PreparationReadTransport(gate: gate)
        if bridge {
            // Use only the public burn fixture. The preparation client has
            // no signer or vault and the transport rejects broadcasts.
            let isolation = UUID().uuidString
            let client = BridgeClient(transport: transport, chains: Chain.defaults, isolation: isolation)
            let target = try TronAddress.evm(publicBurn)
            let quote = try await client.quote(sourceID: "allbridge-oft-tron", destinationID: "allbridge-oft-eth",
                                               sender: publicBurn, recipient: target, amount: "10")
            guard quote.minimumDestination > 0, quote.nativeFee > 0, try await client.needsApproval(quote) else {
                throw WalletError.invalid("Unexpected public TRON bridge allowance or quote")
            }
            TorSmoke.output("PASS: Allbridge TRON source quote and allowance check")
            guard case .tron(let plan) = try await client.prepareApproval(quote), let call = plan.contract,
                  call.contract == token.contract, call.signature == "approve(address,uint256)",
                  call.arguments == [try TronAddress.evm(quote.source.contract), String(quote.amount)],
                  plan.amount == 0, plan.feeBudget > 0 else { throw WalletError.invalid("Invalid TRON bridge approval preview") }
            let native = NativeTransferClient(transport: transport, chain: chain, isolation: isolation)
            try await native.revalidate(plan, account: WalletAccount(profileID: "tron", address: publicBurn))
            TorSmoke.output("PASS: Allbridge TRON exact approval simulated, built and revalidated without signing or broadcasting")
            return
        }
        let dex = TronDexClient(client: .init(transport: transport, chain: chain, isolation: UUID().uuidString))
        let intent = try TronDexAuthorization(chain: chain, sender: publicBurn, input: token, amount: "0.01", mode: .smart)
        let steps = try await dex.authorizationSteps(intent)
        guard steps == [.token, .permit2], await transport.quoteRequests == 0 else { throw WalletError.invalid("Unexpected preparation result for public burn fixture") }
        TorSmoke.output("PASS: independent TRON token/Permit2 authorization checks over Tor, without any market quote")
        TorSmoke.output("PASS: no vault, signing, approval broadcast or swap broadcast used")
    }
}
