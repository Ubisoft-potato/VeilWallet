import Foundation
import WalletCore

@main struct TorSmoke {
    @MainActor static func main() async {
        do { try await run() }
        catch { output("FAIL: " + error.localizedDescription); exit(1) }
    }
    @MainActor static func run() async throws {
        guard CommandLine.arguments.count >= 2 else { throw WalletError.invalid("Usage: TorSmoke /absolute/path/to/TorRuntime.bundle [--networks | --litecoin | --evm | --evm-all] [--evm-ids IDs] [--evm-report path]") }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("veil-tor-smoke-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = NetworkGate()
        let tor = TorController(gate: gate, bundle: URL(fileURLWithPath: CommandLine.arguments[1]), dataDirectory: directory)
        defer { tor.stop() }
        let bridges = (ProcessInfo.processInfo.environment["VEIL_TOR_SMOKE_BRIDGES"] ?? "").split(whereSeparator: \.isNewline).map(String.init)
        tor.start(bridges: bridges)
        var previous = ""
        for _ in 0..<240 {
            if previous != tor.state.label { output(tor.state.label); previous = tor.state.label }
            if tor.state == .ready { break }
            if case .failed(let message) = tor.state { throw WalletError.invalid(message) }
            try await Task.sleep(for: .milliseconds(500))
        }
        guard gate.isReady else { throw WalletError.invalid("Tor did not bootstrap within 120 seconds; all requests remain blocked") }
        let request = try PrivateRequest(url: URL(string: "https://check.torproject.org/api/ip")!, isolation: UUID().uuidString)
        let response = try await TorTransport(gate: gate).execute(request)
        let json = try JSONDecoder().decode(JSONValue.self, from: response)
        guard json["IsTor"] == .bool(true) else { throw WalletError.invalid("Tor exit verification failed") }
        output("PASS: Tor exit verified (IP deliberately omitted)")
        try await RPCClient(transport: TorTransport(gate: gate), chain: Chain.defaults[0], isolation: UUID().uuidString).verifyChain()
        output("PASS: default EVM chain ID verified over Tor")
        if let index = CommandLine.arguments.firstIndex(of: "--tron-transaction"), CommandLine.arguments.count > index + 1 { try await TronFailureProbe.run(gate: gate, transactionID: CommandLine.arguments[index + 1]) }
        if CommandLine.arguments.contains("--networks") || CommandLine.arguments.contains("--litecoin") {
            let accounts = try publicAccounts()
            let litecoinOnly = CommandLine.arguments.contains("--litecoin")
            let native = NetworkCatalog.nativeChains.filter { ![.nostr, .starknet, .eos].contains($0.family) && $0.configured && (!litecoinOnly || $0.family == .litecoin) }
            for chain in native {
                let selected = accounts.filter { chain.profileKeys.contains($0.profileID) && $0.supportsPublicBalanceQuery }
                for account in litecoinOnly ? selected : Array(selected.prefix(1)) {
                do {
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        group.addTask {
                            _ = try await NativeBalanceClient(transport: TorTransport(gate: gate), chain: chain, isolation: UUID().uuidString).balance(account: account)
                        }
                        group.addTask { try await Task.sleep(for: .seconds(25)); throw WalletError.invalid("节点检查超时") }
                        defer { group.cancelAll() }; _ = try await group.next()
                    }
                    output("PASS: " + chain.name + (litecoinOnly ? " / " + account.profileID : "") + " balance over Tor")
                } catch {
                    if litecoinOnly { throw error }
                    output("UNAVAILABLE: " + chain.name + " · " + error.localizedDescription)
                }
                }
            }
        }
        if CommandLine.arguments.contains("--evm") || CommandLine.arguments.contains("--evm-all") || CommandLine.arguments.contains("--evm-ids") {
            try await EVMProbe.run(gate: gate)
        }
        if CommandLine.arguments.contains("--contracts") { try await ContractProbe.run(gate: gate) }
        if CommandLine.arguments.contains("--abi-providers") { try await ABIProviderProbe.run(gate: gate) }
        if CommandLine.arguments.contains("--abi-fallback") { try await ABIFallbackProbe.run(gate: gate) }
        if CommandLine.arguments.contains("--tron-bridge-preparation") { try await TronPreparationProbe.run(gate: gate, bridge: true) }
        if CommandLine.arguments.contains("--tron-preparation") { try await TronPreparationProbe.run(gate: gate) }
        if CommandLine.arguments.contains("--contract-interfaces") || CommandLine.arguments.contains("--tron-contract-interface") { try await ContractInterfaceProbe.run(gate: gate, tronOnly: CommandLine.arguments.contains("--tron-contract-interface")) }
        let checkCoins = CommandLine.arguments.contains("--bitcoin-utxos")
        if CommandLine.arguments.contains("--bitcoin-fees") || checkCoins {
            guard let bitcoin = Chain.defaults.first(where: { $0.family == .bitcoin }) else { throw WalletError.invalid("Missing BTC chain") }
            let fixture = checkCoins ? try publicAccounts().first { $0.profileID == "btc.segwit" } : nil
            if checkCoins && fixture == nil { throw WalletError.invalid("No public Bitcoin fixture") }
            var nodes = [bitcoin]
            if CommandLine.arguments.contains("--compare-bitcoin-fees"), let endpoint = bitcoin.alternateBalanceURL {
                var alternate = bitcoin
                alternate.selectRPC(endpoint)
                nodes.append(alternate)
            }
            var failures = 0
            for node in nodes {
                output("Checking BTC node · " + (URL(string: node.rpcURL)?.host ?? "BTC"))
                do {
                    let transport = BitcoinReadProbe(tor: TorTransport(gate: gate), fixture: fixture)
                    let client = NativeTransferClient(transport: transport, chain: node, isolation: UUID().uuidString)
                    if let fixture {
                        let coins = try await client.bitcoinCoins(account: fixture)
                        output(coins.outputs.isEmpty ? "PASS: Empty BTC UTXO list decoded" : "PASS: Nonempty BTC UTXO list decoded")
                    }
                    if CommandLine.arguments.contains("--bitcoin-fees") {
                        let fees = try await client.bitcoinFeeEstimates()
                        for target in [2, 6, 24] {
                            guard let rate = fees[target] else { throw WalletError.invalid("Missing BTC fee target") }
                            output("PASS: BTC " + String(target) + " blocks · " + rate + " sat/vB")
                        }
                    }
                } catch is CancellationError { throw CancellationError() }
                catch { failures += 1; output("UNAVAILABLE: " + error.localizedDescription) }
            }
            guard failures == 0 else { throw WalletError.invalid("BTC node checks unavailable: " + String(failures)) }
        }
        if CommandLine.arguments.contains("--bitcoin-providers") { try await PortfolioProbe.bitcoin(gate: gate) }
        if CommandLine.arguments.contains("--parallel-balances") { try await PortfolioProbe.parallel(gate: gate) }
        if CommandLine.arguments.contains("--asset-probe") { try await PortfolioProbe.run(gate: gate) }
        if CommandLine.arguments.contains("--market-probe") { try await MarketPriceProbe.run(gate: gate) }
        if CommandLine.arguments.contains("--transactions") { try await TransactionProbe.run(gate: gate) }
        if CommandLine.arguments.contains("--inspect-bsc-swap") { try await SwapInspectionProbe.run(gate: gate) }
        if CommandLine.arguments.contains("--bridge-probe") || CommandLine.arguments.contains("--privacy-probe") { try await BridgePrivacyProbe.run(gate: gate) }
        if CommandLine.arguments.contains("--dex") || CommandLine.arguments.contains("--dex-all") || CommandLine.arguments.contains("--dex-ids") { try await DexProbe.run(gate: gate) }
        tor.stop()
        do {
            _ = try await TorTransport(gate: gate).execute(request)
            throw WalletError.invalid("Kill switch failed")
        } catch WalletError.networkBlocked { output("PASS: stopped Tor blocks requests") }
    }
    private static func publicAccounts() throws -> [WalletAccount] {
        let phrase = "abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about"
        return try MultichainCrypto.deriveAccounts(phrase: phrase)
    }
    static func output(_ value: String) { FileHandle.standardOutput.write(Data((value + "\n").utf8)) }
}

private struct BitcoinReadProbe: PrivateRequesting {
    let tor: TorTransport
    let fixture: WalletAccount?
    func execute(_ request: PrivateRequest) async throws -> Data {
        let genesis = request.url.path.hasSuffix("/block-height/0")
        let coins = fixture.map { request.url.path.hasSuffix("/address/" + $0.networkAddress + "/utxo") } ?? false
        guard request.body == nil, request.url.query == nil, coins || genesis || request.url.path.hasSuffix("/fee-estimates") else {
            throw WalletError.networkBlocked
        }
        TorSmoke.output(coins ? "Reading public fixture UTXOs" : genesis ? "Reading Bitcoin genesis" : "Reading fee estimates")
        return try await tor.execute(request)
    }
}
