import SwiftUI

extension View {
    @ViewBuilder func i18nLabel(_ identifier: String, _ value: String) -> some View {
        #if DEBUG
        preference(key: I18nLabels.self, value: [identifier: value])
        #else
        self
        #endif
    }
    @ViewBuilder func optionalInteractionFrame(_ identifier: String?) -> some View {
        #if DEBUG
        if let identifier { interactionFrame(identifier) } else { self }
        #else
        self
        #endif
    }
    @ViewBuilder func interactionFrame(_ identifier: String) -> some View {
        #if DEBUG
        background(GeometryReader { proxy in Color.clear.preference(key: InteractionFrames.self, value: [identifier: proxy.frame(in: .named("interaction-check"))]) }.allowsHitTesting(false))
        #else
        self
        #endif
    }
    @ViewBuilder func observeHoverProbe(_ action: @escaping (Bool) -> Void) -> some View {
        #if DEBUG
        modifier(HoverProbeObserver(action: action))
        #else
        self
        #endif
    }
}
#if DEBUG
import AppKit
import Combine
import WalletCore
import BigInt

private struct I18nLabels: PreferenceKey {
    static var defaultValue: [String: String] = [:]
    static func reduce(value: inout [String: String], nextValue: () -> [String: String]) { value.merge(nextValue(), uniquingKeysWith: { _, next in next }) }
}

private struct HoverProbeKey: EnvironmentKey { static let defaultValue: PassthroughSubject<Bool, Never>? = nil }
private extension EnvironmentValues {
    var hoverProbe: PassthroughSubject<Bool, Never>? {
        get { self[HoverProbeKey.self] }
        set { self[HoverProbeKey.self] = newValue }
    }
}
private struct HoverProbeObserver: ViewModifier {
    @Environment(\.hoverProbe) private var probe
    let action: (Bool) -> Void
    func body(content: Content) -> some View {
        content.onReceive(probe?.eraseToAnyPublisher() ?? Empty<Bool, Never>(completeImmediately: false).eraseToAnyPublisher(), perform: action)
    }
}

private struct InteractionFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) { value.merge(nextValue(), uniquingKeysWith: { _, new in new }) }
}

