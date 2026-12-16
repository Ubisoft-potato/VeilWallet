import Testing
import Foundation
import BigInt
@testable import WalletCore

private let bridgeOwner = "0x000000000000000000000000000000000000dEaD"
private let bridgeTronOwner = "TNUC9Qb1rRpS5CbWLmNMxXBjyFoydXjWFR"
private func bridgeSelector(_ s: String) -> String { Data(Data(s.utf8).keccak256.prefix(4)).hexString }
private struct BridgeRPC: PrivateRequesting {
    var allowance: BigUInt = 0
    var badPeer = false
    var highFee = false
    var allbridgeOutput: BigUInt = 9_990_000
    var wrongChain = false
    var stargateMaximum = BigUInt(10).power(30)
    var stargateDebit: BigUInt = 10_000_000
    var zeroFee = false
    func execute(_ request: PrivateRequest) async throws -> Data {
        let body = try JSONDecoder().decode(JSONValue.self, from: request.body!)
        let tron = request.url.host == "tron.test", bsc = request.url.host == "bsc.test"
        let source = BridgeCatalog.find(tron ? "allbridge-oft-tron" : "allbridge-oft-eth")!
        let target = BridgeCatalog.find(tron ? "allbridge-oft-eth" : "allbridge-oft-tron")!
        func result(_ value: JSONValue) throws -> Data { try JSONEncoder().encode(tron ? value : .object(["jsonrpc": .string("2.0"), "id": body["id"]!, "result": value])) }
        let method = tron ? request.url.lastPathComponent : body["method"]!.string!
        if method == "getblockbynum" { return try result(.object(["blockID": .string("00000000000000001ebf88508a03865c71d452e25f4d51194196a1d22b6653dc")])) }
        if method == "getcontract" { return try result(.object(["bytecode": .string("6000")])) }
        if tron && method == "getaccount" {
            return try result(.object(["address": body["address"] ?? .null, "balance": .unsigned(9_000_000_000)]))
        }
        if tron && method == "getnowblock" {
            let milliseconds = UInt64(Date().timeIntervalSince1970 * 1000)
            return try result(.object(["blockID": .string(String(repeating: "01", count: 32)),
                                       "block_header": .object(["raw_data": .object(["timestamp": .unsigned(milliseconds)])])]))
        }
        if tron && method == "getchainparameters" {
            return try result(.object(["chainParameter": .array([
                .object(["key": .string("getEnergyFee"), "value": .number(420)]),
                .object(["key": .string("getTransactionFee"), "value": .number(1000)]),
                .object(["key": .string("getMaxFeeLimit"), "value": .unsigned(15_000_000_000)])
            ])]))
        }
        if method == "eth_chainId" { return try result(.string(wrongChain ? "0x2" : bsc ? "0x38" : "0x1")) }
        if method == "eth_getCode" { return try result(.string("0x6000")) }
        if method == "eth_getTransactionCount" { return try result(.string("0x0")) }
        if method == "eth_getBalance" { return try result(.string(Ethereum.quantity(BigUInt(10).power(24)))) }
        if method == "eth_estimateGas" { return try result(.string("0x30d40")) }
        if method == "eth_maxPriorityFeePerGas" || method == "eth_gasPrice" { return try result(.string("0x1")) }
        if method == "eth_getBlockByNumber" { return try result(.object(["baseFeePerGas": .string("0x1"), "timestamp": .string("0x70000000")])) }
        guard method == "eth_call" || method == "triggerconstantcontract" else { throw WalletError.invalid("Unexpected bridge mock method") }
        var params: [JSONValue] = []; if case .array(let p) = body["params"] { params = p }
        let data = tron ? body["data"]!.string! : params[0]["data"]!.string!.replacingOccurrences(of: "0x", with: "")
        let sig = String(data.prefix(8))
        let to = tron ? body["contract_address"]!.string! : params[0]["to"]!.string!
        func addressWord(_ a: String) throws -> Data { try Data(strictHex: BridgeEndpoint.word(a, networkID: tron ? TronAddress.chainID : 1)) }
        let output: Data
        switch sig {
        case bridgeSelector("decimals()"): output = ContractABI.word(bsc ? 18 : 6)
        case bridgeSelector("sharedDecimals()"): output = ContractABI.word(6)
        case bridgeSelector("chainId()"): output = ContractABI.word(BigUInt(source.protocolID))
        case bridgeSelector("getEidByChainId(uint256)"): output = ContractABI.word(BigUInt(target.endpointID))
        case bridgeSelector("oftAddress(address,uint256)"): output = try addressWord(source.contract)
        case bridgeSelector("token()"): output = try addressWord(bsc ? BridgeCatalog.find("stargate-usdt-bsc")!.tokenAddress : source.tokenAddress)
        case bridgeSelector("peers(uint32)"): output = badPeer ? ContractABI.word(1) : try Data(strictHex: BridgeEndpoint.word(target.contract, networkID: target.networkID))
        case bridgeSelector("adminFeeShareBP(address)"): output = ContractABI.word(10)
        case bridgeSelector("receiveAmount(address,uint256,uint256)"):
            #expect(data.hasSuffix(ContractABI.word(10_000_000).hexString))
            output = ContractABI.word(allbridgeOutput)
        case bridgeSelector("relayerFee(address,uint256,uint256)"): output = ContractABI.word(zeroFee ? 0 : highFee ? 200 : 100)
        case bridgeSelector("allowance(address,address)"): output = ContractABI.word(allowance)
        case bridgeSelector("balanceOf(address)"): output = ContractABI.word(BigUInt(10).power(24))
        case bridgeSelector("quoteOFT(" + BridgeClient.sendTuple + ")"):
            let scale = BigUInt(10).power(bsc ? 12 : 0)
            output = [BigUInt(1), stargateMaximum, 160, stargateDebit * scale, 9_999_999 * scale, 0].reduce(Data()) { $0 + ContractABI.word($1) }
        case bridgeSelector("quoteSend(" + BridgeClient.sendTuple + ",bool)"): output = ContractABI.word(zeroFee ? 0 : highFee ? 200 : 100) + ContractABI.word(0)
        default:
            guard sig == bridgeSelector("approve(address,uint256)") || to.lowercased() == BridgeCatalog.find("stargate-usdt-eth")!.contract.lowercased() || sig == bridgeSelector(BridgeClient.oftBridgeSignature) else { throw WalletError.invalid("Unexpected bridge contract getter") }
            output = ContractABI.word(1)
        }
        if tron { return try result(.object(["result": .object(["result": .bool(true)]), "constant_result": .array([.string(output.hexString)]), "energy_used": .number(10)])) }
        return try result(.string("0x" + output.hexString))
    }
}
struct BridgePrivacyTests {
    private var chains: [Chain] { [Chain(id: 1, name: "ETH", symbol: "ETH", rpcURL: "https://ethereum.test"), Chain(id: 56, name: "BSC", symbol: "BNB", rpcURL: "https://bsc.test"), Chain(id: TronAddress.chainID, name: "TRON", symbol: "TRX", rpcURL: "https://tron.test", family: .tron, profiles: ["tron"], decimals: 6)] }
    private func client(_ mock: BridgeRPC = .init()) -> BridgeClient { .init(transport: mock, chains: chains, isolation: "test") }
    @Test func allbridgeQuotesBothDirectionsAndRejectsWrongPeer() async throws {
        for reverse in [false, true] {
            let a = reverse ? "allbridge-oft-tron" : "allbridge-oft-eth", b = reverse ? "allbridge-oft-eth" : "allbridge-oft-tron"
            let q = try await client().quote(sourceID: a, destinationID: b, sender: reverse ? bridgeTronOwner : bridgeOwner, recipient: reverse ? bridgeOwner : bridgeTronOwner, amount: "10")
            #expect(q.expectedDestination == 9_990_000); #expect(q.minimumLD == 9_940_050); #expect(q.nativeFee == 100)
            #expect(try await client().needsApproval(q))
            let args = try BridgeClient.arguments(q); #expect(args.arguments[1] == "10000000"); #expect(args.arguments[3] == (reverse ? "1" : "3"))
            do { _ = try await client(.init(badPeer: true)).quote(sourceID: a, destinationID: b, sender: q.sender, recipient: q.recipient, amount: "10"); Issue.record("Unrelated OFT peer accepted") } catch {}
        }
        do { _ = try await client().quote(sourceID: "allbridge-oft-tron", destinationID: "stargate-usdt-bsc", sender: bridgeTronOwner, recipient: bridgeOwner, amount: "10"); Issue.record("Unsupported direct route accepted") } catch {}
    }
    @Test func stargateSharedPrecisionAndExactApprovals() async throws {
        for reverse in [false, true] {
            let a = reverse ? "stargate-usdt-bsc" : "stargate-usdt-eth", b = reverse ? "stargate-usdt-eth" : "stargate-usdt-bsc"
            let q = try await client().quote(sourceID: a, destinationID: b, sender: bridgeOwner, recipient: bridgeOwner, amount: "10")
            let minimum = q.minimumDestination
            #expect(minimum == (reverse ? BigUInt(9_949_999) : BigUInt(9_949_999) * BigUInt(10).power(12)))
            #expect(q.absoluteMinimumEnforced)
        }
        for current: BigUInt in [0, 1] {
            let c = client(.init(allowance: current))
            let q = try await c.quote(sourceID: "allbridge-oft-eth", destinationID: "allbridge-oft-tron", sender: bridgeOwner, recipient: bridgeTronOwner, amount: "10")
            guard case .evm(let p) = try await c.prepareApproval(q) else { Issue.record("Wrong plan family"); return }
            #expect(p.purpose.invocation?.arguments == [Ethereum.checksumAddress(q.source.contract), current == 0 ? "10000000" : "0"])
        }
    }
    @Test func stargateRejectsShrinkingLimitsChangedDebitAndMissingFee() async throws {
        let quote = try await client().quote(sourceID: "stargate-usdt-eth", destinationID: "stargate-usdt-bsc",
                                              sender: bridgeOwner, recipient: bridgeOwner, amount: "10")
        let good = client(.init(allowance: quote.amount))
        try await BridgeClient.revalidate(quote, sender: bridgeOwner, endpoint: good.endpoint(quote.source.networkID))
        for mock in [BridgeRPC(allowance: quote.amount, stargateMaximum: quote.amount - 1),
                     BridgeRPC(allowance: quote.amount, stargateDebit: quote.sendAmount - 1),
                     BridgeRPC(allowance: quote.amount, zeroFee: true)] {
            await #expect(throws: WalletError.invalid(L("message.stargate_amount_or_fees_exceed_the_preview"))) {
                try await client(mock).prepareTransfer(quote)
            }
        }
    }
    @Test func freshPreviewCannotExtendAnExpiredBridgeQuote() async throws {
        let client = client(.init(allowance: 100_000_000))
        let q = try await client.quote(sourceID: "stargate-usdt-eth", destinationID: "stargate-usdt-bsc", sender: bridgeOwner, recipient: bridgeOwner, amount: "10")
        let stale = BridgeQuote(source: q.source, destination: q.destination, sender: q.sender, recipient: q.recipient, amount: q.amount,
                                expectedDestination: q.expectedDestination, minimumDestination: q.minimumDestination, nativeFee: q.nativeFee,
                                adminFeeBP: q.adminFeeBP, slippageBP: q.slippageBP, sourceOFT: q.sourceOFT, destinationOFT: q.destinationOFT,
                                sendAmount: q.sendAmount, minimumLD: q.minimumLD, quotedAt: Date().addingTimeInterval(-91))
        let call = try BridgeClient.evmInvocation(stale)
        let tx = try EVMTransaction(chainID: 1, nonce: 0, maxPriorityFee: 1, maxFee: 10, gasLimit: 500_000, to: call.contract, value: call.nativeValue, data: call.data)
        let preview = TransactionPreview(transaction: tx, sender: bridgeOwner, recipient: call.contract, amount: "0", symbol: "ETH", preparedAt: Date(), token: nil, additionalFees: .zero, purpose: .bridge(stale, call))
        #expect(preview.isExpired)
        await #expect(throws: WalletError.self) { try await client.prepareTransfer(stale) }
    }
    @Test func bridgeFinalRevalidationRejectsFeeIncreaseAndChainMismatch() async throws {
        let c = client(.init(allowance: 100_000_000))
        let q = try await c.quote(sourceID: "allbridge-oft-eth", destinationID: "allbridge-oft-tron", sender: bridgeOwner, recipient: bridgeTronOwner, amount: "10")
        let good = BridgeEndpoint.evm(RPCClient(transport: BridgeRPC(allowance: 100_000_000), chain: chains[0], isolation: "test"))
        try await BridgeClient.revalidate(q, sender: bridgeOwner, endpoint: good)
        for mock in [BridgeRPC(allowance: 100_000_000, highFee: true), BridgeRPC(allowance: 100_000_000, wrongChain: true), BridgeRPC(allowance: 0)] {
            do { try await BridgeClient.revalidate(q, sender: bridgeOwner, endpoint: .evm(RPCClient(transport: mock, chain: chains[0], isolation: "test"))); Issue.record("Changed bridge state accepted") } catch {}
        }
    }
    @Test(arguments: [true, false])
    func allbridgeRechecksGrossInputAndMinimumBeforeSigning(tron: Bool) async throws {
        let source = tron ? "allbridge-oft-tron" : "allbridge-oft-eth"
        let destination = tron ? "allbridge-oft-eth" : "allbridge-oft-tron"
        let owner = tron ? bridgeTronOwner : bridgeOwner
        let quote = try await client().quote(sourceID: source, destinationID: destination, sender: owner,
                                              recipient: tron ? bridgeOwner : bridgeTronOwner, amount: "10")
        let altered = BridgeQuote(source: quote.source, destination: quote.destination, sender: owner, recipient: quote.recipient,
                                  amount: quote.amount, expectedDestination: quote.expectedDestination, minimumDestination: 1,
                                  nativeFee: quote.nativeFee, adminFeeBP: quote.adminFeeBP, slippageBP: quote.slippageBP,
                                  sourceOFT: quote.sourceOFT, destinationOFT: quote.destinationOFT, sendAmount: quote.sendAmount,
                                  minimumLD: 1, quotedAt: Date())
        await #expect(throws: WalletError.invalid(L("message.invalid_bridge_quote_minimum_amount_or_message_fee"))) {
            try await client().prepareApproval(altered)
        }
        let exact = client(.init(allowance: quote.amount, allbridgeOutput: quote.minimumLD))
        try await BridgeClient.revalidate(quote, sender: owner, endpoint: exact.endpoint(quote.source.networkID))
        for changed in [quote.minimumLD - 1, BigUInt(0), BigUInt(1) << 128] {
            let stale = client(.init(allowance: quote.amount, allbridgeOutput: changed))
            await #expect(throws: WalletError.invalid(L("bridge.output_changed"))) {
                try await stale.prepareTransfer(quote)
            }
        }
    }

    @Test func tronBridgeApprovalAndTransferSignOfflineWithIsolatedVault() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let vault = VaultStore(url: directory.appendingPathComponent("vault.json"))
        let password = UUID().uuidString
        try await vault.create(password: password)
        let wallet = try await vault.addPrivateKey(name: "Offline", material: Data.secureRandom(count: 32).hexString, profileID: "tron")
        let account = try #require(wallet.allAccounts.first { $0.profileID == "tron" })
        let chain = try #require(chains.first { $0.family == .tron })
        let owner = account.networkAddress
        let quote = try await client().quote(sourceID: "allbridge-oft-tron", destinationID: "allbridge-oft-eth",
                                              sender: owner, recipient: bridgeOwner, amount: "10")
        func sign(_ plan: NativeTransferPlan, allowance: BigUInt) async throws -> String {
            let native = NativeTransferClient(transport: BridgeRPC(allowance: allowance), chain: chain, isolation: "test")
            try await native.revalidate(plan, account: account)
            let signed = try await vault.signNative(plan: plan, walletID: wallet.id, password: password)
            guard try Data(strictHex: signed.hash).count == 32 else { throw WalletError.invalid("Invalid local transaction hash") }
            return signed.hash
        }
        var hashes = Set<String>()
        for allowance: BigUInt in [1, 0] {
            guard case .tron(let approval) = try await client(.init(allowance: allowance)).prepareApproval(quote) else {
                throw WalletError.invalid("Expected TRON approval")
            }
            #expect(approval.amount == 0)
            #expect(approval.contract?.arguments.last == (allowance == 0 ? String(quote.amount) : "0"))
            let hash = try await sign(approval, allowance: allowance)
            hashes.insert(hash)
        }
        let ready = client(.init(allowance: quote.amount))
        let fresh = try await ready.quote(sourceID: quote.source.id, destinationID: quote.destination.id, sender: owner,
                                          recipient: quote.recipient, amount: "10")
        guard case .tron(let plan) = try await ready.prepareTransfer(fresh) else { throw WalletError.invalid("Expected TRON bridge") }
        #expect(plan.amount == fresh.nativeFee)
        #expect(plan.contract?.signature == BridgeClient.oftBridgeSignature)
        #expect(plan.contract?.arguments[1] == String(fresh.amount))
        let changed = TronContractClient(transport: BridgeRPC(allowance: fresh.amount, allbridgeOutput: 1), chain: chain, isolation: "test")
        await #expect(throws: WalletError.invalid(L("bridge.output_changed"))) { try await changed.revalidate(plan) }
        hashes.insert(try await sign(plan, allowance: fresh.amount))
        #expect(hashes.count == 3)
    }

    @Test func privacyEventSyncRejectsMissingOrForgedLeaves() throws {
        let pool = PrivacyPoolCatalog.pools[0]
        func event(_ index: Int, address: String? = nil) -> JSONValue { .object(["address": .string(address ?? pool.contract), "removed": .bool(false), "topics": .array([.string(PrivacyPoolClient.depositTopic), .string("0x" + ContractABI.word(BigUInt(index + 1)).hexString)]), "data": .string("0x" + (ContractABI.word(BigUInt(index)) + ContractABI.word(1234)).hexString), "blockNumber": .string("0xa"), "blockHash": .string("0x" + String(repeating: "01", count: 32))]) }
        let leaves = try PrivacyPoolClient.depositLeaves(.array([event(1), event(0)]), pool: pool, from: 10, to: 10, startIndex: 0)
        #expect(leaves.count == 2)
        for logs in [[event(1)], [event(0), event(0)], [event(0, address: bridgeOwner)]] {
            do { _ = try PrivacyPoolClient.depositLeaves(.array(logs), pool: pool, from: 10, to: 10, startIndex: 0); Issue.record("Incomplete/foreign deposit tree accepted") } catch {}
        }
    }
    @Test func canonicalNotesAndBoundedFixedArrays() throws {
        let note = try PrivacyNoteMaterial("tornado-eth-0.1-1-0x" + String(repeating: "00", count: 62))
        #expect(note.pool.id == "tornado-eth-0.1")
        for value in ["tornado-trx-0.1-195-0x" + String(repeating: "00", count: 62), "tornado-eth-0.1-56-0x" + String(repeating: "00", count: 62)] { do { _ = try PrivacyNoteMaterial(value); Issue.record("Mismatched note accepted") } catch {} }
        for signature in ["f(uint256[0])", "f(uint256[65])", "f(uint256[06])"] { do { _ = try ContractABI.types(signature); Issue.record("Noncanonical array accepted") } catch {} }
        do { _ = try ContractABI.encode(signature: "f(uint256[2])", arguments: ["[\"1\"]"]); Issue.record("Wrong fixed count accepted") } catch {}
    }
    @Test func bridgeTestnetRoutesCannotCrossIntoMainnet() throws {
        for source in BridgeCatalog.deployments {
            let destinations = BridgeCatalog.destinations(for: source)
            #expect(!destinations.isEmpty)
            #expect(destinations.allSatisfy { $0.isTestnet == source.isTestnet })
        }
        let sepolia = try #require(BridgeCatalog.find("stargate-usdt-sepolia"))
        let bsc = try #require(BridgeCatalog.find("stargate-usdt-bsc-testnet"))
        #expect(BridgeCatalog.destinations(for: sepolia) == [bsc])
        #expect(sepolia.decimals == 6 && bsc.decimals == 6)
        #expect(bsc.nativeSymbol == "tBNB" && bsc.nativeDecimals == 18)
        #expect(Chain.defaults.first { $0.id == 97 }?.isTestnet == true)
        var wrong = try #require(Chain.defaults.first { $0.id == 11155111 })
        wrong.isTestnet = false
        let client = BridgeClient(transport: BridgeRPC(), chains: [wrong], isolation: "test")
        #expect(throws: WalletError.self) { try client.endpoint(wrong.id) }
    }
    @Test func stargateReturnDeliveryUsesSixDecimalsAndExcludesSourceDust() async throws {
        let source = BridgeCatalog.find("stargate-usdt-bsc")!, destination = BridgeCatalog.find("stargate-usdt-eth")!
        let record = BridgeTransferRecord(sourceID: source.id, destinationID: destination.id, sender: bridgeOwner, recipient: bridgeOwner,
                                          sourceOFT: source.contract, destinationOFT: destination.contract,
                                          amount: "10000000000000000001", minimumDestination: "9900000")
        let sourceHash = "0x" + String(repeating: "01", count: 32), destinationHash = "0x" + String(repeating: "02", count: 32)
        let client = BridgeClient(transport: BridgeReceiptRPC(problem: "reverse"), chains: chains, isolation: "test")
        let delivery = try await client.status(record: record, sourceHash: sourceHash, destinationHash: destinationHash)
        #expect(delivery.record.receivedAmount == "9999999" && delivery.record.delivered(for: sourceHash))
        let invalid = BridgeClient(transport: BridgeReceiptRPC(problem: "reverseDust"), chains: chains, isolation: "test")
        await #expect(throws: WalletError.self) {
            try await invalid.status(record: record, sourceHash: sourceHash, destinationHash: destinationHash)
        }
    }
    @Test func bridgeDeliveryRequiresMatchingGuidRecipientAndAmount() async throws {
        let source = BridgeCatalog.find("stargate-usdt-eth")!, destination = BridgeCatalog.find("stargate-usdt-bsc")!
        let record = BridgeTransferRecord(sourceID: source.id, destinationID: destination.id, sender: bridgeOwner, recipient: bridgeOwner, sourceOFT: source.contract, destinationOFT: destination.contract, amount: "10000000", minimumDestination: "9900000000000000000")
        let sourceHash = "0x" + String(repeating: "01", count: 32), destinationHash = "0x" + String(repeating: "02", count: 32)
        let history = BridgeClient(transport: BridgeReceiptRPC(problem: "blockReceipt"), chains: chains, isolation: "test")
        let recovered = try await history.status(record: record, sourceHash: sourceHash, destinationHash: destinationHash)
        #expect(recovered.record.delivered(for: sourceHash))
        for problem in ["wrongPosition", "wrongBlockHash", "wrongTx", "wrongHeight"] {
            let invalid = BridgeClient(transport: BridgeReceiptRPC(problem: problem), chains: chains, isolation: "test")
            await #expect(throws: WalletError.self) {
                try await invalid.status(record: record, sourceHash: sourceHash, destinationHash: destinationHash)
            }
        }
        let good = BridgeClient(transport: BridgeReceiptRPC(), chains: chains, isolation: "test")
        let pending = try await good.status(record: record, sourceHash: sourceHash)
        #expect(pending.label == L("message.source_confirmed_destination_receipt_unverified")); #expect(pending.record.destinationVerified != true)
        let delivered = try await good.status(record: record, sourceHash: sourceHash, destinationHash: destinationHash)
        #expect(delivered.record.destinationVerified == true)
        #expect(delivered.record.delivered(for: sourceHash))
        #expect(!delivered.record.delivered(for: destinationHash))
        #expect(delivered.record.receivedAmount == "10000000000000000000")
        let found = try await good.status(record: record, sourceHash: sourceHash, searchRecent: true)
        #expect(found.record.destinationHash == destinationHash && found.record.destinationVerified == true)
        let limited = BridgeClient(transport: BridgeReceiptRPC(problem: "split"), chains: chains, isolation: "test")
        let split = try await limited.status(record: record, sourceHash: sourceHash, searchRecent: true)
        #expect(split.record.delivered(for: sourceHash))
        let throttled = BridgeClient(transport: BridgeReceiptRPC(problem: "rate"), chains: chains, isolation: "test")
        await #expect(throws: WalletError.rateLimited(30)) {
            try await throttled.status(record: record, sourceHash: sourceHash, searchRecent: true)
        }
        let missing = BridgeClient(transport: BridgeReceiptRPC(problem: "empty"), chains: chains, isolation: "test")
        let absent = try await missing.status(record: record, sourceHash: sourceHash, searchRecent: true)
        #expect(absent.record.destinationHash == nil && absent.record.destinationVerified == false)
        let slow = BridgeClient(transport: BridgeReceiptRPC(problem: "pending"), chains: chains, isolation: "test")
        let waiting = try await slow.status(record: record, sourceHash: sourceHash, searchRecent: true)
        #expect(waiting.record.destinationHash == destinationHash && waiting.record.destinationVerified == false)
        #expect(try await good.status(record: waiting.record, sourceHash: sourceHash).record.destinationVerified == true)
        let aged = try await missing.status(record: waiting.record, sourceHash: sourceHash, searchRecent: true)
        #expect(aged.record.delivered(for: sourceHash))
        let replaced = try await missing.status(record: waiting.record, sourceHash: destinationHash, searchRecent: true)
        #expect(replaced.record.destinationHash == nil && replaced.record.destinationVerified == false)
        let stale = BridgeClient(transport: BridgeReceiptRPC(problem: "emptyReorg"), chains: chains, isolation: "test")
        await #expect(throws: WalletError.self) {
            try await stale.status(record: waiting.record, sourceHash: sourceHash, searchRecent: true)
        }
        for problem in ["splitDuplicate", "removed", "duplicate", "range", "recipient", "amount", "guid", "reorg"] {
            let client = BridgeClient(transport: BridgeReceiptRPC(problem: problem), chains: chains, isolation: "test")
            await #expect(throws: WalletError.self) { try await client.status(record: record, sourceHash: sourceHash, searchRecent: true) }
        }
        for swapSource in [true, false] {
            let swapped = BridgeTransferRecord(sourceID: source.id, destinationID: destination.id, sender: bridgeOwner, recipient: bridgeOwner,
                                               sourceOFT: swapSource ? bridgeOwner : source.contract, destinationOFT: swapSource ? destination.contract : bridgeOwner,
                                               amount: record.amount, minimumDestination: record.minimumDestination)
            let noReads = CountingReads(BridgeReceiptRPC(problem: ""))
            let pinned = BridgeClient(transport: noReads, chains: chains, isolation: "test")
            await #expect(throws: WalletError.self) {
                try await pinned.status(record: swapped, sourceHash: sourceHash, destinationHash: destinationHash)
            }
            #expect(await noReads.calls.isEmpty)
        }
        for problem in ["guid", "recipient", "amount", "aboveMinimumMismatch", "shortDebit", "shortNet"] {
            do { _ = try await BridgeClient(transport: BridgeReceiptRPC(problem: problem), chains: chains, isolation: "test").status(record: record, sourceHash: sourceHash, destinationHash: destinationHash); Issue.record("Unrelated destination delivery accepted") } catch {}
        }
    }
    @Test func incompleteHistoryCannotBeSavedOrUsedEvenWhenNoNewBlocksArrive() async throws {
        let pool = PrivacyPoolCatalog.pools[0]
        let node = PrivacyPoolClient(rpc: RPCClient(transport: PoolRPC(problem: "truncated"), chain: chains[0], isolation: "test"))
        await #expect(throws: WalletError.self) {
            try await node.synchronize(pool: pool, snapshot: nil) { _ in Issue.record("Saved a truncated final batch") }
        }
        var snapshot = PrivacyTreeSnapshot(pool: pool)
        snapshot.scannedBlock = pool.deploymentBlock
        snapshot.blockHash = "0x" + String(repeating: "aa", count: 32)
        let saved = snapshot
        await #expect(throws: WalletError.self) { try await node.synchronize(pool: pool, snapshot: saved) { _ in } }
        snapshot.leaves = ["0x" + ContractABI.word(1).hexString]
        let full = try await node.synchronize(pool: pool, snapshot: snapshot) { _ in Issue.record("Unexpected write") }
        #expect(full.complete)
    }
    @Test func privacyDepositAndWithdrawalFailClosedOnChangedPoolState() async throws {
        let pool = PrivacyPoolCatalog.pools[0], chain = chains[0]
        let note = PrivacyNoteSummary(id: UUID(), walletID: nil, poolID: pool.id, commitment: "0x" + ContractABI.word(1).hexString, createdAt: Date())
        let client = PrivacyPoolClient(rpc: RPCClient(transport: PoolRPC(), chain: chain, isolation: "test"))
        let deposit = try await client.prepareDeposit(note: note, sender: bridgeOwner)
        #expect(deposit.transaction.value == (try pool.amount)); #expect(deposit.purpose.invocation?.signature == "deposit(bytes32)")
        let proof = PrivacyProof(commitment: note.commitment, nullifierHash: "0x" + ContractABI.word(2).hexString, root: "0x" + ContractABI.word(3).hexString, proof: "0x" + String(repeating: "01", count: 256), publicSignals: ["3", "2", "57005", "0", "0", "0"])
        var sameAccount = note
        sameAccount.depositSender = bridgeOwner.lowercased()
        await #expect(throws: WalletError.self) { try await client.prepareWithdrawal(note: sameAccount, proof: proof, sender: bridgeOwner) }
        let withdrawal = try await client.prepareWithdrawal(note: note, proof: proof, sender: bridgeOwner)
        #expect(withdrawal.transaction.value == 0); #expect(withdrawal.purpose.invocation?.arguments[3] == bridgeOwner)
        for problem in ["spent", "root", "verifier", "denomination"] {
            let changed = RPCClient(transport: PoolRPC(problem: problem), chain: chain, isolation: "test")
            do { try await changed.revalidate(withdrawal); Issue.record("Changed privacy pool state accepted") } catch {}
        }
    }
}

