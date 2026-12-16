import SwiftUI
import WalletCore

/// Shared by the portfolio and quick search. Opening a form never submits it.
enum WalletOperation: String, Identifiable, CaseIterable {
    case send, receive, swap, bridge, contract, privacyPool
    var id: String { rawValue }
    var title: String {
        switch self {
        case .send: L("message.send")
        case .receive: L("message.receive")
        case .swap: L("message.dex_swap")
        case .bridge: L("message.bridge")
        case .contract: L("message.contract_call")
        case .privacyPool: L("message.privacy_pools")
        }
    }
    var icon: String {
        switch self {
        case .send: "arrow.up.right"
        case .receive: "arrow.down.left"
        case .swap: "arrow.left.arrow.right"
        case .bridge: "point.3.connected.trianglepath.dotted"
        case .contract: "chevron.left.forwardslash.chevron.right"
        case .privacyPool: "lock.shield"
        }
    }
    var sheet: Sheet {
        switch self {
        case .send: .send
        case .receive: .receive
        case .swap: .swap
        case .bridge: .bridge
        case .contract: .contract
        case .privacyPool: .privacyPool
        }
    }
    func supports(_ chain: Chain) -> Bool {
        switch self {
        case .send, .receive: true
        case .swap, .contract: chain.isEVM || chain.family == .tron
        case .bridge: !BridgeCatalog.on(chain.id).isEmpty
        case .privacyPool: !PrivacyPoolCatalog.on(chain.id).isEmpty || chain.family == .tron
        }
    }
    @MainActor func available(in model: AppModel) -> Bool {
        guard let wallet = model.wallet, let account = model.account, supports(model.chain) else { return false }
        switch self {
        case .send: return wallet.canSign && model.ready && model.canSendCurrentAccount && account.isBound
        case .receive: return account.isBound
        case .swap: return model.ready && wallet.canSign && (model.chain.family == .tron || !DexCatalog.on(model.chainID).isEmpty)
        case .bridge: return model.ready
        case .contract: return !model.busy
        case .privacyPool: return true
        }
    }
}

struct WorkspaceDestination: Identifiable {
    enum Target {
        case page(Route), wallet(UUID), network(UInt64), operation(WalletOperation, UInt64, UUID?, String)
    }
    let id: String
    let title: String
    let detail: String
    let icon: String
    let target: Target

    @MainActor static func results(_ query: String, model: AppModel) -> [Self] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var rows = Route.allCases.enumerated().map { index, route in
            Self(id: "page." + route.id, title: route.title, detail: "⌘" + String(index + 1),
                 icon: route.icon, target: .page(route))
        }
        for action in WalletOperation.allCases where action.available(in: model) {
            rows.append(Self(id: "action." + action.id, title: action.title, detail: model.chain.name,
                             icon: action.icon, target: .operation(action, model.chainID, model.walletID, model.profileID)))
        }
        guard !term.isEmpty else { return rows }
        if !model.busy {
            for wallet in model.wallets {
                rows.append(Self(id: "wallet." + wallet.id.uuidString, title: wallet.name, detail: L("message.wallet"),
                                 icon: "wallet.bifold", target: .wallet(wallet.id)))
            }
            for chain in model.compatibleChains {
                let network = chain.isTestnet ? L("message.test_network") : chain.family.name
                let detail = network + " · " + chain.symbol + (chain.isEVM ? " · " + String(chain.id) : "")
                rows.append(Self(id: "network." + String(chain.id), title: chain.name, detail: detail,
                                 icon: "network", target: .network(chain.id)))
            }
        }
        let matching = rows.filter {
            $0.title.localizedCaseInsensitiveContains(term) || $0.detail.localizedCaseInsensitiveContains(term)
        }
        return matching.filter { $0.title.localizedCaseInsensitiveCompare(term) == .orderedSame }
            + matching.filter { $0.title.localizedCaseInsensitiveCompare(term) != .orderedSame }
    }

    @MainActor func open(in model: AppModel) {
        guard model.unlocked, model.sheet == nil else { return }
        switch target {
        case .page(let route): model.route = route
        case .wallet(let id):
            guard !model.busy, model.wallets.contains(where: { $0.id == id }) else { return }
            model.walletID = id
            model.route = .assets
        case .network(let id):
            guard !model.busy, model.compatibleChains.contains(where: { $0.id == id }) else { return }
            model.chainID = id
            model.route = .assets
        case .operation(let action, let chainID, let walletID, let profile):
            guard action.available(in: model), model.chainID == chainID, model.walletID == walletID, model.profileID == profile else { return }
            model.sheet = action.sheet
        }
    }
}

struct WorkspaceSearch: View {
    @EnvironmentObject private var model: AppModel
    let choose: (WorkspaceDestination?) -> Void
    @ViewState private var query = ""
    @ViewState private var cursor: String?

    var body: some View {
        let rows = WorkspaceDestination.results(query, model: model)
        let active = rows.first(where: { $0.id == cursor }) ?? rows.first
        let move: (Int) -> Void = { step in
            guard !rows.isEmpty else { return }
            let i = rows.firstIndex { $0.id == active?.id } ?? 0
            cursor = rows[min(rows.count - 1, max(0, i + step))].id
        }
        VStack(spacing: 14) {
            HStack {
                WalletSearch(prompt: L("workspace.prompt"), text: $query,
                             commands: SearchCommands(move: move, submit: {
                                if let active { choose(active) }
                             }, cancel: { choose(nil) }))
                    .interactionFrame("quick.search")
                IconButton(symbol: "xmark", title: L("action.close")) { choose(nil) }
                    .keyboardShortcut(.cancelAction)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        if rows.isEmpty { ContentUnavailableView(L("workspace.empty"), systemImage: "magnifyingglass") }
                        ForEach(rows) { row in
                            Button { choose(row) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: row.icon).frame(width: 20)
                                    Text(row.title).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text(row.detail).foregroundStyle(.secondary).lineLimit(1).font(.callout)
                                    if active?.id == row.id { Image(systemName: "return").foregroundStyle(.secondary) }
                                }.padding(.horizontal, 14).frame(height: 44).contentShape(Rectangle())
                            }.buttonStyle(RowButtonStyle(selected: active?.id == row.id))
                                .interactionFrame("quick." + row.id).id(row.id)
                        }
                    }
                }
                .frame(height: 370)
                .onChange(of: query) { _, _ in
                    cursor = nil
                    if let first = rows.first { proxy.scrollTo(first.id, anchor: .top) }
                }
                .onChange(of: cursor) { _, id in if let id { proxy.scrollTo(id) } }
            }
            HStack {
                Label(L("workspace.local"), systemImage: "lock")
                Spacer()
                Text(L("workspace.keys"))
            }.font(.system(size: 11)).foregroundStyle(.secondary).padding(.horizontal, 6)
        }.padding(18).frame(width: 580).background(Color.veilPanel).walletControls()
        .onKeyPress(keys: [.upArrow, .downArrow]) { key in
            guard !rows.isEmpty else { return .ignored }
            move(key.key == .upArrow ? -1 : 1)
            return .handled
        }
    }
}
