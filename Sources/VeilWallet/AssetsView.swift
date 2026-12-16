import SwiftUI
import WalletCore
import BigInt

struct PortfolioAmount: View {
    let value: PortfolioBalanceText
    var body: some View {
        Text(value.compact).help(value.exact).accessibilityLabel(value.exact)
    }
}

struct AssetsView: View {
    @EnvironmentObject private var model: AppModel
    @ViewState private var search = ""
    @ViewState private var currentNetworkOnly = false
    @ViewState private var hideZero = true
    @ViewState private var failedOnly = false
    @ViewState private var valuationOpen = false
    @ViewState private var accountOpen = false
    @ViewState private var expandedGroups = Set<String>()
    init(showZeroBalances: Bool = false) { _hideZero = ViewState(initialValue: !showZeroBalances) }
    private var queries: [AssetQuery] { model.assetQueries.filter { !currentNetworkOnly || $0.chain.id == model.chainID } }
    private func failedNetworks(_ queries: [AssetQuery]) -> [BalanceIssue] {
        var grouped: [UInt64: BalanceIssue] = [:]
        for query in queries where query.automatic {
            guard let snapshot = model.snapshot(query), let error = snapshot.error else { continue }
            let id = query.chain.id
            var issue = grouped[id] ?? BalanceIssue(chain: query.chain)
            issue.count += 1
            issue.errors.insert(error)
            issue.lastAttempt = max(snapshot.attemptedAt, issue.lastAttempt)
            grouped[id] = issue
        }
        if !grouped.isEmpty {
            for (chainID, date) in model.balanceRetryDates { grouped[chainID]?.retryAt = date }
        }
        return grouped.values.sorted {
            if ($0.id == model.chainID) != ($1.id == model.chainID) { return $0.id == model.chainID }
            return $0.chain.name < $1.chain.name
        }
    }
    private func groups(_ queries: [AssetQuery]) -> [PortfolioAssetGroup] {
        var positive = [AssetQuery](), rest = [AssetQuery]()
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        for query in queries {
            let snapshot = model.snapshot(query)
            if failedOnly && snapshot?.error == nil { continue }
            let funded = (snapshot?.balance ?? 0) > 0
            if hideZero && !funded { continue }
            if !term.isEmpty {
                let fields = [query.symbol, query.chain.name, query.account.networkAddress, query.token?.contract ?? "",
                              query.token.flatMap { TokenCatalog.preset(for: $0)?.name } ?? ""]
                guard fields.joined(separator: " ").localizedCaseInsensitiveContains(term) else { continue }
            }
            if funded { positive.append(query) } else { rest.append(query) }
        }
        return PortfolioAssetGroup.groups(positive + rest)
    }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in content(now: context.date) }
    }
    private func content(now: Date) -> some View {
        let queries = self.queries
        return VStack(alignment: .leading, spacing: 18) {
            if let wallet = model.wallet, let account = model.account {
                overview(queries, wallet: wallet, account: account, now: now)
                if model.chain.family == .monero { MoneroStatusView() }
                if model.availableAccounts.count > 1 {
                    WalletChoiceField(title: L("message.current_account_address_type"), selection: $model.profileID,
                                      options: model.availableAccounts.map { WalletChoice(id: $0.profileID, title: $0.profile?.name ?? $0.profileID) })
                        .disabled(model.busy).onChange(of: model.profileID) { _, _ in model.selectionChanged() }
                }
                if !account.isBound { Text(L("message.this_network_requires_a_linked_on_chain_account_configure_it")).font(.system(size: 12)).foregroundStyle(.orange) }
                if let warning = model.chain.feeNotice { Text(warning).font(.system(size: 11)).foregroundStyle(.orange) }
                Divider().padding(.vertical, 2)
                HStack(spacing: 8) {
                    Text(L("navigation.assets")).font(.system(size: 20, weight: .semibold))
                    Spacer()
                    WalletSegments(title: L("message.network_scope"), selection: $currentNetworkOnly, options: [
                        (false, L("message.all_wallet_networks")),
                        (true, L("message.current_network"))
                    ]).frame(width: 270)
                    IconButton(symbol: "dollarsign.circle", title: model.fetchingPrices ? L("message.updating_prices") : L("message.refresh_prices")) {
                        Task { await model.refreshMarketPrices() }
                    }.disabled(!model.ready || model.fetchingPrices || !model.preferences.fetchUSDPrices)
                    IconButton(symbol: "arrow.clockwise", title: L("message.refresh_assets")) {
                        Task { await model.refreshPortfolio(currentNetworkOnly ? .network(model.chainID) : .manual) }
                    }.disabled(!model.ready || model.discovering)
                    if model.chain.isEVM || model.chain.family == .tron {
                        IconButton(symbol: "slider.horizontal.3", title: L("message.manage_tokens")) { model.sheet = .token }.disabled(model.busy)
                    }
                }
                HStack(spacing: 16) {
                    ListSearch(prompt: L("workspace.balance_search"), text: $search)
                    Toggle(L("workspace.held"), isOn: $hideZero).fixedSize()
                }.help(L("assets.group.filter_hint"))
                if model.fetchingPrices {
                    HStack { ProgressView().controlSize(.small); Text(L("message.updating_prices")) }.font(.callout).foregroundStyle(.secondary)
                }
                if model.discovering {
                    HStack {
                        VStack(alignment: .leading, spacing: 7) {
                            ProgressView(value: Double(model.discoveryCompleted), total: Double(max(1, model.discoveryTotal)))
                            Text(L("message.querying_0_1_through_tor_balances_update_individually", model.discoveryCompleted, model.discoveryTotal))
                                .font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        Button(L("message.cancel_request")) { model.discoveryTask?.cancel() }
                    }
                }
                let issues = failedNetworks(queries)
                let failed = issues.reduce(0) { $0 + $1.count }
                if failed > 0 || failedOnly {
                    HStack {
                        if failed > 0 {
                            Label(L("message.0_queries_failed_their_balances_are_unknown_not_zero", failed), systemImage: "exclamationmark.triangle")
                                .font(.system(size: 11)).foregroundStyle(.orange)
                        }
                        Spacer()
                        if failed > 0 {
                            Button(L("balance.retry_failed", failed)) {
                                Task { await model.refreshPortfolio(.failed(network: currentNetworkOnly ? model.chainID : nil)) }
                            }.disabled(!model.ready || model.discovering)
                        }
                        Button(failedOnly ? L("message.show_all") : L("message.show_failed_queries")) {
                            failedOnly.toggle()
                            if failedOnly { hideZero = false; search = "" }
                        }
                    }
                }
                if failed > 0 {
                    BalanceIssuesView(issues: issues)
                }
                let assetGroups = groups(queries)
                let recovered = failedOnly && failed == 0 && !model.discovering
                Group {
                    LazyVStack(spacing: 0) {
                        HStack { Text(L("message.asset_network_wallet_address")); Spacer(); Text(L("message.unit_price_usd")).frame(width: 120, alignment: .trailing); Text(L("message.balance_value_usd")).frame(width: 165, alignment: .trailing); Text("").frame(width: 30) }.font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.vertical, 8)
                        Divider()
                        if assetGroups.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: model.discovering ? "network" : "tray").font(.system(size: 30)).foregroundStyle(Color.veilAccent)
                                Text(recovered ? L("balance.cleared") : (model.discovering ? L("message.discovering_assets") : L("message.no_known_balances_match_this_filter"))).font(.system(size: 17, weight: .medium))
                                Text(L("message.an_unqueried_or_failed_balance_is_not_zero_browse_all")).font(.system(size: 12)).foregroundStyle(.secondary)
                                Button(L("message.browse_all_assets")) { hideZero = false; failedOnly = false; search = "" }
                            }.padding(32)
                        }
                        ForEach(assetGroups) { group in
                            if group.holdings.count > 1 {
                                AssetGroupDisclosure(group: group,
                                    summary: PortfolioAssetGroupSummary(group: group, balances: model.local.assetBalances ?? [], prices: model.local.marketPrices ?? [], balanceMaxAge: model.preferences.refreshInterval + 60, now: now),
                                    updating: group.holdings.contains { model.checkingAssets.contains($0.id) },
                                    expanded: Binding(get: { expandedGroups.contains(group.id) }, set: { value in if value { expandedGroups.insert(group.id) } else { expandedGroups.remove(group.id) } })) {
                                        ForEach(group.holdings) { query in
                                            portfolioRow(query, now: now)
                                            if query.id != group.holdings.last?.id { Divider().padding(.leading, 74) }
                                        }
                                    }
                            } else if let query = group.holdings.first { portfolioRow(query, now: now) }
                            if group.id != assetGroups.last?.id { Divider() }
                        }
                    }
                }
                Text(L("message.usd_prices_come_from_defillama_through_tor_every_5_minutes")).font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                Panel { VStack(alignment: .leading, spacing: 18) { Image(systemName: "wallet.bifold").font(.system(size: 38)).foregroundStyle(Color.veilAccent); Text(L("message.add_your_first_wallet")).font(.system(size: 24, weight: .medium)); Text(L("message.create_a_wallet_import_a_recovery_phrase_or_private_key")).foregroundStyle(.secondary); Button(L("message.add_wallet")) { model.sheet = .addWallet }.buttonStyle(PrimaryButton()) }.padding(.vertical, 30) }
            }
        }
    }
    private func overview(_ queries: [AssetQuery], wallet: WalletSummary, account: WalletAccount, now: Date) -> some View {
        let valuation = model.portfolioUSD(queries, now: now)
        let partial = valuation.unpricedHoldings > 0 || valuation.unknownBalances > 0
        let stale = valuation.historicalHoldings > 0 || valuation.historicalBalances > 0
        let query = AssetQuery(walletID: wallet.id, chain: model.chain, account: account)
        let snapshot = model.snapshot(query)
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 26) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text(currentNetworkOnly ? L("message.current_network_value_usd") : L("message.wallet_value_usd"))
                            .font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                        if partial { Pill(text: L("workspace.partial"), color: .orange) }
                    }
                    Text(valuation.displayTotal).font(.system(size: 42, weight: .semibold)).tracking(-1)
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55).textSelection(.enabled)
                        .contentTransition(.numericText())
                    if partial {
                        Text(L("workspace.unpriced", valuation.unpricedHoldings, valuation.unknownBalances))
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        Text(L("workspace.funded", valuation.pricedHoldings)).font(.callout).foregroundStyle(.secondary)
                    }
                    if stale { Label(L("workspace.stale"), systemImage: "clock").font(.callout).foregroundStyle(.orange) }
                    Button { valuationOpen.toggle() } label: {
                        HStack(spacing: 6) {
                            Text(L("workspace.breakdown"))
                            Image(systemName: valuationOpen ? "chevron.up" : "chevron.down").font(.system(size: 10))
                        }.font(.callout).foregroundStyle(.secondary).padding(.horizontal, 8).frame(minHeight: 30)
                    }.buttonStyle(RowButtonStyle(cornerRadius: 8)).padding(.leading, -8)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Divider()
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        AssetLogo(chain: model.chain, size: 20, nativeAsset: true)
                        Text(model.chain.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                        Spacer()
                        Text(wallet.canSign ? L("message.self_custody") : L("message.watch_only_wallet"))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        PortfolioAmount(value: PortfolioBalanceText(model.balances["native"], decimals: model.chain.decimals))
                            .font(.system(size: 26, weight: .medium)).monospacedDigit().lineLimit(1)
                            .minimumScaleFactor(0.6).textSelection(.enabled).contentTransition(.numericText())
                        Text(model.chain.symbol).font(.system(size: 16)).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 6) {
                        Text("≈ " + model.assetUSDText(query)).lineLimit(1)
                        if model.checkingAssets.contains(query.id) {
                            Text(L("message.updating"))
                        } else if let date = snapshot?.updatedAt {
                            Text((snapshot?.error == nil ? L("message.last_queried") : L("message.update_failed_previous_balance")) + walletDate(date, date: .omitted, time: .shortened))
                                .foregroundStyle(snapshot?.error == nil ? Color.secondary : .orange)
                        } else if let error = snapshot?.error {
                            Text(L("message.query_failed_retry_available")).foregroundStyle(.orange).help(LS(error))
                        }
                    }.font(.callout).foregroundStyle(.secondary)
                    HStack(spacing: 4) {
                        Text(account.networkAddress).font(.system(size: 12, design: .monospaced))
                            .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                            .help(account.networkAddress).textSelection(.enabled)
                        ClipboardCopyButton(text: account.networkAddress, title: L("message.copy_address_clipboard_clears_after_30_seconds"), iconOnly: true)
                        IconButton(symbol: accountOpen ? "chevron.up" : "chevron.down", title: L("workspace.account_details")) {
                            accountOpen.toggle()
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.fixedSize(horizontal: false, vertical: true)
            if valuationOpen {
                Panel(padding: 14) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(L("message.0_assets_with_balance_1_addresses_2_3_queried", queries.filter { (model.snapshot($0)?.balance ?? 0) > 0 }.count, Set(queries.map { String($0.chain.id) + ":" + $0.account.networkAddress }).count, queries.filter { model.snapshot($0)?.updatedAt != nil }.count, queries.count))
                        Text(L("message.valued_holdings_0_unpriced_1_unknown_balances_2", valuation.pricedHoldings, valuation.unpricedHoldings, valuation.unknownBalances))
                        if stale { Text(L("message.historical_valuations_0_historical_balances_1_check_each_asset_s", valuation.historicalHoldings, valuation.historicalBalances)).foregroundStyle(.orange) }
                        if partial { Text(L("message.this_is_a_partial_valuation_of_known_assets_excluded_holdings")) }
                        Text(L("message.defillama_via_tor"))
                    }.font(.callout).foregroundStyle(.secondary)
                }
            }
            if accountOpen {
                Panel(padding: 14) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(account.networkAddress).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Text(account.path ?? (wallet.canSign ? L("message.imported_private_key") : L("message.watch_only_address_cannot_sign")))
                        if let units = model.marketSnapshot(query)?.quote?.units { Text(L("message.unit_price") + USDValue.formatted(units, unitPrice: true)) }
                        Text(model.priceStatus(query, now: now))
                    }.font(.system(size: 12, design: .monospaced))
                }
            }
            if let failure = snapshot?.error { Text(LS(failure)).font(.callout).foregroundStyle(.orange) }
            if !model.preferences.fetchUSDPrices { Text(L("message.price_fetching_is_off_showing_the_local_cache")).font(.callout).foregroundStyle(.orange) }
            if let error = model.priceRefreshError { Text(error).font(.callout).foregroundStyle(.orange) }
            ActionFlow {
                ForEach(WalletOperation.allCases.filter { $0.supports(model.chain) }) { action in
                    let button = Button { model.sheet = action.sheet } label: {
                        Label(action.title, systemImage: action.icon)
                    }.disabled(!action.available(in: model))
                    if action == .send { button.buttonStyle(PrimaryButton()) }
                    else { button }
                }
            }
        }
    }
    private func portfolioRow(_ query: AssetQuery, now: Date) -> some View {
        let snapshot = model.snapshot(query)
        let market = model.marketSnapshot(query)
        return HStack(alignment: .center, spacing: 15) {
            AssetLogo(chain: query.chain, token: query.token, size: 40, nativeAsset: query.token == nil)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) { Text(query.symbol).font(.system(size: 15, weight: .semibold)); Text(query.chain.name).font(.system(size: 10)).foregroundStyle(.secondary); if let token = query.token, let preset = TokenCatalog.preset(for: token), !preset.provenance.isEmpty { Text(LK(preset.provenance)).font(.system(size: 9)).foregroundStyle(Color.veilAccent) } }
                HStack(spacing: 8) {
                    Text(query.account.networkAddress).font(.system(size: 10, design: .monospaced)).lineLimit(1).textSelection(.enabled)
                    ClipboardCopyButton(text: query.account.networkAddress, title: L("message.copy_receiving_address"), iconOnly: true)
                }.foregroundStyle(.secondary)
                if let token = query.token { Text(L("message.contract") + token.contract).font(.system(size: 9, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).textSelection(.enabled) }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 10)
            VStack(alignment: .trailing, spacing: 6) {
                Text(market?.quote?.units.map { USDValue.formatted($0, unitPrice: true) } ?? "—").font(.system(size: 13, weight: .medium, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.7).textSelection(.enabled)
                Text(model.priceStatus(query, now: now)).font(.system(size: 9)).foregroundStyle(market?.quote?.isFresh(at: now) == true && market?.error == nil ? Color.secondary : .orange).lineLimit(2)
            }.frame(width: 120, alignment: .trailing)
            VStack(alignment: .trailing, spacing: 6) {
                PortfolioAmount(value: PortfolioBalanceText(snapshot?.balance, decimals: query.decimals))
                    .font(.system(size: 16, weight: .medium, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.65).textSelection(.enabled)
                Text(model.assetUSDText(query)).font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.65).textSelection(.enabled)
                if model.checkingAssets.contains(query.id) { Text(L("message.updating")).font(.system(size: 10)).foregroundStyle(Color.veilAccent) }
                else if let error = snapshot?.error {
                    let label = snapshot?.updatedAt.map { L("balance.previous", walletDate($0, date: .omitted, time: .shortened)) } ?? L("message.query_failed_retry_available")
                    Text(label).font(.system(size: 10)).foregroundStyle(.orange).help(LS(error))
                }
                else if let date = snapshot?.updatedAt { Text(walletDate(date, date: .omitted, time: .shortened)).font(.system(size: 10)).foregroundStyle(.secondary) }
                else { Text(query.automatic ? L("message.not_queried") : L("message.local_scan_manual_query_required")).font(.system(size: 10)).foregroundStyle(.secondary) }
            }.frame(width: 165, alignment: .trailing)
            AssetActions(query: query)
        }.padding(.horizontal, 12).padding(.vertical, 14)
    }
}

