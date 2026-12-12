import Foundation
import WalletCore
import BigInt

/// Read only a caller-supplied transaction. Emit receipt/fee diagnostics, never
/// addresses, signatures, raw signed transactions or calldata.
enum TronFailureProbe {
    private static func address(_ value: String) -> String? {
        if TronAddress.validate(value) { return value }
        guard value.count == 42, value.hasPrefix("41") else { return nil }
        return try? TronAddress.base58("0x" + value.dropFirst(2))
    }
    static func run(gate: NetworkGate, transactionID: String) async throws {
        guard transactionID.count == 64, transactionID.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }) else { throw WalletError.invalid("Invalid TRON transaction ID") }
        let chain = NetworkCatalog.nativeChains.first { $0.family == .tron }!
        let transport = TorTransport(gate: gate), isolation = UUID().uuidString
        try await TronContractClient(transport: transport, chain: chain, isolation: isolation).verifyChain()
        func read(_ path: String, solid: Bool = false) async throws -> JSONValue {
            let url = URL(string: chain.rpcURL)!.appendingPathComponent((solid ? "walletsolidity/" : "wallet/") + path)
            let body = try JSONEncoder().encode(JSONValue.object(["value": .string(transactionID)]))
            return try JSONDecoder().decode(JSONValue.self, from: await transport.execute(PrivateRequest(url: url, body: body, isolation: isolation)))
        }
        let transaction = try await read("gettransactionbyid"), info = try await read("gettransactioninfobyid")
        guard transaction["txID"]?.string?.lowercased() == transactionID.lowercased(), info["id"]?.string?.lowercased() == transactionID.lowercased() else { throw WalletError.invalid("TRON transaction unavailable or identity mismatch") }
        var report: [String: JSONValue] = [:]
        let solid = try await read("gettransactioninfobyid", solid: true)
        report["solidified"] = .bool(solid["id"]?.string?.lowercased() == transactionID.lowercased() && solid["receipt"]?["result"] == info["receipt"]?["result"])
        for key in ["fee", "blockNumber", "blockTimeStamp", "result"] { report[key] = info[key] }
        for key in ["energy_usage", "energy_usage_total", "energy_fee", "energy_penalty_total", "net_usage", "net_fee", "result"] { report["receipt_" + key] = info["receipt"]?[key] }
        for key in ["fee_limit", "timestamp", "expiration"] { report[key] = transaction["raw_data"]?[key] }
        if case .array(let ret) = transaction["ret"], ret.count == 1 { report["contractRet"] = ret.first?["contractRet"] }
        func redact(_ text: String) -> String {
            String(text.prefix(512)).replacingOccurrences(of: #"(?:0x|41)?[0-9a-fA-F]{40,}|T[1-9A-HJ-NP-Za-km-z]{33}"#, with: "[redacted]", options: .regularExpression)
        }
        if let message = info["resMessage"]?.string { report["message"] = .string(redact((try? Data(strictHex: message)).flatMap { String(data: $0, encoding: .utf8) } ?? message)) }
        if case .array(let results) = info["contractResult"], let hex = results.first?.string, let data = try? Data(strictHex: hex), data.count >= 4 {
            report["returnSelector"] = .string(Data(data.prefix(4)).hexString)
            if data == Data(Data("TransactionDeadlinePassed()".utf8).keccak256.prefix(4)) { report["knownError"] = .string("TransactionDeadlinePassed()") }
            if data.prefix(4).hexString == "08c379a0", let decoded = try? ContractABI.decode(types: ["string"], data: data.dropFirst(4)), let reason = decoded.first { report["revertReason"] = .string(redact(reason)) }
        }
        if case .array(let contracts) = transaction["raw_data"]?["contract"], contracts.count == 1, let call = contracts.first {
            report["type"] = call["type"]
            let value = call["parameter"]?["value"]
            report["call_value"] = value?["call_value"]
            if let target = value?["contract_address"]?.string, let address = address(target) {
                report["knownTarget"] = .string(address == TronDexClient.universalRouter ? "SUN Universal Router" : address == TronDexClient.v2Router ? "SunSwap V2 Router" : TokenCatalog.all.first { $0.chainID == chain.id && $0.contract == address }?.symbol ?? "Other contract")
            }
            if let hex = value?["data"]?.string, let data = try? Data(strictHex: hex), data.count >= 4 {
                let selector = data.prefix(4).hexString; report["selector"] = .string(selector)
                let signatures = ["execute(bytes,bytes[],uint256)", "swapExactTokensForTokens(uint256,uint256,address[],address,uint256)", "swapExactETHForTokens(uint256,address[],address,uint256)", "swapExactTokensForETH(uint256,uint256,address[],address,uint256)", "approve(address,uint256)"]
                if let signature = signatures.first(where: { Data($0.utf8).keccak256.prefix(4).hexString == selector }) {
                    report["signature"] = .string(signature)
                    if let args = try? ContractABI.decode(types: ContractABI.types(signature), data: data.dropFirst(4)) {
                        if signature.hasPrefix("execute") { report["commands"] = .string(args[0]) }
                        if !signature.hasPrefix("approve"), let deadline = args.last { report["deadline"] = .string(deadline) }
                    }
                }
            }
        }
        let encoded = try JSONEncoder().encode(JSONValue.object(report))
        TorSmoke.output(String(decoding: encoded, as: UTF8.self))
    }
}
