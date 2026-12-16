import Foundation
import WalletCore
import BigInt

struct CachedPortfolioPlan {
    let wallet: WalletSummary
    let networks: [Chain]
    let custom: [Token]
    let selectedChain: UInt64
    let profile: String
    let queries: [AssetQuery]
}

enum PortfolioRefresh {
    case automatic, manual, account
    case network(UInt64)
    case failed(network: UInt64?)
    case asset(AssetQuery)
}

@MainActor extension AppModel {
    var preferences: WalletPreferences { local.preferences ?? WalletPreferences() }
    var assetQueries: [AssetQuery] { plannedAssets(.all) }
    var discoveryQueries: [AssetQuery] { plannedAssets(preferences.scanScope) }
    private func plannedAssets(_ scope: AssetScanScope) -> [AssetQuery] {
        guard let wallet else { return [] }
        if let cached = portfolioPlans[scope], cached.selectedChain == chainID, cached.profile == profileID,
           cached.wallet == wallet, cached.networks == local.chains, cached.custom == local.tokens {
            return cached.queries
        }
        let queries = PortfolioPlanner.queries(wallet: wallet, chains: local.chains, customTokens: local.tokens, scope: scope, selectedChain: chainID, selectedProfile: profileID)
        portfolioPlans[scope] = CachedPortfolioPlan(wallet: wallet, networks: local.chains, custom: local.tokens, selectedChain: chainID, profile: profileID, queries: queries)
        return queries
    }
    var assetRefreshKey: String {
        [String(unlocked), String(networkSessionReady), String(busy), walletID?.uuidString ?? "", String(chainID), profileID, String(preferences.autoRefreshAssets), preferences.scanScope.rawValue, String(preferences.refreshMinutes), String(local.chains.hashValue), local.tokens.map { $0.id + ":" + String($0.decimals) }.joined(separator: ",")].joined(separator: "|")
    }
    func snapshot(_ query: AssetQuery) -> AssetBalanceSnapshot? {
        guard let snapshot = balancesByID[query.id], snapshot.matches(query) else { return nil }
        return snapshot
    }
    func restoreSelectedBalances() {
        guard let wallet, let account else { return }
        let assets: [Token?] = [nil] + tokens.map(Optional.some)
        for token in assets {
            let query = AssetQuery(walletID: wallet.id, chain: chain, account: account, token: token)
            if let record = snapshot(query), let value = record.balance { balances[token?.id ?? "native"] = value; balancesUpdated = min(balancesUpdated ?? record.updatedAt ?? .distantPast, record.updatedAt ?? .distantPast) }
        }
    }
    func setPreferences(_ update: (inout WalletPreferences) -> Void) async {
        guard unlocked else { return }
        let operation = epoch, previous = local.preferences
        var value = preferences; update(&value); local.preferences = value
        do { try await saveLocal(); if operation == epoch { checkAutoLock() } }
        catch { if operation == epoch { if local.preferences == value { local.preferences = previous }; self.error = error.localizedDescription } }
    }
    func runAutomaticAssetRefresh() async {
        guard preferences.autoRefreshAssets else { return }
        while !Task.isCancelled, networkSessionReady {
            while discovering, !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            if !busy { await refreshPortfolio(.automatic) }
            guard !Task.isCancelled else { return }
            await waitForBalanceRefresh()
        }
    }

    var balanceRetryDates: [UInt64: Date] {
        guard preferences.autoRefreshAssets else { return [:] }
        var dates = [UInt64: Date]()
        for query in discoveryQueries where query.automatic {
            guard let date = snapshot(query)?.retryAt else { continue }
            dates[query.chain.id] = min(dates[query.chain.id] ?? date, date)
        }
        return dates
    }

