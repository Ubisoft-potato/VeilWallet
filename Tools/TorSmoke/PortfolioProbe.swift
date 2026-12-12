import Foundation
import WalletCore

private actor ProbeTotals {
    private var checks: [String: [Bool]] = [:]
    func record(_ query: AssetQuery, _ result: PortfolioClient.Reading) {
        switch result {
        case .success: checks[query.chain.name, default: []].append(true)
        case .failure(let error):
            checks[query.chain.name, default: []].append(false)
            TorSmoke.output("UNAVAILABLE: " + query.chain.name + " / " + query.symbol + " · " + error.localizedDescription)
        }
    }
    func report() -> Int {
        var passed = 0
        for name in checks.keys.sorted() {
            let values = checks[name]!, count = values.filter { $0 }.count
            TorSmoke.output(name + " · " + String(count) + "/" + String(values.count))
            passed += count
        }
        return passed
    }
}

@MainActor enum PortfolioProbe {
    static func bitcoin(gate: NetworkGate) async throws {
        var passed = 0
        for host in ["btcscan.org", "mempool.emzy.de", "mempool.bullbitcoin.com"] {
            TorSmoke.output("Bitcoin public fixture · " + host)
            do {
                try await bitcoin(gate: gate, host: host)
                passed += 1
            } catch is CancellationError { throw CancellationError() }
            catch { TorSmoke.output("UNAVAILABLE: " + host + " · " + error.localizedDescription) }
        }
        guard passed > 0 else { throw WalletError.invalid("No BTC provider completed all checks") }
    }

    private static func bitcoin(gate: NetworkGate, host: String) async throws {
        guard var chain = Chain.defaults.first(where: { $0.family == .bitcoin }) else { throw WalletError.invalid("No BTC chain") }
        chain.selectRPC("https://" + host + "/api")
        let phrase = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
        let wallet = UUID(), result = ProbeTotals(), transport = TorTransport(gate: gate)
        let accounts = try MultichainCrypto.deriveAccounts(phrase: phrase, profiles: chain.profileKeys.compactMap(AccountProfile.find))
        let jobs = accounts.map { AssetQuery(walletID: wallet, chain: chain, account: $0) }
        try await PortfolioClient(transport: transport, isolation: UUID().uuidString).refresh(jobs) { query, reading in
            await result.record(query, reading)
        }
        let count = await result.report()
        guard count == 4 else { throw WalletError.invalid("BTC fixture balances unavailable") }
        _ = try await NativeTransferClient(transport: transport, chain: chain, isolation: UUID().uuidString).suggestedUTXOFeeRate()
        TorSmoke.output("PASS: Bitcoin network and six-block fee estimate")
    }

    static func parallel(gate: NetworkGate) async throws {
        let phrase = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
        let accounts = try MultichainCrypto.deriveAccounts(phrase: phrase)
        let wallet = UUID(), result = ProbeTotals()
        var jobs: [AssetQuery] = []
        for var chain in Chain.defaults where !chain.isTestnet && chain.configured && (!chain.isEVM || PortfolioPlanner.commonEVM.contains(chain.id)) {
            if CommandLine.arguments.contains("--alternate-balances") {
                chain.useAlternateForBalances(true)
            }
            var seen = Set<String>()
            for account in accounts where chain.profileKeys.contains(account.profileID) {
                let query = AssetQuery(walletID: wallet, chain: chain, account: account)
                guard query.automatic else { continue }
                let key = chain.family == .litecoin ? try Litecoin.addressInfo(account.networkAddress).canonicalAddress : account.networkAddress
                guard seen.insert(key).inserted else { continue }
                jobs.append(query)
                for preset in TokenCatalog.all where preset.chainID == chain.id {
                    jobs.append(AssetQuery(walletID: wallet, chain: chain, account: account, token: preset.token))
                }
            }
        }
        let client = PortfolioClient(transport: TorTransport(gate: gate), isolation: UUID().uuidString)
        let start = ContinuousClock.now, before = gate.readConnectionCounts
        TorSmoke.output("Parallel public fixture · " + String(jobs.count) + " balances")
        try await client.refresh(jobs) { query, reading in await result.record(query, reading) }
        let count = await result.report()
        TorSmoke.output("Parallel public fixture · " + String(count) + "/" + String(jobs.count) + " · " + String(start.duration(to: .now).components.seconds) + "s")
        let after = gate.readConnectionCounts
        TorSmoke.output("Read connection reuse · " + String(after.reused - before.reused) + "/" + String(after.completed - before.completed))
        guard count == jobs.count, count > 0 else { throw WalletError.invalid("Some public balances unavailable") }
    }

    static func run(gate: NetworkGate) async throws {
        let publicAddress = "0x000000000000000000000000000000000000dEaD"
        let client = PortfolioClient(transport: TorTransport(gate: gate), isolation: "asset-probe-" + UUID().uuidString)
        let walletID = UUID()
        let ids: Set<UInt64> = [1, 56, TronAddress.chainID]
        var passed = 0, total = 0
        for var chain in Chain.defaults.filter({ ids.contains($0.id) }) {
            if chain.id == 1, CommandLine.arguments.contains("--ethereum-publicnode") {
                chain.selectRPC(EVMNetworkSupport.ethereumPublicNode)
                TorSmoke.output("Ethereum public fixture endpoint: PublicNode (explicit override)")
            }
            let account = WalletAccount(profileID: chain.isEVM ? "evm" : "tron", address: chain.isEVM ? publicAddress : try TronAddress.base58(publicAddress))
            let tokens = TokenCatalog.all.filter { $0.chainID == chain.id }.map(\.token)
            let queries = ([nil] + tokens.map(Optional.some)).map { AssetQuery(walletID: walletID, chain: chain, account: account, token: $0) }
            total += queries.count
            var count = 0
            do {
                try await client.scan(queries) { query, result in
                    switch result {
                    case .success: count += 1
                    case .failure(let reason): TorSmoke.output("UNAVAILABLE: " + query.chain.name + " / " + query.symbol + " · " + reason.localizedDescription)
                    }
                }
            } catch { TorSmoke.output("UNAVAILABLE: " + chain.name + " · " + error.localizedDescription) }
            passed += count
            TorSmoke.output(chain.name + " balance checks: " + String(count) + "/" + String(queries.count) + " (public fixture, amounts omitted)")
        }
        guard passed == total, total >= 18 else { throw WalletError.invalid("One or more public balance checks unavailable") }
        TorSmoke.output("PASS: " + String(passed) + " native and token balances via Tor, without signing or broadcasting")
    }
}
