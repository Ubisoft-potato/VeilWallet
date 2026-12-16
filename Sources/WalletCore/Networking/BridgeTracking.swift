import Foundation
import BigInt

public struct BridgeStatus: Sendable {
    public let record: BridgeTransferRecord
    public let label: String
}
extension BridgeClient {
    /// Source confirmation is never reported as destination delivery. A supplied
    /// destination hash must match the source GUID and exact recipient on-chain.
    public func status(record: BridgeTransferRecord, sourceHash: String, destinationHash: String? = nil, searchRecent: Bool = false) async throws -> BridgeStatus {
        guard let source = BridgeCatalog.find(record.sourceID), let destination = BridgeCatalog.find(record.destinationID), BridgeCatalog.destinations(for: source).contains(destination),
              let amount = BigUInt(record.amount), amount > 0, amount.bitWidth <= 128,
              let minimum = BigUInt(record.minimumDestination), minimum > 0, minimum.bitWidth <= 256 else { throw WalletError.invalid(L("message.invalid_bridge_activity_metadata")) }
        let from = try endpoint(source.networkID), to = try endpoint(destination.networkID)
        if source.bridgeProtocol == .stargateV2 {
            guard BridgeEndpoint.same(record.sourceOFT, source.contract, chain: from.chain),
                  BridgeEndpoint.same(record.destinationOFT, destination.contract, chain: to.chain) else {
                throw WalletError.invalid(L("message.invalid_bridge_activity_metadata"))
            }
        }
        var record = record
        if let previous = record.verifiedSourceHash, previous.lowercased() != sourceHash.lowercased() {
            record.guid = nil
            record.destinationHash = nil
        }
        // Only a candidate previously bound to this source may be reused
        // when a pending delivery ages out of the recent log window.
        let savedCandidate = record.verifiedSourceHash?.lowercased() == sourceHash.lowercased() && record.guid != nil
            ? record.destinationHash : nil
        record.invalidateDelivery()
        guard let sourceReceipt = try await receipt(sourceHash, endpoint: from) else { return .init(record: record, label: L("message.source_confirmation_pending")) }
        let sender = source.bridgeProtocol == .allbridgeOFT ? source.contract : record.sender
        let topic = Self.event("OFTSent(bytes32,uint32,address,uint256,uint256)")
        let sent = try Self.eventLog(sourceReceipt, topic: topic, contract: record.sourceOFT, network: source.networkID)
        guard sent.topics.count == 3, sent.topics[2].lowercased() == (try BridgeEndpoint.word(sender, networkID: source.networkID)).lowercased(), sent.data.count == 96,
              BigUInt(sent.data.prefix(32)) == BigUInt(destination.endpointID), BigUInt(sent.data[32..<64]) > 0, BigUInt(sent.data[32..<64]) <= amount, BigUInt(sent.data.suffix(32)) > 0 else { throw WalletError.invalid(L("message.the_source_oft_event_does_not_match_the_approved_route")) }
        // Stargate removes dust at the six shared decimals. OFTSent reports
        // the net amount in source units, even when the target has 18 decimals.
        let expected: BigUInt?
        if source.bridgeProtocol == .stargateV2 {
            let step = BigUInt(10).power(source.decimals - 6)
            let net = BigUInt(sent.data.suffix(32))
            let converted = try Self.convert(net, from: source.decimals, to: destination.decimals)
            guard BigUInt(sent.data[32..<64]) == amount - amount % step,
                  net % step == 0, converted >= minimum else {
                throw WalletError.invalid(L("message.the_source_oft_event_does_not_match_the_approved_route"))
            }
            expected = converted
        } else {
            expected = nil
        }
        let guid = sent.topics[1].lowercased()
        guard BigUInt(try Data(strictHex: guid)) > 0 else { throw WalletError.invalid(L("message.invalid_bridge_event_topic")) }
        if let existing = record.guid, existing != guid { throw WalletError.invalid(L("message.the_bridge_guid_changed")) }; record.guid = guid
        record.verifiedSourceHash = sourceHash
        let candidate: String?
        if searchRecent {
            guard case .evm(let rpc) = to else { throw WalletError.invalid(L("message.unsupported_bridge_protocol")) }
            candidate = try await recentDelivery(rpc: rpc, contract: record.destinationOFT, guid: guid) ?? savedCandidate
        } else {
            candidate = destinationHash ?? record.destinationHash
        }
        guard let hash = candidate, !hash.isEmpty else {
            return .init(record: record, label: searchRecent ? L("bridge.no_recent_delivery") : L("message.source_confirmed_destination_receipt_unverified"))
        }
        record.destinationHash = hash
        guard let destinationReceipt = try await receipt(hash, endpoint: to) else { return .init(record: record, label: L("message.destination_confirmation_pending")) }
        let received = try Self.eventLog(destinationReceipt, topic: Self.event("OFTReceived(bytes32,uint32,address,uint256)"), contract: record.destinationOFT, network: destination.networkID)
        guard received.topics.count == 3, received.topics[1].lowercased() == guid,
              received.topics[2].lowercased() == (try BridgeEndpoint.word(record.recipient, networkID: destination.networkID)).lowercased(), received.data.count == 64,
              BigUInt(received.data.prefix(32)) == BigUInt(source.endpointID) else { throw WalletError.invalid(L("message.destination_event_guid_recipient_or_amount_does_not_match")) }
        let credit = BigUInt(received.data.suffix(32))
        guard credit >= minimum, expected == nil || expected == credit else {
            throw WalletError.invalid(L("message.destination_event_guid_recipient_or_amount_does_not_match"))
        }
        record.receivedAmount = String(credit)
        record.destinationVerified = true
        return .init(record: record, label: L("message.bridge_receipt_verified"))
    }
    /// An explicit search discloses the GUID to the destination RPC. A log
    /// supplies only a candidate hash. The canonical receipt is checked above.
    private func recentDelivery(rpc: RPCClient, contract: String, guid: String) async throws -> String? {
        try Task.checkCancellation()
        try await rpc.verifyChain()
        let head = try await rpc.call("eth_getBlockByNumber", params: [.string("latest"), .bool(false)])
        guard let raw = head["number"]?.string else { throw WalletError.invalid(L("message.latest_block_height_missing")) }
        let tip = try Ethereum.decodeQuantity(raw)
        guard tip > 0, tip.bitWidth <= 64, Ethereum.validateAddress(contract) else {
            throw WalletError.invalid(L("message.invalid_bridge_activity_metadata"))
        }
        let lower = tip > 1_999 ? tip - 1_999 : 0
        return try await Self.deliveryCandidate(rpc: rpc, contract: contract, guid: guid, range: lower...tip)
    }