    // A manual scan can add or clear retries during the normal refresh interval.
    // Reschedule the wait without polling, extending the interval or starting a new scan early.
    private func waitForBalanceRefresh() async {
        let scheduled = Date().addingTimeInterval(preferences.refreshInterval)
        while !Task.isCancelled, networkSessionReady {
            let next = min(scheduled, balanceRetryDates.values.min() ?? scheduled)
            let delay = max(1, next.timeIntervalSinceNow)
            let timer = Task { try await Task.sleep(for: .seconds(delay)) }
            balanceTimer = timer
            let result = await withTaskCancellationHandler { await timer.result } onCancel: { timer.cancel() }
            guard !Task.isCancelled else { return }
            balanceTimer = nil
            if case .success = result { return }
        }
    }

    func balanceJobs(for request: PortfolioRefresh, now: Date = Date()) -> [AssetQuery] {
        let candidates: [AssetQuery]
        switch request {
        case .automatic:
            let interval = preferences.refreshInterval
            candidates = discoveryQueries.filter { snapshot($0)?.needsRefresh(at: now, interval: interval) != false }
        case .manual:
            candidates = discoveryQueries
        case .account:
            guard let account else { return [] }
            candidates = assetQueries.filter { $0.chain.id == chainID && $0.account == account }
        case .network(let id):
            candidates = assetQueries.filter { $0.chain.id == id }
        case .failed(let network):
            candidates = assetQueries.filter { (network == nil || $0.chain.id == network) && snapshot($0)?.error != nil }
        case .asset(let target):
            // A menu can outlive a wallet, address, token or endpoint change.
            guard target.automatic, assetQueries.contains(target) else { return [] }
            return [target]
        }
        return candidates.filter(\.automatic)
    }

