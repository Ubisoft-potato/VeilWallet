import AppKit
import SwiftUI
import WalletCore
import BigInt

enum TradeLayout {
    @MainActor static func height(reserving space: CGFloat = 320) -> CGFloat {
        min(540, max(240, (NSScreen.main?.visibleFrame.height ?? 820) - space))
    }
}

struct TradeAmount: View {
    @EnvironmentObject private var model: AppModel
    @Binding var amount: String
    let token: Token?
    @FocusState private var amountFocused: Bool
    private var snapshot: AssetBalanceSnapshot? {
        guard let wallet = model.walletID, let account = model.account else { return nil }
        return model.snapshot(AssetQuery(walletID: wallet, chain: model.chain, account: account, token: token))
    }
    private var decimals: Int { token?.decimals ?? model.chain.decimals }
    private func format(_ value: BigUInt) -> String {
        Ethereum.formatUnits(value, decimals: decimals, precision: decimals)
    }
    var body: some View {
        let current = snapshot
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("message.amount_to_pay")).foregroundStyle(.secondary)
                Spacer()
                if let snapshot = current, let value = snapshot.balance, let date = snapshot.updatedAt {
                    Text(L("trade.balance", format(value), walletDate(date, date: .omitted, time: .shortened)))
                        .foregroundStyle(snapshot.error == nil ? Color.secondary : .orange)
                        .help(walletDate(date, date: .abbreviated, time: .standard))
                }
            }.font(.system(size: 12, weight: .medium))
            HStack {
                TextField("0.00", text: $amount, prompt: Text("0.00").foregroundColor(.veilPlaceholder)).textFieldStyle(.plain)
                    .focused($amountFocused).accessibilityLabel(L("message.amount_to_pay"))
                    .interactionFrame("trade.amount").i18nLabel("trade.typed", amount)
                    .font(.system(size: 24, weight: .medium, design: .rounded)).monospacedDigit()
                Text(token?.symbol ?? model.chain.symbol).font(.headline).foregroundStyle(Color.veilAccent)
            }.padding(12).contentShape(Rectangle()).onTapGesture { amountFocused = true }
                .modifier(InputSurface(focused: amountFocused))
            if let snapshot = current, let value = snapshot.balance, value > 0, snapshot.error == nil {
                HStack(spacing: 8) {
                    ForEach(token == nil ? [25, 50, 75] : [25, 50, 75, 100], id: \.self) { fraction in
                        let part = value * BigUInt(fraction) / 100
                        TradePreset(title: String(fraction) + "%", selected: amount == format(part)) {
                            amount = format(part)
                        }.disabled(part == 0)
                    }
                    if token == nil { Text(L("trade.reserve_gas")).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
    }
}

private struct TradePreset: View {
    let title: String
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .medium))
                .foregroundStyle(selected ? Color.veilAccent : .secondary)
                .frame(minWidth: 40, minHeight: 32).padding(.horizontal, 6)
        }.buttonStyle(RowButtonStyle(selected: selected, filled: true, cornerRadius: 8))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct TradeSlippage: View {
    @Binding var value: String
    @FocusState private var focused: Bool
    var body: some View {
        HStack(spacing: 10) {
            Text(L("trade.slippage")).font(.subheadline)
            Spacer()
            ForEach([10, 50, 100], id: \.self) { bp in
                let selected = UInt32(value) == UInt32(bp)
                TradePreset(title: Ethereum.formatUnits(BigUInt(bp), decimals: 2, precision: 2) + "%", selected: selected) {
                    value = String(bp)
                }
            }
            TextField("50", text: $value, prompt: Text("50").foregroundColor(.veilPlaceholder)).textFieldStyle(.plain).multilineTextAlignment(.center)
                .monospacedDigit().focused($focused).frame(width: 54, height: 32)
                .modifier(InputSurface(focused: focused)).accessibilityLabel(L("trade.slippage"))
            Text(L("trade.bp")).font(.caption).foregroundStyle(.secondary)
        }.help(L("message.slippage_in_basis_points_50_0_5_range_1_1000"))
        if let bp = UInt32(value), (1...1000).contains(bp) {
            if ![10, 50, 100].contains(bp) {
                Text(L("trade.custom_slippage", Ethereum.formatUnits(BigUInt(bp), decimals: 2, precision: 2) + "%")).font(.caption).foregroundStyle(Color.veilAccent)
            }
        } else { ErrorText(text: L("message.slippage_in_basis_points_50_0_5_range_1_1000")) }
    }
}

