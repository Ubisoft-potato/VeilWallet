import Foundation
import BigInt

public struct UnspentOutput: Identifiable, Hashable, Sendable {
    public let txid: String
    public let index: UInt32
    public let value: BigUInt
    public let confirmed: Bool
    public let id: String

    public init(txid: String, index: UInt32, value: BigUInt, confirmed: Bool) {
        self.txid = txid.lowercased()
        self.index = index
        self.value = value
        self.confirmed = confirmed
        self.id = self.txid + ":" + String(index)
    }
    init(txid: String, index: UInt32, value: BigUInt) {
        self.init(txid: txid, index: index, value: value, confirmed: true)
    }
}
extension NativeTransferClient {
    public func suggestedUTXOFeeRateText() async throws -> String {
        try await verifyUTXONetwork()
        if chain.family == .bitcoin { return try await bitcoinRate(.target(6)).text }
        return String(try await litecoinFeeRate())
    }
    public func suggestedUTXOFeeRate() async throws -> BigUInt {
        try await verifyUTXONetwork()
        if chain.family == .bitcoin { return try await (bitcoinRate(.target(6)).milli + 999) / 1000 }
        return try await litecoinFeeRate()
    }
    private func litecoinFeeRate() async throws -> BigUInt {
        let values = try JSONDecoder().decode([String: Decimal].self, from: await raw("fee-estimates"))
        guard let quote = values["6"], quote > 0 else { throw WalletError.invalid(L("message.the_node_did_not_provide_a_valid_six_block_fee")) }
        let pieces = NSDecimalNumber(decimal: quote).stringValue.split(separator: ".", omittingEmptySubsequences: false)
        guard pieces.count <= 2, let units = pieces.first.flatMap({ BigUInt(String($0)) }), units < 1_000_000 else { throw WalletError.invalid(L("message.the_node_fee_rate_is_outside_the_supported_range")) }
        return units + (pieces.count == 2 && pieces[1].contains(where: { $0 != "0" }) ? 1 : 0)
    }
    func utxos(address: String, includePending: Bool = false) async throws -> [UnspentOutput] {
        let result = try await rest("address/" + address + "/utxo")
        guard case .array(let rows) = result, rows.count <= 10_000 else { throw WalletError.invalid(L("message.invalid_or_oversized_utxo_list")) }
        var seen = Set<String>()
        var confirmedTotal: BigUInt = 0
        return try rows.compactMap { row in
            guard case .bool(let confirmed) = row["status"]?["confirmed"] else {
                throw WalletError.invalid(L("message.utxo_status_is_missing_confirmed"))
            }
            if !confirmed && chain.family != .bitcoin { return nil }
            guard let id = row["txid"]?.string?.lowercased(), id.utf8.count == 64, (try? Data(strictHex: id).count) == 32 else { throw WalletError.invalid(L("message.invalid_utxo_transaction_id")) }
            let index = try integer(row["vout"]); let value = try integer(row["value"])
            if confirmed { confirmedTotal += value }
            guard index <= UInt32.max, value.bitWidth <= 63,
                  chain.family == .bitcoin ? (value <= BitcoinSelection.maxMoney && confirmedTotal <= BitcoinSelection.maxMoney) : value > 0 else {
                throw WalletError.invalid(L("message.invalid_utxo_amount_or_output_index"))
            }
            let coin = UnspentOutput(txid: id, index: UInt32(index), value: value, confirmed: confirmed)
            guard seen.insert(coin.id).inserted else { throw WalletError.invalid(L("message.invalid_or_oversized_utxo_list")) }
            return includePending || confirmed ? coin : nil
        }
    }
    // Multiple outputs may share one parent. Fetch it once, using a bounded
    // number of reads with the same Tor isolation, then restore input order.
    func provenInputs(_ coins: [UnspentOutput]) async throws -> [NativeTransferInput] {
        let ids = Array(Set(coins.map(\.txid))).sorted()
        var proofs = [String: String]()
        for offset in stride(from: 0, to: ids.count, by: 3) {
            try Task.checkCancellation()
            try await withThrowingTaskGroup(of: (String, String).self) { group in
                for id in ids.dropFirst(offset).prefix(3) {
                    group.addTask {
                        let data = try await raw("tx/" + id + "/hex")
                        guard data.count <= 200_002 else { throw WalletError.invalid(L("message.the_source_transaction_is_too_large_for_local_input_verification")) }
                        return (id, String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }
                for try await (id, hex) in group { proofs[id] = hex }
            }
        }
        return try coins.map { coin in
            guard let previous = proofs[coin.txid], !previous.isEmpty, previous.utf8.count <= 200_000 else {
                throw WalletError.invalid(L("message.invalid_utxo_transaction_id"))
            }
            return NativeTransferInput(txid: coin.txid, index: coin.index, value: String(coin.value), previous: previous)
        }
    }
    func prepareLitecoin(account: WalletAccount, recipient: String, units: BigUInt) async throws -> (payload: NativeTransferPayload, fee: BigUInt, details: [String]) {
        guard units >= 1000, let profile = account.profile else { throw WalletError.invalid(L("message.transparent_transfers_require_at_least_1_000_base_units_to")) }
        let sender = chain.family == .litecoin ? try Litecoin.addressInfo(account.networkAddress).canonicalAddress : account.networkAddress
        let destination = chain.family == .litecoin ? try Litecoin.addressInfo(recipient).canonicalAddress : recipient
        let available = try await utxos(address: sender).filter { !reservedInputs.contains($0.txid.lowercased() + ":" + String($0.index)) }.sorted { $0.value > $1.value }
        let rate = try await litecoinFeeRate()
        let inputSize: Int
        switch profile.variant { case "legacy": inputSize = 181; case "nested", "nested-compat": inputSize = 92; case "segwit": inputSize = 69; case "taproot": inputSize = 58; default: throw WalletError.invalid(L("message.this_script_type_has_no_verifiable_single_key_spending_rule")) }
        // 43 bytes bounds every supported transparent recipient/change output; each
        // input is bounded by a maximum DER signature, including uncompressed legacy.
        var selected: [UnspentOutput] = []; var total: BigUInt = 0; var fee: BigUInt = 0
        for item in available.prefix(20) {
            selected.append(item); total += item.value; fee = rate * BigUInt(12 + selected.count * inputSize + 86)
            if total >= units + fee { break }
        }
        guard total >= units + fee, !selected.isEmpty else { throw WalletError.invalid(L("message.insufficient_confirmed_utxos_or_more_than_the_supported_20_inputs")) }
        var change = total - units - fee
        if change < 1000 { fee += change; change = 0 }
        var payload = NativeTransferPayload(); payload.from = account.networkAddress; payload.to = destination; payload.amount = String(units); payload.fee = String(fee); payload.change = String(change)
        payload.replaceable = true
        payload.inputs = try await provenInputs(selected)
        // The offline builder verifies each previous txid, amount and locking script
        // before any private key is requested. The signing path verifies all scripts.
        _ = try build(payload, profile: profile)
        return (payload, fee, [L("message.fee_rate_0_base_units_vbyte_target_6_blocks", rate), L("message.rbf_enabled_while_unconfirmed_you_can_re_authenticate_to_preview"), L("message.uses_only_confirmed_utxos_at_the_selected_address_0", selected.count), L("message.change_returns_to_the_selected_address_0_1", Ethereum.formatUnits(change, decimals: chain.decimals, precision: chain.decimals), chain.symbol), L("message.source_transaction_hashes_output_amounts_and_locking_scripts_were_verified")])
    }
}
