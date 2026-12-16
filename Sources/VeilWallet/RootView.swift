import SwiftUI
import WalletCore

struct RootView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var collapsed = false
    @ViewState private var searching = false
    @ViewState private var destination: WorkspaceDestination?
    @ViewState private var searchSession: UUID?
    @EnvironmentObject private var model: AppModel
    var body: some View {
        Group {
            if model.unlocked { workspace } else { UnlockView() }
        }
        .environment(\.locale, WalletLanguage.current.locale)
        .background(Color.veilBackground.ignoresSafeArea(.container, edges: .top))
        .walletControls()
        .task(id: model.assetRefreshKey) { await model.runAutomaticAssetRefresh() }
        .task(id: model.marketRefreshKey) { await model.runAutomaticMarketRefresh() }
        .sheet(item: $model.sheet, onDismiss: { model.transferDraft = nil }) { sheet in
            Group {
                switch sheet {
                case .addWallet: AddWalletView()
                case .send: if model.chain.isEVM { SendView(initialDraft: model.transferDraft) } else if model.chain.family == .monero { MoneroSendView(initialDraft: model.transferDraft) } else { NativeSendView(initialDraft: model.transferDraft) }
                case .contract: ContractCallView()
                case .swap:
                    if model.chain.family == .tron { TronDexSwapView() }
                    else { DexSwapView() }
                case .receive: ReceiveView()
                case .bridge: BridgeView()
                case .privacyPool: PrivacyPoolView()
                case .token: AddTokenView()
                case .backup: BackupView()
                case .manage: ManageWalletView()
                }
            }.environmentObject(model).preferredColorScheme(.dark).environment(\.locale, WalletLanguage.current.locale)
        }
        .alert(L("message.action_not_completed"), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) {
            Button(L("message.ok")) { model.error = nil }
        } message: { Text(LS(model.error ?? "")) }
    }
    private var workspace: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: collapsed ? 72 : 248)
            VStack(spacing: 0) {
                toolbar
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if let notice = model.notice { ErrorText(text: notice) }
                        switch model.route {
                        case .assets: AssetsView()
                        case .accounts: AccountsView()
                        case .networks: NetworksView()
                        case .activity: ActivityView()
                        case .discover: DiscoverView()
                        case .privacy: PrivacyView()
                        case .settings: SettingsView()
                        }
                    }
                    .padding(.horizontal, 32).padding(.top, 20).padding(.bottom, 40)
                    .frame(maxWidth: 1060, alignment: .leading).frame(maxWidth: .infinity)
                }.id(model.route)
            }
        }
        .sheet(isPresented: $searching, onDismiss: {
            defer { destination = nil }
            guard model.epoch == searchSession else { return }
            destination?.open(in: model)
        }) {
            WorkspaceSearch { row in
                destination = row
                searching = false
            }.environmentObject(model).preferredColorScheme(.dark)
        }
        .onDisappear { destination = nil; searching = false }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                if !collapsed {
                    VeilWordmark(height: 30)
                    Spacer(minLength: 0)
                }
                IconButton(symbol: "sidebar.left", title: collapsed ? L("workspace.expand") : L("workspace.collapse")) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { collapsed.toggle() }
                }.keyboardShortcut("s", modifiers: [.command, .control])
                    .interactionFrame("sidebar.toggle")
            }.padding(.horizontal, collapsed ? 4 : 10).frame(height: 64)
            SidebarRow(title: L("message.add_wallet"), symbol: "plus", selected: false, collapsed: collapsed) {
                model.sheet = .addWallet
            }.disabled(model.busy).help(L("message.add_wallet"))
            SidebarRow(title: L("workspace.search"), symbol: "magnifyingglass", selected: false,
                       collapsed: collapsed, hint: "⌘K") {
                guard model.unlocked, model.sheet == nil else { return }
                searchSession = model.epoch
                destination = nil
                searching = true
            }.keyboardShortcut("k", modifiers: .command).help(L("workspace.search") + " · ⌘K")
                .interactionFrame("sidebar.search")
            if !collapsed {
                Text(L("workspace.pages")).font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary).padding(.leading, 13).padding(.top, 24).padding(.bottom, 6)
            } else { Spacer().frame(height: 16) }
            ForEach(Array(Route.allCases.enumerated()), id: \.element.id) { index, route in
                if route == .settings { Spacer(minLength: 16) }
                SidebarRow(title: route.title, symbol: route.icon, selected: model.route == route, collapsed: collapsed) {
                    model.route = route
                }.accessibilityIdentifier("navigation." + route.id)
                    .interactionFrame("navigation." + route.id)
                    .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                    .help(route.title + " · ⌘" + String(index + 1))
            }
            Divider().padding(.vertical, 8).padding(.horizontal, 8)
            HStack(spacing: 10) {
                ZStack(alignment: .bottomTrailing) {
                    Image(systemName: "lock.shield").font(.system(size: 16))
                        .frame(width: 32, height: 32).background(Color.veilControl, in: Circle())
                    Circle().fill(model.gate.isReady ? Color.veilGreen : .orange).frame(width: 9, height: 9)
                        .overlay(Circle().stroke(Color.veilSidebar, lineWidth: 1.5))
                }
                if !collapsed {
                    Text(model.tor.state.label).font(.system(size: 12, weight: .medium))
                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
            }
            .help(model.tor.state.label + " · " + L("message.no_analytics_sdk_no_registration_socks5_remote_dns"))
            .accessibilityElement(children: .ignore).accessibilityLabel(model.tor.state.label)
            .padding(.horizontal, 8).frame(minHeight: 44).padding(.bottom, 10)
        }.padding(.horizontal, 12).background(Color.veilSidebar.ignoresSafeArea(.container, edges: .top))
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            WalletChoiceField(title: L("message.wallet"), selection: Binding(
                get: { model.walletID?.uuidString ?? "" },
                set: { model.walletID = UUID(uuidString: $0) }
            ), options: [WalletChoice(id: "", title: L("message.select_wallet"))] + model.wallets.map {
                WalletChoice(id: $0.id.uuidString, title: $0.name + ($0.canSign ? "" : L("message.watch_only")))
            }, showTitle: false, toolbar: true).frame(maxWidth: 290, alignment: .leading).disabled(model.busy)
            Spacer(minLength: 8)
            if model.chain.isTestnet { Pill(text: L("message.test_network"), color: .orange) }
            NetworkSwitcher().frame(maxWidth: 230, alignment: .trailing).disabled(model.busy)
            Button { Task { await model.refresh() } } label: {
                Group { if model.busy || model.discovering { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") } }
                    .frame(width: 40, height: 40).contentShape(Rectangle())
            }.buttonStyle(RowButtonStyle(cornerRadius: 20)).accessibilityLabel(L("message.refresh_balances")).help(L("message.refresh_current_network_balances"))
                .disabled(!model.ready || model.discovering || model.account == nil || !model.canQueryBalance)
            IconButton(symbol: "lock", title: L("wallet.lock") + " · ⇧⌘L") { model.lock() }
        }.padding(.horizontal, 20).frame(height: 64)
            .onChange(of: model.walletID) { _, _ in model.selectionChanged() }
            .onChange(of: model.chainID) { _, _ in model.selectionChanged() }
    }
}
struct UnlockView: View {
    @EnvironmentObject private var model: AppModel
    @ViewState private var password = ""
    @ViewState private var confirmation = ""
    @ViewState private var error: String?
    @ViewState private var failedAttempts = 0
    @ViewState private var waiting = false
    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                LanguagePreferenceView(compact: true).frame(maxWidth: 250)
            }.padding(.horizontal, 28).frame(height: 76)
            Spacer(minLength: 18)
            VStack(spacing: 22) {
                VeilWordmark(height: 46).padding(.bottom, 6)
                Text(model.hasVault ? L("message.welcome_back") : L("message.create_a_local_vault"))
                    .font(.system(size: 31, weight: .semibold)).tracking(-0.6)
                Text(model.hasVault ? L("message.enter_your_password_to_decrypt_the_local_wallet") : L("message.use_a_unique_password_with_at_least_12_characters_it"))
                    .font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(4)
                VStack(alignment: .leading, spacing: 15) {
                    FieldLabel(title: L("message.vault_password")) {
                        WalletSecureInput(model.hasVault ? L("message.enter_password") : L("message.at_least_12_characters"), text: $password)
                            .onSubmit { authenticate() }
                    }
                    if !model.hasVault {
                        FieldLabel(title: L("message.confirm_password")) {
                            WalletSecureInput(L("message.enter_password_again"), text: $confirmation).onSubmit { authenticate() }
                        }
                    }
                    ErrorText(text: error)
                    Button { authenticate() } label: {
                        HStack {
                            if model.busy || waiting { ProgressView().controlSize(.small) }
                            Text(model.hasVault ? L("message.unlock_wallet") : L("message.create_vault"))
                        }.frame(maxWidth: .infinity)
                    }.buttonStyle(PrimaryButton()).disabled(model.busy || model.authenticating || waiting || password.isEmpty)
                }
                Label(L("message.tor_and_blockchain_connections_start_only_after_unlock"), systemImage: "lock")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }.frame(width: 380)
            Spacer(minLength: 18)
            Text(L("message.development_preview_no_independent_security_audit")).font(.system(size: 12))
                .foregroundStyle(.secondary).padding(.bottom, 24)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func authenticate() {
        guard !model.busy, !waiting else { return }
        if !model.hasVault && password != confirmation { error = L("message.the_two_passwords_do_not_match"); return }
        let value = password; error = nil
        Task {
            do {
                try await model.authenticate(password: value, create: !model.hasVault)
                password = ""; confirmation = ""; failedAttempts = 0
            } catch {
                self.error = error.localizedDescription; failedAttempts += 1; waiting = true
                try? await Task.sleep(for: .seconds(min(30, failedAttempts * 2)))
                waiting = false
            }
        }
    }
}
