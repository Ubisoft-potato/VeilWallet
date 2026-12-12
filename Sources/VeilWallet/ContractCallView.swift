import SwiftUI
import AppKit
import UniformTypeIdentifiers
import WalletCore
import BigInt

struct ContractCallView: View {
    @EnvironmentObject private var model: AppModel
    @ViewState private var contract = ""
    @ViewState private var presetID = ""
    @ViewState private var abiText = ""
    @ViewState private var abiExpanded = false
    @ViewState private var context: ContractInterfaceContext?
    @ViewState private var source = "contract.source_standard"
    @ViewState private var abiCached = false
    @ViewState private var signature = ""
    @ViewState private var values: [String] = []
    @ViewState private var functionSearch = ""
    @ViewState private var functionFilter = 0
    @ViewState private var functionBrowserExpanded = false
    @ViewState private var manual = false
    @ViewState private var manualSignature = "balanceOf(address)"
    @ViewState private var manualArguments = "[]"
    @ViewState private var manualNoReturn = false
    @ViewState private var nativeAmount = "0"
    @ViewState private var rawResult: String?
    @ViewState private var decodedResult: [String]?
    @ViewState private var resultFunction: ABIFunction?
    @ViewState private var decodeError = false
    @ViewState private var error: String?
    @ViewState private var busy = false
    @ViewState private var requestID = UUID()
    @ViewState private var operation: Task<Void, Never>?
    @ViewState private var evmPreview: TransactionPreview?
    @ViewState private var tronPreview: NativeTransferPlan?
    @ViewState private var importFile = false
    @ViewState private var importTarget: ContractInterfaceContext?

    private var function: ABIFunction? { context?.interface.functions.first { $0.id == signature } }
    private var presets: [TokenPreset] { ContractPresetCatalog.on(model.chain) }
    private var functions: [ABIFunction] {
        (context?.interface.functions ?? []).filter { (functionFilter == 0 || (functionFilter == 1 ? $0.readOnly : !$0.readOnly)) && (functionSearch.isEmpty || $0.signature.localizedCaseInsensitiveContains(functionSearch)) }
    }
    private var inputs: [String] { [contract, signature, nativeAmount, String(manual), manualSignature, manualArguments, String(manualNoReturn)] + values }
    private var scrollHeight: CGFloat { min(610, max(330, (NSScreen.main?.visibleFrame.height ?? 820) - 270)) }

