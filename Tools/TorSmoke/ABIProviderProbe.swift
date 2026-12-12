import Foundation
import WalletCore

enum ABIProviderProbe {
    static func run(gate: NetworkGate) async throws {
        let transport = TorTransport(gate: gate)
        let contract = ContractPresetCatalog.on(Chain.defaults.first { $0.id == 1 }!).first { $0.symbol == "USDT" }!.contract
        let urls = [
            ("Sourcify", "https://sourcify.dev/server/v2/contract/1/" + contract + "?fields=abi"),
            ("Blockscout", "https://eth.blockscout.com/api/v2/smart-contracts/" + contract)
        ]
        for (name, path) in urls {
            do {
                let data = try await transport.execute(PrivateRequest(url: URL(string: path)!, isolation: UUID().uuidString))
                let record = try JSONDecoder().decode(JSONValue.self, from: data)
                TorSmoke.output("PROVIDER: " + name + " returned JSON; verified=" + String(record["is_verified"] == .bool(true)) + "; ABI=" + String(record["abi"] != nil) + "; code=" + String(record["deployed_bytecode"] != nil) + "; address=" + String(record["address_hash"] != nil))
            } catch { TorSmoke.output("PROVIDER: " + name + " " + error.localizedDescription) }
        }
    }
}
