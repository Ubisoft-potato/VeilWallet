import Foundation
import Testing
import BigInt
@testable import WalletCore

private struct PublicBridgePending: Codable {
    let sourceHash: String
    let record: BridgeTransferRecord
    let destinationStart: String
    let destinationBalanceBefore: BigUInt
}

// Optional testnet index hint only. An indexer can never attest to delivery.
private struct TestnetMessages: Decodable {
    struct Message: Decodable {
        struct Leg: Decodable {
            struct Transaction: Decodable { let txHash: String? }
            let tx: Transaction?
        }
        let guid: String
        let source: Leg
        let destination: Leg?
    }
    let data: [Message]

    func candidate(sourceHash: String, guid: String) -> String? {
        let matches = data.filter {
            $0.source.tx?.txHash?.lowercased() == sourceHash.lowercased() && $0.guid.lowercased() == guid.lowercased()
        }
        guard matches.count == 1, let hash = matches.first?.destination?.tx?.txHash,
              hash.hasPrefix("0x"), (try? Data(strictHex: hash).count) == 32 else { return nil }
        return hash
    }
}

@Suite(.serialized) struct BridgeTestnetExecutionTests {
    @Test func indexHintsRequireOneMatchingSourceAndGUID() {
        let source = "0x" + String(repeating: "01", count: 32)
        let target = "0x" + String(repeating: "02", count: 32)
        let guid = "0x" + String(repeating: "03", count: 32)
        let row = TestnetMessages.Message(guid: guid, source: .init(tx: .init(txHash: source)), destination: .init(tx: .init(txHash: target)))
        let index = TestnetMessages(data: [row])
        #expect(index.candidate(sourceHash: source, guid: guid) == target)
        #expect(index.candidate(sourceHash: target, guid: guid) == nil)
        #expect(index.candidate(sourceHash: source, guid: source) == nil)
        #expect(TestnetMessages(data: [row, row]).candidate(sourceHash: source, guid: guid) == nil)
    }

    // A credit locates a candidate receipt only. The bridge still requires
    // matching OFT events on both chains and the original GUID.
    private static func creditCandidate(remote: RPCClient, token: Token, recipient: String,
                                        minimum: BigUInt, window: ClosedRange<BigUInt>) async throws -> String? {
        let topic = BridgeClient.event("Transfer(address,address,uint256)")
        let owner = try BridgeEndpoint.word(recipient, networkID: token.chainID).lowercased()
        let logs = try await remote.call("eth_getLogs", params: [.object([
            "address": .string(token.contract), "fromBlock": .string(Ethereum.quantity(window.lowerBound)),
            "toBlock": .string(Ethereum.quantity(window.upperBound)),
            "topics": .array([.string(topic), .null, .string(owner)])
        ])])
        guard case .array(let rows) = logs else { throw WalletError.invalid("Invalid transfer log response") }
        var candidate: String?
        for row in rows {
            guard row["removed"] == .bool(false), row["address"]?.string?.lowercased() == token.contract.lowercased(),
                  case .array(let topics) = row["topics"], topics.count == 3,
                  topics[0].string?.lowercased() == topic, topics[2].string?.lowercased() == owner,
                  let height = row["blockNumber"]?.string, window.contains(try Ethereum.decodeQuantity(height)),
                  let value = row["data"]?.string, let bytes = try? Data(strictHex: value), bytes.count == 32,
                  let hash = row["transactionHash"]?.string, (try? Data(strictHex: hash).count) == 32 else {
                throw WalletError.invalid("Invalid destination transfer event")
            }
            guard BigUInt(bytes) >= minimum else { continue }
            guard candidate == nil else { throw WalletError.invalid("Ambiguous test recipient credits") }
            candidate = hash
        }
        return candidate
    }

    // ILayerZeroEndpointV2.PacketDelivered has no indexed arguments. Match
    // the complete Origin and receiver locally. Even a perfect match only
    // identifies a candidate: endpoint clearance is not a token receipt.
    private struct PacketSearch {
        let endpoint: String
        let expected: Data
        static let topic = BridgeClient.event("PacketDelivered((uint32,bytes32,uint64),address)")