// Native click checks and injected hover-phase rendering checks against our own
// hierarchy. No system event injection, vault access or network connection.
@MainActor enum UIInteractionChecks {
    private final class AssetGroupFixture: ObservableObject {
        @Published var expanded = false
        @Published var revisions = 0
        @Published var childActions = 0
    }
    private struct AssetGroupControls: View {
        @ObservedObject var state: AssetGroupFixture
        let group: PortfolioAssetGroup
        let summary: PortfolioAssetGroupSummary
        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                Text(L("message.ui_fixture_example_prices_and_balances_not_live_prices_or")).font(.system(size: 12)).foregroundStyle(.orange)
                Panel(padding: 0) {
                    AssetGroupDisclosure(group: group, summary: summary, updating: state.revisions > 0, expanded: $state.expanded) {
                        ForEach(group.holdings) { query in
                            HStack(spacing: 15) {
                                AssetLogo(chain: query.chain, token: query.token, size: 32)
                                Text(query.chain.name).frame(maxWidth: .infinity, alignment: .leading)
                                Button(L("message.receive_show_qr_code")) { state.childActions += 1 }
                                    .interactionFrame("assets.child." + String(query.chain.id))
                            }.padding(20)
                        }
                    }
                }.clipShape(RoundedRectangle(cornerRadius: 18))
                Spacer()
            }.padding(24).walletControls()
        }
    }
    static func runAssetGroups(to destination: URL) throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        WalletLocalization.useInMemoryLanguagePreferencesForVerification(.english)
        let model = AppModel(previewMode: true)
        model.local.chains = Chain.defaults.filter { [1,56].contains($0.id) }
        let queries = model.assetQueries.filter { $0.symbol == "USDT" }
        let group = try requireGroup(queries)
        let balances = queries.map { AssetBalanceSnapshot(query: $0, balance: BigUInt(10).power($0.decimals) * 12) }
        let prices = try queries.map { query -> MarketPriceSnapshot in
            guard let key = MarketPriceCatalog.key(chain: query.chain, token: query.token) else { throw WalletError.invalid("assets.fixture.priceKeyMissing") }
            return MarketPriceSnapshot(key: key, quote: MarketPrice(key: key, units: try USDValue.priceUnits(1), sourceTimestamp: Date(), fetchedAt: Date(), tokenDecimals: query.decimals), error: nil)
        }
        let summary = PortfolioAssetGroupSummary(group: group, balances: balances, prices: prices, balanceMaxAge: 300)
        let state = AssetGroupFixture(), geometry = Geometry()
        let (window, host) = makeHost(AssetGroupControls(state: state, group: group, summary: summary), size: NSSize(width: 1000, height: 500), geometry: geometry)
        defer { window.orderOut(nil) }
        func capture(_ name: String) throws {
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw WalletError.invalid("assets.fixture.captureMissing") }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: destination.deletingLastPathComponent().appendingPathComponent(name), options: .atomic)
        }
        try require(!state.expanded && geometry.frames["assets.holdings.USDT"] == nil, "assets.groups.defaultCollapsed")
        let heading = try frame("assets.group.USDT", in: geometry)
        try require(heading.width >= 900 && heading.height >= 98, "assets.groups.fullRowHitArea")
        try capture("asset-groups-collapsed.png")
        try click(heading, fraction: 0.45, host: host)
        try require(state.expanded, "assets.groups.whitespaceExpands")
        try require(geometry.frames["assets.holdings.USDT"] != nil, "assets.groups.childrenVisible")
        try click(try frame("assets.child.56", in: geometry), host: host)
        try require(state.childActions == 1 && state.expanded, "assets.groups.childActionDoesNotCollapse")
        state.revisions += 1; settle(host)
        try require(state.expanded, "assets.groups.refreshPreservesExpansion")
        WalletLanguage.select(.simplifiedChinese); settle(host)
        try require(state.expanded, "assets.groups.languagePreservesExpansion")
        try capture("asset-groups-expanded-zh.png")
        WalletLanguage.select(.english); settle(host)
        try capture("asset-groups-expanded.png")
        try click(try frame("assets.group.USDT", in: geometry), fraction: 0.97, host: host)
        try require(!state.expanded, "assets.groups.chevronCollapses")
        // Allow the removal transition to finish before inspecting preferences.
        wait(0.3, host: host)
        try require(geometry.frames["assets.holdings.USDT"] == nil, "assets.groups.collapsedChildrenRemoved")
        model.local.assetBalances = balances; model.local.marketPrices = prices
        for query in model.assetQueries where query.token == nil {
            model.local.assetBalances?.append(AssetBalanceSnapshot(query: query, balance: BigUInt(10).power(query.decimals) / 4))
        }
        let listGeometry = Geometry()
        let (listWindow, listHost) = makeHost(ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(L("message.ui_fixture_example_prices_and_balances_not_live_prices_or")).font(.system(size: 12)).foregroundStyle(.orange)
                AssetsView().environmentObject(model)
            }.padding(24)
        }.walletControls(), size: NSSize(width: 1080, height: 1500), geometry: listGeometry)
        defer { listWindow.orderOut(nil) }
        try require(listGeometry.frames["assets.holdings.USDT"] == nil, "assets.list.defaultCollapsed")
        try click(try frame("assets.group.USDT", in: listGeometry), fraction: 0.45, host: listHost)
        try require(listGeometry.frames["assets.holdings.USDT"] != nil, "assets.list.realHoldingsExpand")
        wait(0.5, host: listHost)
        if let bitmap = listHost.bitmapImageRepForCachingDisplay(in: listHost.bounds) {
            listHost.cacheDisplay(in: listHost.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: destination.deletingLastPathComponent().appendingPathComponent("asset-list-expanded.png"), options: .atomic)
        }
        let healthy = model.local.assetBalances
        model.local.assetBalances = balances.map { snapshot in
            var failed = snapshot
            failed.error = L("balance.throttled")
            return failed
        }
        wait(0.4, host: listHost)
        try require(listGeometry.frames["assets.rpc.1"] != nil && listGeometry.frames["assets.rpc.56"] != nil, "assets.rpc.showFailedNetworks")
        model.local.assetBalances = healthy
        wait(0.4, host: listHost)
        try require(listGeometry.frames["assets.rpc.1"] == nil && listGeometry.frames["assets.rpc.56"] == nil, "assets.rpc.clearRecovered")
        let report: [String: Any] = ["passed": true, "networkStarted": false, "vaultOpened": false, "nativePointerEvents": true, "checks": ["network-specific failures appear", "recovered networks leave the failure list", "default collapsed", "full header whitespace expands", "child action stays expanded", "refresh retains expansion", "live language switch retains expansion", "chevron collapses", "actual portfolio list expands network holdings"]]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: destination, options: .atomic)
    }
    private static func requireGroup(_ queries: [AssetQuery]) throws -> PortfolioAssetGroup {
        guard let group = PortfolioAssetGroup.groups(queries).first, group.holdings.count == 2 else { throw WalletError.invalid("assets.fixture.groupMissing") }
        return group
    }
    private final class MnemonicFixture: ObservableObject {
        @Published var draft = MnemonicImportDraft()
        @Published var disabled = false
    }
    private struct MnemonicControls: View {
        @ObservedObject var state: MnemonicFixture
        var body: some View {
            VStack {
                ScrollView { MnemonicInputGrid(draft: $state.draft).disabled(state.disabled) }.frame(height: 340)
                WalletSecureInput(L("message.leave_blank_for_no_passphrase"), text: .constant(""))
            }.padding(30).walletControls()
        }
    }
    static func runMnemonic(to destination: URL) throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        WalletLocalization.useInMemoryLanguagePreferencesForVerification(.english)
        let state = MnemonicFixture(), geometry = Geometry()
        let (window, host) = makeHost(MnemonicControls(state: state), size: NSSize(width: 580, height: 760), geometry: geometry)
        defer { window.orderOut(nil) }
        func fields(_ view: NSView) -> [NSTextField] {
            (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields)
        }
        func word(_ index: Int) throws -> NSTextField {
            guard let field = fields(host).first(where: { $0.identifier?.rawValue == "mnemonic.word.\(index)" }) else {
                throw WalletError.invalid("mnemonic.nativeFieldMissing")
            }
            return field
        }
        func editor(_ index: Int) throws -> NSTextView {
            let field = try word(index)
            if field.currentEditor() == nil { try click(try frame("mnemonic.cell.\(index)", in: geometry), fraction: 0.92, host: host) }
            guard let editor = field.currentEditor() as? NSTextView else {
                let kind = field.currentEditor().map { String(describing: type(of: $0)) } ?? "nil"
                let responder = window.firstResponder.map { String(describing: type(of: $0)) } ?? "nil"
                throw WalletError.invalid("mnemonic.nativeEditorMissing.\(index).\(kind).\(responder)")
            }
            return editor
        }
        let first = try word(0)
        try require(fields(host).filter { $0 is NSSecureTextField && $0.identifier?.rawValue.hasPrefix("mnemonic.word.") == true }.count == 12, "mnemonic.twelveSecureCells")
        try require(try frame("mnemonic.cell.0", in: geometry).height >= 44, "mnemonic.cellHitHeight")
        try click(try frame("mnemonic.cell.0", in: geometry), fraction: 0.92, host: host)
        try require(first.currentEditor() != nil, "mnemonic.cellWhitespaceFocusesInput")
        let input = try editor(0)
        input.insertText(Mnemonic.words[0].uppercased(), replacementRange: NSRange(location: NSNotFound, length: 0)); settle(host)
        try require(state.draft.words[0] == Mnemonic.words[0], "mnemonic.normalizedNativeTyping")
        try require(!input.isContinuousSpellCheckingEnabled && !input.isAutomaticSpellingCorrectionEnabled && !input.isAutomaticTextCompletionEnabled && !input.allowsUndo, "mnemonic.noSpellcheckOrUndo")
        input.insertText(" ", replacementRange: NSRange(location: NSNotFound, length: 0)); settle(host)
        try require(try word(1).currentEditor() != nil, "mnemonic.spaceAdvances")
        let next = try editor(1)
        next.doCommand(by: NSSelectorFromString("deleteBackward:")); settle(host)
        try require(try word(0).currentEditor() != nil, "mnemonic.emptyBackspaceReturns")
        let tab = try editor(0)
        tab.doCommand(by: NSSelectorFromString("insertTab:")); settle(host)
        try require(try word(1).currentEditor() != nil, "mnemonic.tabAdvances")
        let backtab = try editor(1)
        backtab.doCommand(by: NSSelectorFromString("insertBacktab:")); settle(host)
        try require(try word(0).currentEditor() != nil, "mnemonic.shiftTabReturns")
        let newline = try editor(0)
        newline.doCommand(by: NSSelectorFromString("insertNewline:")); settle(host)
        try require(try word(1).currentEditor() != nil, "mnemonic.returnAdvances")
        let phrase = try Mnemonic.fromEntropy(Data(repeating: 0, count: 32))
        let paste = try editor(4)
        paste.insertText(phrase.uppercased().replacingOccurrences(of: " ", with: "\n"), replacementRange: NSRange(location: NSNotFound, length: 0)); settle(host)
        try require(state.draft.count == 24 && state.draft.isValid, "mnemonic.nativeCompletePhraseInsertion")
        try require(fields(host).filter { $0 is NSSecureTextField && $0.identifier?.rawValue.hasPrefix("mnemonic.word.") == true }.count == 24, "mnemonic.twentyFourSecureCells")
        let saved = state.draft
        for language in [WalletLanguage.simplifiedChinese, .english] {
            WalletLanguage.select(language); settle(host)
            try require(state.draft == saved, "mnemonic.languagePreservesWords")
            try require(try word(0).accessibilityLabel() == L("message.word_0", 1), "mnemonic.languageUpdatesCellLabels")
        }
        try click(try frame("mnemonic.reveal", in: geometry), host: host)
        try require(!(try word(0) is NSSecureTextField) && state.draft == saved, "mnemonic.revealPreservesWords")
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: nil); settle(host)
        try require(try word(0) is NSSecureTextField, "mnemonic.remasksOnAppBlur")
        state.disabled = true; settle(host)
        try require(!(try word(0).isEnabled), "mnemonic.disabledDuringProcessing")
        state.disabled = false; settle(host)
        try click(try frame("mnemonic.clear", in: geometry), host: host)
        try require(state.draft.count == 24 && state.draft.filledCount == 0, "mnemonic.clearRemovesEveryWord")
        _ = try editor(4)
        for index in 4..<23 {
            guard let current = try word(index).currentEditor() as? NSTextView else { throw WalletError.invalid("mnemonic.navigationEditorMissing") }
            current.doCommand(by: NSSelectorFromString("insertTab:")); settle(host)
        }
        try require(try word(23).currentEditor() != nil && !word(23).visibleRect.isEmpty, "mnemonic.scrollsToLastWord")
        for index in stride(from: 23, through: 1, by: -1) {
            guard let current = try word(index).currentEditor() as? NSTextView else { throw WalletError.invalid("mnemonic.navigationEditorMissing") }
            current.doCommand(by: NSSelectorFromString("insertBacktab:")); settle(host)
        }
        try require(try word(0).currentEditor() != nil && !word(0).visibleRect.isEmpty, "mnemonic.scrollsBackToFirstWord")
        let report: [String: Any] = ["passed": true, "wordCounts": [12, 24], "nativeTextInsertion": true,
                                    "keyboardNavigation": true, "scrollsBetweenFirstAndLastWord": true, "secureByDefault": true, "remasksOnBlur": true,
                                    "liveLanguagePreservesDraft": true, "vaultOpened": false, "networkStarted": false,
                                    "clipboardRead": false, "fixtures": "BIP39 public zero-entropy vectors"]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: destination, options: .atomic)
    }
    nonisolated private static let hoverIDs = ["hover.row", "hover.selected", "hover.secondary", "hover.primary", "hover.warning", "hover.icon", "disclosure.header"]
    private final class Fixture: ObservableObject {
        @Published var expanded = false
        @Published var value = ""
        @Published var count = 0
        @Published var disabled = false
        let hover = Dictionary(uniqueKeysWithValues: UIInteractionChecks.hoverIDs.map { ($0, PassthroughSubject<Bool, Never>()) })
    }
    private final class Geometry { var frames: [String: CGRect] = [:] }
    private final class LanguageProbe { var labels: [String: String] = [:] }
    private static func checkShortMenu(title: String, options: [WalletChoice], selected: Int,
                                       capture: (NSView) throws -> Void) throws {
        try require(options.count >= 2 && options.count <= 5, "choice.shortFixture")
        let geometry = Geometry()
        var picked: String?
        let menu = WalletChoiceList(title: title, selection: options[selected].id, options: options, assetChain: nil) { picked = $0 }
        let size = NSSize(width: 356, height: CGFloat(options.count) * 42 + 52)
        let (window, host) = makeHost(menu, size: size, geometry: geometry)
        defer { window.orderOut(nil) }
        let list = try frame("choice.rows", in: geometry)
        let stride = list.height / CGFloat(options.count)
        let panel = try pixel(CGPoint(x: list.minX - 5, y: list.midY), host: host)
        for index in options.indices {
            let y = list.minY + (CGFloat(index) + 0.5) * stride
            // A focused parent used to draw a bright ring across every row.
            let edge = try pixel(CGPoint(x: list.minX + 0.5, y: y), host: host)
            let fill = try pixel(CGPoint(x: list.minX + 6, y: y), host: host)
            try require(edge.max()! < 0.45, "choice.noInheritedRing")
            try require(index == selected ? distance(fill, panel) > 0.04 : distance(fill, panel) < 0.02, "choice.onlyCheckedRowTinted")
        }
        try capture(host)
        let other = selected == 0 ? 1 : 0
        let row = CGRect(x: list.minX, y: list.minY + CGFloat(other) * stride, width: list.width, height: stride)
        try click(row, fraction: 0.88, host: host)
        try require(picked == options[other].id, "choice.shortMenuSelection")
    }

    static func runTradeForms(to destination: URL) throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        WalletLocalization.useInMemoryLanguagePreferencesForVerification(.simplifiedChinese)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        for id in [UInt64(1), TronAddress.chainID] {
            let model = AppModel(previewMode: true), geometry = Geometry(), labels = LanguageProbe()
            let evm = id == 1
            let fixture = "0x000000000000000000000000000000000000dEaD"
            let owner = try evm ? fixture : TronAddress.base58(fixture)
            let profile = evm ? "evm" : "tron"
            let wallet = WalletSummary(name: L("message.ui_preview_watch_only_wallet"), address: owner, kind: .watch, accounts: [WalletAccount(profileID: profile, address: owner)])
            model.wallets = [wallet]; model.walletID = wallet.id; model.chainID = id; model.profileID = profile; model.selectionChanged()
            let view = evm ? AnyView(DexSwapView()) : AnyView(TronDexSwapView())
            let size = NSSize(width: 620, height: 820)
            let (window, host) = makeHost(view.environmentObject(model), size: size, geometry: geometry, languageProbe: labels)
            defer { window.orderOut(nil) }
            func capture(_ view: NSView, _ name: String) throws {
                guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { throw WalletError.invalid("Snapshot unavailable") }
                view.cacheDisplay(in: view.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(to: destination.appendingPathComponent(profile + "-" + name + ".png"))
            }
            let pair = labels.labels["trade.pair"] ?? ""
            try require(pair.hasPrefix("native>") && pair != "native>native", "trade.initialPair")
            try capture(host, "swap")
            try click(try frame("trade.amount", in: geometry), host: host)
            guard let editor = window.firstResponder as? NSTextView else { throw WalletError.invalid("trade.noEditor") }
            let sample = "1234.005600"
            for (index, character) in sample.enumerated() {
                editor.insertText(String(character), replacementRange: NSRange(location: NSNotFound, length: 0))
                if index == 4 { model.discoveryCompleted += 1; settle(host) }
            }
            settle(host)
            try require(window.firstResponder === editor, "trade.focusDuringRefresh")
            try require(editor.string == sample, "trade.nativeTextDuringRefresh")
            try require(labels.labels["trade.typed"] == sample, "trade.bindingDuringRefresh." + String(labels.labels["trade.typed"]?.count ?? -1))
            try click(try frame("trade.reverse", in: geometry), host: host)
            try require(labels.labels["trade.typed"] == "", "trade.clearOnReverse")
            try require(labels.labels["trade.pair"] == String(pair.dropFirst(7)) + ">native", "trade.reverse")
            WalletLanguage.select(.english); settle(host)
            try require(labels.labels["trade.pair"] == String(pair.dropFirst(7)) + ">native", "trade.keepPair")
            try capture(host, "reverse")
            WalletLanguage.select(.simplifiedChinese)
            let (bridgeWindow, bridgeHost) = makeHost(BridgeView().environmentObject(model), size: size, geometry: Geometry())
            defer { bridgeWindow.orderOut(nil) }
            try capture(bridgeHost, "bridge")
            if evm {
                let wallets = [WalletChoice(id: "", title: L("message.select_wallet"))] +
                    ["Alpha", "Beta", "Gamma"].map { WalletChoice(id: $0, title: $0) }
                try checkShortMenu(title: L("message.wallet"), options: wallets, selected: 1) { try capture($0, "wallet-menu") }
                let routes = WalletChoice.bridgeRoutes(on: id, chains: model.local.chains)
                try checkShortMenu(title: L("message.direct_route"), options: routes, selected: 0) { try capture($0, "protocol-menu") }
            }
            let choices = WalletChoice.assets(model.chain, tokens: model.tokens)
            guard let usdt = choices.first(where: { $0.title == "USDT" }) else { throw WalletError.invalid("choice.missing") }
            let menuGeometry = Geometry()
            var picked: String?
            let menu = WalletChoiceList(title: L("message.receive_asset"), selection: "native", options: choices, assetChain: model.chain) { picked = $0 }
            let (menuWindow, menuHost) = makeHost(menu, size: NSSize(width: 356, height: 376), geometry: menuGeometry)
            defer { menuWindow.orderOut(nil) }
            try click(try frame("choice.search", in: menuGeometry), host: menuHost)
            guard let searchEditor = menuWindow.firstResponder as? NSTextView else { throw WalletError.invalid("choice.noEditor") }
            searchEditor.insertText("usdt", replacementRange: NSRange(location: NSNotFound, length: 0))
            settle(menuHost)
            try require(menuGeometry.frames["choice.native"] == nil, "choice.filtered")
            try capture(menuHost, "menu")
            try click(try frame("choice." + usdt.id, in: menuGeometry), fraction: 0.8, host: menuHost)
            try require(picked == usdt.id && usdt.matches(usdt.detail), "choice.pickByID")
            try require(model.local.activities.isEmpty && !model.gate.isReady, "trade.offline")
        }
    }
    static func runTronPreparation(to destination: URL) throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        WalletLocalization.useInMemoryLanguagePreferencesForVerification(.english)
        let model = AppModel(previewMode: true), geometry = Geometry(), labels = LanguageProbe()
        let chain = NetworkCatalog.nativeChains.first { $0.family == .tron }!
        let owner = try TronAddress.base58("0x000000000000000000000000000000000000dEaD")
        let wallet = WalletSummary(name: L("message.ui_preview_watch_only_wallet"), address: owner, kind: .watch, accounts: [WalletAccount(profileID: "tron", address: owner)])
        model.wallets = [wallet]; model.walletID = wallet.id; model.chainID = chain.id; model.selectionChanged()
        let intent = try TronDexAuthorization(chain: chain, sender: owner, input: ContractPresetCatalog.on(chain).first { $0.symbol == "USDT" }!.token, amount: "1", mode: .smart)
        let (window, host) = makeHost(TronDexSwapView(verification: intent).environmentObject(model), size: NSSize(width: 680, height: 980), geometry: geometry, languageProbe: labels)
        defer { window.orderOut(nil) }
        try require(labels.labels["tron.auth.stage"] == "waiting" && labels.labels["tron.auth.quote"] == "false", "tronPreparation.waitingWithoutQuote")
        WalletLanguage.select(.simplifiedChinese); settle(host)
        try require(labels.labels["tron.auth.progress"] == L("tron.auth_waiting"), "tronPreparation.liveTranslation")
        let pause = try frame("tron.auth.pause", in: geometry)
        try require(pause.minY >= 0 && pause.maxY <= host.bounds.height && pause.height >= 36, "tronPreparation.pauseAlwaysVisible")
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: destination.deletingLastPathComponent().appendingPathComponent("waiting.png"))
        }
        try click(pause, fraction: 0.8, host: host)
        try require(labels.labels["tron.auth.progress"] == L("tron.auth_paused") && labels.labels["tron.auth.stage"] == "waiting", "tronPreparation.pauseKeepsOriginalTransaction")
        _ = try frame("tron.auth.resume", in: geometry)
        try click(try frame("tron.auth.reset", in: geometry), host: host)
        try require(labels.labels["tron.auth.stage"] == "idle" && labels.labels["tron.auth.quote"] == "false", "tronPreparation.resetClearsDraftWithoutQuote")
        try require(model.local.activities.isEmpty && !model.gate.isReady, "tronPreparation.noNetworkOrTransactions")
        let report: [String: Any] = ["passed": true, "pauseVisibleWithoutScrolling": true, "nativePointerEvents": true,
                                    "liveLanguageSwitch": true, "pauseRetainsSavedHash": true, "resumeControlPresent": true,
                                    "quoteCreatedWhileWaiting": false, "vaultOpened": false, "networkStarted": false, "signedOrBroadcast": false,
                                    "fixtures": "public watch-only burn address and constructed pending hash"]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: destination, options: .atomic)
    }
    /// Exercise only our own view hierarchy with public burn addresses. No vault or network.
    static func runContractForms(to destination: URL) throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        try? FileManager.default.removeItem(at: destination)
        WalletLocalization.useInMemoryLanguagePreferencesForVerification(.english)
        let model = AppModel(previewMode: true), geometry = Geometry(), probe = LanguageProbe()
        let address = "0x000000000000000000000000000000000000dEaD"
        let accounts = [WalletAccount(profileID: "evm", address: address), WalletAccount(profileID: "tron", address: try TronAddress.base58(address))]
        let wallet = WalletSummary(name: L("message.ui_preview_watch_only_wallet"), address: address, kind: .watch, accounts: accounts)
        model.wallets = [wallet]; model.walletID = wallet.id; model.chainID = 1; model.selectionChanged()
        let (window, host) = makeHost(ContractCallView().environmentObject(model), size: NSSize(width: 720, height: 940), geometry: geometry, languageProbe: probe)
        defer { window.orderOut(nil) }
        try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        for chainID in [UInt64(1), TronAddress.chainID] {
            model.chainID = chainID; model.selectionChanged(); settle(host)
            let preset = ContractPresetCatalog.on(model.chain).first!
            try require(probe.labels["contract.target"] == preset.contract, "contract.pinnedTarget")
            try require(probe.labels["contract.selected"] == "balanceOf(address)" && probe.labels["contract.argument_count"] == "1", "contract.defaultBalanceForm.\(chainID).\(probe.labels["contract.selected"] ?? "missing").\(probe.labels["contract.argument_count"] ?? "missing")")
            try click(try frame("contract.function_browser", in: geometry), fraction: 0.8, host: host)
            try click(try frame("contract.function.approve(address,uint256)", in: geometry), fraction: 0.8, host: host)
            wait(0.3, host: host)
            try require(probe.labels["contract.selected"] == "approve(address,uint256)" && probe.labels["contract.argument_count"] == "2", "contract.fullRowFunctionSelection")
            let viewport = try frame("contract.scroll", in: geometry)
            for index in 0..<2 {
                let argument = try frame("contract.argument." + String(index), in: geometry)
                try require(argument.minY >= viewport.minY && argument.maxY <= viewport.maxY, "contract.parametersVisibleAfterSelection.\(index).\(viewport).\(argument)")
            }
            WalletLanguage.select(.simplifiedChinese); settle(host)
            try require(probe.labels["contract.selected"] == "approve(address,uint256)" && probe.labels["contract.argument_count"] == "2", "contract.languagePreservesForm")
            try require(probe.labels["contract.hint"] == L("contract.interface_notice"), "contract.liveTranslation")
            guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw WalletError.invalid(L("message.ui_check_window_missing")) }
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try bitmap.representation(using: .png, properties: [:])?.write(to: destination.deletingLastPathComponent().appendingPathComponent(chainID == 1 ? "evm-contract-form.png" : "tron-contract-form.png"))
            WalletLanguage.select(.english); settle(host)
        }
        let report: [String: Any] = ["passed": true, "networks": ["Ethereum", "TRON"], "pinnedTargets": true, "dynamicParameters": true,
                                    "fullRowPointerSelection": true, "parametersVisibleAfterSelection": true, "liveLanguagePreservesForm": true, "vaultOpened": false, "networkStarted": false,
                                    "fixtures": "public burn addresses only"]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: destination, options: .atomic)
    }
    private struct LanguageDraft: View {
        @ViewState private var draft = "1.2345"
        @ViewState private var identity = UUID()
        var body: some View {
            HStack {
                Text(AccountProfile.find("monero.ledger")!.name).i18nLabel("profile", AccountProfile.find("monero.ledger")!.name)
                WalletInput(L("message.local_field"), text: $draft)
                Button(L("message.inner_action")) { draft = "9.8765" }.interactionFrame("language.edit")
            }.padding(14).walletControls()
                .preference(key: I18nLabels.self, value: ["draft": draft, "identity": identity.uuidString,
                                                         "profile": AccountProfile.find("monero.ledger")!.name])
        }
    }
    static func runLanguage(to destination: URL) throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        WalletLocalization.useInMemoryLanguagePreferencesForVerification(.english)
        let model = AppModel(previewMode: true), geometry = Geometry(), probe = LanguageProbe()
        model.route = .settings
        // Warm the static catalog before changing language to catch frozen profile labels.
        _ = AccountProfile.all
        let root = VStack(spacing: 0) { RootView().environmentObject(model); LanguageDraft().frame(height: 80) }
        let (window, host) = makeHost(root, size: NSSize(width: 1240, height: 1000), geometry: geometry, languageProbe: probe)
        defer { window.orderOut(nil) }
        try require(probe.labels["sidebar.square.stack.3d.up"] == "Assets", "i18n.initialEnglish")
        try require(probe.labels["draft"] == "1.2345", "i18n.initialDraft")
        try click(try frame("language.edit", in: geometry), host: host)
        let identity = probe.labels["identity"]
        try require(probe.labels["draft"] == "9.8765", "i18n.editedDraft")
        for language in [WalletLanguage.simplifiedChinese, .english] {
            try click(try frame("language.option." + language.rawValue, in: geometry), host: host)
            try require(WalletLanguage.current == language, "i18n.nativeLanguageSelection")
            try require(probe.labels["sidebar.square.stack.3d.up"] == WalletLocalization.text("navigation.assets", language: language), "i18n.sidebarUpdatedImmediately")
            try require(probe.labels["profile"] == WalletLocalization.text("message.monero_ledger_bip39_derivation", language: language), "i18n.cachedProfileUpdatedImmediately")
            try require(probe.labels["draft"] == "9.8765" && probe.labels["identity"] == identity, "i18n.formStatePreserved")
            try require(model.route == .settings && model.unlocked && model.sheet == nil, "i18n.sessionPreserved")
        }
        let report: [String: Any] = ["version": "0.10.1", "passed": true, "nativePointerEvents": true,
                                    "directions": ["en -> zh-Hans", "zh-Hans -> en"], "restartRequired": false,
                                    "sidebarUpdated": true, "warmedProfileCatalogUpdated": true, "draftAndViewIdentityPreserved": true,
                                    "vaultOpened": false, "networkStarted": false, "userPreferencesModified": false]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: destination, options: .atomic)
    }
    private struct Controls: View {
        @ObservedObject var state: Fixture
        var body: some View {
            VStack(alignment: .leading, spacing: 16) {
                DisclosureGroup(isExpanded: $state.expanded) {
                    WalletInput(L("message.local_field"), text: $state.value).interactionFrame("field")
                    Button(L("message.inner_action")) { state.count += 1 }.interactionFrame("inner")
                } label: { Text(L("message.advanced_settings_check")) }
                .disabled(state.disabled)
                IconButton(symbol: "doc.on.doc", title: L("message.test_copy_button")) { state.count += 1 }.interactionFrame("icon")
                ActionFlow { ForEach(0..<6) { index in Button(L("message.action_button_0", index + 1)) { state.count += 1 }.interactionFrame("flow.\(index)") } }
                Spacer()
            }.padding(24).walletControls()
        }
    }
    private struct HoverControls: View {
        @ObservedObject var state: Fixture
        var body: some View {
            VStack(alignment: .leading, spacing: 18) {
                SidebarRow(title: L("message.hover_row_0", state.count), symbol: "square.grid.2x2", selected: false) {}.interactionFrame("hover.row").environment(\.hoverProbe, state.hover["hover.row"])
                SidebarRow(title: L("message.selected_row"), symbol: "checkmark.circle", selected: true) {}.interactionFrame("hover.selected").environment(\.hoverProbe, state.hover["hover.selected"])
                Button {} label: { Text(L("message.secondary_button_0", state.count)).frame(maxWidth: .infinity) }.interactionFrame("hover.secondary").environment(\.hoverProbe, state.hover["hover.secondary"])
                Button {} label: { Text(L("message.primary_button")).frame(maxWidth: .infinity) }.buttonStyle(PrimaryButton()).interactionFrame("hover.primary").environment(\.hoverProbe, state.hover["hover.primary"])
                Button {} label: { Text(L("message.action_requiring_caution")).frame(maxWidth: .infinity) }.buttonStyle(PrimaryButton(bodyColor: .orange)).interactionFrame("hover.warning").environment(\.hoverProbe, state.hover["hover.warning"])
                IconButton(symbol: "doc.on.doc", title: L("message.icon_button")) {}.interactionFrame("hover.icon").environment(\.hoverProbe, state.hover["hover.icon"])
                DisclosureGroup(L("message.details_heading")) { Text(L("message.details")) }.environment(\.hoverProbe, state.hover["disclosure.header"])
                Spacer()
            }.padding(24).walletControls().disabled(state.disabled)
        }
    }
    static func runHover(to destination: URL) throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let state = Fixture(), geometry = Geometry()
        let (window, host) = makeHost(HoverControls(state: state), size: NSSize(width: 420, height: 580), geometry: geometry)
        defer { window.orderOut(nil) }
        var results: [[String: Any]] = [], passed = false
        defer {
            let report: [String: Any] = ["version": "0.10.1", "passed": passed, "nativePointerEvents": false, "phaseInjection": true, "phaseDelivery": "DEBUG-only enter/exit signals drive the same persistent view state as onContinuousHover; this does not verify OS pointer tracking", "networkStarted": false, "vaultOpened": false, "results": results]
            state.hover.values.forEach { $0.send(true) }
            wait(0.3, host: host)
            if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: bitmap)
                if let data = bitmap.representation(using: .png, properties: [:]) { try? data.write(to: destination.deletingLastPathComponent().appendingPathComponent("hover-phase-held.png")) }
            }
            if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]) { try? data.write(to: destination, options: .atomic) }
        }
        for id in hoverIDs {
            let probe = state.hover[id]!
            probe.send(false)
            wait(0.35, host: host)
            let rect = try frame(id, in: geometry)
            // Sample the inner padding. A centered long translation can put a
            // foreground glyph at 70% of the button width.
            let point = NSPoint(x: rect.minX + 6, y: rect.midY)
            let idle = try pixel(point, host: host)
            probe.send(true)
            wait(0.35, host: host)
            let held = try pixel(point, host: host)
            results.append(["id": id, "idle": idle, "held": held])
            try require(distance(idle, held) > 0.012, L("message.hover_highlight_is_visible") + id)
            state.count += 1; wait(0.4, host: host)
            let refreshed = try pixel(point, host: host)
            wait(0.8, host: host)
            let sustained = try pixel(point, host: host)
            try require(distance(held, refreshed) < 0.015 && distance(held, sustained) < 0.015, L("message.highlight_survives_holding_and_parent_refresh") + id)
            let coloredPrimary = ["hover.primary", "hover.warning"].contains(id)
            if !coloredPrimary { try require(sustained.max()! < 0.4, L("message.hover_background_stays_dark") + id) }
            probe.send(false)
            wait(0.4, host: host)
            let exited = try pixel(point, host: host)
            try require(distance(idle, exited) < 0.015, L("message.pointer_exit_restores_idle") + id)
            results[results.count - 1]["refreshed"] = refreshed
            results[results.count - 1]["sustained"] = sustained
            results[results.count - 1]["exited"] = exited
            state.disabled = true; wait(0.1, host: host)
            let disabledIdle = try pixel(point, host: host)
            probe.send(true); wait(0.3, host: host)
            let disabledHeld = try pixel(point, host: host)
            try require(distance(disabledIdle, disabledHeld) < 0.008, L("message.disabled_hover_stays_inactive") + id)
            probe.send(false); state.disabled = false; wait(0.3, host: host)
            for inside in [true, false, true, false, true] {
                probe.send(inside); wait(0.035, host: host)
                if !coloredPrimary { try require(try pixel(point, host: host).max()! < 0.4, L("message.rapid_entry_and_exit_do_not_flash_white") + id) }
            }
            wait(0.35, host: host)
            try require(distance(held, try pixel(point, host: host)) < 0.015, L("message.highlight_recovers_after_rapid_reentry") + id)
            probe.send(false); wait(0.3, host: host)
            results[results.count - 1]["disabledStable"] = true
            results[results.count - 1]["rapidReentryStable"] = true
        }
        passed = true
    }
    private static func wait(_ seconds: TimeInterval, host: NSView) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)); host.layoutSubtreeIfNeeded() }
    private static func pixel(_ point: CGPoint, host: NSView) throws -> [Double] {
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { throw WalletError.invalid(L("message.ui_check_could_not_sample_the_rendered_view")) }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let x = Int(point.x * CGFloat(bitmap.pixelsWide) / host.bounds.width), y = Int(point.y * CGFloat(bitmap.pixelsHigh) / host.bounds.height)
        guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { throw WalletError.invalid(L("message.ui_check_returned_an_invalid_color")) }
        return [Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent)]
    }
    private static func distance(_ lhs: [Double], _ rhs: [Double]) -> Double { zip(lhs, rhs).map { abs($0.0 - $0.1) }.max() ?? 0 }
    static func run(to destination: URL) throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        var checks: [String] = []
        let model = AppModel(previewMode: true), navigation = Geometry()
        let (window, host) = makeHost(RootView().environmentObject(model), size: NSSize(width: 1080, height: 740), geometry: navigation)
        defer { window.orderOut(nil) }
        for route in Route.allCases {
            let rect = try frame("navigation." + route.id, in: navigation)
            try require(rect.height >= 48 && rect.width >= 200, L("message.full_sidebar_hit_area_dimensions"))
            try click(rect, fraction: 0.82, host: host)
            try require(model.route == route, L("message.sidebar_whitespace_navigation") + route.rawValue)
            checks.append("sidebar whitespace click: " + route.title)
        }
        model.busy = true; settle(host)
        try click(try frame("navigation." + Route.assets.id, in: navigation), fraction: 0.82, host: host)
        try require(model.route == .assets, L("message.navigation_remains_usable_during_background_work"))
        model.busy = false; checks.append("sidebar remains usable during background work")
        try click(try frame("sidebar.toggle", in: navigation), host: host)
        settle(host)
        let compact = try frame("navigation.activity", in: navigation)
        try require(compact.width >= 44 && compact.width <= 60, "workspace.compact")
        try click(compact, host: host)
        try require(model.route == .activity, "workspace.compactNavigate")
        try click(try frame("sidebar.toggle", in: navigation), host: host)
        settle(host)
        try require(try frame("navigation.activity", in: navigation).width >= 200 && model.route == .activity, "workspace.restore")
        try checkBalanceSelection(model)
        checks.append("one-asset refresh excludes siblings, old providers and other wallets")
        try checkSearchMenus()
        checks.append("arrow and return select the correct network and same-symbol token")
        try checkWorkspaceSearch(model)
        checks.append("collapsible sidebar and local navigation across pages, actions, networks and wallets")
        let state = Fixture(), geometry = Geometry()
        let (controlsWindow, controlsHost) = makeHost(Controls(state: state), size: NSSize(width: 360, height: 600), geometry: geometry)
        defer { controlsWindow.orderOut(nil) }
        func header() throws -> CGRect { try frame("disclosure.header", in: geometry) }
        let rect = try header()
        try require(rect.width >= 312 && rect.height >= 52, L("message.full_disclosure_heading_dimensions"))
        try click(rect, fraction: 0.65, host: controlsHost)
        try require(state.expanded, L("message.heading_whitespace_expands_content"))
        try click(try frame("field", in: geometry), host: controlsHost)
        try require(state.expanded, L("message.clicking_the_field_does_not_collapse_content"))
        state.value = "local form input"; settle(controlsHost)
        try click(try frame("inner", in: geometry), host: controlsHost)
        try require(state.count == 1 && state.expanded, L("message.the_inner_button_fires_once_without_collapsing"))
        try click(try header(), fraction: 0.65, host: controlsHost)
        try require(!state.expanded, L("message.heading_whitespace_collapses_content"))
        try click(try header(), fraction: 0.65, host: controlsHost)
        try require(state.expanded && state.value == "local form input", L("message.reopening_preserves_field_state"))
        checks.append("disclosure whitespace: expand, input focus, child action, collapse, reopen, preserved field state")
        let icon = try frame("icon", in: geometry)
        try require(icon.width >= 36 && icon.height >= 36, L("message.icon_button_dimensions"))
        try click(icon, host: controlsHost); try require(state.count == 2, L("message.icon_action_fires_once"))
        checks.append("icon: 36 x 36 minimum, single activation")
        state.disabled = true; settle(controlsHost)
        try click(try header(), fraction: 0.65, host: controlsHost)
        try require(state.expanded, L("message.disabled_disclosure_does_not_activate"))
        checks.append("disabled disclosure does not activate")
        let frames = try (0..<6).map { try frame("flow.\($0)", in: geometry) }
        try require(Set(frames.map { Int($0.minY.rounded()) }).count > 1, L("message.actions_wrap_in_a_narrow_window"))
        for rect in frames {
            try require(rect.minX >= 24 && rect.maxX <= 336 && rect.height >= 40, L("message.wrapped_buttons_preserve_dimensions_without_overflowing"))
            try click(rect, host: controlsHost)
        }
        try require(state.count == 8, L("message.all_six_wrapped_buttons_respond_independently_once"))
        checks.append("action flow: six independent clicks, wraps at 360 pt viewport, no overflow")
        try checkBitcoinCoins()
        checks.append("BTC coin selection, empty manual state, bulk selection, frozen inputs, refresh and reset")
        try checkFormControls()
        checks.append("form controls: padding focus, multiline editing, secure input, typed selections and disabled actions")
        try checkClipboardFeedback()
        checks.append("clipboard: native icon and text clicks copy to a private test pasteboard and show temporary confirmation")
        state.disabled = false; settle(controlsHost)
        if let bitmap = controlsHost.bitmapImageRepForCachingDisplay(in: controlsHost.bounds) {
            controlsHost.cacheDisplay(in: controlsHost.bounds, to: bitmap)
            if let data = bitmap.representation(using: .png, properties: [:]) { try data.write(to: destination.deletingLastPathComponent().appendingPathComponent("interaction-expanded.png"), options: .atomic) }
        }
        let report: [String: Any] = ["version": "0.10.1", "networkStarted": false, "vaultOpened": false, "nativePointerEvents": true, "checks": checks, "passed": true]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: destination, options: .atomic)
    }
    private static func checkBalanceSelection(_ model: AppModel) throws {
        let account = model.balanceJobs(for: .account)
        guard let token = account.first(where: { $0.token != nil }) else { throw WalletError.invalid("assets.missingToken") }
        try require(account.first?.token == nil && model.balanceJobs(for: .asset(token)) == [token], "assets.single")
        var changed = token.chain
        changed.selectRPC("https://fixture.invalid")
        let stale = AssetQuery(walletID: token.walletID, chain: changed, account: token.account, token: token.token)
        let other = AssetQuery(walletID: UUID(), chain: token.chain, account: token.account, token: token.token)
        try require(stale.id == token.id && model.balanceJobs(for: .asset(stale)).isEmpty, "assets.changedProvider")
        try require(model.balanceJobs(for: .asset(other)).isEmpty, "assets.changedWallet")
        try require(model.balanceJobs(for: .failed(network: token.chain.id)).isEmpty, "assets.noFailed")
        let original = model.local
        defer { model.local = original }
        var failed = AssetBalanceSnapshot(query: token, balance: nil, error: L("balance.throttled"))
        failed.scheduleRetry(.rateLimited(120), previous: nil)
        model.local.assetBalances = [failed]
        try require(model.balanceRetryDates[token.chain.id] == failed.retryAt && failed.retryAt != nil, "assets.retryDate")
        try require(!model.balanceJobs(for: .automatic, now: failed.attemptedAt.addingTimeInterval(119)).contains(token), "assets.wait")
        try require(model.balanceJobs(for: .automatic, now: failed.attemptedAt.addingTimeInterval(120)).contains(token), "assets.due")
        try require(model.balanceJobs(for: .failed(network: token.chain.id)) == [token], "assets.retryOne")
        var preferences = model.preferences
        preferences.autoRefreshAssets = false
        model.local.preferences = preferences
        try require(model.balanceRetryDates.isEmpty, "assets.retryDisabled")
    }

    private static func selectNextResult(_ window: NSWindow, host: NSView) throws {
        func press(_ key: String, _ code: UInt16, modifiers: NSEvent.ModifierFlags = []) throws {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code) else {
                throw WalletError.invalid("workspace.keyEvent")
            }
            window.sendEvent(event)
            settle(host)
        }
        try press("\u{F701}", 125, modifiers: [.numericPad, .function])
        try press("\r", 36)
    }

    private static func checkSearchMenus() throws {
        let model = AppModel(previewMode: true), networkFrames = Geometry()
        let networks = model.compatibleChains
        guard networks.count > 1, model.tokens.count >= 2 else { throw WalletError.invalid("search.fixtures") }
        let symbol = model.tokens[0].symbol
        let tokens = model.tokens.prefix(2).map {
            WalletChoice(id: $0.id, title: symbol, detail: $0.contract, asset: $0)
        }
        var picked: String?
        let choices = WalletChoiceList(title: L("message.receive_asset"), selection: tokens[0].id, options: tokens, assetChain: model.chain) { picked = $0 }
        let optionFrames = Geometry()
        let (options, list) = makeHost(choices, size: NSSize(width: 356, height: 198), geometry: optionFrames)
        defer { options.orderOut(nil) }
        try click(try frame("choice.search", in: optionFrames), host: list)
        try selectNextResult(options, host: list)
        try require(picked == tokens[1].id, "search.sameSymbol")
        model.chainID = networks[0].id
        var selected = false
        let view = NetworkSearchView { selected = true }.environmentObject(model)
        let (window, host) = makeHost(view, size: NSSize(width: 420, height: 590), geometry: networkFrames)
        defer { window.orderOut(nil) }
        try click(try frame("network.search", in: networkFrames), host: host)
        try selectNextResult(window, host: host)
        try require(selected && model.chainID == networks[1].id, "search.network")
        try require(!model.gate.isReady && model.sheet == nil, "search.offline")
    }

    private static func checkWorkspaceSearch(_ model: AppModel) throws {
        let geometry = Geometry()
        var selected: WorkspaceDestination?
        let view = WorkspaceSearch { selected = $0 }.environmentObject(model)
        let (window, host) = makeHost(view, size: NSSize(width: 600, height: 510), geometry: geometry)
        defer { window.orderOut(nil) }
        try click(try frame("quick.search", in: geometry), host: host)
        try require(window.firstResponder is NSTextView, "workspace.searchFocus")
        try selectNextResult(window, host: host)
        try require(selected?.id == "page." + Route.allCases[1].id, "workspace.keyboard." + (selected?.id ?? "noSelection"))
        selected = nil
        try click(try frame("quick.search", in: geometry), host: host)
        guard let input = window.firstResponder as? NSTextView else { throw WalletError.invalid("workspace.keyboardFocus") }
        input.insertText(Route.settings.title, replacementRange: NSRange(location: NSNotFound, length: 0))
        settle(host)
        try click(try frame("quick.page.settings", in: geometry), host: host)
        try require(selected?.id == "page.settings" && model.route == .activity, "workspace.searchResult")
        selected?.open(in: model)
        try require(model.route == .settings && model.sheet == nil, "workspace.openPage")
        let actions = WorkspaceDestination.results("", model: model)
        try require(!actions.contains { $0.id == "action.send" }, "workspace.watchOnly")
        guard let receive = actions.first(where: { $0.id == "action.receive" }), let wallet = model.wallet else {
            throw WalletError.invalid("workspace.receive")
        }
        let walletResults = WorkspaceDestination.results(wallet.name, model: model)
        try require(walletResults.contains { $0.id == "wallet." + wallet.id.uuidString }, "workspace.findWallet")
        let chainID = model.chainID
        guard let other = model.compatibleChains.first(where: { $0.id != chainID }),
              let match = WorkspaceDestination.results(other.name, model: model).first(where: { $0.id == "network." + String(other.id) }) else {
            throw WalletError.invalid("workspace.findNetwork")
        }
        model.busy = true
        match.open(in: model)
        try require(model.chainID == chainID, "workspace.busyNetwork")
        model.busy = false
        match.open(in: model)
        settle(host)
        try require(model.chainID == other.id && model.route == .assets, "workspace.openNetwork")
        receive.open(in: model)
        try require(model.sheet == nil, "workspace.changedAccount")
        model.unlocked = false
        selected?.open(in: model)
        try require(model.route == .assets && model.sheet == nil, "workspace.locked")
    }

    private final class CoinFixture: ObservableObject {
        @Published var selection: Set<UnspentOutput>?
        @Published var inventory: BitcoinCoins?
        var finished = false
    }
    private struct CoinControls: View {
        @ObservedObject var state: CoinFixture
        var body: some View {
            SheetFrame(title: L("btc.coins.title"), subtitle: L("btc.coins.scope"), width: 650) {
                BitcoinCoinPicker(inventory: $state.inventory, selection: $state.selection, recipient: "",
                                  amount: nil, rate: nil, done: { state.finished = true },
                                  probe: { "coins.row." + String($0.index) })
            }
        }
    }
    private static func checkBitcoinCoins() throws {
        let state = CoinFixture(), geometry = Geometry(), model = AppModel(previewMode: true)
        guard let chain = Chain.defaults.first(where: { $0.family == .bitcoin }) else { throw WalletError.networkBlocked }
        model.chainID = chain.id
        let rows = (0..<3).map { i in
            UnspentOutput(txid: String(repeating: "a", count: 64), index: UInt32(i),
                          value: BigUInt(4000 - 500 * i), confirmed: true)
        }
        state.inventory = BitcoinCoins(outputs: rows, reserved: [], frozen: [rows[2].id])
        let (window, host) = makeHost(CoinControls(state: state).environmentObject(model),
                                      size: NSSize(width: 670, height: 830), geometry: geometry)
        defer { window.orderOut(nil) }
        func tap(_ id: String) throws { try click(try frame("coins." + id, in: geometry), host: host) }
        try tap("row.0")
        try require(state.selection == [rows[0]], "coins.single")
        try tap("row.0")
        try tap("done")
        try require(state.selection == [] && !state.finished, "coins.empty")
        try tap("batch")
        try require(state.selection == [rows[0], rows[1]], "coins.skipFrozen")
        state.inventory = BitcoinCoins(outputs: [rows[0], rows[2]], reserved: [], frozen: [rows[2].id])
        settle(host)
        try tap("done")
        try require(!state.finished, "coins.changed")
        try tap("drop")
        try require(state.selection == [rows[0]], "coins.drop")
        try tap("reset")
        try require(state.selection == nil, "coins.automatic")
        try tap("done")
        try require(state.finished, "coins.accept")
    }

    private struct FormControls: View {
        @ObservedObject var state: Fixture
        @ViewState private var secret = ""
        var body: some View {
            VStack(spacing: 12) {
                WalletInput(L("message.local_field"), text: $state.value).interactionFrame("input")
                WalletSecureInput(L("message.vault_password"), text: $secret).interactionFrame("secure")
                WalletEditor(text: $state.value).frame(height: 80).interactionFrame("editor")
                WalletSegments(title: L("message.scope"), selection: $state.count, options: [
                    (0, L("message.pending")), (1, L("message.history"))
                ], probe: { "scope." + String($0) })
                Toggle(L("message.with_balance_only"), isOn: $state.expanded).interactionFrame("toggle")
            }.disabled(state.disabled).padding(20).walletControls()
        }
    }

    private static func checkFormControls() throws {
        let state = Fixture(), geometry = Geometry()
        let (window, host) = makeHost(FormControls(state: state), size: NSSize(width: 360, height: 420), geometry: geometry)
        defer { window.orderOut(nil) }
        for id in ["input", "secure"] {
            let area = try frame(id, in: geometry)
            try require(area.height >= 40 && area.width >= 310, "form.fieldSize." + id)
            try click(area, fraction: 0.015, host: host)
            guard let editor = window.firstResponder as? NSTextView else { throw WalletError.invalid("form.paddingFocus." + id) }
            if id == "input" {
                editor.insertText("42", replacementRange: NSRange(location: NSNotFound, length: 0))
                settle(host)
                try require(state.value == "42", "form.inputBinding")
            } else {
                try require((editor.delegate is NSSecureTextField) || (editor.superview?.superview is NSSecureTextField)
                            || String(describing: type(of: editor)).localizedCaseInsensitiveContains("secure"), "form.maskedEditor")
            }
        }
        let previous = window.firstResponder
        try click(try frame("editor", in: geometry), host: host)
        try require(window.firstResponder !== previous, "form.editorFocusChange")
        guard let editor = window.firstResponder as? NSTextView else { throw WalletError.invalid("form.editorFocus") }
        try require(editor.string == "42", "form.editorInitialValue")
        editor.insertText("first\nsecond", replacementRange: NSRange(location: 0, length: 2))
        settle(host)
        try require(state.value == "first\nsecond", "form.multiline")
        let second = try frame("scope.1", in: geometry), toggle = try frame("toggle", in: geometry)
        try click(second, fraction: 0.91, host: host)
        try click(toggle, fraction: 0.83, host: host)
        try require(state.count == 1 && state.expanded, "form.toggleAndSegment")
        state.disabled = true; settle(host)
        try click(try frame("scope.0", in: geometry), host: host)
        try click(toggle, host: host)
        try require(state.count == 1 && state.expanded, "form.disabled")

        var selected: Int? = 5
        let field = WalletChoiceField(title: L("message.refresh_interval"),
                                      value: Binding(get: { selected }, set: { selected = $0 }),
                                      choices: [(nil, "none", "—"), (5, "five", "5")])
        field.selection = "stale"
        try require(selected == 5, "form.unknownID")
        field.selection = "none"
        try require(selected == nil, "form.clearSelection")
        field.selection = "five"
        try require(selected == 5, "form.typedSelection")
    }

    private static func checkClipboardFeedback() throws {
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let fixture = "public clipboard fixture"
        for iconOnly in [true, false] {
            let geometry = Geometry(), labels = LanguageProbe()
            let presentation = iconOnly ? "icon" : "text"
            let button = ClipboardCopyButton(text: fixture, title: L("message.copy_address"), iconOnly: iconOnly, pasteboard: pasteboard)
                .walletControls()
                .interactionFrame("clipboard.button")
            let (window, host) = makeHost(button, size: NSSize(width: 240, height: 120), geometry: geometry, languageProbe: labels)
            defer { window.orderOut(nil) }
            pasteboard.clearContents()
            try require(labels.labels["clipboard.feedback"] == "", "clipboard.initialLabel")
            try click(try frame("clipboard.button", in: geometry), host: host)
            try require(labels.labels["clipboard.feedback"] == L("clipboard.copied"), "clipboard.\(presentation).successLabel")
            try require(pasteboard.string(forType: .string) == fixture, "clipboard.\(presentation).fixtureWritten")
            wait(2.2, host: host)
            try require(labels.labels["clipboard.feedback"] == "", "clipboard.feedbackDismissed")
        }
    }
    private static func makeHost<V: View>(_ root: V, size: NSSize, geometry: Geometry, languageProbe: LanguageProbe? = nil) -> (NSWindow, NSHostingView<some View>) {
        let view = NSHostingView(rootView: root.preferredColorScheme(.dark).frame(width: size.width, height: size.height).background(Color.veilBackground).coordinateSpace(name: "interaction-check").onPreferenceChange(InteractionFrames.self) { geometry.frames = $0 }.onPreferenceChange(I18nLabels.self) { languageProbe?.labels = $0 })
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view; window.setFrameOrigin(NSPoint(x: -10000, y: 0)); window.orderFront(nil); settle(view)
        return (window, view)
    }
    private static func click(_ rect: CGRect, fraction: CGFloat = 0.5, host: NSView) throws {
        guard let window = host.window else { throw WalletError.invalid(L("message.ui_check_window_missing")) }
        let local = NSPoint(x: rect.minX + rect.width * fraction, y: host.isFlipped ? rect.midY : host.bounds.height - rect.midY)
        let point = host.convert(local, to: nil)
        guard let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1),
              let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime + 0.01, windowNumber: window.windowNumber, context: nil, eventNumber: 2, clickCount: 1, pressure: 0) else { throw WalletError.invalid(L("message.ui_check_could_not_construct_pointer_events")) }
        host.mouseDown(with: down); host.mouseUp(with: up); settle(host)
    }
    private static func frame(_ id: String, in geometry: Geometry) throws -> CGRect {
        guard let rect = geometry.frames[id], !rect.isEmpty else { throw WalletError.invalid(L("message.ui_check_layout_not_found") + id) }; return rect
    }
    private static func settle(_ view: NSView) { view.layoutSubtreeIfNeeded(); RunLoop.current.run(until: Date().addingTimeInterval(0.18)); view.layoutSubtreeIfNeeded() }
    private static func require(_ condition: @autoclosure () throws -> Bool, _ message: String) throws { guard try condition() else { throw WalletError.invalid(L("message.ui_check_failed") + message) } }
}
#endif
