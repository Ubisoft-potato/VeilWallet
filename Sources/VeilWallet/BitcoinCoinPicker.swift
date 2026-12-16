import SwiftUI
import WalletCore
import BigInt

func satDigits(_ value: BigUInt) -> String {
    String(value).replacingOccurrences(of: #"(?<=\d)(?=(\d{3})+$)"#, with: ",", options: .regularExpression)
}

struct BitcoinCoinPicker: View {
    @EnvironmentObject private var model: AppModel
    @Binding var inventory: BitcoinCoins?
    @Binding var selection: Set<UnspentOutput>?
    let recipient: String
    let amount: String?
    let rate: String?
    let done: () -> Void
    var probe: ((UnspentOutput) -> String?)?

    @ViewState private var query = ""
    @ViewState private var filter = "all"
    @ViewState private var ascending = false
    @ViewState private var expanded: String?
    @ViewState private var loading = false
    @ViewState private var saving = false
    @ViewState private var refresh: UUID?
    @ViewState private var error: String?
    @ViewState var readFailure: String?

    private var options: [WalletChoice] {
        [.init(id: "all", title: L("btc.coins.all")),
         .init(id: "available", title: L("btc.coins.available")),
         .init(id: "selected", title: L("btc.coins.selected")),
         .init(id: "frozen", title: L("btc.coins.frozen")),
         .init(id: "pending", title: L("btc.coins.pending")),
         .init(id: "reserved", title: L("btc.coins.reserved"))]
    }

    private func visible(_ coins: BitcoinCoins) -> [UnspentOutput] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: ",", with: "")
        let rows = coins.outputs.filter { coin in
            switch filter {
            case "available" where coins.state(of: coin) != .available: return false
            case "selected" where selection?.contains(coin) != true: return false
            case "frozen" where coins.state(of: coin) != .frozen: return false
            case "pending" where coins.state(of: coin) != .pending: return false
            case "reserved" where coins.state(of: coin) != .reserved: return false
            default: return term.isEmpty || coin.id.contains(term) || String(coin.value).contains(term)
            }
        }
        return ascending ? Array(rows.reversed()) : rows
    }

    var body: some View {
        let rows = inventory.map(visible) ?? []
        let missing = (selection ?? []).subtracting(inventory?.available ?? [])
        let invalid = selection?.isEmpty == true || !missing.isEmpty
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    if let inventory {
                        Text(L("btc.coins.balance", inventory.available.count, satDigits(inventory.availableValue)))
                            .font(.system(size: 16, weight: .semibold)).monospacedDigit()
                        Text(L("btc.coins.updated", inventory.outputs.count, walletDate(inventory.fetchedAt, date: .omitted, time: .standard)))
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(L("btc.coins.read_hint")).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if loading { ProgressView().controlSize(.small) }
                if let inventory, !loading {
                    let add = rows.lazy.filter { inventory.state(of: $0) == .available && selection?.contains($0) != true }
                        .prefix(BitcoinCoins.limit + 1)
                    if !missing.isEmpty {
                        Button(L("btc.coins.drop_changed", missing.count)) { selection?.subtract(missing) }
                            .interactionFrame("coins.drop")
                    } else if !add.isEmpty && add.count + (selection?.count ?? 0) <= BitcoinCoins.limit {
                        Button(L("btc.coins.pick_all", add.count)) { selection = (selection ?? []).union(add) }
                            .disabled(saving).interactionFrame("coins.batch")
                    }
                }
                IconButton(symbol: "arrow.clockwise", title: L("btc.coins.refresh")) { refresh = UUID() }
                    .disabled(loading || !model.ready || saving)
            }
            HStack(spacing: 8) {
                ListSearch(prompt: L("btc.coins.search"), text: $query).interactionFrame("coins.search")
                WalletChoiceField(title: L("btc.coins.filter"), selection: $filter, options: options, showTitle: false)
                    .frame(width: 146)
                IconButton(symbol: ascending ? "arrow.up" : "arrow.down",
                           title: ascending ? L("btc.coins.descending") : L("btc.coins.ascending")) { ascending.toggle() }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    if let readFailure {
                        ErrorText(text: readFailure)
                        if inventory != nil { Text(L("btc.coins.stale")).font(.callout).foregroundStyle(.orange) }
                        if let alternate = model.chain.alternateBalanceURL, alternate != model.chain.rpcURL {
                            Panel(padding: 14) {
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(L("btc.coins.recovery")).font(.headline)
                                    Text(L("btc.provider_scope")).font(.callout).foregroundStyle(.secondary)
                                    EndpointCheck(chain: model.chain, endpoint: alternate, acceptBitcoin: {
                                        switchNode(alternate)
                                    })
                                }.fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if let inventory {
                        if rows.isEmpty {
                            Text(inventory.outputs.isEmpty ? L("btc.coins.empty") : L("btc.coins.no_matches"))
                                .foregroundStyle(.secondary).padding(.vertical, 24)
                        }
                        ForEach(rows) { coin in
                            coinRow(coin, state: inventory.state(of: coin))
                        }
                    } else if !loading && !model.ready { TradeAvailability() }
                }.padding(.vertical, 2)
            }
            .id(filter + query + String(ascending) + String(readFailure != nil))
            .disabled(loading || saving)
            Text(L("btc.coins.hint")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .frame(height: TradeLayout.height(reserving: error == nil ? 315 : 390))
        .task(id: refresh) {
            if inventory == nil || refresh != nil { await load() }
        }
        ErrorText(text: error)
        VStack(alignment: .leading, spacing: 9) {
            if invalid {
                Text(selection?.isEmpty == true ? L("btc.coins.limit") : L("btc.coins.changed")).foregroundStyle(.orange)
            } else if let inventory, let selection {
                BitcoinLocalEstimate(inventory: inventory, selection: selection, recipient: recipient, amount: amount, rate: rate)
            }
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if let selection {
                        Text(L("btc.coins.count", selection.count, BitcoinCoins.limit)).font(.callout).foregroundStyle(.secondary)
                        Text(L("btc.coins.sats", satDigits(selection.reduce(BigUInt(0)) { $0 + $1.value })))
                            .font(.system(size: 16, weight: .semibold)).monospacedDigit()
                    } else {
                        Text(L("btc.coins.auto")).font(.headline)
                        Text(L("btc.coins.pick_hint")).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                if selection != nil {
                    Button(L("btc.coins.reset")) { selection = nil; filter = "all"; error = nil }
                        .interactionFrame("coins.reset")
                }
                Button(L("btc.coins.done"), action: done)
                    .buttonStyle(PrimaryButton()).disabled(invalid || saving || (loading && selection != nil))
                    .interactionFrame("coins.done")
            }
        }
    }

    @ViewBuilder private func coinRow(_ coin: UnspentOutput, state: BitcoinCoins.State) -> some View {
        let picked = selection?.contains(coin) == true
        let blocked = state != .available
        let capped = !picked && (selection?.count ?? 0) >= BitcoinCoins.limit
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    if blocked && !picked {
                        expanded = expanded == coin.id ? nil : coin.id
                        return
                    }
                    var chosen = selection ?? []
                    if picked { chosen.remove(coin) } else { chosen.insert(coin) }
                    selection = chosen
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: picked ? "checkmark.circle.fill" : blocked ? "minus.circle" : "circle")
                            .font(.system(size: 17)).foregroundStyle(picked ? Color.veilAccent : .secondary)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 10) {
                                Text(L("btc.coins.sats", satDigits(coin.value))).font(.system(size: 14, weight: .semibold))
                                Text(Ethereum.formatUnits(coin.value, decimals: 8) + " BTC")
                                    .font(.system(size: 11)).foregroundStyle(.secondary)
                            }.monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
                            Text(String(coin.txid.prefix(10)) + "…" + String(coin.txid.suffix(8)) + ":" + String(coin.index))
                                .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        badge(state)
                    }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
                }.buttonStyle(RowButtonStyle(selected: picked, filled: true))
                    .disabled(!blocked && capped).optionalInteractionFrame(probe?(coin))
                    .help(!blocked && capped ? L("btc.coins.limit") : coin.id)
                    .accessibilityValue(picked ? L("btc.coins.selected") : "")
                if state == .available || state == .frozen || state == .pending {
                    IconButton(symbol: state == .frozen ? "lock.fill" : "lock.open",
                               title: state == .frozen ? L("btc.coins.thaw") : L("btc.coins.freeze")) {
                        changeFreeze(coin, frozen: state != .frozen)
                    }.disabled(picked || model.busy)
                }
                IconButton(symbol: expanded == coin.id ? "chevron.up" : "chevron.down", title: L("btc.coins.details")) {
                    expanded = expanded == coin.id ? nil : coin.id
                }
            }
            if expanded == coin.id {
                VStack(alignment: .leading, spacing: 5) {
                    Text(coin.id).textSelection(.enabled).font(.system(size: 11, design: .monospaced))
                    Text(Ethereum.formatUnits(coin.value, decimals: 8) + " BTC · " +
                         (coin.confirmed ? L("btc.coins.confirmed") : L("btc.coins.pending")))
                        .foregroundStyle(.secondary).font(.callout)
                }.padding(.horizontal, 12).padding(.bottom, 10)
            }
        }
    }

    @ViewBuilder private func badge(_ state: BitcoinCoins.State) -> some View {
        switch state {
        case .available: Pill(text: L("btc.coins.available"), color: .veilGreen)
        case .reserved: Pill(text: L("btc.coins.reserved"), color: .orange)
        case .pending: Pill(text: L("btc.coins.pending"), color: .orange)
        case .frozen: Pill(text: L("btc.coins.frozen"))
        case .zero: Pill(text: L("btc.coins.zero"), color: .secondary)
        }
    }

    private func load() async {
        guard model.ready, let account = model.account else { return }
        let session = model.epoch, wallet = model.walletID, chain = model.chain
        loading = true; error = nil; readFailure = nil
        defer { loading = false }
        do {
            let result = try await model.nativeClient().bitcoinCoins(account: account)
            guard !Task.isCancelled, model.epoch == session, model.walletID == wallet,
                  model.chain == chain, model.account == account else { return }
            inventory = result
        } catch {
            guard !Task.isCancelled, model.epoch == session else { return }
            readFailure = error.localizedDescription
        }
    }

    private func switchNode(_ endpoint: String) {
        let old = model.chain, session = model.epoch
        guard !saving, !loading, model.ready, old.family == .bitcoin, endpoint == old.alternateBalanceURL else { return }
        saving = true; error = nil
        Task {
            defer { saving = false }
            do {
                try await model.persistEndpoint(endpoint, replacing: old)
                inventory = nil; readFailure = nil
                refresh = UUID()
            } catch {
                if model.epoch == session { self.error = error.localizedDescription }
            }
        }
    }

    private func changeFreeze(_ coin: UnspentOutput, frozen: Bool) {
        guard let inventory, !saving, !loading else { return }
        saving = true; error = nil
        Task {
            defer { saving = false }
            do {
                try await model.setBitcoinFrozen(coin, frozen: frozen)
                self.inventory = BitcoinCoins(outputs: inventory.outputs, reserved: model.reservedUTXOInputs,
                                              frozen: model.frozenBitcoinOutputs, fetchedAt: inventory.fetchedAt)
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct BitcoinLocalEstimate: View {
    @EnvironmentObject private var model: AppModel
    let inventory: BitcoinCoins
    let selection: Set<UnspentOutput>?
    let recipient: String
    let amount: String?
    let rate: String?
    @ViewState private var detail: String?
    @ViewState private var warning = false

    private struct Request: Equatable {
        let selection: Set<UnspentOutput>?
        let recipient: String
        let amount: String?
        let rate: String?
        let date: Date
        let available: BigUInt
        let language: WalletLanguage
    }

    var body: some View {
        let request = Request(selection: selection, recipient: recipient, amount: amount, rate: rate,
                              date: inventory.fetchedAt, available: inventory.availableValue, language: WalletLanguage.current)
        Text(detail ?? L("btc.coins.estimate_hint"))
            .font(.callout).monospacedDigit().foregroundStyle(warning ? Color.orange : .secondary)
            .fixedSize(horizontal: false, vertical: true)
            .task(id: request) {
                detail = nil; warning = false
                guard let profile = model.account?.profile, !recipient.isEmpty, let rate, !rate.isEmpty,
                      amount?.isEmpty != true else { return }
                do {
                    try await Task.sleep(for: .milliseconds(120))
                    let result = try await inventory.estimate(profile: profile, recipient: recipient, amount: amount,
                                                              rate: rate, selected: selection)
                    guard !Task.isCancelled else { return }
                    detail = L("btc.coins.estimate", satDigits(result.amount), satDigits(result.fee), satDigits(result.summary.change))
                    warning = result.summary.highFee || result.summary.extraFee > 0 || result.summary.uneconomic > 0
                } catch {
                    guard !Task.isCancelled else { return }
                    warning = true; detail = error.localizedDescription
                }
            }
    }
}
