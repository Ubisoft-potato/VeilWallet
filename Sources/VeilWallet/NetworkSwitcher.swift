import SwiftUI
import WalletCore

struct NetworkSwitcher: View {
    @EnvironmentObject private var model: AppModel
    @ViewState private var showing = false
    var body: some View {
        Button { showing.toggle() } label: {
            HStack(spacing: 9) {
                AssetLogo(chain: model.chain, size: 23)
                Text(model.chain.name).lineLimit(1)
                Image(systemName: showing ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(showing ? Color.veilAccent : .secondary)
            }.font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12)
                .frame(minHeight: 40).contentShape(Rectangle())
        }.buttonStyle(ChoiceFieldStyle(expanded: showing, toolbar: true)).accessibilityLabel(L("message.switch_network") + model.chain.name).popover(isPresented: $showing, arrowEdge: .bottom) {
            NetworkSearchView { showing = false }.environmentObject(model).preferredColorScheme(.dark)
        }.onChange(of: model.busy) { _, busy in if busy { showing = false } }
    }
}
struct NetworkSearchView: View {
    var selected: () -> Void = {}
    @EnvironmentObject private var model: AppModel
    @ViewState private var search = ""
    @ViewState private var filter = 0
    @ViewState private var cursor: UInt64?
    @FocusState private var focusedOption: UInt64?
    private var term: String { search.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func choose(_ chain: Chain) {
        guard !model.busy else { return }
        model.chainID = chain.id
        selected()
    }

    private var chains: [Chain] {
        let search = term
        let fundedIDs = filter == 2 ? Set(model.assetQueries.filter { (model.snapshot($0)?.balance ?? 0) > 0 }.map { $0.chain.id }) : []
        return model.compatibleChains.filter { chain in
            let matches = search.isEmpty || [chain.name, chain.symbol, String(chain.id), chain.family.name].joined(separator: " ").localizedCaseInsensitiveContains(search)
            let funded = fundedIDs.contains(chain.id)
            return matches && (filter == 0 || (filter == 1 && (chain.isMainstreamEVM || (!chain.isEVM && chain.configured))) || (filter == 2 && funded) || (filter == 3 && chain.isTestnet))
        }
    }
    var body: some View {
        let chains = self.chains
        let highlighted = chains.first { $0.id == (focusedOption ?? cursor) }
        let active = highlighted?.id ?? (term.isEmpty && chains.contains { $0.id == model.chainID } ? model.chainID : nil)
        let move: (Int) -> Void = { step in
            guard !model.busy, !chains.isEmpty else { return }
            let index = chains.firstIndex { $0.id == active } ?? -1
            let next = chains[min(chains.count - 1, max(0, index + step))].id
            if focusedOption != nil { focusedOption = next }
            cursor = next
        }
        VStack(alignment: .leading, spacing: 15) {
            HStack { Text(L("message.select_network")).font(.system(size: 19, weight: .semibold)); Spacer(); Text("\(chains.count)").foregroundStyle(.secondary) }
            WalletSearch(prompt: L("message.search_name_asset_or_chain_id"), text: $search,
                         commands: SearchCommands(move: move, submit: {
                            if let highlighted { choose(highlighted) }
                            else if chains.count == 1, let chain = chains.first { choose(chain) }
                         }, cancel: selected))
                .interactionFrame("network.search")
            WalletSegments(title: L("message.filter"), selection: $filter, options: [
                (0, L("message.all")),
                (1, L("message.common")),
                (2, L("message.with_assets")),
                (3, L("message.testnets"))
            ])
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 5) {
                        if chains.isEmpty { ContentUnavailableView(L("message.no_matching_networks"), systemImage: "magnifyingglass") }
                        ForEach(chains) { chain in
                            Button { choose(chain) } label: {
                                HStack(spacing: 12) {
                                    AssetLogo(chain: chain, size: 33)
                                    VStack(alignment: .leading, spacing: 4) { Text(chain.name).font(.system(size: 13, weight: .medium)).foregroundStyle(chain.id == model.chainID ? Color.veilAccent : .primary); Text(chain.isEVM ? "\(chain.symbol) · Chain ID \(chain.id)" : chain.family.name + " · " + chain.symbol).font(.system(size: 10)).foregroundStyle(.secondary) }
                                    Spacer()
                                    if chain.isTestnet { Text(L("message.testnets")).font(.system(size: 9)).foregroundStyle(.orange) }
                                    if chain.id == model.chainID { Image(systemName: "checkmark").foregroundStyle(Color.veilAccent) }
                                }.padding(12).frame(maxWidth: .infinity, minHeight: 58).contentShape(Rectangle())
                            }.buttonStyle(ChoiceOptionStyle(selected: chain.id == model.chainID, cursor: chain.id == highlighted?.id))
                                .focused($focusedOption, equals: chain.id).focusEffectDisabled().disabled(model.busy)
                                .id(chain.id)
                                .accessibilityAddTraits(chain.id == model.chainID ? .isSelected : [])
                                .accessibilityValue(chain.id == model.chainID ? L("message.current_network") : "")
                        }
                    }
                }.frame(height: 380)
                    .onAppear { proxy.scrollTo(model.chainID, anchor: .center) }
                    .onChange(of: term) { _, _ in
                        cursor = nil
                        if term.isEmpty { proxy.scrollTo(model.chainID, anchor: .center) }
                        else if let first = chains.first { proxy.scrollTo(first.id, anchor: .top) }
                    }
                    .onChange(of: filter) { _, _ in
                        cursor = nil
                        if let first = chains.first { proxy.scrollTo(first.id, anchor: .top) }
                    }
                    .onChange(of: cursor) { _, id in if let id { proxy.scrollTo(id) } }
            }
        }.padding(20).frame(width: 420).background(Color.veilPanel)
            .onExitCommand { selected() }
            .onKeyPress(keys: [.upArrow, .downArrow]) { key in
                guard !model.busy, !chains.isEmpty else { return .ignored }
                move(key.key == .upArrow ? -1 : 1)
                return .handled
            }
    }
}
