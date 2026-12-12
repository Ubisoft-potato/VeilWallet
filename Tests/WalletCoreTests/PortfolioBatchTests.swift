import Foundation
import Testing
import BigInt
@testable import WalletCore

private actor BatchFixture: PrivateRequesting {
    let mode: String
    private(set) var calls = 0
    private(set) var batchSizes = [Int]()
    init(_ mode: String = "") { self.mode = mode }
    func execute(_ request: PrivateRequest) async throws -> Data {
        #expect(request.policy == .read)
        calls += 1
        let body = try JSONDecoder().decode(JSONValue.self, from: #require(request.body))
        if case .array(let items) = body {
            batchSizes.append(items.count)
            if mode == "unsupported" { throw WalletError.http(400) }
            if mode == "limited" { throw WalletError.rateLimited(60) }
            var rows = try items.enumerated().map { try reply($0.element, index: $0.offset) }
            if mode == "mixed429" {
                rows[2] = .object(["jsonrpc": .string("2.0"), "id": try #require(items[2]["id"]),
                                   "error": .object(["code": .number(-32005), "message": .string("rate limit")])])
            }
            if mode == "duplicate" { rows[0] = rows[1] }
            if mode == "partial" { rows.remove(at: 2) }
            if mode == "foreign" { rows[0] = .object(["jsonrpc": .string("2.0"), "id": .string("other"), "result": .string("0x0")]) }
            return try JSONEncoder().encode(Array(rows.reversed()))
        }
        return try JSONEncoder().encode(reply(body, index: 0))
    }
    private func reply(_ call: JSONValue, index: Int) throws -> JSONValue {
        let method = try #require(call["method"]?.string)
        let value: String
        switch method {
        case "eth_chainId": value = mode == "wrongChain" ? "0x38" : "0x1"
        case "eth_getBalance": value = "0x7"
        case "eth_getCode": value = mode == "missingCode" && index == 0 ? "0x" : "0x6000"
        case "eth_call":
            guard case .array(let args) = call["params"] else { throw WalletError.invalid("params") }
            let precision = args[0]["data"]?.string == "0x313ce567"
            let decimals = mode == "decimals" && index == 1 ? 18 : 6
            value = "0x" + ContractABI.word(BigUInt(precision ? decimals : 100 + index)).hexString
        default: throw WalletError.invalid("Unexpected method")
        }
        return .object(["jsonrpc": .string("2.0"), "id": try #require(call["id"]), "result": .string(value)])
    }
}

struct PortfolioBatchTests {
    private func jobs() throws -> [AssetQuery] {
        let chain = try #require(Chain.defaults.first { $0.id == 1 })
        let account = WalletAccount(profileID: "evm", address: "0x000000000000000000000000000000000000dEaD")
        let id = UUID()
        var queries = [AssetQuery(walletID: id, chain: chain, account: account)]
        for number in 1...5 {
            let token = try Token(chainID: 1, contract: "0x" + String(repeating: String(number), count: 40), symbol: "TEST", decimals: 6)
            queries.append(AssetQuery(walletID: id, chain: chain, account: account, token: token))
        }
        return queries
    }

    @Test func batchesAreBoundedAndMatchedByID() async throws {
        let rpc = BatchFixture(), queries = try jobs()
        let client = PortfolioClient(transport: rpc, isolation: "test")
        var balances: [BigUInt] = []
        try await client.scan(queries) { _, value in balances.append(try value.get()) }
        #expect(balances == [7, 102, 105, 108, 102, 105])
        #expect(await rpc.calls == 4)
        #expect(await rpc.batchSizes == [9, 6])
        let other = try jobs()
        #expect(PortfolioPlanner.batches(queries + other).count == 2)
        await #expect(throws: WalletError.self) { try await client.scan(queries + other) { _, _ in } }
        #expect(await rpc.calls == 4)
    }

    @Test(arguments: ["missingCode", "partial", "decimals"])
    func invalidTokenDoesNotHideSiblings(mode: String) async throws {
        let rpc = BatchFixture(mode), queries = Array(try jobs().prefix(4))
        let client = PortfolioClient(transport: rpc, isolation: "test")
        var results = [BigUInt?]()
        try await client.scan(queries) { _, value in results.append(try? value.get()) }
        #expect(results == [7, nil, 105, 108])
    }

    @Test(arguments: ["wrongChain", "duplicate", "foreign", "limited"])
    func identityAndLimitsNeverTriggerFanout(mode: String) async throws {
        let rpc = BatchFixture(mode), queries = try jobs()
        var delivered = 0
        do {
            try await PortfolioClient(transport: rpc, isolation: "test").scan(queries) { _, _ in delivered += 1 }
            Issue.record("Invalid batch accepted")
        } catch is WalletError {}
        #expect(await rpc.calls == (mode == "wrongChain" ? 1 : 3))
        #expect(delivered == (mode == "wrongChain" ? 0 : 1))
    }

    @Test func mixedThrottleDeliversGoodRowsAndStopsFurtherBatches() async throws {
        let rpc = BatchFixture("mixed429"), client = PortfolioClient(transport: rpc, isolation: "test")
        var results = [BigUInt?]()
        do {
            try await client.scan(jobs()) { _, value in results.append(try? value.get()) }
            Issue.record("Mixed throttle ignored")
        } catch WalletError.http(429) {}
        #expect(await rpc.calls == 3)
        #expect(results == [7, nil, 105, 108])
    }

    @Test func unsupportedBatchUsesIndividualReadsWithSameIdentity() async throws {
        let rpc = BatchFixture("unsupported")
        var results = [BigUInt]()
        try await PortfolioClient(transport: rpc, isolation: "test").scan(jobs()) { _, value in results.append(try value.get()) }
        #expect(results == [7, 100, 100, 100, 100, 100])
        #expect(await rpc.batchSizes == [9])
    }

    @Test func retrySchedulePreservesLastKnownAndResetsAfterSuccess() throws {
        let query = try #require(jobs().first)
        let good = AssetBalanceSnapshot(query: query, balance: 123)
        var failed = AssetBalanceSnapshot(query: query, balance: nil, error: "busy", previous: good)
        failed.scheduleRetry(.rateLimited(120), previous: good)
        #expect(failed.balance == 123 && failed.updatedAt == good.updatedAt)
        #expect(!failed.needsRefresh(at: failed.attemptedAt.addingTimeInterval(90), interval: 60))
        #expect(failed.needsRefresh(at: failed.attemptedAt.addingTimeInterval(120), interval: 600))
        let recovered = AssetBalanceSnapshot(query: query, balance: 0, previous: failed)
        #expect(recovered.balance == 0 && recovered.error == nil && recovered.retryAt == nil)
    }
}
