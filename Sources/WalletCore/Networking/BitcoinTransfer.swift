import Foundation
import BigInt

public enum BitcoinFeeChoice: Sendable {
    case target(Int)
    case custom(String)
}

public struct BitcoinFeeSummary: Sendable {
    public let rate: String
    public let vbytes: Int
    public let inputs: [UnspentOutput]
    public let manual: Bool
    public let uneconomic: Int
    public var inputCount: Int { inputs.count }
    public var inputTotal: BigUInt { inputs.reduce(0) { $0 + $1.value } }
    public let change: BigUInt
    public let extraFee: BigUInt
    public let excluded: Int
    public let highFee: Bool
}

// All monetary calculations use satoshis. Keep three decimal places in
// sat/vB until rounding the total transaction fee up to a whole satoshi.
struct BitcoinFeeRate: Sendable {
    let milli: BigUInt
    var text: String { Ethereum.formatUnits(milli, decimals: 3, precision: 3) }
    func fee(_ bytes: Int) -> BigUInt { (milli * BigUInt(bytes) + 999) / 1000 }

    init(custom: String) throws {
        guard !custom.hasSuffix("."), let value = try? Ethereum.parseUnits(custom, decimals: 3),
              value > 0, value <= 1_000_000_000 else { throw WalletError.invalid(L("btc.invalid_rate")) }
        milli = value
    }
    init(estimate: Decimal) throws {
        guard estimate > 0, estimate <= 1_000_000 else { throw WalletError.invalid(L("btc.invalid_rate")) }
        var scaled = estimate * 1000
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .up)
        guard let value = BigUInt(NSDecimalNumber(decimal: rounded).stringValue), value > 0 else {
            throw WalletError.invalid(L("btc.invalid_rate"))
        }
        milli = value
    }
}

struct BitcoinSize {
    let inputWeight: Int
    let overhead: Int
    let recipient: Int
    let change: Int

    init(profile: AccountProfile, recipient: String) throws {
        // The caller validates the checksum and network before sizing.
        let lower = recipient.lowercased()
        if lower.hasPrefix("bc1"), lower.utf8.count == 42 { self.recipient = 31 }
        else if lower.hasPrefix("bc1"), lower.utf8.count == 62 { self.recipient = 43 }
        else if (26...35).contains(recipient.utf8.count), recipient.hasPrefix("1") { self.recipient = 34 }
        else if (26...35).contains(recipient.utf8.count), recipient.hasPrefix("3") { self.recipient = 32 }
        else { throw WalletError.invalid(L("message.invalid_address")) }

        // Up to 20 inputs and two outputs, so both counts use a single byte.
        // Low-S P2WPKH witness <= 108 bytes, default Taproot witness = 66.
        // Legacy imports may use uncompressed keys. Bound the full scriptSig.
        overhead = 40 + (profile.variant == "legacy" ? 0 : 2)
        switch profile.variant {
        case "legacy": inputWeight = 181 * 4; change = 34
        case "nested": inputWeight = 64 * 4 + 108; change = 32
        case "segwit": inputWeight = 41 * 4 + 108; change = 31
        case "taproot": inputWeight = 41 * 4 + 66; change = 43
        default: throw WalletError.invalid(L("message.this_script_type_has_no_verifiable_single_key_spending_rule"))
        }
    }
    func vbytes(_ count: Int, change include: Bool) -> Int {
        (overhead + inputWeight * count + 3) / 4 + recipient + (include ? change : 0)
    }
}

public struct BitcoinSelection: Sendable {
    static let maxMoney: BigUInt = 2_100_000_000_000_000
    public let amount: BigUInt
    public let fee: BigUInt
    public let summary: BitcoinFeeSummary
    var inputs: [UnspentOutput] { summary.inputs }