private struct AssetActions: View {
    let query: AssetQuery
    @EnvironmentObject private var model: AppModel
    @ViewState private var showing = false

    var body: some View {
        Button { showing.toggle() } label: {
            Image(systemName: "ellipsis").frame(width: 36, height: 36)
        }.buttonStyle(ChoiceFieldStyle(expanded: showing, toolbar: true))
            .disabled(model.busy)
            .accessibilityLabel(L("message.more_asset_actions")).help(L("message.more_asset_actions"))
            .popover(isPresented: $showing, arrowEdge: .bottom) {
                VStack(spacing: 4) {
                    if query.automatic {
                        RefreshAssetButton(query: query) { showing = false }
                    }
                    action(L("message.view_this_network"), "network", nil)
                    action(L("message.receive_show_qr_code"), "qrcode", .receive)
                    action(L("message.send"), "arrow.up.right", .send)
                        .disabled(model.wallet?.canSign != true || !query.chain.canTransfer || (!query.chain.isEVM && query.token != nil))
                }.padding(8).frame(width: 232).background(Color.veilPanel)
                    .preferredColorScheme(.dark).onExitCommand { showing = false }
            }
            .onChange(of: model.busy) { _, busy in if busy { showing = false } }
            .onChange(of: query.id) { _, _ in showing = false }
    }