struct TradeAvailability: View {
    @EnvironmentObject private var model: AppModel
    @ViewState private var cooldown = 0
    var extraEndpoint: String? = nil
    private var endpoints: [String] {
        model.networkSessionReady ? [model.chain.rpcURL] + [extraEndpoint].compactMap { $0 } : []
    }
    var body: some View {
        HStack(spacing: 8) {
            if !model.networkSessionReady {
                Label(model.tor.state.label, systemImage: "network.slash").foregroundStyle(.orange)
            }
            if model.networkSessionReady, cooldown > 0 {
                Label(L("network.wait", cooldown), systemImage: "hourglass")
                    .monospacedDigit().foregroundStyle(.orange)
            }
            if model.wallet?.canSign == false {
                Label(L("message.watch_only_address_cannot_sign"), systemImage: "eye").foregroundStyle(.secondary)
            }
        }.font(.system(size: 11, weight: .medium))
        .task(id: endpoints) {
            cooldown = 0
            let selected = endpoints
            while !selected.isEmpty, !Task.isCancelled {
                let remaining = await model.gate.cooldown(for: selected)
                guard !Task.isCancelled else { return }
                cooldown = remaining
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

struct SwapPairEditor: View {
    @EnvironmentObject private var model: AppModel
    @Binding var inputID: String
    @Binding var outputID: String
    @Binding var amount: String
    @Binding var slippage: String

    private func asset(_ title: String, _ selection: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            WalletChoiceField(title: title, selection: selection, options: WalletChoice.assets(model.chain, tokens: model.tokens),
                              assetChain: model.chain, showTitle: false)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    var body: some View {
        Panel(padding: 16) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .bottom, spacing: 12) {
                    asset(L("message.pay_asset"), $inputID)
                    IconButton(symbol: "arrow.left.arrow.right", title: L("trade.reverse")) {
                        let old = inputID
                        inputID = outputID; outputID = old; amount = ""
                    }.interactionFrame("trade.reverse")
                    asset(L("message.receive_asset"), $outputID)
                }
                if inputID == outputID { ErrorText(text: L("trade.same_asset")) }
                TradeAmount(amount: $amount, token: model.tokens.first { $0.id == inputID })
                Divider()
                TradeSlippage(value: $slippage)
            }
        }.background(Color.clear.i18nLabel("trade.pair", inputID + ">" + outputID))
    }
}

extension TransactionPreview {
    func feesMatch(maximum: String, priority: String) -> Bool {
        guard (try? Ethereum.parseUnits(maximum, decimals: 9)) == transaction.maxFee else { return false }
        return transaction.mode == .legacy || (try? Ethereum.parseUnits(priority, decimals: 9)) == transaction.maxPriorityFee
    }
    var reviewStart: Date {
        if replacement == nil {
            if case .swap(let q) = purpose { return min(preparedAt, q.quotedAt) }
            if case .bridge(let q, _) = purpose { return min(preparedAt, q.quotedAt) }
        }
        return preparedAt
    }
}
extension NativeTransferPlan {
    var reviewStart: Date { min(preparedAt, swap?.quotedAt ?? bridge?.quotedAt ?? preparedAt) }
}

struct TradeWindow<Content: View>: View {
    let start: Date?
    var expired: () -> Bool
    @ViewBuilder var content: (Bool) -> Content
    var body: some View {
        if let start {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let remaining = min(90, max(0, Int(ceil(start.addingTimeInterval(90).timeIntervalSince(context.date)))))
                let ended = remaining == 0 || expired()
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 10) {
                        Label(ended ? L("trade.expired") : L("trade.remaining", remaining), systemImage: "timer")
                            .font(.system(size: 12, weight: .medium)).monospacedDigit()
                        if !ended { ProgressView(value: Double(remaining), total: 90).progressViewStyle(.linear).tint(remaining <= 20 ? .orange : .veilAccent) }
                    }.foregroundStyle(ended || remaining <= 20 ? Color.orange : .veilAccent)
                    content(ended)
                }
            }
        } else { content(false) }
    }
}

struct SavedTransactionPanel: View {
    @EnvironmentObject private var model: AppModel
    let hash: String
    var body: some View {
        let item = model.activities.first { $0.hash == hash }
        let confirmed = item?.phase == .confirmed && (item?.bridge == nil || item?.bridge?.delivered(for: hash) == true)
        Panel(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(item?.bridge != nil && item?.phase == .confirmed && !confirmed ? L("message.source_confirmed_destination_receipt_unverified") : model.transactionStatus(hash: hash),
                          systemImage: confirmed ? "checkmark.circle" : item?.phase == .failed ? "exclamationmark.triangle" : "clock")
                        .foregroundStyle(confirmed ? Color.veilGreen : .orange)
                    Spacer()
                    ClipboardCopyButton(text: hash, title: L("message.copy_transaction_hash"), iconOnly: true)
                }
                Text(hash).font(.system(size: 11, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                if let observation = item?.transaction?.observation, let count = observation.confirmations, let required = observation.requiredConfirmations {
                    Text(L("message.confirmations_0_local_threshold_1", count, required)).font(.caption)
                }
                ActionFlow {
                    if let item { Button(L("message.query_receipt_through_tor")) { Task { await model.checkReceipt(item) } }.disabled(!model.ready) }
                    Button(L("message.open_transactions")) { model.route = .activity; model.sheet = nil }
                }
            }
        }
    }
}