    var body: some View {
        SheetFrame(title: L("message.contract_call"), subtitle: model.chain.name + L("message.arguments_encoded_locally_reads_and_simulation_use_tor"), width: 680) {
            ScrollView { content.padding(.trailing, 3) }.frame(height: scrollHeight).interactionFrame("contract.scroll")
            actions
        }
        .onAppear { resetNetwork() }
        .onChange(of: presetID) { _, id in if let preset = presets.first(where: { $0.id == id }) { selectPreset(preset) } }
        .onChange(of: contract) { _, _ in
            if let context, !context.matches(chain: model.chain, contract: contract) { self.context = nil; signature = ""; values = []; presetID = "" }
        }
        .onChange(of: inputs) { _, _ in invalidate() }
        .onChange(of: manual) { _, _ in nativeAmount = "0" }
        .onChange(of: model.chain) { _, _ in resetNetwork() }
        .onChange(of: model.walletID) { _, _ in resetNetwork() }
        .onChange(of: model.profileID) { _, _ in invalidate() }
        .onChange(of: model.epoch) { _, _ in invalidate() }
        .onDisappear { operation?.cancel() }
        .fileImporter(isPresented: $importFile, allowedContentTypes: [.json, .plainText], allowsMultipleSelection: false, onCompletion: importABI)
        .sheet(isPresented: Binding(get: { evmPreview != nil || tronPreview != nil }, set: { if !$0 { evmPreview = nil; tronPreview = nil } })) {
            if let evmPreview { EVMReviewView(preview: evmPreview).environmentObject(model) }
            else if let tronPreview { TronTransactionReviewView(plan: tronPreview).environmentObject(model) }
        }
    }
    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            targetFields
            abiControls
            if manual { manualFields } else { functionFields }
            if manual || function?.payable == true {
                FieldLabel(title: L("message.attached_native_asset_93ac1172") + model.chain.symbol) { WalletInput("0", text: $nativeAmount).disabled(busy) }
            }
            if rawResult != nil { resultPanel }
            Toggle(L("contract.manual_mode"), isOn: $manual).disabled(busy)
            ErrorText(text: error)
            Text(L("contract.interface_notice")).font(.system(size: 11)).foregroundStyle(.secondary).i18nLabel("contract.hint", L("contract.interface_notice"))
        }
    }
    private var targetFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !presets.isEmpty {
                WalletChoiceField(title: L("contract.common_contracts"), selection: $presetID,
                                  options: [WalletChoice(id: "", title: L("contract.custom_target"))] + presets.map {
                    WalletChoice(id: $0.id, title: $0.symbol + " · " + LK($0.provenance), detail: $0.contract, keywords: $0.name)
                }).disabled(busy).interactionFrame("contract.presets")
            }
            FieldLabel(title: L("message.contract_address")) {
                HStack {
                    WalletInput(model.chain.family == .tron ? "T…" : L("placeholder.evm_address"), text: $contract).font(.system(size: 12, design: .monospaced)).disabled(busy)
                    ClipboardCopyButton(text: contract, title: L("message.copy_contract"), iconOnly: true).disabled(contract.isEmpty)
                }
            }
            if let preset = presets.first(where: { $0.id == presetID }) {
                Text(preset.name + " · " + model.chain.name + " · " + L("message.decimals_0", preset.decimals)).font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }.i18nLabel("contract.target", contract)
    }
    private var abiControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let context {
                Text((abiCached ? L("contract.source_cached") + " · " : "") + L(source) + " · " + L("contract.function_count", context.interface.functions.count)).font(.system(size: 11)).foregroundStyle(Color.veilAccent)
                if context.interface.unsupportedCount > 0 { Text(L("contract.unsupported_count", context.interface.unsupportedCount)).font(.system(size: 11)).foregroundStyle(.orange) }
            }
            DisclosureGroup(L("contract.interface_settings"), isExpanded: Binding(get: { abiExpanded || context == nil }, set: { abiExpanded = $0 })) {
                VStack(alignment: .leading, spacing: 10) {
                    ActionFlow {
                        Button(L("contract.standard_token_interface")) { load(.token, source: "contract.source_standard") }.disabled(busy)
                        Button(model.chain.family == .tron ? L("contract.fetch_node_abi") : L("contract.fetch_verified_abi")) { fetchABI() }.disabled(busy || !model.ready)
                    }
                    Text(model.chain.family == .tron ? L("contract.node_abi_privacy") : L("contract.sourcify_privacy")).font(.system(size: 10)).foregroundStyle(.secondary)
                    DisclosureGroup(L("contract.import_abi")) {
                        VStack(alignment: .leading, spacing: 10) {
                            WalletEditor(text: $abiText).font(.system(size: 11, design: .monospaced)).frame(height: 115).disabled(busy)
                            HStack {
                                Button(L("contract.parse_abi")) { parseABI() }.disabled(busy || abiText.isEmpty)
                                Button(L("contract.choose_abi_file")) { prepareImport() }.disabled(busy)
                            }
                        }.padding(.top, 8)
                    }
                }.padding(.top, 8)
            }
        }
    }
    private var functionFields: some View {
        VStack(alignment: .leading, spacing: 10) {
            if context != nil {
                DisclosureGroup(isExpanded: $functionBrowserExpanded) {
                HStack {
                    WalletSearch(prompt: L("contract.search_functions"), text: $functionSearch)
                    WalletSegments(title: L("contract.function_filter"), selection: $functionFilter, options: [
                        (0, L("contract.all_functions")),
                        (1, L("contract.read_label")),
                        (2, L("contract.write_label"))
                    ]).frame(width: 230)
                }.disabled(busy)
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(functions) { item in
                            Button { choose(item); functionBrowserExpanded = false } label: {
                                HStack(spacing: 10) {
                                    Text(item.signature).font(.system(size: 12, design: .monospaced)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                                    Pill(text: item.readOnly ? L("contract.read_label") : item.payable ? L("contract.payable_label") : L("contract.write_label"), color: item.readOnly ? .veilGreen : .veilAccent)
                                }.padding(10).frame(minHeight: 42)
                            }.buttonStyle(RowButtonStyle(selected: signature == item.id, cornerRadius: 9)).disabled(busy)
                                .interactionFrame("contract.function." + item.id)
                        }
                    }
                }.frame(height: functions.isEmpty ? 40 : min(190, CGFloat(functions.count) * 49))
                if functions.isEmpty { Text(L("contract.no_matching_functions")).font(.system(size: 11)).foregroundStyle(.secondary) }
                } label: {
                    HStack {
                        Text(function?.signature ?? L("contract.search_functions")).font(.system(size: 12, weight: .medium, design: .monospaced)).lineLimit(2)
                        Spacer()
                        if let function { Pill(text: function.readOnly ? L("contract.read_label") : L("contract.write_label"), color: function.readOnly ? .veilGreen : .veilAccent) }
                    }
                }.interactionFrame("contract.function_browser")
            }
            if let function {
                VStack(alignment: .leading, spacing: 10) {
                    Text(function.signature).font(.system(size: 13, weight: .semibold, design: .monospaced)).textSelection(.enabled).i18nLabel("contract.selected", function.signature)
                    ForEach(Array(function.inputs.enumerated()), id: \.offset) { index, parameter in parameterField(parameter, index: index) }
                    if function.inputs.isEmpty { Text(L("contract.no_arguments")).font(.system(size: 11)).foregroundStyle(.secondary) }
                    Text(L("contract.integer_units_notice")).font(.system(size: 10)).foregroundStyle(.secondary).i18nLabel("contract.argument_count", String(function.inputs.count))
                }
            } else { Text(L("contract.load_interface_first")).font(.system(size: 12)).foregroundStyle(.secondary) }
        }
    }
    private func parameterField(_ parameter: ABIParameter, index: Int) -> some View {
        let binding = Binding<String>(get: { values.indices.contains(index) ? values[index] : "" }, set: { if values.indices.contains(index) { values[index] = $0 } })
        return FieldLabel(title: (parameter.name.isEmpty ? L("contract.argument_number", index + 1) : parameter.name) + " · " + parameter.type) {
            VStack(alignment: .leading, spacing: 6) {
                if parameter.type == "bool" {
                    WalletSegments(title: parameter.name, selection: binding, options: [
                        ("false", L("contract.boolean_false")),
                        ("true", L("contract.boolean_true"))
                    ])
                } else if parameter.type.hasSuffix("]") || parameter.type.hasPrefix("(") {
                    WalletEditor(text: binding).font(.system(size: 12, design: .monospaced)).frame(height: 60)
                    Text(L("contract.compound_arguments")).font(.system(size: 10)).foregroundStyle(.secondary)
                } else {
                    HStack {
                        WalletInput(parameter.type == "address" ? (model.chain.family == .tron ? "T…" : "0x…") : parameter.type, text: binding).font(.system(size: 12, design: .monospaced))
                        if parameter.type == "address", let sender = model.address { Button(L("contract.use_current_address")) { binding.wrappedValue = sender } }
                    }
                }
            }.disabled(busy).interactionFrame("contract.argument." + String(index))
        }
    }
    private var manualFields: some View {
        VStack(alignment: .leading, spacing: 12) {
            FieldLabel(title: L("message.canonical_function_signature")) { WalletInput(L("placeholder.contract_function"), text: $manualSignature) }
            FieldLabel(title: L("message.arguments_json_string_array_integers_use_base_units")) { WalletEditor(text: $manualArguments).font(.system(size: 12, design: .monospaced)).frame(height: 80) }
            Text(L("contract.manual_address_notice")).font(.system(size: 10)).foregroundStyle(.secondary)
            if model.chain.family == .tron { Toggle(L("contract.no_return"), isOn: $manualNoReturn) }
        }.disabled(busy)
    }
    private var resultPanel: some View {
        Panel(padding: 14) {
            VStack(alignment: .leading, spacing: 10) {
                Text(resultFunction == nil ? L("message.return_data") : L("contract.decoded_result")).font(.headline)
                if let decodedResult, let resultFunction {
                    ForEach(Array(zip(resultFunction.outputs, decodedResult).enumerated()), id: \.offset) { item in
                        ReviewDetail((item.element.0.name.isEmpty ? L("contract.output_number", item.offset + 1) : item.element.0.name) + " · " + item.element.0.type, item.element.1)
                    }
                    if decodedResult.isEmpty { Text(L("contract.no_return")) }
                }
                if decodeError { Text(L("contract.result_decode_failed")).font(.system(size: 11)).foregroundStyle(.orange) }
                if resultFunction == nil { Text(rawResult ?? "").font(.system(size: 10, design: .monospaced)).textSelection(.enabled).lineLimit(12) }
                else { DisclosureGroup(L("message.return_data")) { Text(rawResult ?? "").font(.system(size: 10, design: .monospaced)).textSelection(.enabled).lineLimit(12) } }
            }
        }
    }
    private var actions: some View {
        HStack {
            if busy { Button(L("message.cancel_request")) { invalidate() }; ProgressView().controlSize(.small) }
            Spacer()
            if manual || function?.readOnly == true { Button(L("message.read_only_call")) { execute(write: false) }.disabled(busy || !model.ready || (!manual && function == nil)) }
            if manual || function?.readOnly == false { Button(L("message.simulate_and_preview_transaction")) { execute(write: true) }.buttonStyle(PrimaryButton()).disabled(busy || !model.ready || model.wallet?.canSign != true || !model.canSendCurrentAccount) }
        }
    }
    private func invalidate() {
        operation?.cancel(); operation = nil; requestID = UUID(); busy = false; rawResult = nil; decodedResult = nil; resultFunction = nil; decodeError = false; evmPreview = nil; tronPreview = nil; error = nil
    }
    private func resetNetwork() {
        invalidate(); context = nil; contract = ""; presetID = ""; abiText = ""; abiExpanded = false; functionBrowserExpanded = false; signature = ""; values = []; nativeAmount = "0"; manual = false; manualArguments = "[]"; functionSearch = ""; functionFilter = 0
        if let preset = presets.first { presetID = preset.id; selectPreset(preset) }
    }
    private func choose(_ function: ABIFunction) {
        invalidate(); signature = function.id; values = function.inputs.map { $0.type == "bool" ? "false" : "" }; nativeAmount = "0"
        if function.signature == "balanceOf(address)", let address = model.address { values = [address] }
    }
    private func selectPreset(_ preset: TokenPreset) { contract = preset.contract; abiText = ""; load(.token, source: "contract.source_standard") }
    private func load(_ interface: ContractInterface, source: String, cached: Bool = false) {
        invalidate()
        do {
            context = try ContractInterfaceContext(chain: model.chain, contract: contract, interface: interface); self.source = source; abiCached = cached; manual = false; abiExpanded = false; functionBrowserExpanded = false
            if let function = interface.functions.first(where: { $0.signature == "balanceOf(address)" }) ?? interface.functions.first { choose(function) }
        } catch { context = nil; signature = ""; values = []; self.error = error.localizedDescription }
    }
    private func parseABI() {
        do { load(try ContractInterface(data: Data(abiText.utf8)), source: "contract.source_imported") } catch { self.error = error.localizedDescription }
    }
    private func prepareImport() {
        do { importTarget = try ContractInterfaceContext(chain: model.chain, contract: contract, interface: .token); importFile = true } catch { self.error = error.localizedDescription }
    }
    private func importABI(_ selection: Result<[URL], Error>) {
        do {
            guard model.unlocked, let importTarget, importTarget.matches(chain: model.chain, contract: contract), let url = try selection.get().first, url.isFileURL else { throw WalletError.invalid(L("contract.abi_context_changed")) }
            let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 512 * 1024 else { throw WalletError.invalid(L("contract.abi_too_large")) }
            let data = try Data(contentsOf: url); let interface = try ContractInterface(data: data)
            abiText = String(decoding: data, as: UTF8.self); load(interface, source: "contract.source_imported")
        } catch let error as CocoaError where error.code == .userCancelled {} catch { self.error = error.localizedDescription }
    }
    private func fetchABI() {
        invalidate(); let run = requestID, chain = model.chain, target = contract, walletID = model.walletID, profileID = model.profileID, epoch = model.epoch
        busy = true
        operation = Task { @MainActor in
            defer { if requestID == run { busy = false; operation = nil } }
            do {
                let result = try await ContractInterfaceClient(transport: TorTransport(gate: model.gate), isolation: "abi:" + UUID().uuidString, cache: model.contractInterfaces).fetchResult(chain: chain, contract: target)
                guard !Task.isCancelled, requestID == run, model.ready, model.epoch == epoch, model.chain == chain, model.walletID == walletID, model.profileID == profileID else { return }
                load(result.interface, source: result.source.labelKey, cached: result.cached)
            } catch { if requestID == run, !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
    private func execute(write: Bool) {
        invalidate(); let run = requestID, chain = model.chain, walletID = model.walletID, profileID = model.profileID, epoch = model.epoch, sender = model.address, draft = inputs
        busy = true
        operation = Task { @MainActor in
            defer { if requestID == run { busy = false; operation = nil } }
            do {
                let target = try ContractInterfaceContext.address(contract, chain: chain)
                let selected = manual ? nil : try context?.function(signature, chain: chain, contract: contract)
                guard manual || selected != nil else { throw WalletError.invalid(L("contract.load_interface_first")) }
                let callSignature = selected?.signature ?? manualSignature
                let arguments: [String]
                if let selected { arguments = try selected.encodedArguments(values, family: chain.family) }
                else {
                    guard manualArguments.utf8.count <= 128_000 else { throw WalletError.invalid(L("contract.abi_invalid_values")) }
                    let raw = try JSONDecoder().decode([String].self, from: Data(manualArguments.utf8))
                    arguments = chain.family == .tron ? try ContractABI.mapAddresses(types: ContractABI.types(callSignature), arguments: raw) { address in
                        if TronAddress.validate(address) { return try TronAddress.evm(address) }
                        guard Ethereum.validateAddress(address) else { throw WalletError.invalid(L("contract.abi_invalid_values")) }; return address
                    } : raw
                }
                let amount = try Ethereum.parseUnits(nativeAmount, decimals: chain.decimals); try selected?.validateNativeValue(amount)
                let output: Data?
                var evm: TransactionPreview?, tron: NativeTransferPlan?
                if chain.isEVM {
                    let rpc = model.client(), call = try ContractInvocation(contract: target, signature: callSignature, arguments: arguments, nativeValue: amount)
                    if write { guard let sender else { throw WalletError.locked }; evm = try await rpc.prepareContract(sender: sender, invocation: call); output = nil }
                    else { output = try await rpc.readContract(call, sender: sender) }
                } else {
                    guard chain.family == .tron else { throw WalletError.invalid(L("contract.invalid_target")) }
                    let client = TronContractClient(transport: TorTransport(gate: model.gate), chain: chain, isolation: model.isolationKey)
                    let call = try TronInvocation(contract: target, signature: callSignature, arguments: arguments, callValue: amount, allowsEmptyResult: selected?.outputs.isEmpty ?? manualNoReturn)
                    if write { guard let sender else { throw WalletError.locked }; tron = try await client.prepare(sender: sender, invocation: call); output = nil }
                    else { output = try await client.read(call, sender: sender) }
                }
                guard !Task.isCancelled, requestID == run, inputs == draft, model.ready, model.epoch == epoch, model.chain == chain, model.walletID == walletID, model.profileID == profileID, model.address == sender else { return }
                evmPreview = evm; tronPreview = tron
                if let output {
                    rawResult = "0x" + output.hexString; resultFunction = selected
                    if let selected { do { decodedResult = try selected.decodedOutput(output, family: chain.family) } catch { decodeError = true } }
                }
            } catch { if requestID == run, !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}