        func candidate(_ response: JSONValue, window: ClosedRange<BigUInt>) throws -> (String?, Int) {
            guard case .array(let logs) = response, expected.count == 128 else {
                throw WalletError.invalid("Invalid packet event response")
            }
            var hash: String?
            for row in logs {
                guard row["removed"] == .bool(false),
                      row["address"]?.string?.lowercased() == endpoint.lowercased(),
                      row["topics"] == .array([.string(Self.topic)]),
                      let raw = row["data"]?.string, let data = try? Data(strictHex: raw), data.count == 128,
                      let height = row["blockNumber"]?.string, window.contains(try Ethereum.decodeQuantity(height)) else {
                    throw WalletError.invalid("Invalid endpoint delivery event")
                }
                guard data == expected else { continue }
                guard hash == nil, let tx = row["transactionHash"]?.string,
                      tx.hasPrefix("0x"), (try? Data(strictHex: tx).count) == 32 else {
                    throw WalletError.invalid("Ambiguous or invalid packet delivery")
                }
                hash = tx
            }
            return (hash, logs.count)
        }
    }

    @Test func packetSearchRequiresExactPathAndUniqueEvent() throws {
        let path = (1...4).reduce(Data()) { $0 + ContractABI.word(BigUInt($1)) }
        let fixture = PacketSearch(endpoint: "pool", expected: path)
        let tx = "0x" + String(repeating: "ab", count: 32)
        func row(_ data: Data) -> JSONValue {
            .object(["address": .string("pool"), "removed": .bool(false), "blockNumber": .string("0x8"),
                     "topics": .array([.string(PacketSearch.topic)]), "transactionHash": .string(tx),
                     "data": .string("0x" + data.hexString)])
        }
        let match = row(path)
        let other = row(path.prefix(64) + ContractABI.word(42) + path.suffix(32))
        let result = try fixture.candidate(.array([other, match]), window: 7...9)
        #expect(result.0 == tx && result.1 == 2)
        #expect(try fixture.candidate(.array([other]), window: 7...9).0 == nil)
        #expect(throws: WalletError.self) { try fixture.candidate(.array([match, match]), window: 7...9) }
        #expect(throws: WalletError.self) { try fixture.candidate(.array([match]), window: 9...10) }
    }

    // Only for the dedicated recipient which has never spent this test token.
    private static func logWindow(start: BigUInt, tip: BigUInt, reached: (BigUInt) async throws -> Bool) async throws -> ClosedRange<BigUInt>? {
        guard tip >= start, tip.bitWidth <= 64 else { throw WalletError.invalid("Invalid destination height") }
        var low = start, high = tip
        if high - low >= 2_000 {
            guard try await reached(high) else { return nil }
            while high - low >= 2_000 {
                let mid = (low + high) / 2
                if try await reached(mid) { high = mid } else { low = mid + 1 }
            }
        }
        return low...high
    }

    @Test(arguments: [0, 1, 1_999, 2_000, 3_456_789, 9_999_999])
    func historicalSearchIncludesTheCreditingBlock(_ offset: Int) async throws {
        let block = BigUInt(offset) + 100
        let window = try await Self.logWindow(start: 100, tip: 10_000_099) { $0 >= block }
        let range = try #require(window)
        #expect(range.contains(block))
        #expect(range.upperBound - range.lowerBound < 2_000)
    }

    @Test func missingCreditCannotImplyDelivery() async throws {
        let absent = try await Self.logWindow(start: 100, tip: 2_100) { _ in false }
        #expect(absent == nil)
        let current = try await Self.logWindow(start: 100, tip: 2_099) { _ in
            Issue.record("Recent transfers should not require historical state")
            return false
        }
        #expect(current == 100...2_099)
    }

