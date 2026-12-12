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
    static func run(gate: NetworkGate) async throws {
        let chain = NetworkCatalog.nativeChains.first { $0.family == .tron }!
        let token = ContractPresetCatalog.on(chain).first { $0.symbol == "USDT" }!.token
        let publicBurn = try TronAddress.base58("0x000000000000000000000000000000000000dEaD")
        let transport = PreparationReadTransport(gate: gate)
        let dex = TronDexClient(client: .init(transport: transport, chain: chain, isolation: UUID().uuidString))
        let intent = try TronDexAuthorization(chain: chain, sender: publicBurn, input: token, amount: "0.01", mode: .smart)
        let steps = try await dex.authorizationSteps(intent)
        guard steps == [.token, .permit2], await transport.quoteRequests == 0 else { throw WalletError.invalid("Unexpected preparation result for public burn fixture") }
        TorSmoke.output("PASS: independent TRON token/Permit2 authorization checks over Tor, without any market quote")
        TorSmoke.output("PASS: no vault, signing, approval broadcast or swap broadcast used")
    }
}
