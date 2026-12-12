import Foundation
import Testing
import BigInt
@testable import WalletCore

private let abiPublicAddress = "0x000000000000000000000000000000000000dEaD"
private let abiPublicContract = "TR7NHqjeKQxGTCi8q8ZY4pL8otSzgjLj6t"
private func abiEntry(_ name: String, inputs: [[String: Any]] = [], outputs: [[String: Any]] = [], state: String = "view") -> [String: Any] {
    ["type": "function", "name": name, "inputs": inputs, "outputs": outputs, "stateMutability": state]
}
private func abi(_ entries: [[String: Any]]) throws -> ContractInterface { try ContractInterface(data: JSONSerialization.data(withJSONObject: entries)) }

private actor InterfaceTransport: PrivateRequesting {
    let scenario: String
    var requests: [PrivateRequest] = []
    init(_ scenario: String = "valid") { self.scenario = scenario }
    func execute(_ request: PrivateRequest) async throws -> Data {
        requests.append(request)
        let response: JSONValue
        let envelope = try request.body.map { try JSONDecoder().decode(JSONValue.self, from: $0) }
        if envelope?["jsonrpc"] == .string("2.0") {
            let result: JSONValue = envelope?["method"] == .string("eth_chainId") ? .string("0x1") : .string("0x6000")
            response = .object(["jsonrpc": .string("2.0"), "id": envelope?["id"] ?? .null, "result": result])
        } else if request.url.host?.hasSuffix("blockscout.com") == true { throw WalletError.http(404) }
        else if request.url.host == "sourcify.dev" {
            if scenario == "missing" { throw WalletError.http(404) }
            let item: JSONValue = .object(["type": .string("function"), "name": .string("decimals"), "stateMutability": .string("view"), "inputs": .array([]), "outputs": .array([.object(["name": .string(""), "type": .string("uint8")])])])
            response = .object(["chainId": .string(scenario == "wrongChain" ? "56" : "1"), "address": .string(scenario == "wrongAddress" ? "0x0000000000000000000000000000000000000000" : abiPublicAddress), "runtimeMatch": scenario == "unverified" ? .null : .string("exact_match"), "abi": .array([item])])
        } else {
            let body = try request.body.map { try JSONDecoder().decode(JSONValue.self, from: $0) }
            switch request.url.path {
            case "/wallet/getblockbynum": response = .object(["blockID": .string(scenario == "wrongChain" ? String(repeating: "0", count: 64) : try TronNetwork.genesis(for: NetworkCatalog.nativeChains.first { $0.family == .tron }!))])
            case "/wallet/getcontract":
                let entry: JSONValue = .object(["type": .string("Function"), "name": .string("symbol"), "constant": .bool(true), "stateMutability": .string("View"), "outputs": .array([.object(["name": .string(""), "type": .string("string")])])])
                response = .object(["bytecode": .string("6000"), "contract_address": .string(scenario == "wrongAddress" ? try TronAddress.base58(abiPublicAddress) : abiPublicContract), "abi": scenario == "missing" ? .object([:]) : .object(["entrys": .array([entry])])])
            case "/wallet/getaccount": response = .object(["address": body?["address"] ?? .null, "balance": .unsigned(9_000_000_000)])
            case "/wallet/getnowblock": response = .object(["blockID": .string(String(repeating: "0", count: 64)), "block_header": .object(["raw_data": .object(["timestamp": .unsigned(UInt64(Date().timeIntervalSince1970 * 1000))])])])
            case "/wallet/getchainparameters": response = .object(["chainParameter": .array([.object(["key": .string("getEnergyFee"), "value": .number(420)]), .object(["key": .string("getTransactionFee"), "value": .number(1000)]), .object(["key": .string("getMaxFeeLimit"), "value": .unsigned(15_000_000_000)])])])
            case "/wallet/triggerconstantcontract":
                let values: [JSONValue] = scenario == "symbol" ? [.string(try ContractABI.parameters(types: ["string"], arguments: ["USDT"]).hexString)] : []
                response = .object(["result": .object(["result": .bool(true)]), "constant_result": .array(values), "energy_used": .number(1000), "transaction": .object(["ret": .array([.object(["contractRet": .string(scenario == "revert" ? "REVERT" : "SUCCESS")])])])])
            default: throw WalletError.invalid("Unexpected ABI fixture request")
            }
        }
        return try JSONEncoder().encode(response)
    }
}

