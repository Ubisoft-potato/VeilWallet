import Foundation

/// Optional, explicit ABI lookup. No wallet address, balance, identifier or
/// signing material is sent. The application supplies only TorTransport here.
public struct ContractInterfaceClient: Sendable {
    private struct ProviderUnavailable: Error {}
    let transport: any PrivateRequesting
    let isolation: String
    let cache: ContractInterfaceCache?
    public init(transport: any PrivateRequesting, isolation: String, cache: ContractInterfaceCache? = nil) { self.transport = transport; self.isolation = isolation; self.cache = cache }
    public func fetch(chain: Chain, contract: String) async throws -> ContractInterface {
        try await fetchResult(chain: chain, contract: contract).interface
    }
    public func fetchResult(chain: Chain, contract: String) async throws -> ContractInterfaceLookup {
        try Task.checkCancellation()
        if chain.family == .tron {
            return try await ContractInterfaceLookup(interface: TronContractClient(transport: transport, chain: chain, isolation: isolation).contractInterface(contract: contract), source: .tronNode)
        }
        guard chain.isEVM, Ethereum.validateAddress(contract), contract.lowercased() != "0x" + String(repeating: "0", count: 40) else { throw WalletError.invalid(L("contract.invalid_target")) }
        let address = Ethereum.checksumAddress(contract)
        let rpc = RPCClient(transport: transport, chain: chain, isolation: isolation + ":rpc")
        try await rpc.verifyChain()
        guard let encoded = try await rpc.call("eth_getCode", params: [.string(address), .string("latest")]).string else { throw WalletError.invalid(L("contract.abi_identity_mismatch")) }
        let code = try Data(strictHex: encoded)
        guard !code.isEmpty, code.count <= 128_000 else { throw WalletError.invalid(L("contract.abi_identity_mismatch")) }
        let token = cache?.token(), codeHash = code.sha256Digest
        if let cached = cache?.lookup(chain: chain, address: address, codeHash: codeHash) { try Task.checkCancellation(); return cached }
        let result = try await fetchEVM(chain: chain, address: address, code: code)
        try Task.checkCancellation()
        if let token { cache?.insert(result, chain: chain, address: address, codeHash: codeHash, token: token) }
        return result
    }
    private func fetchEVM(chain: Chain, address: String, code: Data) async throws -> ContractInterfaceLookup {
        let firstError: Error
        do { return try await sourcify(chain: chain, address: address) }
        catch { guard Self.recoverable(error) else { throw error }; firstError = error }
        // Try a separately operated verified-contract service before repeating
        // a denied request. Pinned chain-specific hosts; no response-supplied URL.
        if let host = Self.blockscoutHost(chain) {
            do { return try await blockscout(host: host, address: address, code: code) }
            catch { guard Self.recoverable(error) else { throw error } }
        }
        if Self.retryable(firstError) {
            try await Task.sleep(for: .seconds(1))
            do { return try await sourcify(chain: chain, address: address) }
            catch { guard Self.recoverable(error) else { throw error } }
        }
        throw WalletError.invalid(L("contract.abi_lookup_failed"))
    }
    private func sourcify(chain: Chain, address: String) async throws -> ContractInterfaceLookup {
        var url = URLComponents(string: "https://sourcify.dev/server/v2/contract/" + String(chain.id) + "/" + address)!
        url.queryItems = [URLQueryItem(name: "fields", value: "abi")]
        let data = try await request(url.url!)
        guard data.count <= 1024 * 1024 else { throw WalletError.invalid(L("contract.abi_too_large")) }
        let record = try JSONDecoder().decode(JSONValue.self, from: data)
        guard record["chainId"]?.string == String(chain.id), record["address"]?.string?.lowercased() == address.lowercased() else { throw WalletError.invalid(L("contract.abi_identity_mismatch")) }
        guard ["match", "exact_match"].contains(record["runtimeMatch"]?.string ?? ""), let abi = record["abi"], abi != .null else { throw ProviderUnavailable() }
        return try ContractInterfaceLookup(interface: ContractInterface(data: JSONEncoder().encode(abi)), source: .sourcify)
    }
    private func blockscout(host: String, address: String, code: Data) async throws -> ContractInterfaceLookup {
        let data = try await request(URL(string: "https://" + host + "/api/v2/smart-contracts/" + address)!)
        guard data.count <= 4 * 1024 * 1024 else { throw WalletError.invalid(L("contract.abi_too_large")) }
        let record = try JSONDecoder().decode(JSONValue.self, from: data)
        guard record["is_verified"] == .bool(true), let abi = record["abi"], abi != .null else { throw ProviderUnavailable() }
        guard let deployed = record["deployed_bytecode"]?.string, try Data(strictHex: deployed) == code,
              record["is_changed_bytecode"] != .bool(true), record["verified_twin_address_hash"] == nil || record["verified_twin_address_hash"] == .null else { throw WalletError.invalid(L("contract.abi_identity_mismatch")) }
        if let reported = record["address_hash"]?.string { guard reported.lowercased() == address.lowercased() else { throw WalletError.invalid(L("contract.abi_identity_mismatch")) } }
        return try ContractInterfaceLookup(interface: ContractInterface(data: JSONEncoder().encode(abi)), source: .blockscout)
    }
    private func request(_ url: URL) async throws -> Data {
        try Task.checkCancellation()
        let data = try await transport.execute(PrivateRequest(url: url, isolation: isolation + ":" + UUID().uuidString, policy: .managedRead))
        try Task.checkCancellation(); return data
    }
    static func blockscoutHost(_ chain: Chain) -> String? {
        let hosts: [UInt64: String] = [1: "eth.blockscout.com", 10: "optimism.blockscout.com", 100: "gnosis.blockscout.com", 8453: "base.blockscout.com", 42161: "arbitrum.blockscout.com", 11155111: "eth-sepolia.blockscout.com"]
        guard let pinned = Chain.defaults.first(where: { $0.id == chain.id }), pinned.isEVM, pinned.isTestnet == chain.isTestnet else { return nil }
        return hosts[chain.id]
    }
    private static func recoverable(_ error: Error) -> Bool {
        if retryable(error) { return true }
        return error as? WalletError == .http(404) || error is ProviderUnavailable
    }
    private static func retryable(_ error: Error) -> Bool {
        guard let error = error as? WalletError else { return false }
        switch error {
        case .rateLimited: return true
        case .http(let status): return [403, 408, 429, 500, 502, 503, 504].contains(status)
        case .transport(let code): return [5, 6, 7, 28, 52, 55, 56].contains(code)
        default: return false
        }
    }
}
