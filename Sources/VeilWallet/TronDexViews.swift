import SwiftUI
import AppKit
import WalletCore
import BigInt

struct TronDexSwapView: View {
    @EnvironmentObject private var model: AppModel
    @ViewState private var route = TronDexMode.v2.rawValue
    private var localV2Path: Bool { route == "sun-local" }
    private var mode: TronDexMode { localV2Path ? .smart : TronDexMode(rawValue: route) ?? .v2 }
    private var routeChoices: [WalletChoice] {
        let direct = WalletChoice(id: TronDexMode.v2.rawValue, title: TronDexMode.v2.name)
        if model.chain.isTestnet { return [direct] }
        return [direct, WalletChoice(id: "sun-local", title: L("tron.local_pair")),
                WalletChoice(id: TronDexMode.smart.rawValue, title: TronDexMode.smart.name)]
    }
    @ViewState private var routeUnavailable = false
    @ViewState private var inputID = "native"
    @ViewState private var outputID = ""
    @ViewState private var amount = ""
    @ViewState private var slippage = "50"
    @ViewState private var quote: TronDexQuote?
    @ViewState private var authorization: TronDexAuthorization?
    @ViewState private var remainingApprovals: [DexApprovalRequirement] = []
    @ViewState private var confirmedApprovals = 0
    @ViewState private var continueWhenReviewCloses = false
    @ViewState private var approvalRequirement: DexApprovalRequirement = .none
    @ViewState private var submission: Submission?
    @ViewState private var progress: String?
    @ViewState private var stopped = false
    @ViewState private var requestID = UUID()
    @ViewState private var plan: NativeTransferPlan?
    @ViewState private var error: String?
    @ViewState private var busy = false
    @ViewState private var operation: Task<Void, Never>?
    #if DEBUG
    @ViewState private var verificationMode = false
    init(verification intent: TronDexAuthorization? = nil) {
        _verificationMode = ViewState(initialValue: intent != nil)
        _route = ViewState(initialValue: (intent?.mode ?? .v2).rawValue)
        _authorization = ViewState(initialValue: intent)
        _busy = ViewState(initialValue: intent != nil)
        _submission = ViewState(initialValue: intent.map { _ in Submission(hash: String(repeating: "1", count: 64), isApproval: true) })
        _remainingApprovals = ViewState(initialValue: intent == nil ? [] : [.token, .permit2])
        _progress = ViewState(initialValue: intent == nil ? nil : "tron.auth_waiting")
        _inputID = ViewState(initialValue: intent?.input?.id ?? "native")
        _outputID = ViewState(initialValue: "native")
        _amount = ViewState(initialValue: intent.map { Ethereum.formatUnits($0.amountIn, decimals: $0.input?.decimals ?? 6, precision: 6) } ?? "")
    }
    #endif
    private var assets: [Token] { model.tokens }
    var body: some View {
        SheetFrame(title: L("message.tron_dex_swap"), subtitle: L("message.sunswap_sun_local_encoding_and_signing_all_requests_use_bundled")) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    TradeAvailability(extraEndpoint: mode == .smart && !localV2Path ? TronDexClient.routeEndpoint : nil)
                    if let submission {
                        Text(submission.isApproval ? L("message.approval_saved_swap_not_sent") : L("message.swap_transaction_saved")).font(.headline)
                        SavedTransactionPanel(hash: submission.hash)
                    }
                    if let quote {
                        Panel(padding: 14) {
                            VStack(alignment: .leading, spacing: 10) {
                                if quote.usedOnChainFallback {
                                    Text(L("tron.on_chain_fallback")).font(.callout).foregroundStyle(.orange)
                                }
                                Text(L("message.estimated_output") + outputAmount(quote.amountOut, quote: quote))
                                Text(L("message.minimum_received_7e1529eb") + outputAmount(quote.minimumOut, quote: quote)).foregroundStyle(Color.veilGreen)
                                Text(L("message.route_43808135") + quote.hops.map(\.version).joined(separator: " → ")).font(.system(size: 11))
                                Text(L("field.router") + quote.invocation.contract).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
                                Text(L("message.quotes_expire_after_90_seconds_verify_approval_confirmation_and_continue")).font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    WalletChoiceField(title: L("message.swap_mode"), selection: $route, options: routeChoices).disabled(formLocked)
                    SwapPairEditor(inputID: $inputID, outputID: $outputID, amount: $amount, slippage: $slippage).disabled(formLocked)
                    if mode == .smart {
                        Text(localV2Path ? L("tron.local_detail") : L("message.sun_s_official_service_supplies_candidate_routes_using_only_the"))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                        Text(L("tron.auth_intro")).font(.system(size: 11)).foregroundStyle(.orange).i18nLabel("tron.auth.stage", submission != nil ? "waiting" : authorization == nil ? "idle" : "prepared")
                    }
                    Text(L("message.common_asset_addresses_come_from_the_local_catalog_decimals_are")).font(.system(size: 11)).foregroundStyle(.secondary).i18nLabel("tron.auth.quote", String(quote != nil))
                    if authorization?.input != nil {
                        Panel(padding: 14) {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(L("tron.auth_preparation")).font(.headline)
                                Text(L("tron.auth_confirmed_count", confirmedApprovals)).font(.system(size: 11)).foregroundStyle(.secondary)
                                ForEach(remainingApprovals, id: \.self) { step in Label(step.title, systemImage: "circle").font(.system(size: 12)) }
                                if quote == nil { Text(L("tron.auth_quote_after")).font(.system(size: 11)).foregroundStyle(Color.veilAccent) }
                            }
                        }
                    }
                    if quote != nil {
                        Text(approvalRequirement.detail).font(.system(size: 11)).foregroundStyle(approvalRequirement == .none ? Color.veilGreen : .orange)
                    }
                }
            }.frame(height: TradeLayout.height(reserving: 365))
            if let progress { Text(LS(LK(progress))).font(.system(size: 12)).foregroundStyle(.secondary).i18nLabel("tron.auth.progress", LS(LK(progress))) }
            ErrorText(text: error)
            if routeUnavailable, mode == .smart, !formLocked, quote == nil {
                ActionFlow {
                    Button(L("tron.local_pair")) { route = "sun-local" }
                    Button(L("network.switch_v2")) { route = TronDexMode.v2.rawValue }
                }
            }
            TradeWindow(start: quote?.quotedAt, expired: { quote?.isExpired == true }) { expired in
                actions(expired: expired)
            }
        }.onAppear {
            #if DEBUG
            if verificationMode { return }
            #endif
            if outputID.isEmpty || inputID == outputID { outputID = assets.first?.id ?? "native" }
        }
            .onChange(of: inputID) { _, _ in resetSession() }.onChange(of: outputID) { _, _ in resetSession() }
            .onChange(of: amount) { _, _ in invalidateDraft() }.onChange(of: slippage) { _, _ in invalidateDraft() }.onChange(of: route) { _, _ in resetSession() }
            .onChange(of: model.walletID) { _, _ in resetSession() }
            .onChange(of: model.chainID) { _, _ in
                resetSession(); inputID = "native"; outputID = assets.first?.id ?? "native"; amount = ""; route = TronDexMode.v2.rawValue
            }
            .onChange(of: model.profileID) { _, _ in resetSession() }
            .onChange(of: model.epoch) { _, _ in resetSession() }
            .onDisappear { operation?.cancel() }
            .sheet(isPresented: Binding(get: { plan != nil }, set: { if !$0 { plan = nil } }), onDismiss: {
                guard continueWhenReviewCloses, submission?.isApproval == true else { return }
                continueWhenReviewCloses = false; perform(.continueApproval)
            }) {
                if let plan {
                    let approval = plan.swap == nil
                    let reviewID = requestID
                    TronTransactionReviewView(plan: plan, submissionNotice: approval ? L("message.this_transaction_only_changes_approval_the_swap_has_not_been") : L("message.the_swap_is_saved_verify_its_solidified_receipt_and_actual"), returnTitle: approval ? L("message.return_to_swap_verify_approval_and_continue") : L("message.return_to_swap"), dismissAfterSubmission: approval) { hash in
                        guard requestID == reviewID else { return }
                        submission = Submission(hash: hash, isApproval: approval)
                        quote = nil; stopped = false; continueWhenReviewCloses = approval
                    }.environmentObject(model)
                }
            }
    }
    private struct Submission { let hash: String; let isApproval: Bool }
    private enum Stage { case prepare, preview, continueApproval }
    private var formLocked: Bool { busy || submission != nil }
    private func actions(expired: Bool) -> some View {
        ActionFlow {
            if submission == nil {
                if quote == nil || expired {
                    Button { perform(.prepare) } label: { Text(quote == nil && inputID != "native" ? L("tron.auth_start") : L("message.get_a_fresh_quote")).frame(maxWidth: .infinity) }
                        .buttonStyle(PrimaryButton()).disabled(busy || !model.ready || inputID == outputID || amount.isEmpty)
                } else {
                    Button(L("message.get_a_fresh_quote")) { perform(.prepare) }.disabled(busy || !model.ready)
                }
            } else {
                Button(L("message.start_new_swap")) { resetSession() }.disabled(busy).interactionFrame("tron.auth.reset")
            }
            if busy { Button(L("message.cancel_request")) { pause() }.interactionFrame("tron.auth.pause"); ProgressView().controlSize(.small) }
            if let submission, submission.isApproval, !busy {
                Button(L("message.verify_approval_and_continue_swap")) { perform(.continueApproval) }.buttonStyle(PrimaryButton()).disabled(stopped || !model.ready).interactionFrame("tron.auth.resume")
            } else if submission == nil, quote != nil, !expired {
                Button(L("message.simulate_and_preview_swap")) { perform(.preview) }.buttonStyle(PrimaryButton()).disabled(expired || busy || !model.ready || model.wallet?.canSign != true)
            }
        }
    }
    private func invalidateDraft() {
        if busy || quote != nil || plan != nil || authorization != nil || submission != nil || error != nil || progress != nil || stopped {
            resetSession()
        }
    }
    private func resetSession() { operation?.cancel(); requestID = UUID(); busy = false; quote = nil; authorization = nil; remainingApprovals = []; confirmedApprovals = 0; continueWhenReviewCloses = false; plan = nil; submission = nil; progress = nil; stopped = false; error = nil; routeUnavailable = false }
    private func pause() { operation?.cancel(); requestID = UUID(); busy = false; continueWhenReviewCloses = false; progress = "tron.auth_paused" }
    private func outputAmount(_ value: BigUInt, quote: TronDexQuote) -> String {
        Ethereum.formatUnits(value, decimals: quote.output?.decimals ?? 6, precision: quote.output?.decimals ?? 6) + " " + (quote.output?.symbol ?? "TRX")
    }
    private func perform(_ stage: Stage) {
        operation?.cancel()
        busy = true; error = nil; routeUnavailable = false
        let id = UUID(); requestID = id
        let walletID = model.walletID, chainID = model.chainID, profileID = model.profileID, session = model.epoch, sender = model.address
        let isCurrent = { requestID == id && model.epoch == session && model.walletID == walletID && model.chainID == chainID && model.profileID == profileID && model.address == sender }
        let input = assets.first { $0.id == inputID }, output = assets.first { $0.id == outputID }
        let validAssets = (inputID == "native" || input != nil) && (outputID == "native" || output != nil)
        let amount = amount, slippage = slippage, mode = mode, localV2Path = localV2Path
        let dex = TronDexClient(client: TronContractClient(transport: TorTransport(gate: model.gate), chain: model.chain, isolation: model.isolationKey))
        operation = Task {
            defer { if requestID == id { busy = false } }
            do {
                guard let sender, validAssets, let bps = UInt32(slippage), (1...1000).contains(bps), inputID != outputID else { throw WalletError.invalid(L("message.invalid_tron_signing_account_asset_or_slippage")) }
                let intent = try TronDexAuthorization(chain: model.chain, sender: sender, input: input, amount: amount, mode: mode)
                guard isCurrent(), model.ready else { return }
                authorization = intent
                if stage == .preview {
                    guard let quote, quote.authorization == intent else { throw WalletError.invalid(L("message.the_tron_swap_quote_expired_or_the_account_changed")) }
                    let current = try await dex.prepareSwap(quote, sender: sender)
                    guard !Task.isCancelled, model.ready, isCurrent() else { return }
                    plan = current; return
                }
                quote = nil
                var checkedApprovals: Set<String> = []
                if stage == .continueApproval {
                    guard let submission, submission.isApproval else { return }
                    guard try await waitForApproval(submission.hash, isCurrent: isCurrent) else { return }
                    checkedApprovals.insert(submission.hash.lowercased())
                    self.submission = nil; confirmedApprovals += 1
                }
                while let pending = try await model.pendingTronDexApproval(for: intent) {
                    guard !Task.isCancelled, model.ready, isCurrent() else { return }
                    guard checkedApprovals.count < 32, checkedApprovals.insert(pending.hash.lowercased()).inserted else { throw WalletError.invalid(L("tron.auth_pending_conflict")) }
                    submission = Submission(hash: pending.hash, isApproval: true)
                    guard try await waitForApproval(pending.hash, isCurrent: isCurrent) else { return }
                    submission = nil; confirmedApprovals += 1
                }
                let steps = try await dex.authorizationSteps(intent)
                guard !Task.isCancelled, model.ready, isCurrent() else { return }
                remainingApprovals = steps; approvalRequirement = steps.first ?? .none
                if !steps.isEmpty {
                    progress = "tron.auth_next"
                    let next = try await dex.prepareApproval(intent)
                    guard !Task.isCancelled, model.ready, isCurrent() else { return }
                    plan = next; return
                }
                progress = "tron.auth_ready"
                let fresh = try await dex.quote(sender: sender, input: input, output: output, amount: amount, slippageBPS: bps, mode: mode, localV2Path: localV2Path, allowOnChainFallback: true)
                let needed = try await dex.approvalRequirement(fresh, sender: sender)
                guard !Task.isCancelled, model.ready, isCurrent() else { return }
                if needed != .none {
                    // An allowance can expire/change while Tor obtains a route.
                    // Discard that quote and return to independent preparation.
                    remainingApprovals = [needed]; approvalRequirement = needed; progress = "tron.auth_next"
                    let next = try await dex.prepareApproval(intent)
                    guard !Task.isCancelled, model.ready, isCurrent() else { return }
                    plan = next; return
                }
                quote = fresh; approvalRequirement = .none; progress = "tron.auth_quote_ready"
            } catch {
                if !Task.isCancelled, isCurrent() {
                    routeUnavailable = error is SunRouteUnavailable
                    if routeUnavailable { progress = nil }
                    self.error = error.localizedDescription
                }
            }
        }
    }
    @MainActor private func waitForApproval(_ hash: String, isCurrent: () -> Bool) async throws -> Bool {
        let until = ContinuousClock.now.advanced(by: .seconds(600))
        while true {
            try Task.checkCancellation()
            guard isCurrent(), model.ready else { return false }
            progress = "tron.auth_checking"
            let result = try await model.checkTronDexApproval(hash: hash)
            guard !Task.isCancelled, isCurrent(), model.ready else { return false }
            switch result {
            case .ready: return true
            case .stopped(let message): progress = message; stopped = true; return false
            case .waiting:
                progress = "tron.auth_waiting"
                guard ContinuousClock.now < until else { progress = "tron.auth_wait_limit"; return false }
                try await Task.sleep(for: .seconds(8))
            }
        }
    }
}

