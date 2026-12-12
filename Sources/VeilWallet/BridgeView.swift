import SwiftUI
import WalletCore
import BigInt

extension AppModel {
    func bridgeClient() -> BridgeClient { BridgeClient(transport: TorTransport(gate: gate), chains: local.chains, isolation: isolationKey, noncePolicy: EVMNoncePolicy(activities: local.activities)) }
    func pendingBridgeApproval(source: BridgeDeployment) async throws -> String? {
        guard let sender = address, source.networkID == chainID else { throw WalletError.locked }
        let session = epoch, selected = walletID
        for item in activities where item.walletID == selected && item.isUnresolved && item.transaction?.sender == sender {
            let archive = try await store.transaction(id: item.id)
            guard !Task.isCancelled, session == epoch, ready, walletID == selected, chainID == source.networkID, address == sender else { throw WalletError.networkBlocked }
            if chain.isEVM, let call = archive.evm?.purpose.invocation, call.contract.lowercased() == source.tokenAddress.lowercased(),
               call.signature == "approve(address,uint256)", call.arguments.first?.lowercased() == source.contract.lowercased() { return item.hash }
            if chain.family == .tron, let call = archive.native?.contract, call.contract == source.tokenAddress, call.signature == "approve(address,uint256)",
               call.arguments.first?.lowercased() == (try TronAddress.evm(source.contract)).lowercased() { return item.hash }
        }
        return nil
    }
    func checkBridge(_ activity: Activity, destinationHash: String, searchRecent: Bool) async throws -> String {
        guard ready, let record = activity.bridge, activity.chainID == chainID,
              activities.contains(where: { $0.id == activity.id && $0.effectiveHash == activity.effectiveHash }) else { throw WalletError.networkBlocked }
        let selectedWallet = walletID, selectedChain = chainID, selection = profileID, operation = epoch
        let input = destinationHash.trimmingCharacters(in: .whitespacesAndNewlines)
        busy = true; defer { if operation == epoch { busy = false } }
        let result: BridgeStatus
        do {
            result = try await bridgeClient().status(record: record, sourceHash: activity.effectiveHash,
                                                     destinationHash: input.isEmpty ? nil : input, searchRecent: searchRecent)
        } catch {
            // A failed recheck must not leave a prior green delivery badge.
            if operation == epoch, unlocked, record.destinationVerified == true,
               let index = local.activities.firstIndex(where: { $0.id == activity.id && $0.effectiveHash == activity.effectiveHash }) {
                local.activities[index].bridge?.invalidateDelivery()
                try await saveLocal()
            }
            throw error
        }
        guard !Task.isCancelled, operation == epoch, networkSessionReady, walletID == selectedWallet,
              chainID == selectedChain, profileID == selection,
              let index = local.activities.firstIndex(where: { $0.id == activity.id && $0.effectiveHash == activity.effectiveHash })
        else { throw WalletError.networkBlocked }
        // The transaction phase belongs to the source chain only.
        local.activities[index].bridge = result.record
        try await saveLocal()
        return result.label
    }
}
struct BridgeQuoteDetails: View {
    let quote: BridgeQuote
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ReviewDetail(L("message.bridge_protocol"), quote.source.bridgeProtocol.name)
            ReviewDetail(L("message.pay_usdt"), Ethereum.formatUnits(quote.amount, decimals: quote.source.decimals, precision: 18))
            ReviewDetail(L("message.destination_recipient"), quote.recipient)
            ReviewDetail(L("message.estimated_usdt_received"), Ethereum.formatUnits(quote.expectedDestination, decimals: quote.destination.decimals, precision: 18))
            ReviewDetail(quote.absoluteMinimumEnforced ? L("message.on_chain_minimum_usdt_received") : L("message.minimum_estimate_at_current_rates_usdt"), Ethereum.formatUnits(quote.minimumDestination, decimals: quote.destination.decimals, precision: 18))
            if !quote.absoluteMinimumEnforced { Text(L("message.allbridge_enforces_a_slippage_ratio_administrator_fee_changes_can_alter")).font(.system(size: 11)).foregroundStyle(.orange) }
            ReviewDetail(L("message.message_fee") + quote.source.nativeSymbol, Ethereum.formatUnits(quote.nativeFee, decimals: quote.source.nativeDecimals, precision: 18))
            ReviewDetail(L("message.source_bridge_contract_spender"), quote.source.contract)
            ReviewDetail(L("message.source_destination_token"), quote.source.tokenAddress + " → " + quote.destination.tokenAddress)
        }
    }
}
extension WalletChoice {
    static func bridgeRoutes(on chainID: UInt64, chains: [Chain]) -> [Self] {
        BridgeCatalog.on(chainID).map { source in
            let destination = BridgeCatalog.destinations(for: source).first
            let name = chains.first { $0.id == destination?.networkID }?.name
            return WalletChoice(id: source.id, title: source.bridgeProtocol.name + (name.map { " → " + $0 } ?? ""))
        }
    }
}