struct ContractInterfaceTests {
    @Test func independentReturnVectorsCoverNestedDynamicAndStaticABI() throws {
        struct Corpus: Decodable { let vectors: [Vector] }
        struct Vector: Decodable { let types: [String]; let encoded: String; let arguments: [String] }
        let url = try #require(Bundle.module.url(forResource: "contract-interface-reference", withExtension: "json"))
        let vectors = try JSONDecoder().decode(Corpus.self, from: Data(contentsOf: url)).vectors
        #expect(vectors.count == 5)
        for vector in vectors {
            let data = try Data(strictHex: vector.encoded)
            #expect(try ContractABI.decode(types: vector.types, data: data) == vector.arguments)
            #expect(try ContractABI.parameters(types: vector.types, arguments: vector.arguments) == data)
        }
    }
    @Test func solidityAndTronABIsPreserveOverloadsTuplesAndMutability() throws {
        let entries = [abiEntry("read", inputs: [["name": "items", "type": "tuple[]", "components": [["name": "owner", "type": "address"], ["name": "amount", "type": "uint"]]]], outputs: [["name": "n", "type": "int"]]),
                       abiEntry("transfer", inputs: [["type": "address"]], state: "nonpayable"),
                       abiEntry("transfer", inputs: [["type": "address"], ["type": "uint256"]], state: "payable"),
                       ["type": "event", "name": "Transfer", "inputs": []]]
        let parsed = try abi(entries)
        #expect(parsed.functions.map(\.signature) == ["read((address,uint256)[])", "transfer(address)", "transfer(address,uint256)"])
        #expect(parsed.functions[0].readOnly); #expect(parsed.functions[0].outputs[0].type == "int256")
        #expect(!parsed.functions[1].payable); #expect(parsed.functions[2].payable)
        #expect(throws: WalletError.self) { try parsed.functions[1].validateNativeValue(1) }
        try parsed.functions[2].validateNativeValue(1)
        let tron: [String: Any] = ["abi": ["entrys": [["type": "Function", "name": "read", "constant": true, "stateMutability": "View", "outputs": [["type": "uint256"]]]]]]
        #expect(try ContractInterface(data: JSONSerialization.data(withJSONObject: tron)).functions.first?.readOnly == true)
        #expect(try ContractInterface(data: JSONSerialization.data(withJSONObject: ["abi": entries])).functions.count == 3)
    }
    @Test func unsupportedFunctionsAreVisibleAsExcludedAndAmbiguityFailsClosed() throws {
        let valid = abiEntry("ok")
        let partial = try abi([valid, abiEntry("bad", inputs: [["type": "fixed128x18"]])])
        #expect(partial.functions.count == 1); #expect(partial.unsupportedCount == 1)
        #expect(throws: WalletError.self) { try abi([abiEntry("bad", inputs: [["type": "bytes33"]])]) }
        #expect(throws: WalletError.self) { try abi([valid, abiEntry("ok", state: "payable")]) }
        // Known independent 4-byte selector collision: 0x42966c68.
        #expect(throws: WalletError.self) { try abi([abiEntry("burn", inputs: [["type": "uint256"]]), abiEntry("collate_propagate_storage", inputs: [["type": "bytes16"]])]) }
        #expect(throws: WalletError.self) { try ContractInterface(data: Data(repeating: 32, count: 512 * 1024 + 1)) }
        #expect(throws: WalletError.self) { try abi(Array(repeating: valid, count: 513)) }
        #expect(try abi([valid, valid]).functions.count == 1)
        for injected in ["", "uint256,uint256", "address,uint256"] {
            #expect(throws: WalletError.self) { try abi([abiEntry("bad", inputs: [["type": injected]])]) }
        }
    }
    @Test func malformedReturnOffsetsPaddingAndWidthsCannotBecomeValues() throws {
        // Many dynamic entries alias one child. Bound work before canonical
        // re-encoding; the 6 KiB input must not expand into 262,144 containers.
        var aliased = ContractABI.word(32)
        for _ in 0..<3 { aliased += ContractABI.word(64); for _ in 0..<64 { aliased += ContractABI.word(2048) } }
        aliased += ContractABI.word(0)
        #expect(throws: WalletError.self) { try ContractABI.decode(types: ["uint256[][][][]"], data: aliased) }
        let maximum = (BigUInt(1) << 256) - 1
        for data in [ContractABI.word(maximum), ContractABI.word(31) + ContractABI.word(0), ContractABI.word(32) + ContractABI.word(maximum)] {
            #expect(throws: WalletError.self) { try ContractABI.decode(types: ["bytes"], data: data) }
        }
        #expect(throws: WalletError.self) { try ContractABI.decode(types: ["bool"], data: ContractABI.word(2)) }
        #expect(throws: WalletError.self) { try ContractABI.decode(types: ["uint8"], data: ContractABI.word(256)) }
        #expect(throws: WalletError.self) { try ContractABI.decode(types: ["int8"], data: ContractABI.word(255)) }
        #expect(throws: WalletError.self) { try ContractABI.decode(types: ["address"], data: ContractABI.word(BigUInt(1) << 200)) }
        #expect(throws: WalletError.self) { try ContractABI.decode(types: ["uint256"], data: ContractABI.word(1) + ContractABI.word(2)) }
        var string = try ContractABI.parameters(types: ["string"], arguments: ["a"]); string[string.count - 1] = 1
        #expect(throws: WalletError.self) { try ContractABI.decode(types: ["string"], data: string) }
        #expect(throws: WalletError.self) { try ContractABI.decode(types: [], data: ContractABI.word(0)) }
        let sliced = (Data([0]) + ContractABI.word(42)).dropFirst()
        #expect(try ContractABI.decode(types: ["uint256"], data: sliced) == ["42"])
    }
    @Test func tronAddressLeavesAreConvertedInsideNestedArgumentsAndReturns() throws {
        let function = try #require(abi([abiEntry("test", inputs: [["name": "owners", "type": "address[]"], ["type": "tuple", "components": [["type": "address"], ["type": "bool"]]]], outputs: [["type": "address[]"]])]).functions.first)
        let tron = try TronAddress.base58(abiPublicAddress)
        let normalized = try function.encodedArguments([ContractABI.json([tron]), ContractABI.json([tron, "false"])], family: .tron)
        #expect(try JSONDecoder().decode([String].self, from: Data(normalized[0].utf8)) == [abiPublicAddress.lowercased()])
        let returned = try ContractABI.parameters(types: ["address[]"], arguments: [ContractABI.json([abiPublicAddress])])
        #expect(try function.decodedOutput(returned, family: .tron) == [ContractABI.json([tron])])
        #expect(throws: WalletError.self) { try function.encodedArguments([ContractABI.json(["Tinvalid"]), ContractABI.json([tron, "false"])], family: .tron) }
    }
    @Test func interfaceBindingsAndPresetAddressesCannotLeakAcrossNetworks() throws {
        let eth = try #require(Chain.defaults.first { $0.id == 1 }), bsc = try #require(Chain.defaults.first { $0.id == 56 })
        let binding = try ContractInterfaceContext(chain: eth, contract: abiPublicAddress, interface: .token)
        #expect(binding.matches(chain: eth, contract: abiPublicAddress.lowercased()))
        #expect(!binding.matches(chain: bsc, contract: abiPublicAddress))
        var endpoint = eth; endpoint.rpcURL = "https://changed.example.invalid"
        #expect(throws: WalletError.self) { try binding.function("balanceOf(address)", chain: endpoint, contract: abiPublicAddress) }
        #expect(throws: WalletError.self) { try binding.function("balanceOf(address)", chain: eth, contract: "0x0000000000000000000000000000000000000000") }
        #expect(ContractPresetCatalog.on(eth).first?.symbol == "USDT")
        #expect(ContractPresetCatalog.on(bsc).first?.contract != ContractPresetCatalog.on(eth).first?.contract)
        #expect(ContractPresetCatalog.on(TronNetwork.nile).isEmpty)
        #expect(ContractPresetCatalog.on(NetworkCatalog.nativeChains.first { $0.family == .tron }!).contains { $0.symbol == "USDT" && $0.contract == abiPublicContract })
    }
    @Test func sourcifyLookupIsBoundedExplicitAndContainsNoWalletData() async throws {
        let chain = try #require(Chain.defaults.first { $0.id == 1 }), transport = InterfaceTransport()
        let result = try await ContractInterfaceClient(transport: transport, isolation: "fixture").fetch(chain: chain, contract: abiPublicAddress)
        #expect(result.functions.first?.signature == "decimals()")
        let requests = await transport.requests.filter { $0.url.host == "sourcify.dev" }
        #expect(requests.count == 1); #expect(requests[0].body == nil)
        #expect(requests[0].url.host == "sourcify.dev"); #expect(requests[0].url.query == "fields=abi")
        #expect(requests[0].url.path == "/server/v2/contract/1/" + abiPublicAddress)
        for scenario in ["wrongChain", "wrongAddress", "unverified", "missing"] {
            await #expect(throws: WalletError.self) { try await ContractInterfaceClient(transport: InterfaceTransport(scenario), isolation: "fixture").fetch(chain: chain, contract: abiPublicAddress) }
        }
        await #expect(throws: WalletError.self) { try await ContractInterfaceClient(transport: TorTransport(gate: NetworkGate()), isolation: "fixture").fetch(chain: chain, contract: abiPublicAddress) }
    }
    @Test func tronNodeABIAndVoidCallsUseGenesisSimulationAndFeeGuards() async throws {
        let chain = try #require(NetworkCatalog.nativeChains.first { $0.family == .tron }), sender = try TronAddress.base58(abiPublicAddress)
        let result = try await ContractInterfaceClient(transport: InterfaceTransport(), isolation: "fixture").fetch(chain: chain, contract: abiPublicContract)
        let function = try #require(result.functions.first)
        #expect(function.signature == "symbol()"); #expect(function.readOnly)
        let client = TronContractClient(transport: InterfaceTransport("symbol"), chain: chain, isolation: "fixture")
        #expect(try function.decodedOutput(await client.read(TronInvocation(contract: abiPublicContract, signature: "symbol()", arguments: [])), family: .tron) == ["USDT"])
        for scenario in ["wrongChain", "wrongAddress", "missing"] {
            await #expect(throws: WalletError.self) { try await ContractInterfaceClient(transport: InterfaceTransport(scenario), isolation: "fixture").fetch(chain: chain, contract: abiPublicContract) }
        }
        let call = try TronInvocation(contract: abiPublicContract, signature: "setValue(uint256)", arguments: ["7"], allowsEmptyResult: true)
        let writer = TronContractClient(transport: InterfaceTransport(), chain: chain, isolation: "fixture")
        let plan = try await writer.prepare(sender: sender, invocation: call)
        #expect(plan.contract == call); #expect(plan.feeBudget > 0)
        try await writer.revalidate(plan)
        await #expect(throws: WalletError.self) { try await TronContractClient(transport: InterfaceTransport("revert"), chain: chain, isolation: "fixture").prepare(sender: sender, invocation: call) }
        let strict = try TronInvocation(contract: abiPublicContract, signature: "setValue(uint256)", arguments: ["7"])
        await #expect(throws: WalletError.self) { try await writer.read(strict, sender: sender) }
        #expect(call.data == strict.data)
        #expect(try JSONDecoder().decode(TronInvocation.self, from: JSONEncoder().encode(strict)).allowsEmptyResult == nil)
    }
}
