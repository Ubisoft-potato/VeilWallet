import Foundation
import WalletCore

struct EVMProbeResult: Codable, Sendable {
    let chainID: UInt64
    let name: String
    let rpcURL: String
    let feeModel: String
    var status = "unavailable"
    var balanceRead = false
    var feeQuote = false
    var gasEstimate = false
    var additionalFeeEstimate = false
    var message: String?
}
struct EVMProbeReport: Codable {
    let checkedAt: Date
    var usesPublicAddress = true
    var broadcastsTransactions = false
    let results: [EVMProbeResult]
}
@MainActor enum EVMProbe {
    // Both the EVM and DEX checks must use the same per-chain endpoint.
    // A legacy bare URL is unambiguous only when a single chain is selected.
    nonisolated static func rpcOverrides(_ args: [String], chainIDs: Set<UInt64>) throws -> [UInt64: String] {
        var result: [UInt64: String] = [:]
        for i in args.indices where args[i] == "--evm-rpc" {
            guard args.indices.contains(i + 1) else { throw WalletError.invalid("Missing probe RPC") }
            let value = args[i + 1]
            let id: UInt64, endpoint: String
            if value.hasPrefix("https://"), chainIDs.count == 1, let only = chainIDs.first {
                id = only
                endpoint = value
            } else {
                let pair = value.split(separator: "=", maxSplits: 1)
                guard pair.count == 2, let chain = UInt64(pair[0]) else {
                    throw WalletError.invalid("Use --evm-rpc CHAIN_ID=https://host for multi-network probes")
                }
                id = chain
                endpoint = String(pair[1])
            }
            guard let url = URL(string: endpoint), result[id] == nil else { throw WalletError.invalid("Invalid or duplicate probe RPC") }
            try PrivateRequest.validate(url)
            result[id] = endpoint
        }
        return result
    }

    static func run(gate: NetworkGate) async throws {
        let args = CommandLine.arguments
        var chains = Chain.defaults.filter { $0.isEVM && !$0.isTestnet && (args.contains("--evm-all") || $0.isMainstreamEVM) }
        if let index = args.firstIndex(of: "--evm-ids"), args.count > index + 1 {
            let ids = Set(args[index + 1].split(separator: ",").compactMap { UInt64($0) })
            chains = Chain.defaults.filter { $0.isEVM && ids.contains($0.id) }
        }
        let overrides = try rpcOverrides(args, chainIDs: Set(chains.map(\.id)))
        for i in chains.indices {
            if let url = overrides[chains[i].id] { chains[i].selectRPC(url) }
        }
        var results: [EVMProbeResult] = []
        await withTaskGroup(of: EVMProbeResult.self, returning: Void.self) { group in
            var next = 0
            for _ in 0..<min(3, chains.count) {
                let chain = chains[next]; next += 1
                group.addTask { await inspect(chain, gate: gate) }
            }
            while let result = await group.next() {
                results.append(result)
                let status = result.status.uppercased()
                let identity = "\(result.name) (\(result.chainID))"
                let detail = result.message ?? result.feeModel
                TorSmoke.output("\(status): \(identity) · \(detail)")
                if next < chains.count {
                    let chain = chains[next]; next += 1
                    group.addTask { await inspect(chain, gate: gate) }
                }
            }
        }
        results.sort { $0.chainID < $1.chainID }
        if let index = args.firstIndex(of: "--evm-report"), args.count > index + 1 {
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(EVMProbeReport(checkedAt: Date(), results: results)).write(to: URL(fileURLWithPath: args[index + 1]), options: .atomic)
        }
        let readyCount = results.filter { $0.status == "ready" }.count
        TorSmoke.output("EVM: \(readyCount) ready / \(results.count) checked; no signatures or broadcasts")
    }
    nonisolated static func inspect(_ chain: Chain, gate: NetworkGate) async -> EVMProbeResult {
        var result = EVMProbeResult(chainID: chain.id, name: chain.name, rpcURL: chain.rpcURL, feeModel: chain.evmFeeModel.rawValue)
        do {
            return try await withThrowingTaskGroup(of: EVMProbeResult.self) { group in
                group.addTask {
                    var item = result
                    var stage = "chain ID"
                    do {
                    let client = RPCClient(transport: TorTransport(gate: gate), chain: chain, isolation: "evm-probe:" + String(chain.id) + ":" + UUID().uuidString)
                    try await client.verifyChain()
                    // A public burn address; never read a user wallet or transmit an address set.
                    let address = "0x000000000000000000000000000000000000dEaD"
                    stage = "balance"
                    _ = try await client.balance(address: address); item.balanceRead = true
                    stage = "fee quote"
                    let quote = try await client.feeQuote(); item.feeQuote = true
                    if !chain.canTransfer { item.status = "readOnly"; item.message = chain.feeNotice; return item }
                    do {
                        stage = "estimate gas"
                        let response = try await client.call("eth_estimateGas", params: [.object(["from": .string(address), "to": .string(address), "value": .string("0x0")])])
                        guard let hex = response.string else { throw WalletError.invalid("Gas 估算缺少整数结果") }
                        let gas = try Ethereum.decodeQuantity(hex)
                        let transaction = try EVMTransaction(chainID: chain.id, nonce: 0, maxPriorityFee: quote.maxPriorityFee, maxFee: quote.maxFee, gasLimit: (gas * 120 + 99) / 100, to: address, value: 0, mode: quote.mode)
                        item.gasEstimate = true
                        stage = "additional fee"
                        _ = try await client.additionalFees(for: transaction)
                        item.additionalFeeEstimate = chain.evmFeeModel != .executionOnly
                        item.status = item.additionalFeeEstimate ? "ready" : "partial"
                        item.message = chain.feeNotice
                    } catch { item.status = "partial"; item.message = stage + ": " + error.localizedDescription }
                    } catch { item.message = stage + ": " + error.localizedDescription }
                    return item
                }
                group.addTask { try await Task.sleep(for: .seconds(45)); throw WalletError.invalid("Tor 节点检查超时") }
                defer { group.cancelAll() }
                guard let first = try await group.next() else { throw WalletError.invalid("没有节点检查结果") }; return first
            }
        } catch { result.message = error.localizedDescription; return result }
    }
}