struct BridgeView: View {
    @EnvironmentObject private var model: AppModel
    @ViewState private var sourceID = ""
    @ViewState private var approvalHash: String?
    @ViewState private var transferHash: String?
    @ViewState private var progress: String?
    private var target: Chain? { model.local.chains.first { $0.id == destination?.networkID } }
    private var ownDestination: String? {
        guard let target else { return nil }
        return model.wallet?.accounts(on: target).first(where: { $0.isBound })?.networkAddress
    }
    @ViewState private var recipient = ""
    @ViewState private var amount = ""
    @ViewState private var slippage = "50"
    @ViewState private var quote: BridgeQuote?
    @ViewState private var approval = false
    @ViewState private var plan: BridgeTransactionPlan?
    @ViewState private var error: String?
    @ViewState private var busy = false
    @ViewState private var task: Task<Void, Never>?
    private var destination: BridgeDeployment? { BridgeCatalog.find(sourceID).flatMap { BridgeCatalog.destinations(for: $0).first } }
    var body: some View {
        SheetFrame(title: L("message.bridge_usdt"), subtitle: model.chain.name + L("message.fixed_deployments_local_encoding_quotes_and_broadcast_through_tor")) {
            if let transferHash {
                SavedTransactionPanel(hash: transferHash)
                Text(L("bridge.saved_notice")).font(.caption).foregroundStyle(.orange)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        TradeAvailability(extraEndpoint: model.local.chains.first { $0.id == destination?.networkID }?.rpcURL)
                        if let target {
                            HStack(spacing: 10) {
                                AssetLogo(chain: model.chain, size: 28)
                                Text(model.chain.name)
                                Spacer()
                                Image(systemName: "arrow.right").foregroundStyle(Color.veilAccent)
                                Spacer()
                                Text(target.name)
                                AssetLogo(chain: target, size: 28)
                            }.font(.headline)
                        }
                        if let approvalHash {
                            Text(L("bridge.approval_saved")).font(.headline)
                            SavedTransactionPanel(hash: approvalHash)
                        }
                        if let quote { Panel(padding: 16) { BridgeQuoteDetails(quote: quote) } }
                        Group {
                            WalletChoiceField(title: L("message.direct_route"), selection: $sourceID,
                                              options: WalletChoice.bridgeRoutes(on: model.chainID, chains: model.local.chains))
                            if BridgeCatalog.find(sourceID)?.isTestnet == true {
                                Text(L("bridge.testnet_delivery_unverified")).font(.caption).foregroundStyle(.orange)
                            }
                            FieldLabel(title: L("message.full_receiving_address_on_the_destination_network")) {
                                WalletInput(destination?.networkID == TronAddress.chainID ? "T…" : "0x…", text: $recipient)
                                    .font(.system(size: 12, design: .monospaced))
                            }
                            if let ownDestination {
                                Button(L("message.use_this_wallet_s_destination_chain_account")) { recipient = ownDestination }
                            }
                            if let source = BridgeCatalog.find(sourceID), let token = try? source.token {
                                TradeAmount(amount: $amount, token: token)
                            }
                            TradeSlippage(value: $slippage)
                        }.disabled(busy || approvalHash != nil)
                    }
                }.frame(height: min(quote == nil && approvalHash == nil ? 410 : 540, TradeLayout.height(reserving: 355)))
                if approval && quote != nil { Text(L("message.sign_an_exact_amount_approval_first_reset_an_insufficient_nonzero")).font(.caption).foregroundStyle(.orange) }
                if let progress { Text(LS(progress)).font(.callout).foregroundStyle(.secondary) }
                ErrorText(text: error)
                TradeWindow(start: quote?.quotedAt, expired: { quote?.isExpired == true }) { expired in
                    ActionFlow {
                        if quote == nil || expired {
                            Button { perform(.quote) } label: {
                                Text(approvalHash == nil ? L("message.on_chain_quote") : L("bridge.check_approval")).frame(maxWidth: .infinity)
                            }.buttonStyle(PrimaryButton()).disabled(busy || !model.ready || recipient.isEmpty || amount.isEmpty)
                        } else {
                            Button(L("message.get_a_fresh_quote")) { perform(.quote) }.disabled(busy || !model.ready)
                        }
                        if busy { Button(L("action.cancel")) { task?.cancel() }; ProgressView().controlSize(.small) }
                        if quote != nil && !expired {
                            Button(approval ? L("message.preview_approval") : L("message.preview_bridge")) { perform(.preview) }
                                .buttonStyle(PrimaryButton()).disabled(expired || busy || !model.ready || model.wallet?.canSign != true)
                        }
                    }
                }
            }
        }.onAppear { sourceID = BridgeCatalog.on(model.chainID).first?.id ?? "" }
            .onChange(of: sourceID) { _, _ in clearQuote(); recipient = "" }
            .onChange(of: recipient) { _, _ in clearQuote() }.onChange(of: amount) { _, _ in clearQuote() }.onChange(of: slippage) { _, _ in clearQuote() }
            .onChange(of: model.walletID) { _, _ in reset() }
            .onChange(of: model.profileID) { _, _ in reset() }
            .onChange(of: model.chainID) { _, _ in reset() }
            .onChange(of: model.epoch) { _, _ in reset() }
            .onDisappear { task?.cancel() }
            .sheet(isPresented: Binding(get: { plan != nil }, set: { if !$0 { plan = nil } })) {
                if let plan {
                    let title = approval ? L("bridge.back_to_approval") : L("bridge.back_to_transfer")
                    switch plan {
                    case .evm(let preview): EVMReviewView(preview: preview, returnTitle: title, onSubmitted: submitted).environmentObject(model)
                    case .tron(let native): TronTransactionReviewView(plan: native, returnTitle: title, onSubmitted: submitted).environmentObject(model)
                    }
                }
            }
    }
    private func clearQuote() { quote = nil; approval = false; error = nil; progress = nil }
    private func reset() {
        task?.cancel(); plan = nil; approvalHash = nil; transferHash = nil; clearQuote()
        recipient = ""; amount = ""; sourceID = BridgeCatalog.on(model.chainID).first?.id ?? ""
    }
    private func submitted(_ hash: String) {
        if approval { approvalHash = hash } else { transferHash = hash }
        quote = nil
    }
    private enum Stage { case quote, preview }
    private func perform(_ stage: Stage) {
        guard !busy, let sender = model.address, let destination, let source = BridgeCatalog.find(sourceID), source.networkID == model.chainID else { return }
        let wallet = model.walletID, chain = model.chainID, session = model.epoch, profile = model.profileID
        let current = { !Task.isCancelled && session == model.epoch && model.ready && wallet == model.walletID && chain == model.chainID && profile == model.profileID && sender == model.address }
        busy = true; error = nil; progress = nil
        task = Task {
            defer { busy = false }
            do {
                guard current() else { return }
                if stage == .quote {
                    clearQuote()
                    if let approvalHash {
                        let status = try await (model.chain.isEVM ? model.checkDexApproval(hash: approvalHash) : model.checkTronDexApproval(hash: approvalHash))
                        guard current() else { return }
                        switch status {
                        case .waiting: progress = L("bridge.waiting_approval"); return
                        case .stopped: self.approvalHash = nil; progress = L("bridge.approval_failed"); return
                        case .ready: self.approvalHash = nil
                        }
                    }
                    if let pending = try await model.pendingBridgeApproval(source: source) {
                        guard current() else { return }
                        approvalHash = pending; progress = L("bridge.waiting_approval"); return
                    }
                    guard current(), let bp = UInt32(slippage) else { throw WalletError.invalid(L("message.slippage_must_be_an_integer_number_of_basis_points")) }
                    let client = model.bridgeClient()
                    let result = try await client.quote(sourceID: source.id, destinationID: destination.id, sender: sender, recipient: recipient, amount: amount, slippageBP: bp)
                    let needs = try await client.needsApproval(result)
                    guard current() else { return }
                    quote = result; approval = needs
                } else if let quote {
                    let client = model.bridgeClient()
                    let result = try await (approval ? client.prepareApproval(quote) : client.prepareTransfer(quote))
                    guard current() else { return }
                    plan = result
                }
            } catch { if current() { self.error = error.localizedDescription } }
        }
    }
}
struct BridgeActivityView: View {
    let activity: Activity
    @EnvironmentObject private var model: AppModel
    @ViewState private var destinationHash = ""
    @ViewState private var feedback: String?
    @ViewState private var checking = false
    private func check(search: Bool) {
        checking = true; error = nil; feedback = nil
        Task {
            defer { checking = false }
            do {
                feedback = try await model.checkBridge(activity, destinationHash: destinationHash, searchRecent: search)
                destinationHash = ""
            } catch { self.error = error.localizedDescription }
        }
    }
    @ViewState private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let bridge = activity.bridge {
                let destination = BridgeCatalog.find(bridge.destinationID)
                if let destination, let network = model.local.chains.first(where: { $0.id == destination.networkID }) {
                    ReviewDetail(L("bridge.destination"), network.name)
                    if bridge.delivered(for: activity.effectiveHash), let units = bridge.receivedAmount.flatMap({ BigUInt($0) }) {
                        ReviewDetail(L("bridge.received"), Ethereum.formatUnits(units, decimals: destination.decimals, precision: destination.decimals) + " USDT")
                    }
                }
                ReviewDetail(L("message.destination_recipient"), bridge.recipient)
                if let guid = bridge.guid { ReviewDetail(L("message.bridge_guid"), guid) }
                if let hash = bridge.destinationHash { ReviewDetail(L("message.destination_transaction_hash"), hash) }
                FieldLabel(title: L("bridge.hash_input")) {
                    WalletInput(L("message.when_provided_the_destination_rpc_verifies_the_guid_recipient_and"), text: $destinationHash).disabled(checking)
                }
                HStack {
                    Button(L("message.verify_bridge_receipt_through_tor")) { check(search: false) }
                    if let destination, destination.networkID != TronAddress.chainID, !bridge.delivered(for: activity.effectiveHash) {
                        Button(L("bridge.find_recent")) { check(search: true) }.disabled(!destinationHash.isEmpty)
                    }
                    if checking { ProgressView().controlSize(.small) }
                }.disabled(!model.ready || checking)
                if let feedback, !bridge.delivered(for: activity.effectiveHash) { Text(LS(feedback)).font(.callout) }
                Text(L("bridge.verification_scope")).font(.system(size: 11)).foregroundStyle(.secondary)
                ErrorText(text: error)
            }
        }
    }
}