    @MainActor
    @Test(.enabled(if: ProcessInfo.processInfo.environment["VEIL_STARGATE_TESTNET"] == "1"))
    func officialSepoliaToBSCTestnetRouteAndOptionalDelivery() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let base = root.appendingPathComponent(".build/ProtocolAcceptance")
        let funding = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: base.appendingPathComponent("funding.json")))
        let owner = try #require(funding["evm"])
        let source = try #require(BridgeCatalog.find("stargate-usdt-sepolia"))
        let destination = try #require(BridgeCatalog.find("stargate-usdt-bsc-testnet"))
        let recheck = ProcessInfo.processInfo.environment["VEIL_STARGATE_RECHECK"] == "1"
        let original = try #require(Chain.defaults.first { $0.id == source.networkID && $0.isTestnet })
        let sourceChain = try sepoliaAcceptanceChain(original, recheck: recheck)
        var destinationChain = try #require(Chain.defaults.first { $0.id == destination.networkID && $0.isTestnet })
        if recheck, let endpoint = ProcessInfo.processInfo.environment["VEIL_BSC_TESTNET_RECHECK_RPC"] {
            let url = try #require(URL(string: endpoint))
            try PrivateRequest.validate(url)
            destinationChain.selectRPC(endpoint)
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("veil-public-bridge-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let gate = NetworkGate()
        let tor = TorController(gate: gate, bundle: root.appendingPathComponent("Vendor/Tor"), dataDirectory: directory.appendingPathComponent("tor"))
        defer { tor.stop() }
        tor.start()
        for _ in 0..<360 {
            if gate.isReady { break }
            if case .failed = tor.state { throw WalletError.invalid("Testnet bridge Tor bootstrap failed") }
            try await Task.sleep(for: .milliseconds(500))
        }
        try #require(gate.isReady)
        let transport = TorTransport(gate: gate)
        let rpc = RPCClient(transport: transport, chain: sourceChain, isolation: "stargate-public-testnet")
        let remote = RPCClient(transport: transport, chain: destinationChain, isolation: "stargate-public-testnet-destination")
        let bridge = BridgeClient(transport: transport, chains: [sourceChain, destinationChain], isolation: "stargate-public-testnet")
        try await remote.verifyChain()
        // A completed send can still be delivered when fresh quotes are offline.
        // BridgeClient.status rechecks the source identity and canonical receipt.
        let messaging = "0xfB112f7FC5725de9F630abB23E4916d6fd7526d3"
        let remoteMessaging = "0xe19525580913971d220dBa3BbD01eE2A0b1adc6F"
        if !recheck {
            try await rpc.verifyChain()
            // Official pinned deployment artifacts identify these TokenMessaging
            // contracts; the actual on-chain EIDs and peers must agree in both directions.
            for (client, pool, endpointID) in [(rpc, source, source.endpointID), (remote, destination, destination.endpointID)] {
                let endpoint = try await ContractABI.address(client.readContract(ContractInvocation(contract: pool.contract, signature: "endpoint()", arguments: [])))
                try #require(try await ContractABI.uint(client.readContract(ContractInvocation(contract: endpoint, signature: "eid()", arguments: []))) == BigUInt(endpointID))
            }
            let peer = try await rpc.readContract(ContractInvocation(contract: messaging, signature: "peers(uint32)", arguments: [String(destination.endpointID)]))
            let reverse = try await remote.readContract(ContractInvocation(contract: remoteMessaging, signature: "peers(uint32)", arguments: [String(source.endpointID)]))
            let expectedPeer = try Data(strictHex: BridgeEndpoint.word(remoteMessaging, networkID: destination.networkID))
            let expectedReverse = try Data(strictHex: BridgeEndpoint.word(messaging, networkID: source.networkID))
            try #require(peer == expectedPeer)
            try #require(reverse == expectedReverse)
            let quote = try await bridge.quote(sourceID: source.id, destinationID: destination.id, sender: owner, recipient: owner, amount: "0.1")
            let preflight: [String: JSONValue] = ["source": .string(source.id), "destination": .string(destination.id), "nativeFeeWei": .string(String(quote.nativeFee)), "minimumDestination": .string(String(quote.minimumDestination)), "result": .string("official-eids-peers-and-quote-verified")]
            try JSONEncoder().encode(preflight).write(to: base.appendingPathComponent("stargate-testnet-preflight.json"), options: .atomic)
            print("Official Stargate testnet peers, EIDs and quote verified")
        }
        guard recheck || ProcessInfo.processInfo.environment["VEIL_STARGATE_TESTNET_EXECUTE"] == "1" else { return }
        let pendingURL = base.appendingPathComponent("stargate-testnet-pending.json")
        var pending: PublicBridgePending
        if FileManager.default.fileExists(atPath: pendingURL.path) {
            pending = try JSONDecoder().decode(PublicBridgePending.self, from: Data(contentsOf: pendingURL))
            try #require(pending.record.sourceID == source.id && pending.record.destinationID == destination.id)
            try #require(pending.record.sender.lowercased() == owner.lowercased() && pending.record.recipient.lowercased() == owner.lowercased())
        } else {
            guard !recheck else { throw WalletError.invalid("No pending Stargate transfer to recheck") }
            let journalURL = base.appendingPathComponent("stargate-testnet-journal.json")
            try #require(!FileManager.default.fileExists(atPath: journalURL.path))
            let credentials = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: base.appendingPathComponent("test-wallets.json")))
            let key = try #require(credentials["evm"])
            let vault = VaultStore(url: directory.appendingPathComponent("vault.json"))
            let password = try Data.secureRandom(count: 32).base64EncodedString()
            try await vault.create(password: password)
            let wallet = try await vault.addPrivateKey(name: "Public bridge acceptance only", hex: key)
            try #require(wallet.address.lowercased() == owner.lowercased())
            let store = try LocalStore(url: directory.appendingPathComponent("local.sealed"), testingKey: Data.secureRandom(count: 32))
            var journal: [[String: JSONValue]] = []
            var maximumOutlay: BigUInt = 0
            let budget = try Ethereum.parseUnits("0.008")
            func execute(_ preview: TransactionPreview, step: String, bridgePending: PublicBridgePending? = nil) async throws -> String {
                try #require(preview.transaction.chainID == 11155111)
                maximumOutlay += preview.transaction.value + preview.transaction.gasLimit * preview.transaction.maxFee
                try #require(maximumOutlay <= budget)
                try await rpc.revalidate(preview)
                let raw = try await vault.sign(transaction: preview.transaction, walletID: wallet.id, password: password)
                let hash = "0x" + raw.keccak256.hexString
                var activity = Activity(walletID: wallet.id, chainID: source.networkID, hash: hash, to: preview.recipient, amount: preview.amount, symbol: preview.symbol)
                activity.transaction = .evm(preview, groupID: activity.id)
                if case .bridge(let quote, _) = preview.purpose { activity.bridge = quote.record }
                activity.transaction?.broadcastAttempts = 1
                activity.transaction?.observation = TransactionObservation(.broadcastUnknown)
                var archive = try TransactionArchive(activityID: activity.id, walletID: wallet.id, preview: preview, raw: raw); archive.activity = activity
                try await store.saveTransaction(archive)
                journal.append(["step": .string(step), "hash": .string(hash), "phase": .string("broadcast-unknown")])
                try JSONEncoder().encode(journal).write(to: journalURL, options: .atomic)
                if let bridgePending {
                    let saved = PublicBridgePending(sourceHash: hash, record: bridgePending.record, destinationStart: bridgePending.destinationStart, destinationBalanceBefore: bridgePending.destinationBalanceBefore)
                    try JSONEncoder().encode(saved).write(to: pendingURL, options: .atomic)
                }
                try #require(try await rpc.broadcast(raw) == hash)
                print("Stargate testnet broadcast: " + step)
                for _ in 0..<150 {
                    let observation = try await rpc.observe(activity: activity)
                    if observation.phase == .confirmed {
                        journal[journal.count - 1]["phase"] = .string("canonical-confirmed")
                        try JSONEncoder().encode(journal).write(to: journalURL, options: .atomic)
                        return hash
                    }
                    try #require(![.failed, .conflicted, .expired].contains(observation.phase))
                    try await Task.sleep(for: .seconds(3))
                }
                throw WalletError.invalid("Testnet source confirmation pending; resume by saved hash")
            }
            let token = try source.token
            if try await rpc.balance(address: owner, token: token) < 100_000 {
                let mint = try ContractInvocation(contract: token.contract, signature: "mint(address,uint256)", arguments: [owner, "10000000"])
                _ = try await execute(rpc.prepareContract(sender: owner, invocation: mint), step: "test-token-mint")
            }
            var quote = try await bridge.quote(sourceID: source.id, destinationID: destination.id, sender: owner, recipient: owner, amount: "0.1")
            for _ in 0..<2 {
                if try await !bridge.needsApproval(quote) { break }
                guard case .evm(let approval) = try await bridge.prepareApproval(quote) else { throw WalletError.invalid("Expected Sepolia approval") }
                _ = try await execute(approval, step: "exact-approval")
                quote = try await bridge.quote(sourceID: source.id, destinationID: destination.id, sender: owner, recipient: owner, amount: "0.1")
            }
            try #require(try await !bridge.needsApproval(quote))
            guard case .evm(let preview) = try await bridge.prepareTransfer(quote) else { throw WalletError.invalid("Expected Sepolia bridge send") }
            let block = try await remote.call("eth_getBlockByNumber", params: [.string("latest"), .bool(false)])
            let height = try #require(block["number"]?.string)
            let before = try await remote.balance(address: owner, token: destination.token)
            let sourceBefore = try await rpc.balance(address: owner, token: token)
            let draft = PublicBridgePending(sourceHash: "", record: quote.record, destinationStart: height, destinationBalanceBefore: before)
            let hash = try await execute(preview, step: "source-send", bridgePending: draft)
            let sourceAfter = try await rpc.balance(address: owner, token: token)
            try #require(sourceBefore == sourceAfter + quote.amount)
            pending = PublicBridgePending(sourceHash: hash, record: quote.record, destinationStart: height, destinationBalanceBefore: before)
        }
        let requestedWait = ProcessInfo.processInfo.environment["VEIL_STARGATE_WAIT_SECONDS"] ?? "900"
        let wait = try #require(Double(requestedWait))
        try #require(wait.isFinite && (1...900).contains(wait))
        let deadline = Date().addingTimeInterval(wait)
        var observedRecord = pending.record
        let minimum = try #require(BigUInt(pending.record.minimumDestination))
        let expected = pending.destinationBalanceBefore + minimum
        // A dedicated, unspent test recipient lets us narrow old searches without
        // requesting millions of blocks. Balance is only a hint. The receipt,
        // source GUID, recipient and amount must still pass BridgeClient.status.
        let start = try Ethereum.decodeQuantity(pending.destinationStart)
        try #require(start.bitWidth <= 64)
        if recheck {
            let balance = try await remote.balance(address: owner, token: destination.token)
            print(balance >= expected ? "Destination balance meets minimum, receipt still required" : "Destination balance below the required minimum")
        }
        // A prior diagnostic can direct the search even while the source RPC
        // has a gap. Never carry over a verified state from a saved file.
        observedRecord.invalidateDelivery()
        let searchPackets = recheck && ProcessInfo.processInfo.environment["VEIL_STARGATE_PACKET_SCAN"] == "1"
        var packetSearch: PacketSearch?
        var packetEvents = 0
        let diagnostic = base.appendingPathComponent("stargate-message-diagnostic.json")
        if recheck, let data = try? Data(contentsOf: diagnostic),
           let hint = try? JSONDecoder().decode(JSONValue.self, from: data),
           hint["sourceHash"]?.string?.lowercased() == pending.sourceHash.lowercased(),
           let guid = hint["guid"]?.string, guid.hasPrefix("0x"), (try? Data(strictHex: guid).count) == 32 {
            observedRecord.guid = guid.lowercased()
            if searchPackets || ProcessInfo.processInfo.environment["VEIL_STARGATE_PACKET_CHECK"] == "1" {
                let checked = try await bridge.status(record: observedRecord, sourceHash: pending.sourceHash)
                guard checked.record.verifiedSourceHash == pending.sourceHash,
                      let number = hint["packetNonce"]?.string, let nonce = UInt64(number), nonce > 0 else {
                    throw WalletError.invalid("Cannot bind the packet to a confirmed source")
                }
                print("Stargate source receipt and GUID verified")
                let sender = try BridgeEndpoint.word(messaging, networkID: source.networkID)
                let receiver = try BridgeEndpoint.word(remoteMessaging, networkID: destination.networkID)
                // Bind the diagnostic nonce to the canonical event before checking
                // the destination channel. A cleared packet alone proves no credit.
                var packet = Data(ContractABI.word(BigUInt(nonce)).suffix(8))
                packet.append(ContractABI.word(BigUInt(source.endpointID)).suffix(4))
                packet.append(try Data(strictHex: sender))
                packet.append(ContractABI.word(BigUInt(destination.endpointID)).suffix(4))
                packet.append(try Data(strictHex: receiver))
                guard packet.keccak256 == (try Data(strictHex: guid)) else {
                    throw WalletError.invalid("Testnet packet path or nonce mismatch")
                }
                let endpoint = try await ContractABI.address(remote.readContract(ContractInvocation(contract: destination.contract, signature: "endpoint()", arguments: [])))
                if searchPackets {
                    var event = ContractABI.word(BigUInt(source.endpointID))
                    event.append(try Data(strictHex: sender))
                    event.append(ContractABI.word(BigUInt(nonce)))
                    event.append(try Data(strictHex: receiver))
                    packetSearch = PacketSearch(endpoint: endpoint, expected: event)
                }
                let path = [remoteMessaging, String(source.endpointID), sender]
                let lazy = try await ContractABI.uint(remote.readContract(ContractInvocation(contract: endpoint, signature: "lazyInboundNonce(address,uint32,bytes32)", arguments: path)))
                let payload = try await ContractABI.uint(remote.readContract(ContractInvocation(contract: endpoint, signature: "inboundPayloadHash(address,uint32,bytes32,uint64)", arguments: path + [number])))
                try #require(lazy.bitWidth <= 64)
                print(lazy >= nonce ? "Inbound channel has reached this nonce" : "Inbound channel is behind this nonce")
                print(payload == 0 ? "No stored inbound payload hash" : "Inbound payload hash present")
            }
        }
        if searchPackets && packetSearch == nil { throw WalletError.invalid("Missing matching packet diagnostic") }
        var sawSource = false
        var candidateHash: String?
        if recheck, ProcessInfo.processInfo.environment["VEIL_STARGATE_TESTNET_INDEX"] == "1",
           let guid = observedRecord.guid, pending.sourceHash.hasPrefix("0x"),
           (try? Data(strictHex: pending.sourceHash).count) == 32 {
            let url = try #require(URL(string: "https://scan-testnet.layerzero-api.com/v1/messages/tx/" + pending.sourceHash))
            let request = try PrivateRequest(url: url, isolation: "stargate-testnet-index")
            do {
                let messages = try JSONDecoder().decode(TestnetMessages.self, from: await transport.execute(request))
                candidateHash = messages.candidate(sourceHash: pending.sourceHash, guid: guid)
                print(candidateHash == nil ? "No unique destination candidate in testnet index" : "Testnet index candidate found. Checking both canonical receipts")
            } catch is CancellationError { throw CancellationError() }
            catch WalletError.http(let code) { print("Testnet index HTTP failure " + String(code)) }
            catch WalletError.transport(let code) { print("Testnet index transport failure " + String(code)) }
            catch is DecodingError { print("Testnet index response could not be decoded") }
            catch { print("Testnet index unavailable. Continuing with RPC logs") }
        }
        // A test operator can resume a bounded scan at an explicit block.
        // Never use this option to skip checks when executing a new transfer.
        var cursor = start
        if recheck, let raw = ProcessInfo.processInfo.environment["VEIL_STARGATE_SCAN_FROM"] {
            guard let from = BigUInt(raw), from >= start, from.bitWidth <= 64 else {
                throw WalletError.invalid("Expected a decimal block at or after the saved destination start")
            }
            cursor = from
        }
        let scanStart = cursor
        var pages = 0
        var pageSize: BigUInt = 50_000
        var initialTip: BigUInt?
        var triedArchive = false
        let archiveFirst = recheck && ProcessInfo.processInfo.environment["VEIL_STARGATE_ARCHIVE_FIRST"] == "1"
        let maxPages = 128
        let searchCredits = recheck && ProcessInfo.processInfo.environment["VEIL_STARGATE_RECIPIENT_SCAN"] == "1"
        while Date() < deadline {
            if observedRecord.guid == nil {
                observedRecord = try await bridge.status(record: observedRecord, sourceHash: pending.sourceHash).record
                sawSource = observedRecord.guid != nil && observedRecord.verifiedSourceHash == pending.sourceHash
                if sawSource { print("Stargate source receipt and GUID verified") }
            }
            if let guid = observedRecord.guid {
                if let hash = candidateHash {
                    let delivered = try await bridge.status(record: observedRecord, sourceHash: pending.sourceHash, destinationHash: hash)
                    sawSource = delivered.record.verifiedSourceHash == pending.sourceHash
                    if delivered.record.delivered(for: pending.sourceHash) {
                        let after = try await remote.balance(address: owner, token: destination.token)
                        try #require(after >= expected)
                        let report: [String: JSONValue] = ["result": .string("public-testnet-source-and-destination-canonical-confirmed"), "sourceHash": .string(pending.sourceHash), "destinationHash": .string(hash), "guid": .string(guid), "destinationIncrease": .string(String(after - pending.destinationBalanceBefore)), "mainnetFundsUsed": .bool(false)]
                        try JSONEncoder().encode(report).write(to: base.appendingPathComponent("stargate-testnet-delivered.json"), options: .atomic)
                        print("Stargate public testnet delivery verified")
                        return
                    }
                    try await Task.sleep(for: .seconds(5))
                    continue
                }
                let tip: BigUInt
                if let initialTip {
                    tip = initialTip
                } else {
                    let head = try await remote.call("eth_getBlockByNumber", params: [.string("latest"), .bool(false)])
                    tip = try Ethereum.decodeQuantity(try #require(head["number"]?.string))
                    try #require(tip >= cursor && tip.bitWidth <= 64)
                    if pages == 0 { print("Destination blocks left to check: " + String(tip - cursor + 1)) }
                    if recheck && tip - start >= 2_000 { initialTip = tip }
                }
                guard pages < maxPages else { break }
                var window = cursor...min(cursor + pageSize - 1, tip)
                // Historical state can be pruned independently of indexed logs.
                // Probe the balance once, then resume at the first unchecked
                // block if the provider cannot supply that state.
                if (archiveFirst || pages >= 20) && !triedArchive && tip - cursor >= 2_000 {
                    triedArchive = true
                    let token = try destination.token
                    let data = "0x70a08231" + String(try BridgeEndpoint.word(owner, networkID: destination.networkID).dropFirst(2))
                    do {
                        if let hint = try await Self.logWindow(start: cursor, tip: tip, reached: { height in
                            let balance = try await remote.quantity("eth_call", [
                                .object(["to": .string(token.contract), "data": .string(data)]),
                                .string(Ethereum.quantity(height))
                            ])
                            return balance >= expected
                        }) {
                            print("Historical balance narrowed the candidate window")
                            window = hint
                        }
                    } catch WalletError.rpcRejected(let code) where [-32000, -32001, -32603, 4444].contains(code) {
                        print("Historical state unavailable. Continuing the bounded event scan")
                    }
                }
                do {
                    if let packetSearch {
                        let result = try await remote.call("eth_getLogs", params: [.object([
                            "address": .string(packetSearch.endpoint),
                            "fromBlock": .string(Ethereum.quantity(window.lowerBound)),
                            "toBlock": .string(Ethereum.quantity(window.upperBound)),
                            "topics": .array([.string(PacketSearch.topic)])
                        ])])
                        let (candidate, count) = try packetSearch.candidate(result, window: window)
                        packetEvents += count
                        candidateHash = candidate
                    } else if searchCredits {
                        candidateHash = try await Self.creditCandidate(remote: remote, token: destination.token,
                                                                       recipient: owner, minimum: minimum, window: window)
                    } else {
                        candidateHash = try await BridgeClient.deliveryCandidate(rpc: remote, contract: observedRecord.destinationOFT, guid: guid, range: window)
                    }
                } catch WalletError.rpcRejected(let code) where window.upperBound - window.lowerBound >= 2_000 && [-32005, -32602, -32000, -32603].contains(code) {
                    pageSize = max(2_000, pageSize / 2)
                    continue
                }
                if candidateHash != nil {
                    print("Destination candidate found, verifying both canonical receipts")
                    continue
                }
                pages += 1
                if window.lowerBound != cursor { continue }
                if window.upperBound < tip {
                    cursor = window.upperBound + 1
                    continue
                }
                if initialTip != nil {
                    cursor = tip + 1
                    print("Historical event scan reached the selected chain head")
                    break
                }
            }
            try await Task.sleep(for: .seconds(5))
        }
        if candidateHash == nil {
            if searchPackets { print("Endpoint delivery events checked: " + String(packetEvents)) }
            print("Checked destination event pages: " + String(pages))
            if cursor > scanStart { print("Next unscanned destination block: " + String(cursor)) }
            throw WalletError.invalid("No matching destination event found in the checked blocks")
        }
        guard sawSource else { throw WalletError.invalid("Source receipt unavailable or pending. No delivery inference or resend.") }
        throw WalletError.invalid("Destination delivery is still unverified; saved source hash will be reused without sending again")
    }
}
