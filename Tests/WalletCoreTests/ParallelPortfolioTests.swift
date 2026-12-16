import Foundation
import Testing
import BigInt
@testable import WalletCore

private actor ParallelBalances: PrivateRequesting {
    var requests = 0, active = 0, peak = 0, hostPeak = 0
    var hosts = [String: Int](), genesis = [String: Int]()
    var seen = Set<String>(), errors = 0
    let throttledHost: String?
    var limitedReads = 0
    let wrongBTC: Bool
    let holdUntilCancelled: Bool
    init(wrongBTC: Bool = false, holdUntilCancelled: Bool = false, throttledHost: String? = nil) {
        self.throttledHost = throttledHost
        self.wrongBTC = wrongBTC
        self.holdUntilCancelled = holdUntilCancelled
    }
    func receive(_ query: AssetQuery, _ result: PortfolioClient.Reading) {
        #expect(seen.insert(query.id).inserted)
        if case .failure = result { errors += 1 }
    }
    func execute(_ request: PrivateRequest) async throws -> Data {
        let host = try #require(request.url.host)
        requests += 1
        active += 1
        hosts[host, default: 0] += 1
        peak = max(peak, active)
        hostPeak = max(hostPeak, hosts[host, default: 0])
        defer { active -= 1; hosts[host, default: 0] -= 1 }
        if holdUntilCancelled {
            // Do not race the test task against a short I/O timer under load.
            while true { try await Task.sleep(for: .seconds(1)) }
        }
        try await Task.sleep(for: .milliseconds(45))
        if request.url.path.hasSuffix("/block-height/0") {
            genesis[host, default: 0] += 1
            let btc = "000000000019d6689c085ae165831e934ff763ae46a2a6c172b3f1b60a8ce26f"
            return Data(((host == "btc.invalid" || host == "btcscan.org") && !wrongBTC ? btc : Litecoin.mainnetGenesis).utf8)
        }
        if request.url.path.contains("/address/") {
            if wrongBTC && host == "btc.invalid" { Issue.record("Address queried before chain verification") }
            return Data(#"{"chain_stats":{"funded_txo_sum":16,"spent_txo_sum":7},"mempool_stats":{"funded_txo_sum":1,"spent_txo_sum":0}}"#.utf8)
        }
        let body = try JSONDecoder().decode(JSONValue.self, from: #require(request.body))
        let id = try #require(body["id"])
        let value: JSONValue
        switch body["method"]?.string {
        case "eth_chainId":
            let chain = try #require(Int(request.url.lastPathComponent))
            value = .string("0x" + String(chain, radix: 16))
        case "eth_getBalance":
            if host == throttledHost {
                limitedReads += 1
                throw WalletError.rpcRejected(429)
            }
            value = .string("0x1")
        case "getGenesisHash":
            genesis[host, default: 0] += 1
            value = .string("5eykt4UsFv8P8NJdTREpY1vzqKqZKvdpKuc147dw2N9d")
        case "getBalance": value = .object(["value": .number(4)])
        default: throw WalletError.invalid("Unexpected balance method")
        }
        return try JSONEncoder().encode(JSONValue.object(["jsonrpc": .string("2.0"), "id": id, "result": value]))
    }
}

struct ParallelPortfolioTests {
    private func jobs() -> [AssetQuery] {
        let wallet = UUID(), account = WalletAccount(profileID: "evm", address: "0x000000000000000000000000000000000000dEaD")
        return (1...16).map { n in
            let host = n < 7 ? "shared" : "node-" + String(n)
            let chain = Chain(id: UInt64(n), name: "Fixture", symbol: "ETH", rpcURL: "https://" + host + ".invalid/" + String(n))
            return AssetQuery(walletID: wallet, chain: chain, account: account)
        }
    }
    @Test func boundedParallelismReachesDistinctProvidersAndCapsSharedHosts() async throws {
        let fixture = ParallelBalances(), queries = jobs()
        let client = PortfolioClient(transport: fixture, isolation: "test")
        try await client.refresh(queries) { await fixture.receive($0, $1) }
        #expect(await fixture.peak == 8)
        #expect(await fixture.hostPeak == 2)
        #expect(await fixture.seen.count == queries.count)
        #expect(await fixture.errors == 0)
    }

    @Test func rpcThrottleStopsQueuedReadsOnlyOnThatHost() async throws {
        let fixture = ParallelBalances(throttledHost: "shared.invalid"), queries = jobs()
        try await PortfolioClient(transport: fixture, isolation: "test").refresh(queries) { await fixture.receive($0, $1) }
        #expect(await fixture.seen.count == queries.count)
        #expect(await fixture.errors == 6)
        // At most two reads could have already been in flight for the shared provider.
        #expect((1...2).contains(await fixture.limitedReads))
    }

    @Test(arguments: [false, true])
    func nativeProfilesShareOneIdentityPerChainPerPass(wrongBTC: Bool) async throws {
        let wallet = UUID(), fixture = ParallelBalances(wrongBTC: wrongBTC)
        let profiles = ["btc.segwit", "btc.legacy", "btc.nested", "btc.taproot", "ltc.nested", "ltc.taproot", "solana", "solana.legacy"]
        let accounts = try MultichainCrypto.deriveAccounts(phrase: "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about", profiles: profiles.compactMap(AccountProfile.find))
        var queries = [AssetQuery]()
        for family: NetworkFamily in [.bitcoin, .litecoin, .solana] {
            var chain = try #require(Chain.defaults.first { $0.family == family })
            chain.rpcURL = "https://" + chain.symbol.lowercased() + ".invalid"
            queries += accounts.filter { chain.profileKeys.contains($0.profileID) }.map { AssetQuery(walletID: wallet, chain: chain, account: $0) }
        }
        #expect(queries.count == 8)
        let walletSummary = WalletSummary(id: wallet, name: "Fixture", address: "", kind: .watch, accounts: accounts)
        let bitcoin = try #require(queries.first { $0.chain.family == .bitcoin }?.chain)
        let plan = PortfolioPlanner.queries(wallet: walletSummary, chains: [bitcoin], customTokens: [], scope: .selected,
                                            selectedChain: bitcoin.id, selectedProfile: "btc.taproot")
        #expect(plan.map { $0.account.profileID } == ["btc.taproot", "btc.legacy", "btc.nested", "btc.segwit"])
        try await PortfolioClient(transport: fixture, isolation: "test").refresh(queries) { await fixture.receive($0, $1) }
        #expect(await fixture.genesis == ["btc.invalid": 1, "ltc.invalid": 1, "sol.invalid": 1])
        #expect(await fixture.errors == (wrongBTC ? 4 : 0))
        #expect(await fixture.seen.count == queries.count)
        #expect(await fixture.requests == (wrongBTC ? 7 : 11))
    }

    @Test func draftGenesisProbeUsesNoAccountsAndRejectsWrongNetwork() async throws {
        let fixture = ParallelBalances()
        var chain = try #require(Chain.defaults.first { $0.family == .bitcoin })
        chain.rpcURL = "https://btc.invalid/api"
        try await NativeBalanceClient(transport: fixture, chain: chain, isolation: "test").verifyNetworkIdentity()
        chain.rpcURL = "https://ltc.invalid/api"
        let wrong = NativeBalanceClient(transport: fixture, chain: chain, isolation: "test")
        await #expect(throws: WalletError.self) { try await wrong.verifyNetworkIdentity() }
        #expect(await fixture.genesis == ["btc.invalid": 1, "ltc.invalid": 1])
        #expect(await fixture.requests == 2)
    }

    @Test func alternateBalancesAreOptInAndSeparateFromTransactionEndpoints() async throws {
        let fixture = ParallelBalances()
        var chain = try #require(Chain.defaults.first { $0.family == .bitcoin })
        let original = chain.rpcURL
        let wallet = UUID()
        let profiles = ["btc.segwit", "btc.taproot"].compactMap(AccountProfile.find)
        let accounts = try MultichainCrypto.deriveAccounts(phrase: "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about", profiles: profiles)
        let first = try #require(accounts.first)
        let previous = AssetBalanceSnapshot(query: AssetQuery(walletID: wallet, chain: chain, account: first), balance: 15)
        #expect(chain.balanceNetwork.rpcURL == original)
        chain.useAlternateForBalances(true)
        let saved = try JSONDecoder().decode(Chain.self, from: JSONEncoder().encode(chain))
        #expect(saved.rpcURL == original)
        #expect(saved.balanceNetwork.rpcURL == "https://btcscan.org/api")
        let queries = accounts.map { AssetQuery(walletID: wallet, chain: saved, account: $0) }
        #expect(!previous.matches(queries[0]))
        try await PortfolioClient(transport: fixture, isolation: "test").refresh(queries) { await fixture.receive($0, $1) }
        #expect(await fixture.errors == 0)
        #expect(await fixture.genesis == ["btcscan.org": 1])
        #expect(await fixture.hosts.keys.sorted() == ["btcscan.org"])
        chain.selectRPC(original)
        #expect(chain.balanceNetwork.rpcURL == original)
        #expect(chain.balanceRPC == nil)
        var aptos = try #require(Chain.defaults.first { $0.family == .aptos })
        let transactionEndpoint = aptos.rpcURL
        aptos.useAlternateForBalances(true)
        #expect(aptos.balanceNetwork.rpcURL == "https://aptos-rest.publicnode.com/v1")
        #expect(aptos.rpcURL == transactionEndpoint)
        aptos.useAlternateForBalances(false)
        #expect(aptos.balanceNetwork == aptos)
    }

    @Test func cancellationStopsPendingHosts() async throws {
        let fixture = ParallelBalances(holdUntilCancelled: true), queries = jobs()
        let task = Task {
            try await PortfolioClient(transport: fixture, isolation: "test").refresh(queries) { await fixture.receive($0, $1) }
        }
        while await fixture.active == 0 { await Task.yield() }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await fixture.active == 0)
        #expect(await fixture.requests <= 8)
    }
}