struct TronTransactionReviewView: View {
    let plan: NativeTransferPlan
    let submissionNotice: String?
    let returnTitle: String?
    let onSubmitted: ((String) -> Void)?
    let dismissAfterSubmission: Bool
    @Environment(\.dismiss) private var dismiss
    init(plan: NativeTransferPlan, submissionNotice: String? = nil, returnTitle: String? = nil, dismissAfterSubmission: Bool = false, onSubmitted: ((String) -> Void)? = nil) {
        self.plan = plan; self.submissionNotice = submissionNotice; self.returnTitle = returnTitle; self.dismissAfterSubmission = dismissAfterSubmission; self.onSubmitted = onSubmitted
    }
    @EnvironmentObject private var model: AppModel
    @ViewState private var password = ""
    @ViewState private var busy = false
    @ViewState private var error: String?
    @ViewState private var hash: String?
    var body: some View {
        SheetFrame(title: plan.bridge != nil ? L("message.confirm_tron_bridge") : plan.swap != nil ? L("message.confirm_tron_swap") : plan.contract?.signature.hasPrefix("approve(") == true ? L("message.confirm_tron_approval") : L("contract.confirm_tron_call"), subtitle: L("message.resimulate_and_verify_the_password_before_local_signing_and_tor")) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ReviewDetail(L("message.signing_account_recipient"), plan.sender)
                    ReviewDetail(L("message.target_contract"), plan.recipient)
                    if let quote = plan.bridge { BridgeQuoteDetails(quote: quote) }
                    if let quote = plan.swap {
                        if quote.usedOnChainFallback {
                            Text(L("tron.on_chain_fallback")).font(.callout).foregroundStyle(.orange)
                        }
                        ReviewDetail(L("message.pay"), Ethereum.formatUnits(quote.amountIn, decimals: quote.input?.decimals ?? 6, precision: 18) + " " + (quote.input?.symbol ?? "TRX"))
                        ReviewDetail(L("message.minimum_received"), Ethereum.formatUnits(quote.minimumOut, decimals: quote.output?.decimals ?? 6, precision: 18) + " " + (quote.output?.symbol ?? "TRX"))
                        ReviewDetail(L("tron.swap_deadline"), Date(timeIntervalSince1970: TimeInterval(quote.deadline)).formatted(date: .abbreviated, time: .standard))
                        ForEach(Array(quote.hops.enumerated()), id: \.offset) { step in ReviewDetail(L("message.route") + String(step.offset + 1) + " · " + step.element.version, step.element.from + " → " + step.element.to) }
                    }
                    if let call = plan.contract {
                        if call.signature == "approve(address,address,uint160,uint48)", call.arguments.count == 4, let expiry = TimeInterval(call.arguments[3]) {
                            ReviewDetail(L("tron.permit_expiry"), Date(timeIntervalSince1970: expiry).formatted(date: .abbreviated, time: .standard))
                            Text(L("tron.permit_lifetime_notice")).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        ReviewDetail(L("message.function"), call.signature)
                        if plan.swap == nil { ForEach(Array(displayArguments(call).enumerated()), id: \.offset) { item in ReviewDetail(L("message.argument") + String(item.offset + 1), item.element) } }
                    }
                    ReviewDetail(L("message.attached_trx"), Ethereum.formatUnits(plan.amount, decimals: 6, precision: 6))
                    ReviewDetail(L("message.total_fee_budget_trx"), Ethereum.formatUnits(plan.feeBudget, decimals: 6, precision: 6))
                    ForEach(plan.details, id: \.self) { Text($0).font(.system(size: 11)).foregroundStyle(.secondary) }
                }
            }.frame(height: TradeLayout.height(reserving: hash == nil ? 360 : 470))
            ErrorText(text: error)
            if let hash {
                SavedTransactionPanel(hash: hash)
                if let submissionNotice { Text(LS(submissionNotice)).foregroundStyle(.orange) }
                if let returnTitle { Button(returnTitle) { dismiss() }.buttonStyle(PrimaryButton()) }
            } else {
                TradeWindow(start: plan.reviewStart, expired: { plan.isExpired }) { expired in
                    HStack(alignment: .bottom) {
                        FieldLabel(title: L("message.vault_password_verify_again_for_every_step")) { WalletSecureInput(L("message.enter_password"), text: $password) }
                        Button(busy ? L("message.signing_and_broadcasting") : L("message.confirm_sign_and_send")) {
                            busy = true; error = nil
                            let session = model.epoch, walletID = model.walletID, started = Date()
                            Task {
                                defer { busy = false; password = "" }
                                do {
                                    let result = try await model.sendNative(plan: plan, password: password)
                                    guard model.epoch == session, model.walletID == walletID, model.address == plan.sender, model.chainID == plan.chainID else { return }
                                    hash = result; onSubmitted?(result); if dismissAfterSubmission { dismiss() }
                                } catch {
                                    guard model.epoch == session, model.walletID == walletID else { return }
                                    if let walletID, let saved = try? await model.savedNativeTransactionHash(matching: plan, walletID: walletID, since: started, operation: session) {
                                        hash = saved; onSubmitted?(saved)
                                        self.error = L("message.the_signed_transaction_is_saved_submission_remains_unverified_look_up") + error.localizedDescription
                                    } else { self.error = error.localizedDescription }
                                }
                            }
                        }.buttonStyle(PrimaryButton()).disabled(expired || busy || password.isEmpty || !model.ready || plan.isExpired)
                    }
                }
            }
        }.onDisappear { password = "" }
    }
    private func displayArguments(_ call: TronInvocation) -> [String] {
        guard let types = try? ContractABI.types(call.signature), let values = try? ContractABI.mapAddresses(types: types, arguments: call.arguments, transform: TronAddress.base58) else { return call.arguments }; return values
    }
}