    private func action(_ title: String, _ symbol: String, _ sheet: Sheet?) -> some View {
        Button {
            showing = false
            model.openAsset(query, action: sheet)
        } label: {
            Label(title, systemImage: symbol).font(.system(size: 13, weight: .medium))
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
        }.buttonStyle(RowButtonStyle(cornerRadius: 8))
    }
}

private struct RefreshAssetButton: View {
    let query: AssetQuery
    let close: () -> Void
    @EnvironmentObject private var model: AppModel
    @ViewState private var cooldown: Int?
    private var endpoint: String { query.chain.balanceNetwork.rpcURL }

    var body: some View {
        let seconds = cooldown ?? 0
        Button {
            close()
            Task { await model.refreshPortfolio(.asset(query)) }
        } label: {
            Label(seconds > 0 ? L("network.wait", seconds) : L("balance.refresh_one"),
                  systemImage: seconds > 0 ? "hourglass" : "arrow.clockwise")
                .font(.system(size: 13, weight: .medium)).monospacedDigit()
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
        }.buttonStyle(RowButtonStyle(cornerRadius: 8))
            .disabled(!model.ready || model.discovering || cooldown != 0)
            .task(id: model.ready && !model.discovering ? endpoint : nil) {
                cooldown = nil
                guard model.ready, !model.discovering else { return }
                while !Task.isCancelled {
                    let remaining = await model.gate.cooldown(for: [endpoint])
                    guard !Task.isCancelled else { return }
                    cooldown = remaining
                    if remaining == 0 { return }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
    }
}

private struct BalanceIssue: Identifiable {
    let chain: Chain
    var id: UInt64 { chain.id }
    var count = 0
    var errors = Set<String>()
    var lastAttempt = Date.distantPast
    var retryAt: Date?
}

private struct BalanceIssuesView: View {
    let issues: [BalanceIssue]
    @ViewState private var expanded: Bool

    init(issues: [BalanceIssue]) {
        self.issues = issues
        _expanded = ViewState(initialValue: issues.count <= 3)
    }

    var body: some View {
        Panel(padding: 14) {
            DisclosureGroup(isExpanded: $expanded) {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(issues) { issue in
                        Divider()
                        BalanceIssueRow(issue: issue)
                    }
                }.padding(.top, 8)
            } label: {
                Label(L("balance.issues", issues.count), systemImage: "network")
                    .font(.system(size: 13, weight: .medium))
            }
        }
    }
}

private struct BalanceIssueRow: View {
    @EnvironmentObject private var model: AppModel
    let issue: BalanceIssue
    @ViewState private var cooldown = 0
    @ViewState private var suiEndpoint = ""
    private var chain: Chain { issue.chain }
    private var endpoint: String { chain.balanceNetwork.rpcURL }
    private var canRetry: Bool { model.ready && !model.discovering && cooldown == 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                AssetLogo(chain: chain, size: 23)
                Text(chain.name).fontWeight(.medium)
                Text(issue.lastAttempt, style: .time).foregroundStyle(.secondary)
                Spacer()
                if cooldown > 0 {
                    Label(L("network.wait", cooldown), systemImage: "hourglass")
                        .monospacedDigit().foregroundStyle(.orange)
                }
                Button(L("balance.retry_network", issue.count)) {
                    Task { await model.refreshPortfolio(.failed(network: chain.id)) }
                }.disabled(!canRetry)
            }
            if model.networkSessionReady, !model.discovering, let date = issue.retryAt, date > Date() {
                Label(L("balance.auto_retry", walletDate(date, date: .omitted, time: .standard)), systemImage: "clock")
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            ForEach(issue.errors.sorted(), id: \.self) { error in
                Text(LS(error)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if NativeBalanceClient.supportsProbe(chain) {
                EndpointCheck(chain: chain, endpoint: endpoint, cooling: cooldown > 0)
            }
            recovery
        }.font(.system(size: 12)).controlSize(.small)
        .interactionFrame("assets.rpc." + String(chain.id))
        .task(id: [String(model.networkSessionReady), String(issue.lastAttempt.timeIntervalSinceReferenceDate), endpoint]) {
            cooldown = 0
            while model.networkSessionReady && !Task.isCancelled {
                let seconds = await model.gate.cooldown(for: [endpoint])
                guard !Task.isCancelled else { return }
                cooldown = seconds
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    @ViewBuilder private var recovery: some View {
        if chain.family == .sui, !chain.isTestnet {
            let url = suiEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
            DisclosureGroup(L("balance.sui_change")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("balance.sui_detail")).foregroundStyle(.secondary)
                    WalletInput(L("balance.sui_url"), text: $suiEndpoint).disabled(model.busy)
                    Button(L("balance.sui_save")) {
                        Task { await model.changeAssetProvider(chain, suiGraphQL: url) }
                    }.disabled(!model.ready || model.discovering || url.isEmpty || url == chain.rpcURL)
                }
            }
        } else if chain.id == 1, chain.isEVM, !chain.isTestnet, chain.rpcURL != EVMNetworkSupport.ethereumPublicNode {
            HStack {
                Text(L("balance.change_detail")).foregroundStyle(.secondary)
                Spacer()
                Button(L("balance.change_rpc")) { Task { await model.changeAssetProvider(chain) } }
                    .disabled(!model.ready || model.discovering)
            }
        } else if let url = chain.alternateBalanceURL, url != chain.rpcURL, let host = URL(string: url)?.host {
            HStack {
                Text(L("balance.provider_detail", chain.symbol, host)).foregroundStyle(.secondary)
                Spacer()
                Button(endpoint == url ? L("balance.provider_reset", chain.symbol) : L("balance.provider_use", chain.symbol)) {
                    Task { await model.changeAssetProvider(chain) }
                }.disabled(!model.ready || model.discovering)
            }
        }
    }
}