    // The caller verifies the chain first. A candidate can only be used as
    // input to status(), never as delivery evidence in its own right.
    static func deliveryCandidate(rpc: RPCClient, contract: String, guid: String, range: ClosedRange<BigUInt>) async throws -> String? {
        try Task.checkCancellation()
        let lower = range.lowerBound, tip = range.upperBound
        // The app always requests 2,000 blocks. Larger windows are for the
        // opt-in historical testnet runner, with its own bounded paging.
        let limit: BigUInt = rpc.chain.isTestnet ? 50_000 : 2_000
        guard tip.bitWidth <= 64, tip - lower < limit, Ethereum.validateAddress(contract),
              guid.hasPrefix("0x"), (try? Data(strictHex: guid).count) == 32 else {
            throw WalletError.invalid(L("message.invalid_bridge_activity_metadata"))
        }
        let topic = Self.event("OFTReceived(bytes32,uint32,address,uint256)")
        let result: JSONValue
        do {
            result = try await rpc.call("eth_getLogs", params: [.object([
                "address": .string(contract), "fromBlock": .string(Ethereum.quantity(lower)),
                "toBlock": .string(Ethereum.quantity(tip)), "topics": .array([.string(topic), .string(guid)])
            ])])
        } catch WalletError.rpcRejected(let code) where
            tip - lower < 2_000 && (([-32005, -32602, -32000].contains(code) && tip - lower >= 125) ||
            (code == -32603 && tip - lower >= 1_000)) {
            // Never widen the selected window or split a transport/rate-limit failure.
            let mid = (lower + tip) / 2
            let first = try await deliveryCandidate(rpc: rpc, contract: contract, guid: guid, range: lower...mid)
            let second = try await deliveryCandidate(rpc: rpc, contract: contract, guid: guid, range: (mid + 1)...tip)
            guard first == nil || second == nil else {
                throw WalletError.invalid(L("message.bridge_event_is_missing_duplicated_or_from_another_contract"))
            }
            return first ?? second
        }
        guard case .array(let logs) = result else { throw WalletError.invalid(L("message.bridge_receipt_is_missing_events")) }
        if logs.isEmpty { return nil }
        guard logs.count == 1, let log = logs.first, log["removed"] == .bool(false),
              log["address"]?.string?.lowercased() == contract.lowercased(),
              case .array(let topics) = log["topics"], topics.count == 3,
              topics[0].string?.lowercased() == topic, topics[1].string?.lowercased() == guid,
              let height = log["blockNumber"]?.string, (lower...tip).contains(try Ethereum.decodeQuantity(height)),
              let hash = log["transactionHash"]?.string, hash.hasPrefix("0x"), (try? Data(strictHex: hash).count) == 32
        else { throw WalletError.invalid(L("message.bridge_event_is_missing_duplicated_or_from_another_contract")) }
        return hash
    }
    private func receipt(_ hash: String, endpoint: BridgeEndpoint) async throws -> JSONValue? {
        try Task.checkCancellation()
        guard (try? Data(strictHex: hash).count) == 32 else { throw WalletError.invalid(L("message.invalid_bridge_transaction_hash_length")) }
        switch endpoint {
        case .evm(let rpc):
            try await rpc.verifyChain()
            let result = try await rpc.historicalReceipt(hash: hash)
            if result == .null { return nil }
            guard result["transactionHash"]?.string?.lowercased() == hash.lowercased(), let status = result["status"]?.string,
                  try Ethereum.decodeQuantity(status) == 1 else { throw WalletError.invalid(L("message.bridge_execution_failed_or_its_receipt_is_invalid")) }
            let latest = try await rpc.call("eth_getBlockByNumber", params: [.string("latest"), .bool(false)])
            guard let height = result["blockNumber"]?.string, let head = latest["number"]?.string else { throw WalletError.invalid(L("message.bridge_receipt_is_missing_a_block_height")) }
            let block = try Ethereum.decodeQuantity(height), tip = try Ethereum.decodeQuantity(head)
            guard block > 0, tip >= block else { throw WalletError.invalid(L("message.bridge_receipt_height_exceeds_the_node_s_latest_block")) }
            if tip - block + 1 < BigUInt(rpc.confirmationThreshold) { return nil }
            let canonical = try await rpc.call("eth_getBlockByNumber", params: [.string(height), .bool(false)])
            guard let canonicalHash = canonical["hash"]?.string, (try? Data(strictHex: canonicalHash).count) == 32, canonical["number"] == .string(height), result["blockHash"]?.string?.lowercased() == canonicalHash.lowercased() else { throw WalletError.invalid(L("message.bridge_receipt_block_is_reorganized_or_invalid")) }
            return result
        case .tron(let tron):
            try await tron.verifyChain()
            let tx = try await tron.native.rest("walletsolidity/gettransactioninfobyid", body: .object(["value": .string(String(hash.replacingOccurrences(of: "0x", with: "")))]))
            if tx == .object([:]) { return nil }
            guard tx["id"]?.string?.lowercased() == hash.replacingOccurrences(of: "0x", with: "").lowercased(),
                  tx["receipt"]?["result"] == .string("SUCCESS"), (tx["result"] == nil || tx["result"] == .string("SUCESS")), try tron.native.integer(tx["blockNumber"]) > 0 else { throw WalletError.invalid(L("message.tron_solidified_bridge_execution_failed_or_its_receipt_is_invalid")) }
            return tx
        }
    }
    static func event(_ signature: String) -> String { "0x" + Data(signature.utf8).keccak256.hexString }
    static func eventLog(_ receipt: JSONValue, topic: String, contract: String, network: UInt64) throws -> (topics: [String], data: Data) {
        let key = network == TronAddress.chainID ? "log" : "logs"
        guard case .array(let rows) = receipt[key], rows.count <= 4096 else { throw WalletError.invalid(L("message.bridge_receipt_is_missing_events")) }
        let expected = try network == TronAddress.chainID ? TronAddress.evm(contract).lowercased() : contract.lowercased()
        let matches = rows.filter { row in
            guard let address = row["address"]?.string, case .array(let topics) = row["topics"], let first = topics.first?.string else { return false }
            return "0x" + address.lowercased().replacingOccurrences(of: "0x", with: "") == expected && "0x" + first.lowercased().replacingOccurrences(of: "0x", with: "") == topic
        }
        guard matches.count == 1, matches[0]["removed"] == nil || matches[0]["removed"] == .bool(false),
              matches[0]["transactionHash"] == nil || matches[0]["transactionHash"] == receipt["transactionHash"],
              matches[0]["blockHash"] == nil || matches[0]["blockHash"] == receipt["blockHash"],
              case .array(let rawTopics) = matches[0]["topics"], let raw = matches[0]["data"]?.string else { throw WalletError.invalid(L("message.bridge_event_is_missing_duplicated_or_from_another_contract")) }
        let topics = try rawTopics.map { value -> String in guard let text = value.string, (try? Data(strictHex: text).count) == 32 else { throw WalletError.invalid(L("message.invalid_bridge_event_topic")) }; return "0x" + text.replacingOccurrences(of: "0x", with: "") }
        return (topics, try Data(strictHex: raw))
    }
}