    func refreshPortfolio(_ request: PortfolioRefresh) async {
        guard ready, !discovering, walletID != nil else { return }
        let operation = epoch, run = UUID(), selection = assetRefreshKey
        let jobs = balanceJobs(for: request)
        guard !jobs.isEmpty else { restoreSelectedBalances(); return }
        let client = PortfolioClient(transport: TorTransport(gate: gate), isolation: isolationKey + ":assets")
        discovering = true; discoveryRun = run; discoveryCompleted = 0; discoveryTotal = jobs.count
        defer {
            if discoveryRun == run {
                discovering = false; discoveryRun = nil; discoveryTask = nil; checkingAssets = []
                balanceTimer?.cancel()
            }
        }
        let task = Task { @MainActor in
            do {
                try await client.refresh(jobs, started: { ids in
                    try await self.startReadings(ids, run: run, selection: selection)
                }) { query, result in
                    try await self.storeReading(query, result: result, run: run, selection: selection)
                }
            } catch is CancellationError { return }
            catch {
                if operation == epoch, networkSessionReady, discoveryRun == run { self.error = error.localizedDescription }
            }
        }
        discoveryTask = task
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
        guard operation == epoch, unlocked, discoveryRun == run else { return }
        do { try await saveLocal() } catch { if operation == epoch { self.error = error.localizedDescription } }
    }
    private func startReadings(_ ids: [String], run: UUID, selection: String) throws {
        guard !Task.isCancelled, ready, discoveryRun == run, assetRefreshKey == selection else { throw CancellationError() }
        checkingAssets.formUnion(ids)
    }
    private func storeReading(_ query: AssetQuery, result: PortfolioClient.Reading, run: UUID, selection: String) throws {
        guard !Task.isCancelled, ready, discoveryRun == run, walletID == query.walletID, assetRefreshKey == selection,
              local.chains.contains(query.chain), checkingAssets.contains(query.id) else { throw CancellationError() }
        let previous = snapshot(query)
        var value: AssetBalanceSnapshot
        switch result {
        case .success(let balance):
            value = .init(query: query, balance: balance)
            if query.chain.id == chainID, query.account.profileID == account?.profileID, query.account.networkAddress == account?.networkAddress {
                balances[query.token?.id ?? "native"] = balance
                if query.token == nil { balancesUpdated = value.updatedAt }
            }
        case .failure(let cause):
            let description: String
            switch cause {
            case .rateLimited, .http(429), .rpcRejected(429): description = L("balance.throttled")
            case .http(403): description = L("balance.denied")
            case .transport(28), .http(408), .http(504): description = L("balance.timed_out")
            default: description = cause.localizedDescription
            }
            value = .init(query: query, balance: nil, error: description, previous: previous)
            value.scheduleRetry(cause, previous: previous)
        }
        var records = local.assetBalances ?? []
        records.removeAll { $0.id == query.id }; records.append(value)
        local.assetBalances = Array(records.suffix(5000)); discoveryCompleted += 1; checkingAssets.remove(query.id)
    }
    /// Explicit user selection only. Never redirect a background scan.
    func changeAssetProvider(_ old: Chain, suiGraphQL: String? = nil) async {
        guard ready, !discovering, let walletID, local.chains.contains(old), !old.isTestnet else { return }
        var selected = old
        if let suiGraphQL {
            guard old.family == .sui, let url = URL(string: suiGraphQL), (try? PrivateRequest.validate(url)) != nil else {
                error = L("message.endpoints_require_an_https_domain_and_port_443_local_hosts")
                return
            }
            selected.selectRPC(suiGraphQL)
        } else if old.isEVM, old.id == 1 {
            selected.selectRPC(EVMNetworkSupport.ethereumPublicNode)
        } else {
            guard let alternate = old.alternateBalanceURL, alternate != old.rpcURL else { return }
            selected.useAlternateForBalances(old.balanceNetwork.rpcURL != alternate)
        }
        let session = epoch
        busy = true
        do {
            let transport = TorTransport(gate: gate), isolation = UUID().uuidString
            if selected.isEVM {
                try await RPCClient(transport: transport, chain: selected, isolation: isolation).verifyChain()
            } else if selected.balanceRPC != nil || selected.family == .sui {
                try await NativeBalanceClient(transport: transport, chain: selected.balanceNetwork, isolation: isolation).verifyNetworkIdentity()
            }
            guard !Task.isCancelled, session == epoch, networkSessionReady, self.walletID == walletID,
                  let index = local.chains.firstIndex(of: old) else { throw CancellationError() }
            local.chains[index] = selected
            do { try await saveLocal() }
            catch {
                if session == epoch, let index = local.chains.firstIndex(of: selected) { local.chains[index] = old }
                throw error
            }
            guard session == epoch else { return }
            if chainID == selected.id { selectionChanged() }
            busy = false
            if self.walletID == walletID { await refreshPortfolio(.network(selected.id)) }
        } catch {
            if session == epoch {
                busy = false
                if !(error is CancellationError) { self.error = error.localizedDescription }
            }
        }
    }
    func openAsset(_ query: AssetQuery, action: Sheet? = nil) {
        guard !busy, walletID == query.walletID else { return }
        chainID = query.chain.id; profileID = query.account.profileID; selectionChanged()
        if action == .send { transferDraft = TransferDraft(recipient: "", amount: "", assetID: query.token?.id ?? "native") }
        sheet = action
    }
    func fundedAssets(for account: WalletAccount) -> [AssetBalanceSnapshot] {
        (local.assetBalances ?? []).filter { $0.walletID == walletID && $0.profileID == account.profileID && $0.sender == account.networkAddress && ($0.balance ?? 0) > 0 }
    }
    func cacheSelectedBalances(_ values: [String: BigUInt]) {
        guard let walletID, let account else { return }
        var records = local.assetBalances ?? []
        for token in [Token?](arrayLiteral: nil) + tokens.map(Optional.some) {
            guard let amount = values[token?.id ?? "native"] else { continue }
            let query = AssetQuery(walletID: walletID, chain: chain, account: account, token: token)
            records.removeAll { $0.id == query.id }; records.append(.init(query: query, balance: amount))
        }
        local.assetBalances = Array(records.suffix(5000))
    }
}