private struct PoolRPC: PrivateRequesting {
    var problem = ""
    func execute(_ request: PrivateRequest) async throws -> Data {
        let body = try JSONDecoder().decode(JSONValue.self, from: request.body!), method = body["method"]!.string!
        guard case .array(let params) = body["params"] else { throw WalletError.invalid("Mock params") }
        let result: JSONValue
        switch method {
        case "eth_chainId": result = .string("0x1")
        case "eth_getCode": result = .string("0x6000")
        case "eth_getBalance": result = .string(Ethereum.quantity(BigUInt(10).power(24)))
        case "eth_getTransactionCount": result = .string("0x0")
        case "eth_estimateGas": result = .string("0x80000")
        case "eth_maxPriorityFeePerGas": result = .string("0x1")
        case "eth_getLogs": result = .array([])
        case "eth_getBlockByNumber":
            result = .object(["baseFeePerGas": .string("0x1"), "number": .string(Ethereum.quantity(BigUInt(PrivacyPoolCatalog.pools[0].deploymentBlock))), "hash": .string("0x" + String(repeating: "aa", count: 32))])
        case "eth_call":
            let selector = String(params[0]["data"]!.string!.dropFirst(2).prefix(8))
            let n: BigUInt
            switch selector {
            case bridgeSelector("denomination()"): n = problem == "denomination" ? 1 : try PrivacyPoolCatalog.pools[0].amount
            case bridgeSelector("levels()"): n = 20
            case bridgeSelector("nextIndex()"):
                #expect(params[1] == .string(Ethereum.quantity(BigUInt(PrivacyPoolCatalog.pools[0].deploymentBlock))))
                n = 1
            case bridgeSelector("verifier()"): n = 123
            case bridgeSelector("commitments(bytes32)"): n = 0
            case bridgeSelector("isKnownRoot(bytes32)"): n = problem == "root" ? 0 : 1
            case bridgeSelector("isSpent(bytes32)"): n = problem == "spent" ? 1 : 0
            case bridgeSelector("verifyProof(bytes,uint256[6])"): n = problem == "verifier" ? 0 : 1
            default: n = 1
            }
            result = .string("0x" + ContractABI.word(n).hexString)
        default: throw WalletError.invalid("Unexpected privacy RPC")
        }
        return try JSONEncoder().encode(JSONValue.object(["jsonrpc": .string("2.0"), "id": body["id"]!, "result": result]))
    }
}
private struct BridgeReceiptRPC: PrivateRequesting {
    var problem = ""
    func execute(_ request: PrivateRequest) async throws -> Data {
        let body = try JSONDecoder().decode(JSONValue.self, from: request.body!), method = body["method"]!.string!, bsc = request.url.host == "bsc.test"
        guard case .array(let params) = body["params"] else { throw WalletError.invalid("Mock params") }
        let result: JSONValue, hash = "0x" + String(repeating: "03", count: 32)
        if method == "eth_chainId" { result = .string(bsc ? "0x38" : "0x1") }
        else if method == "eth_getLogs", bsc {
            let contract = BridgeCatalog.find("stargate-usdt-bsc")!.contract
            let topic = BridgeClient.event("OFTReceived(bytes32,uint32,address,uint256)")
            let guid = "0x" + String(repeating: "04", count: 32)
            let low = params[0]["fromBlock"]?.string
            let high = params[0]["toBlock"]?.string
            if problem == "split" || problem == "splitDuplicate" {
                if low == "0x831" && high == "0x1000" { throw WalletError.rpcRejected(-32005) }
                #expect((low == "0x831" && high == "0xc18") || (low == "0xc19" && high == "0x1000"))
            } else {
                #expect(params == [.object(["fromBlock": .string(problem == "pending" ? "0x132" : "0x831"), "toBlock": .string(problem == "pending" ? "0x901" : "0x1000"), "address": .string(contract), "topics": .array([.string(topic), .string(guid)])])])
                if problem == "rate" { throw WalletError.rateLimited(30) }
            }
            let row: JSONValue = .object(["address": .string(contract), "topics": .array([.string(topic), .string(guid), .string(try BridgeEndpoint.word(bridgeOwner, networkID: 56))]),
                "blockNumber": .string(problem == "range" ? "0x830" : low == "0xc19" ? "0xd00" : "0x900"), "removed": .bool(problem == "removed"),
                "transactionHash": .string("0x" + String(repeating: "02", count: 32))])
            result = .array(["empty", "emptyReorg"].contains(problem) || (problem == "split" && low == "0xc19") ? [] : problem == "duplicate" ? [row, row] : [row])
        }
        else if method == "eth_getBlockByNumber" {
            let tip = bsc && problem == "pending" ? "0x901" : "0x1000"
            result = .object(["number": params[0] == .string("latest") ? .string(tip) : params[0],
                              "hash": .string(bsc && ["reorg", "emptyReorg"].contains(problem) ? "0x" + String(repeating: "07", count: 32) : hash)])
        }
        else if method == "eth_getTransactionReceipt", !bsc, ["blockReceipt", "wrongPosition", "wrongBlockHash", "wrongTx", "wrongHeight"].contains(problem) {
            result = .null
        }
        else if method == "eth_getTransactionByHash", !bsc {
            result = .object(["hash": params[0], "blockHash": .string(hash), "blockNumber": .string("0x1"), "transactionIndex": .string("0x0")])
        }
        else if method == "eth_getTransactionReceipt" || method == "eth_getBlockReceipts" {
            let guid = "0x" + String(repeating: bsc && problem == "guid" ? "05" : "04", count: 32)
            let owner = bsc && problem == "recipient" ? "0x1111111111111111111111111111111111111111" : bridgeOwner
            let reverse = ["reverse", "reverseDust"].contains(problem)
            let topic = BridgeClient.event(bsc != reverse ? "OFTReceived(bytes32,uint32,address,uint256)" : "OFTSent(bytes32,uint32,address,uint256,uint256)")
            let pool = BridgeCatalog.find(bsc ? "stargate-usdt-bsc" : "stargate-usdt-eth")!
            let data: Data
            if reverse {
                let net = BigUInt(9_999_999) * BigUInt(10).power(12) + (problem == "reverseDust" ? 1 : 0)
                data = bsc ? ContractABI.word(30101) + ContractABI.word(BigUInt(10).power(19)) + ContractABI.word(net)
                    : ContractABI.word(30102) + ContractABI.word(9_999_999)
            } else {
                let credit: BigUInt = problem == "amount" ? 1 : BigUInt(10).power(19) - (problem == "aboveMinimumMismatch" ? BigUInt(10).power(12) : 0)
                data = bsc ? ContractABI.word(30101) + ContractABI.word(credit)
                    : ContractABI.word(30102) + ContractABI.word(problem == "shortDebit" ? 9_999_999 : 10_000_000)
                      + ContractABI.word(problem == "shortNet" ? 9_899_999 : 10_000_000)
            }
            let log: JSONValue = .object(["address": .string(pool.contract), "topics": .array([.string(topic), .string(guid), .string(try BridgeEndpoint.word(owner, networkID: pool.networkID))]), "data": .string("0x" + data.hexString)])
            if method == "eth_getBlockReceipts" {
                #expect(!bsc && params == [.string("0x1")])
                result = .array([.object([
                    "transactionHash": .string("0x" + String(repeating: problem == "wrongTx" ? "02" : "01", count: 32)),
                    "transactionIndex": .string(problem == "wrongPosition" ? "0x1" : "0x0"),
                    "status": .string("0x1"), "blockNumber": .string(problem == "wrongHeight" ? "0x2" : "0x1"),
                    "blockHash": .string(problem == "wrongBlockHash" ? "0x" + String(repeating: "06", count: 32) : hash),
                    "logs": .array([log])
                ])])
            } else {
                result = .object(["transactionHash": params[0], "status": .string("0x1"), "blockNumber": .string(bsc ? "0x900" : "0x1"), "blockHash": .string(hash), "logs": .array([log])])
            }
        } else { throw WalletError.invalid("Unexpected receipt RPC") }
        return try JSONEncoder().encode(JSONValue.object(["jsonrpc": .string("2.0"), "id": body["id"]!, "result": result]))
    }
}
