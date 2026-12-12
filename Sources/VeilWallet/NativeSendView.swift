import SwiftUI
import WalletCore

struct NativeSendView: View {
    @EnvironmentObject private var model: AppModel
    @ViewState private var recipient = ""
    @ViewState private var amount = ""
    @ViewState private var memo = ""
    @ViewState private var gasPrice = ""
    @ViewState private var password = ""
    @ViewState private var plan: NativeTransferPlan?
    @ViewState private var error: String?
    @ViewState private var hash: String?
    @ViewState private var busy = false
    init(initialDraft: TransferDraft? = nil) {
        _recipient = ViewState(initialValue: initialDraft?.recipient ?? ""); _amount = ViewState(initialValue: initialDraft?.amount ?? ""); _memo = ViewState(initialValue: initialDraft?.memo ?? "")
    }
    var body: some View {
        SheetFrame(title: L("message.send_43b7b608") + model.chain.symbol, subtitle: model.chain.name + L("message.local_signing_and_tor_broadcast")) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    FieldLabel(title: L("message.receiving_address_check_the_network_and_full_address")) { WalletInput(L("message.receiving_address"), text: $recipient).disabled(plan != nil || busy) }
                    if model.chain.family == .tron { TradeAmount(amount: $amount, token: nil).disabled(plan != nil || busy) }
                    else { FieldLabel(title: L("message.amount_to_send")) { WalletInput("0.00", text: $amount).disabled(plan != nil || busy) } }
                    if model.chain.family == .cosmos {
                        FieldLabel(title: L("message.memo_exchanges_may_require_it_published_on_chain")) { WalletInput(L("message.optional_up_to_256_bytes"), text: $memo).disabled(plan != nil || busy) }
                        FieldLabel(title: L("message.gas_price") + (model.chain.denomination ?? L("message.base_units")) + "/Gas") { WalletInput(L("message.leave_blank_to_query_the_node_enter_manually_if_unavailable"), text: $gasPrice).disabled(plan != nil || busy) }
                    }
                    if let plan {
                        Panel(padding: 16) {
                            VStack(alignment: .leading, spacing: 12) {
                                Text(L("message.send_39d6f115") + Ethereum.formatUnits(plan.amount, decimals: model.chain.decimals, precision: model.chain.decimals) + " " + model.chain.symbol)
                                Text(L("message.fee_budget") + Ethereum.formatUnits(plan.feeBudget, decimals: model.chain.decimals, precision: model.chain.decimals) + " " + model.chain.symbol)
                                Text(L("message.from") + plan.sender).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                                Text(L("message.to") + plan.recipient).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                                ForEach(plan.details, id: \.self) { detail in Text(LS(detail)).font(.system(size: 11)).foregroundStyle(.secondary) }
                                Text(L("message.the_preview_expires_in_90_seconds_balance_sequence_or_utxos")).font(.system(size: 10)).foregroundStyle(.secondary)
                            }.fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }.frame(height: plan == nil ? (model.chain.family == .cosmos ? 380 : 235) : TradeLayout.height(reserving: hash == nil ? 350 : 450))
            ErrorText(text: error)
            if let hash { SavedTransactionPanel(hash: hash) }
            else {
                TradeWindow(start: plan?.reviewStart, expired: { plan?.isExpired == true }) { expired in
                    if plan != nil && !expired { WalletSecureInput(L("message.enter_password"), text: $password).disabled(busy) }
                    HStack {
                        if plan != nil { Button(L("message.edit_and_rebuild")) { plan = nil; password = ""; error = nil }.disabled(busy) }
                        Spacer()
                        if busy { ProgressView().controlSize(.small) }
                        Button(plan == nil || expired ? L("message.build_transfer_preview") : L("message.confirm_sign_and_send")) {
                            if expired { plan = nil; password = "" }
                            execute()
                        }.buttonStyle(PrimaryButton()).disabled(busy || !model.ready || recipient.isEmpty || amount.isEmpty || (!expired && plan != nil && password.isEmpty))
                    }
                }
            }
        }.onDisappear { password = ""; plan = nil }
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
                    let prepared = try await model.prepareNative(recipient: recipient, amount: amount, memo: memo, gasPrice: gasPrice.isEmpty ? nil : gasPrice)
                    guard model.unlocked, model.chainID == chain, model.walletID == wallet, model.profileID == account else { return }; plan = prepared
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
