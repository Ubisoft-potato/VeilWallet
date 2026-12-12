import Foundation
import Testing
import BigInt
@testable import WalletCore

private actor NoLateSwapRequests: PrivateRequesting {
    var requests = 0
    func execute(_ request: PrivateRequest) async throws -> Data { requests += 1; throw WalletError.invalid("Unexpected late swap request") }
}
struct TronSwapTimingTests {
    private func quote(at date: Date, remaining: UInt) throws -> TronDexQuote {
        let chain = NetworkCatalog.nativeChains.first { $0.family == .tron }!
        let sender = try TronAddress.base58("0x000000000000000000000000000000000000dEaD")
        let token = ContractPresetCatalog.on(chain).first { $0.symbol == "USDT" }!.token
        let deadline = TronSwapTiming.seconds(date) + BigUInt(remaining)
        let hop = TronDexHop(from: TronDexClient.wrapped, to: token.contract, version: "v2", fee: 3000, parameters: nil)
        let call = try TronDexClient.invocation(mode: .v2, sender: sender, input: nil, output: token, amount: 1_000_000, minimum: 1, deadline: deadline, hops: [hop])
        return TronDexQuote(mode: .v2, chainID: chain.id, sender: sender, input: nil, output: token, amountIn: 1_000_000, amountOut: 2, minimumOut: 1, slippageBPS: 50, deadline: deadline, quotedAt: date, hops: [hop], invocation: call)
    }
    @Test func nearDeadlineSwapStopsBeforeSimulationOrNetworkRequests() async throws {
        let quote = try quote(at: Date(), remaining: 54), transport = NoLateSwapRequests()
        let dex = TronDexClient(client: TronContractClient(transport: transport, chain: NetworkCatalog.nativeChains.first { $0.family == .tron }!, isolation: "fixture"))
        #expect(quote.isExpired)
        await #expect(throws: WalletError.self) { try await dex.prepareSwap(quote, sender: quote.sender) }
        #expect(await transport.requests == 0)
    }
    @Test func transactionExpiresBeforeContractAndSlowSigningInvalidatesPlan() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000), quote = try quote(at: now, remaining: 150)
        let timestamp = TronSwapTiming.seconds(now) * 1000
        let expiry = try TronSwapTiming.expiration(blockTimestamp: timestamp, deadline: quote.deadline)
        #expect(expiry == timestamp + 135_000)
        func plan(_ expiration: BigUInt) -> NativeTransferPlan {
            var payload = NativeTransferPayload(); payload.timestamp = String(timestamp); payload.expiration = String(expiration); payload.contractData = quote.invocation.data.hexString
            return NativeTransferPlan(chainID: quote.chainID, profileID: "tron", family: .tron, sender: quote.sender, recipient: quote.invocation.contract, amount: quote.amountIn, feeBudget: 1, preparedAt: now, details: [], payload: payload, unsigned: "00", contract: quote.invocation, swap: quote)
        }
        try plan(expiry).validateTronSwapTiming(at: now)
        #expect(throws: WalletError.self) { try plan(timestamp + 180_000).validateTronSwapTiming(at: now) }
        #expect(throws: WalletError.self) { try plan(expiry).validateTronSwapTiming(at: now.addingTimeInterval(31)) }
        #expect(throws: WalletError.self) { try plan(expiry).validateTronSwapTiming(at: now.addingTimeInterval(151)) }
        #expect(try TronSwapTiming.expiration(blockTimestamp: timestamp, deadline: quote.deadline + 1000) == timestamp + 180_000)
    }
    @Test func freshQuoteKeepsFreshnessAndInclusionWindowsSeparate() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000), quote = try quote(at: now, remaining: 300)
        try TronSwapTiming.validate(quote, at: now.addingTimeInterval(89))
        #expect(throws: WalletError.self) { try TronSwapTiming.validate(quote, at: now.addingTimeInterval(91)) }
        #expect(!TronSwapTiming.hasTime(deadline: TronSwapTiming.seconds(now) + 119, at: now))
        #expect(TronSwapTiming.hasTime(deadline: TronSwapTiming.seconds(now) + 120, at: now))
    }
}