    // The inventory is ordered by decreasing value, then by outpoint.
    static func select(_ sorted: [UnspentOutput], amount: BigUInt?, rate: BitcoinFeeRate,
                       size: BitcoinSize, exact: Bool = false) throws -> Self {
        if let amount, amount < 1000 {
            throw WalletError.invalid(L("message.transparent_transfers_require_at_least_1_000_base_units_to"))
        }
        if let amount, amount > maxMoney { throw WalletError.invalid(L("message.invalid_amount")) }
        let insufficient = WalletError.invalid(exact ? L("btc.coins.insufficient") :
            L("message.insufficient_confirmed_utxos_or_more_than_the_supported_20_inputs"))
        guard !sorted.isEmpty, !exact || sorted.count <= BitcoinCoins.limit else { throw insufficient }
        func result(_ inputs: [UnspentOutput], sum: BigUInt) throws -> Self {
            let n = inputs.count
            let single = size.vbytes(n, change: false), double = size.vbytes(n, change: true)
            let oneFee = rate.fee(single), twoFee = rate.fee(double)
            guard sum >= (amount ?? 1000) + oneFee else { throw insufficient }
            let payment = amount ?? (sum - oneFee)
            let left = sum - payment
            let change: BigUInt = left >= twoFee + 1000 ? left - twoFee : 0
            let fee = left - change
            let bytes = change == 0 ? single : double
            let marginal = rate.fee(bytes) - rate.fee(size.vbytes(n - 1, change: change > 0))
            return Self(amount: payment, fee: fee,
                        summary: .init(rate: rate.text, vbytes: bytes, inputs: inputs, manual: exact,
                                       uneconomic: inputs.filter { $0.value <= marginal }.count,
                                       change: change, extraFee: fee - rate.fee(bytes),
                                       excluded: amount == nil ? sorted.count - n : 0,
                                       highFee: fee * 10 >= payment || fee >= 100_000))
        }
        if exact { return try result(sorted, sum: sorted.reduce(0) { $0 + $1.value }) }

        var total: BigUInt = 0
        var best: Self?
        for i in sorted.indices.prefix(BitcoinCoins.limit) {
            let n = i + 1
            total += sorted[i].value
            let fee = rate.fee(size.vbytes(n, change: false))
            guard let amount else {
                // Maximize the net payment, not the number of inputs.
                guard total >= fee + 1000, total - fee > (best?.amount ?? 0) else { continue }
                best = try result(Array(sorted.prefix(n)), sum: total)
                continue
            }
            guard total >= amount + fee else { continue }
            // Use the fewest inputs. Keep the largest n-2, then search the
            // remaining pairs for the two breakpoints of the fee function.
            // This is linear after sorting, even with thousands of outputs.
            let prefix = sorted.prefix(max(0, n - 2))
            let base = prefix.reduce(BigUInt(0)) { $0 + $1.value }
            let threshold = amount + rate.fee(size.vbytes(n, change: true)) + 1000
            for target in [amount + fee, threshold] where target <= total {
                var left = prefix.count
                var right = sorted.count - 1
                var match: (Int, Int, BigUInt)?
                while n == 1 ? left <= right : left < right {
                    let sum = base + sorted[left].value + (n == 1 ? 0 : sorted[right].value)
                    if sum < target {
                        if n == 1 { break }
                        right -= 1
                    } else {
                        if match.map({ sum < $0.2 }) ?? true { match = (left, right, sum) }
                        if sum == target { break }
                        left += 1
                    }
                }
                guard let (a, b, sum) = match else { continue }
                let inputs = Array(prefix) + (n == 1 ? [sorted[a]] : [sorted[a], sorted[b]])
                let candidate = try result(inputs, sum: sum)
                if best.map({ candidate.fee < $0.fee }) ?? true { best = candidate }
                if candidate.fee == fee || candidate.summary.change > 0 { break }
            }
            break
        }
        guard let best else { throw insufficient }
        return best
    }
}

extension NativeTransferClient {
    func verifyBitcoinNode() async throws {
        do { try await verifyUTXONetwork() }
        catch WalletError.rateLimited(let seconds) { throw WalletError.invalid(L("btc.genesis_limited", seconds)) }
    }

    public func bitcoinFeeEstimates() async throws -> [Int: String] {
        guard chain.family == .bitcoin else { throw WalletError.invalid(L("message.this_is_not_a_utxo_network")) }
        try await verifyBitcoinNode()
        let rates = try JSONDecoder().decode([String: Decimal].self, from: await raw("fee-estimates"))
        var result = [Int: String]()
        for target in [2, 6, 24] {
            if let value = rates[String(target)], let rate = try? BitcoinFeeRate(estimate: value) {
                result[target] = rate.text
            }
        }
        guard !result.isEmpty else { throw WalletError.invalid(L("btc.invalid_rate")) }
        return result
    }

    func bitcoinRate(_ choice: BitcoinFeeChoice) async throws -> BitcoinFeeRate {
        switch choice {
        case .custom(let text): return try BitcoinFeeRate(custom: text)
        case .target(let blocks):
            guard [2, 6, 24].contains(blocks) else { throw WalletError.invalid(L("btc.invalid_rate")) }
            let rates = try JSONDecoder().decode([String: Decimal].self, from: await raw("fee-estimates"))
            guard let estimate = rates[String(blocks)], estimate > 0 else { throw WalletError.invalid(L("btc.rate_unavailable", blocks)) }
            return try BitcoinFeeRate(estimate: estimate)
        }
    }

    func prepareBitcoin(account: WalletAccount, profile: AccountProfile, recipient: String, amount: BigUInt?,
                        choice: BitcoinFeeChoice, selected: Set<UnspentOutput>?) async throws -> NativeTransferPlan {
        guard chain.decimals == 8, (amount ?? 1000) >= 1000 else {
            throw WalletError.invalid(L("message.transparent_transfers_require_at_least_1_000_base_units_to"))
        }
        if let amount, amount > BitcoinSelection.maxMoney { throw WalletError.invalid(L("message.invalid_amount")) }
        if let selected, !(1...BitcoinCoins.limit).contains(selected.count) {
            throw WalletError.invalid(L("btc.coins.limit"))
        }
        let size = try BitcoinSize(profile: profile, recipient: recipient)
        if case .custom(let text) = choice { _ = try BitcoinFeeRate(custom: text) }
        try await verifyBitcoinNode()
        async let rate = bitcoinRate(choice)
        async let coins = loadBitcoinCoins(address: account.networkAddress)
        let selection = try await BitcoinSelection.select(coins.candidates(selected), amount: amount, rate: rate,
                                                          size: size, exact: selected != nil)
        var payload = NativeTransferPayload()
        payload.from = account.networkAddress
        payload.to = recipient
        payload.amount = String(selection.amount)
        payload.fee = String(selection.fee)
        payload.change = String(selection.summary.change)
        payload.replaceable = true
        payload.inputs = try await provenInputs(selection.inputs)
        guard let unsigned = try build(payload, profile: profile).unsigned else {
            throw WalletError.invalid(L("message.offline_transfer_building_failed"))
        }
        let details = [L("message.rbf_enabled_while_unconfirmed_you_can_re_authenticate_to_preview")]
        return NativeTransferPlan(chainID: chain.id, profileID: profile.id, family: chain.family, sender: payload.from,
                                  recipient: recipient, amount: selection.amount, feeBudget: selection.fee, preparedAt: Date(),
                                  details: details, payload: payload, unsigned: unsigned, bitcoinFee: selection.summary)
    }
}
