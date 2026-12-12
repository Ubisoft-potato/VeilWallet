import Foundation
import Testing
@testable import WalletCore

private let publicABIAddress = "0x000000000000000000000000000000000000dEaD"
private actor ABIResilienceTransport: PrivateRequesting {
    let scenario: String
    var requests: [PrivateRequest] = []
    var code = "0x6000"
    var sourcifyCalls = 0
    init(_ scenario: String) { self.scenario = scenario }
    func changeCode() { code = "0x6001" }
    func execute(_ request: PrivateRequest) async throws -> Data {
        requests.append(request)
        let result: JSONValue
        let abi: JSONValue = .array([
            .object(["type": .string("function"), "name": .string("transfer"), "stateMutability": .string("nonpayable"), "inputs": .array([.object(["name": .string("to"), "type": .string("address")]), .object(["name": .string("amount"), "type": .string("uint256")])]), "outputs": .array([])]),
            .object(["type": .string("function"), "name": .string("owner"), "stateMutability": .string("view"), "inputs": .array([]), "outputs": .array([.object(["type": .string("address")])])])
        ])
        if let body = request.body {
            let rpc = try JSONDecoder().decode(JSONValue.self, from: body)
            let value: JSONValue = rpc["method"] == .string("eth_chainId") ? .string(scenario == "rpcChain" ? "0x38" : "0x1") : .string(scenario == "noCode" ? "0x" : code)
            result = .object(["jsonrpc": .string("2.0"), "id": rpc["id"] ?? .null, "result": value])
        } else if request.url.host == "sourcify.dev" {
            sourcifyCalls += 1
            if scenario == "cancel" { throw CancellationError() }
            if scenario == "closed" { throw WalletError.networkBlocked }
            if scenario == "tls" { throw WalletError.transport(60) }
            if scenario == "unauthorized" { throw WalletError.http(401) }
            if !["sourcify", "identity"].contains(scenario), !(scenario == "retry" && sourcifyCalls == 2) { throw WalletError.http(403) }
            result = .object(["chainId": .string("1"), "address": .string(scenario == "identity" ? "0x0000000000000000000000000000000000000000" : publicABIAddress), "runtimeMatch": .string("exact_match"), "abi": abi])
        } else if request.url.host == "eth.blockscout.com" {
            if ["retry", "allDenied"].contains(scenario) { throw WalletError.http(403) }
            result = .object(["is_verified": .bool(scenario != "unverified"), "is_changed_bytecode": .bool(scenario == "changed"), "verified_twin_address_hash": scenario == "twin" ? .string(publicABIAddress) : .null,
                              "deployed_bytecode": .string(scenario == "codeMismatch" ? "0x6002" : code), "abi": abi,
                              "implementations": .array([.object(["address": .string(publicABIAddress)])])])
        } else { throw WalletError.invalid("Unexpected ABI resilience fixture request") }
        return try JSONEncoder().encode(result)
    }
}

