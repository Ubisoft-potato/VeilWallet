import SwiftUI
import WalletCore

struct NativeSendView: View {
    @EnvironmentObject private var model: AppModel
    @ViewState private var recipient = ""
    @ViewState private var amount = ""
    @ViewState private var memo = ""
    @ViewState private var gasPrice = ""
    @ViewState private var feeTarget = "6"
    @ViewState private var customRate = ""
    @ViewState private var useMax = false
    @ViewState private var feeAccepted = false
    @ViewState private var rates: [Int: String] = [:]
    @ViewState private var loadingFees = false
    @ViewState private var inventory: BitcoinCoins?
    @ViewState private var selectedCoins: Set<UnspentOutput>?
    @ViewState private var managingCoins = false
    @ViewState private var password = ""
    @ViewState private var plan: NativeTransferPlan?
    @ViewState private var error: String?
    @ViewState private var hash: String?
    @ViewState private var busy = false
    init(initialDraft: TransferDraft? = nil) {
        _recipient = ViewState(initialValue: initialDraft?.recipient ?? ""); _amount = ViewState(initialValue: initialDraft?.amount ?? ""); _memo = ViewState(initialValue: initialDraft?.memo ?? "")
    }
    var body: some View {
        SheetFrame(title: managingCoins ? L("btc.coins.title") : L("message.send_43b7b608") + model.chain.symbol,
                   subtitle: managingCoins ? L("btc.coins.scope") : model.chain.name + L("message.local_signing_and_tor_broadcast"),
                   width: bitcoin ? 650 : 580) {
            if bitcoin && managingCoins {
                BitcoinCoinPicker(inventory: $inventory, selection: $selectedCoins, recipient: recipient,
                                  amount: useMax ? nil : amount, rate: rateText) { managingCoins = false }
            } else { sendForm }
        }
        .onChange(of: model.account) { _, _ in resetCoins() }
        .onChange(of: model.chain) { old, new in
            if managingCoins && old.id == new.id && bitcoin {
                // Switching the endpoint inside the picker keeps the exact
                // selection. The picker checks it against the new response.
                rates = [:]
            } else { resetCoins() }
        }
        .onChange(of: model.walletID) { _, _ in resetCoins() }
        .onDisappear { password = ""; plan = nil; inventory = nil; selectedCoins = nil }
    }
    private func resetCoins() {
        guard bitcoin || managingCoins || inventory != nil || selectedCoins != nil else { return }
        password = ""; plan = nil; inventory = nil; rates = [:]; managingCoins = false; feeAccepted = false
        if selectedCoins != nil { selectedCoins = []; error = L("btc.coins.changed") }
    }
    private var rateText: String? { feeTarget == "custom" ? customRate : rates[Int(feeTarget) ?? 0] }
    @ViewBuilder private var sendForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if bitcoin { TradeAvailability() }
                if !bitcoin || plan == nil {
                    FieldLabel(title: L("message.receiving_address_check_the_network_and_full_address")) { WalletInput(L("message.receiving_address"), text: $recipient).disabled(plan != nil || busy) }
                    if model.chain.family == .tron { TradeAmount(amount: $amount, token: nil).disabled(plan != nil || busy) }
                    else if bitcoin { bitcoinFields.disabled(plan != nil || busy) }
                    else { FieldLabel(title: L("message.amount_to_send")) { WalletInput("0.00", text: $amount).disabled(plan != nil || busy) } }
                }
                if model.chain.family == .cosmos {
                    FieldLabel(title: L("message.memo_exchanges_may_require_it_published_on_chain")) { WalletInput(L("message.optional_up_to_256_bytes"), text: $memo).disabled(plan != nil || busy) }
                    FieldLabel(title: L("message.gas_price") + (model.chain.denomination ?? L("message.base_units")) + "/Gas") { WalletInput(L("message.leave_blank_to_query_the_node_enter_manually_if_unavailable"), text: $gasPrice).disabled(plan != nil || busy) }
                }
                if let plan {
                    Panel(padding: 16) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(L("message.send_39d6f115") + Ethereum.formatUnits(plan.amount, decimals: model.chain.decimals, precision: model.chain.decimals) + " " + model.chain.symbol)
                            if let fee = plan.bitcoinFee {
                                bitcoinReview(plan, fee: fee)
                            } else {
                                Text(L("message.fee_budget") + Ethereum.formatUnits(plan.feeBudget, decimals: model.chain.decimals, precision: model.chain.decimals) + " " + model.chain.symbol)
                            }
                            Text(L("message.from") + plan.sender).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                            Text(L("message.to") + plan.recipient).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                            ForEach(plan.details, id: \.self) { detail in Text(LS(detail)).font(.system(size: 11)).foregroundStyle(.secondary) }
                            Text(L("message.the_preview_expires_in_90_seconds_balance_sequence_or_utxos")).font(.system(size: 10)).foregroundStyle(.secondary)
                        }.fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }.frame(height: plan == nil ? (bitcoin ? TradeLayout.height(reserving: 270) : model.chain.family == .cosmos ? 380 : 235) : TradeLayout.height(reserving: hash == nil ? 350 : 450))
        ErrorText(text: error)
        if let hash { SavedTransactionPanel(hash: hash) }
        else {
            TradeWindow(start: plan?.reviewStart, expired: { plan?.isExpired == true }) { expired in
                if plan?.bitcoinFee?.highFee == true && !expired {
                    Toggle(L("btc.confirm_fee"), isOn: $feeAccepted).disabled(busy)
                }
                if plan != nil && !expired { WalletSecureInput(L("message.enter_password"), text: $password).disabled(busy) }
                HStack {
                    if plan != nil { Button(L("message.edit_and_rebuild")) { plan = nil; password = ""; error = nil; feeAccepted = false }.disabled(busy) }
                    Spacer()
                    if busy { ProgressView().controlSize(.small) }
                    Button(plan == nil || expired ? L("message.build_transfer_preview") : L("message.confirm_sign_and_send")) {
                        if expired { plan = nil; password = ""; feeAccepted = false }
                        execute()
                    }.buttonStyle(PrimaryButton()).disabled(busy || loadingFees || !model.ready || !validDraft || (!expired && plan != nil && (password.isEmpty || (plan?.bitcoinFee?.highFee == true && !feeAccepted))))
                }
            }
        }
    }
    private var bitcoin: Bool { model.chain.family == .bitcoin }
    private var validDraft: Bool {
        !recipient.isEmpty && (!amount.isEmpty || (bitcoin && useMax)) &&
            (!bitcoin || (selectedCoins?.isEmpty != true && (feeTarget != "custom" || !customRate.isEmpty)))
    }
    private var feeOptions: [WalletChoice] {
        [(2, L("btc.fast")), (6, L("btc.normal")), (24, L("btc.economy"))].map { target, label in
            let rate = rates[target].map { " · " + $0 + " sat/vB" } ?? ""
            return WalletChoice(id: String(target), title: label + rate)
        } + [WalletChoice(id: "custom", title: L("btc.custom"))]
    }
    @ViewBuilder private var bitcoinFields: some View {
        if let host = URL(string: model.chain.rpcURL)?.host {
            Text(L("btc.active_provider", host)).font(.caption).foregroundStyle(.secondary)
        }
        if !useMax {
            FieldLabel(title: L("message.amount_to_send")) { WalletInput("0.00", text: $amount) }
        }
        Toggle(selectedCoins == nil ? L("btc.max") : L("btc.coins.max"), isOn: $useMax)
        if useMax && selectedCoins == nil { Text(L("btc.max_hint")).font(.callout).foregroundStyle(.secondary) }
        Button {
            error = nil
            managingCoins = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "square.stack.3d.up").foregroundStyle(Color.veilAccent)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("btc.coins.title")).font(.system(size: 13, weight: .semibold))
                    if let selectedCoins {
                        Text(L("btc.coins.exact", selectedCoins.count, satDigits(selectedCoins.reduce(0) { $0 + $1.value })))
                            .font(.callout).monospacedDigit().foregroundStyle(Color.veilAccent)
                    } else if let inventory {
                        Text(L("btc.coins.balance", inventory.available.count, satDigits(inventory.availableValue)))
                            .font(.callout).foregroundStyle(.secondary)
                    } else {
                        Text(L("btc.coins.read_hint")).font(.callout).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Pill(text: selectedCoins == nil ? L("btc.coins.auto") : L("btc.coins.manual"))
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }.padding(13).contentShape(Rectangle())
        }.buttonStyle(RowButtonStyle(selected: selectedCoins != nil, filled: true))
            .disabled(loadingFees)
        if let inventory {
            BitcoinLocalEstimate(inventory: inventory, selection: selectedCoins, recipient: recipient,
                                 amount: useMax ? nil : amount, rate: rateText)
        }
        WalletChoiceField(title: L("btc.fee_target"), selection: $feeTarget, options: feeOptions)
        if feeTarget == "custom" {
            FieldLabel(title: L("btc.custom_units")) { WalletInput("1.25", text: $customRate) }
            Text(L("btc.custom_hint")).font(.callout).foregroundStyle(.secondary)
        } else {
            HStack {
                Button(L("message.read_node_fee_rate")) { refreshFees() }.disabled(loadingFees || !model.ready)
                if loadingFees { ProgressView().controlSize(.small) }
            }
            Text(L("btc.estimate_hint")).font(.callout).foregroundStyle(.secondary)
        }
    }
    @ViewBuilder private func bitcoinReview(_ plan: NativeTransferPlan, fee: BitcoinFeeSummary) -> some View {
        ReviewDetail(L("btc.miner_fee"), L("btc.fee_value", satDigits(plan.feeBudget), Ethereum.formatUnits(plan.feeBudget, decimals: 8)))
        ReviewDetail(L("btc.total"), Ethereum.formatUnits(plan.amount + plan.feeBudget, decimals: 8) + " BTC")
        ReviewDetail(L("btc.rate_size"), L("btc.rate_value", fee.rate, fee.vbytes))
        ReviewDetail(L("btc.inputs_change"), L("btc.inputs_value", fee.inputCount, satDigits(fee.change)))
        DisclosureGroup {
            ForEach(fee.inputs) { coin in
                ReviewDetail(L("btc.coins.sats", satDigits(coin.value)), coin.id)
            }
        } label: {
            Text(L("btc.coins.inputs", fee.manual ? L("btc.coins.manual") : L("btc.coins.auto"), satDigits(fee.inputTotal)))
        }
        if fee.inputCount > 1 { Text(L("btc.coins.link")).foregroundStyle(.orange) }
        if fee.uneconomic > 0 { Text(L("btc.coins.uneconomic", fee.uneconomic)).foregroundStyle(.orange) }
        if fee.extraFee > 0 { Text(L("btc.remainder", fee.extraFee)).foregroundStyle(.orange) }
        if fee.excluded > 0 { Text(L("btc.excluded", fee.excluded)).foregroundStyle(.orange) }
        if fee.change == 0 { Text(L("btc.no_change")).foregroundStyle(.secondary) }
        if fee.highFee { Text(L("btc.high_fee")).foregroundStyle(.orange) }
    }
    private func refreshFees() {
        let client = model.nativeClient(), session = model.epoch, chain = model.chainID
        loadingFees = true; error = nil; rates = [:]
        Task {
            defer { loadingFees = false }
            do {
                let result = try await client.bitcoinFeeEstimates()
                guard model.epoch == session, model.chainID == chain, plan == nil, !busy else { return }
                rates = result
            } catch {
                if model.epoch == session, model.chainID == chain, plan == nil, !busy { self.error = error.localizedDescription }
            }
        }
    }
    private func execute() {
        busy = true; error = nil
        let chain = model.chainID, wallet = model.walletID, account = model.profileID
        let started = Date(), session = model.epoch, reviewed = plan
        Task {
            defer { busy = false; password = "" }
            do {
                if let reviewed { hash = try await model.sendNative(plan: reviewed, password: password) }
                else {
                    let choice: BitcoinFeeChoice = feeTarget == "custom" ? .custom(customRate) : .target(Int(feeTarget) ?? 0)
                    let prepared = try await model.prepareNative(recipient: recipient, amount: amount, memo: memo,
                                                                 gasPrice: gasPrice.isEmpty ? nil : gasPrice,
                                                                 bitcoinFee: choice, sendMax: bitcoin && useMax,
                                                                 bitcoinInputs: bitcoin ? selectedCoins : nil)
                    guard model.unlocked, model.epoch == session, model.chainID == chain, model.walletID == wallet, model.profileID == account else { return }
                    if let fee = prepared.bitcoinFee, let target = Int(feeTarget) { rates[target] = fee.rate }
                    feeAccepted = false
                    plan = prepared
                }
            } catch {
                self.error = error.localizedDescription
                if let reviewed, let wallet {
                    do {
                        hash = try await model.savedNativeTransactionHash(matching: reviewed, walletID: wallet, since: started, operation: session)
                        if hash != nil { self.error = L("message.the_signed_transaction_is_saved_submission_remains_unverified_look_up") + error.localizedDescription }
                    } catch { self.error = L("message.the_local_transaction_archive_could_not_be_verified_check_existing") }
                }
            }
        }
    }
}