struct ABIResilienceTests {
    @Test func sourcify403UsesIndependentVerifiedABIAndPreservesVoidOutputs() async throws {
        let transport = ABIResilienceTransport("fallback"), chain = Chain.defaults.first { $0.id == 1 }!
        let lookup = try await ContractInterfaceClient(transport: transport, isolation: "fixture").fetchResult(chain: chain, contract: publicABIAddress)
        #expect(lookup.source == .blockscout && !lookup.cached)
        #expect(lookup.interface.functions.first { $0.signature == "transfer(address,uint256)" }?.outputs.isEmpty == true)
        #expect(lookup.interface.functions.contains { $0.signature == "owner()" })
        let requests = await transport.requests
        let providers = requests.filter { $0.body == nil }
        #expect(providers.count == 2)
        #expect(providers.map(\.url.host) == ["sourcify.dev", "eth.blockscout.com"])
        #expect(providers[0].isolation != providers[1].isolation)
        #expect(providers.allSatisfy { $0.url.scheme == "https" && $0.url.user == nil && $0.url.password == nil })
        #expect(requests.filter { $0.body != nil }.count == 2)
    }
    @Test func sessionCacheRechecksCodeAndIsBoundToFullChainEndpoint() async throws {
        let transport = ABIResilienceTransport("fallback"), cache = ContractInterfaceCache(), chain = Chain.defaults.first { $0.id == 1 }!
        let client = ContractInterfaceClient(transport: transport, isolation: "fixture", cache: cache)
        _ = try await client.fetchResult(chain: chain, contract: publicABIAddress)
        #expect(try await client.fetchResult(chain: chain, contract: publicABIAddress).cached)
        #expect(await transport.requests.filter { $0.body == nil }.count == 2)
        #expect(await transport.requests.filter { $0.body != nil }.count == 4)
        await transport.changeCode()
        #expect(try await !client.fetchResult(chain: chain, contract: publicABIAddress).cached)
        var endpoint = chain; endpoint.rpcURL = "https://changed.example.invalid"
        #expect(try await !client.fetchResult(chain: endpoint, contract: publicABIAddress).cached)
        cache.clear()
        #expect(try await !client.fetchResult(chain: chain, contract: publicABIAddress).cached)
        #expect(await transport.requests.filter { $0.body == nil }.count == 8)
    }
    @Test func invalidVerificationBytecodeOrNetworkNeverBecomesABI() async throws {
        let chain = Chain.defaults.first { $0.id == 1 }!
        for scenario in ["identity", "codeMismatch", "changed", "twin", "rpcChain", "noCode", "unauthorized", "closed", "tls"] {
            let transport = ABIResilienceTransport(scenario)
            await #expect(throws: WalletError.self) { try await ContractInterfaceClient(transport: transport, isolation: "fixture").fetch(chain: chain, contract: publicABIAddress) }
            let requests = await transport.requests
            #expect(requests.filter { $0.url.host == "sourcify.dev" }.count <= 1)
            if ["identity", "rpcChain", "noCode", "unauthorized", "closed", "tls"].contains(scenario) { #expect(requests.allSatisfy { $0.url.host != "eth.blockscout.com" }) }
        }
    }
    @Test func retriesAreBoundedAndOnlyAfterRecoverableFailure() async throws {
        let chain = Chain.defaults.first { $0.id == 1 }!
        let retry = ABIResilienceTransport("retry")
        let lookup = try await ContractInterfaceClient(transport: retry, isolation: "fixture").fetchResult(chain: chain, contract: publicABIAddress)
        #expect(lookup.source == .sourcify)
        #expect(await retry.sourcifyCalls == 2)
        let failed = ABIResilienceTransport("allDenied")
        await #expect(throws: WalletError.self) { try await ContractInterfaceClient(transport: failed, isolation: "fixture").fetch(chain: chain, contract: publicABIAddress) }
        #expect(await failed.sourcifyCalls == 2)
        #expect(await failed.requests.filter { $0.body == nil }.count == 3)
        let unverified = ABIResilienceTransport("unverified")
        await #expect(throws: WalletError.self) { try await ContractInterfaceClient(transport: unverified, isolation: "fixture").fetch(chain: chain, contract: publicABIAddress) }
    }
    @Test func cancellationAndLockCannotPopulateOrReuseMetadata() async throws {
        let chain = Chain.defaults.first { $0.id == 1 }!, cache = ContractInterfaceCache(), transport = ABIResilienceTransport("cancel")
        await #expect(throws: CancellationError.self) { try await ContractInterfaceClient(transport: transport, isolation: "fixture", cache: cache).fetch(chain: chain, contract: publicABIAddress) }
        #expect(await transport.requests.filter { $0.body == nil }.count == 1)
        let stale = cache.token(), hash = Data([0x60, 0]).sha256Digest
        cache.clear()
        cache.insert(ContractInterfaceLookup(interface: .token, source: .sourcify), chain: chain, address: publicABIAddress, codeHash: hash, token: stale)
        #expect(cache.lookup(chain: chain, address: publicABIAddress, codeHash: hash) == nil)
        await #expect(throws: WalletError.self) { try await ContractInterfaceClient(transport: TorTransport(gate: NetworkGate()), isolation: "fixture", cache: cache).fetch(chain: chain, contract: publicABIAddress) }
    }
}
