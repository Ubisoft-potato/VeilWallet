import Foundation
import Testing
import BigInt
@testable import WalletCore

private struct UTXOReferences: Decodable {
    struct Vector: Decodable { let profile: String; let material: String; let payload: NativeTransferPayload }
    let cases: [Vector]
    static func load() throws -> Self { try JSONDecoder().decode(Self.self, from: Data(contentsOf: Bundle.module.url(forResource: "transfer-reference", withExtension: "json")!)) }
}
private struct UTXOFixture {
    let vector: UTXOReferences.Vector
    let chain: Chain
    let archive: TransactionArchive
    let record: TransactionRecord
    let size: BigUInt
    init(profile: String, rbf: Bool = true) throws {
        vector = try #require(UTXOReferences.load().cases.first { $0.profile == profile })
        let account = try #require(AccountProfile.find(profile))
        chain = try #require(NetworkCatalog.nativeChains.first { $0.family == account.family })
        var payload = vector.payload; payload.replaceable = rbf
        let result = try MultichainCrypto.execute(.init(action: "transferSign", profile: account, key: vector.material, transfer: payload))
        let unsigned = try #require(result.unsigned), hash = try #require(result.hash), encoded = try #require(result.signed)
        let plan = NativeTransferPlan(chainID: chain.id, profileID: profile, family: chain.family, sender: payload.from, recipient: payload.to, amount: BigUInt(payload.amount)!, feeBudget: BigUInt(payload.fee)!, preparedAt: Date(), details: [], payload: payload, unsigned: unsigned)
        var item = Activity(walletID: UUID(), chainID: chain.id, hash: hash, to: plan.recipient, amount: "fixture", symbol: chain.symbol)
        var record = TransactionRecord.native(plan, groupID: item.id); record.broadcastAttempts = 1; record.observation = TransactionObservation(.pending); item.transaction = record
        var archive = try TransactionArchive(activityID: item.id, walletID: item.walletID, plan: plan, signed: .init(hash: hash, family: chain.family, chainID: chain.id, encoded: encoded)); archive.activity = item
        self.archive = archive; self.record = record
        size = try NativeTransferClient(transport: UTXONeverNetwork(), chain: chain, isolation: "fixture").inspectUTXOArchive(archive)
    }
    func client(descendant: Bool = false, conflict: Bool = false, ancestorConfirmed: Bool = true, confirmed: Bool = false, absentStatus: Int? = nil) -> NativeTransferClient {
        .init(transport: UTXOTestAPI(fixture: self, descendant: descendant, conflict: conflict, ancestorConfirmed: ancestorConfirmed, confirmed: confirmed, absentStatus: absentStatus), chain: chain, isolation: "fixture")
    }
}
private struct UTXONeverNetwork: PrivateRequesting { func execute(_ request: PrivateRequest) async throws -> Data { throw WalletError.invalid("Offline inspection attempted networking") } }
private struct UTXOTestAPI: PrivateRequesting {
    let fixture: UTXOFixture
    var descendant = false, conflict = false, ancestorConfirmed = true, confirmed = false
    var absentStatus: Int?
    private let child = String(repeating: "ab", count: 32)
    func execute(_ request: PrivateRequest) async throws -> Data {
        let path = request.url.path, archive = fixture.archive
        let value: JSONValue
        if path.hasSuffix("block-height/0") { return Data((fixture.chain.family == .litecoin ? Litecoin.mainnetGenesis : "000000000019d6689c085ae165831e934ff763ae46a2a6c172b3f1b60a8ce26f").utf8) }
        if path.hasSuffix("tx/" + archive.hash + "/status") {
            if let absentStatus { throw WalletError.http(absentStatus) }
            value = .object(["confirmed": .bool(false)])
        } else if path.hasSuffix("/status") { value = .object(["confirmed": .bool(ancestorConfirmed)]) }
        else if path.hasSuffix("tx/" + archive.hash) || path.hasSuffix("tx/" + child) {
            value = .object(["txid": .string(path.hasSuffix(child) ? child : archive.hash), "fee": .string(path.hasSuffix(child) ? "20000" : archive.native!.payload.fee), "weight": .string(String(fixture.size * 4)), "status": .object(["confirmed": .bool(confirmed)]), "vout": .array([.object([:]), .object([:])])])
        } else if path.hasSuffix("/outspends") {
            value = .array([.object(["spent": .bool(false)]), descendant && !path.contains(child) ? .object(["spent": .bool(true), "txid": .string(child), "status": .object(["confirmed": .bool(false)])]) : .object(["spent": .bool(false)])])
        } else if path.contains("/outspend/") {
            value = conflict ? .object(["spent": .bool(true), "txid": .string(child)]) : .object(["spent": .bool(false)])
        } else { throw WalletError.invalid("Unexpected UTXO management fixture endpoint") }
        return try JSONEncoder().encode(value)
    }
}
struct UTXOManagementTests {
    @Test(arguments: ["btc.legacy", "btc.nested", "btc.segwit", "btc.taproot", "ltc.legacy", "ltc.nested", "ltc.nested.compat", "ltc.segwit", "ltc.taproot"])
    func allTransparentTypesPreservePaymentAndValidateReplacementSignatures(profile: String) async throws {
        let fixture = try UTXOFixture(profile: profile), client = fixture.client()
        let speed = try await client.prepareUTXOManagement(archive: fixture.archive, record: fixture.record, action: .speedUp, rateText: "20")
        #expect(speed.plan.recipient == fixture.archive.native!.recipient)
        #expect(speed.plan.amount == fixture.archive.native!.amount)
        #expect(speed.plan.payload.inputs == fixture.archive.native!.payload.inputs)
        #expect(speed.plan.feeBudget > fixture.archive.native!.feeBudget)
        try await client.revalidateUTXOManagement(speed)
        let profile = try #require(AccountProfile.find(profile))
        let signed = try MultichainCrypto.execute(.init(action: "transferSign", profile: profile, key: fixture.vector.material, transfer: speed.plan.payload))
        let archive = try TransactionArchive(activityID: UUID(), walletID: UUID(), plan: speed.plan, signed: .init(hash: signed.hash!, family: fixture.chain.family, chainID: fixture.chain.id, encoded: signed.signed!))
        #expect(try client.inspectUTXOArchive(archive) > 0)
        #expect(archive.hash != fixture.archive.hash)
        let cancel = try await client.prepareUTXOManagement(archive: fixture.archive, record: fixture.record, action: .cancel, rateText: "20")
        let expected = fixture.chain.family == .litecoin ? try Litecoin.addressInfo(fixture.archive.sender).canonicalAddress : fixture.archive.sender
        #expect(cancel.plan.recipient == expected)
        #expect(cancel.plan.payload.change == "0")
        #expect(cancel.plan.amount + cancel.plan.feeBudget == fixture.archive.native!.payload.inputs.reduce(0) { $0 + BigUInt($1.value)! })
    }
    @Test func cpfpPreservesParentAndRequiresConfirmedAncestorsAndOwnUnspentChange() async throws {
        let fixture = try UTXOFixture(profile: "btc.segwit", rbf: false), client = fixture.client()
        do { _ = try await client.prepareUTXOManagement(archive: fixture.archive, record: fixture.record, action: .speedUp, rateText: "30"); Issue.record("Non-RBF source replaced") } catch {}
        let child = try await client.prepareUTXOManagement(archive: fixture.archive, record: fixture.record, action: .cpfp, rateText: "100")
        #expect(child.plan.payload.inputs.count == 1)
        #expect(child.plan.payload.inputs[0].txid == fixture.archive.hash)
        #expect(child.plan.payload.inputs[0].index == 1)
        #expect(child.plan.recipient == fixture.archive.sender)
        #expect(child.groupID != fixture.record.groupID)
        try await client.revalidateUTXOManagement(child)
        for bad in [fixture.client(conflict: true), fixture.client(ancestorConfirmed: false), fixture.client(confirmed: true)] {
            do { _ = try await bad.prepareUTXOManagement(archive: fixture.archive, record: fixture.record, action: .cpfp, rateText: "100"); Issue.record("Unsafe CPFP package accepted") } catch {}
        }
        let nested = TransactionRecord(groupID: UUID(), action: .cpfp, sender: fixture.archive.sender, profileID: "btc.segwit", sequence: nil, nativeCost: 1)
        do { _ = try await client.prepareUTXOManagement(archive: fixture.archive, record: nested, action: .cpfp, rateText: "100"); Issue.record("Nested CPFP underpriced ancestor package") } catch {}
    }
    @Test func replacementPaysForEvictedDescendantsAndRejectsChangedInputs() async throws {
        let fixture = try UTXOFixture(profile: "ltc.taproot")
        let normal = try await fixture.client().prepareUTXOManagement(archive: fixture.archive, record: fixture.record, action: .speedUp, rateText: "1")
        let descendant = try await fixture.client(descendant: true).prepareUTXOManagement(archive: fixture.archive, record: fixture.record, action: .speedUp, rateText: "1")
        #expect(descendant.plan.feeBudget > normal.plan.feeBudget + 10_000)
        for bad in [fixture.client(descendant: true), fixture.client(conflict: true), fixture.client(confirmed: true)] {
            do { try await bad.revalidateUTXOManagement(normal); Issue.record("Changed replacement inputs / package accepted") } catch {}
        }
    }
    @Test func missingTransactionAndHTTPFailureNeverMeanCancelled() async throws {
        let fixture = try UTXOFixture(profile: "btc.segwit")
        #expect(try await fixture.client(absentStatus: 404).observe(activity: fixture.archive.activity!, archive: fixture.archive).phase == .notSeen)
        do { _ = try await fixture.client(absentStatus: 503).observe(activity: fixture.archive.activity!, archive: fixture.archive); Issue.record("RPC outage treated as absence") } catch WalletError.http(503) {}
    }
}

// Offline Esplora fixture. Only the reference outpoint can be spent. There is
// deliberately no endpoint for an aggregate balance or a broadcast.
private actor BitcoinSendAPI: PrivateRequesting {
    let fixture: UTXOFixture
    var feeReads = 0
    var proofReads = 0
    var mode = ""
    var customRows: [UnspentOutput]?
    var sources: [String: String] = [:]
    var reads = 0
    init(_ fixture: UTXOFixture) { self.fixture = fixture }
    func setOutputs(_ rows: [UnspentOutput], sources: [String: String] = [:]) {
        self.customRows = rows
        self.sources = sources
    }
    func set(_ mode: String) { self.mode = mode }

    func execute(_ request: PrivateRequest) async throws -> Data {
        guard request.body == nil, request.policy == .read else { throw WalletError.networkBlocked }
        let path = request.url.path
        let input = fixture.vector.payload.inputs[0]
        if path.hasSuffix("/block-height/0") {
            if mode == "genesisLimited" { throw WalletError.rateLimited(4) }
            if mode == "wrongChain" { return Data("invalid".utf8) }
            return try await fixture.client().transport.execute(request)
        }
        if path.hasSuffix("/fee-estimates") {
            feeReads += 1
            if mode == "limited" { throw WalletError.http(429) }
            if mode == "missing" { return Data(#"{"2":2}"#.utf8) }
            return Data(#"{"2":4.5012,"6":1.25,"24":0.75}"#.utf8)
        }
        if path.hasSuffix("/utxo") {
            reads += 1
            if let customRows {
                let rows = customRows.map { coin in
                    JSONValue.object(["txid": .string(coin.txid), "vout": .number(Int(coin.index)),
                                      "value": .string(String(coin.value)), "status": .object(["confirmed": .bool(coin.confirmed)])])
                }
                return try JSONEncoder().encode(JSONValue.array(rows))
            }
            let row: JSONValue = .object(["txid": .string(input.txid.uppercased()), "vout": .number(Int(input.index)),
                                          "value": .string(input.value), "status": .object(["confirmed": .bool(mode != "pending")])])
            return try JSONEncoder().encode(JSONValue.array(mode == "duplicate" ? [row, row] : mode == "spent" ? [] : [row]))
        }
        for (id, hex) in sources where path.hasSuffix("/tx/" + id + "/hex") {
            proofReads += 1
            return Data(hex.utf8)
        }
        if path.hasSuffix("/tx/" + input.txid + "/hex") {
            proofReads += 1
            return Data((mode == "tampered" ? "00" : input.previous).utf8)
        }
        throw WalletError.invalid("Unexpected BTC request")
    }
}

struct BitcoinSendTests {
    @Test(arguments: ["btc.legacy", "btc.nested", "btc.segwit", "btc.taproot"])
    func buildSignAndVerifyFee(profile: String) async throws {
        let fixture = try UTXOFixture(profile: profile)
        let api = BitcoinSendAPI(fixture)
        let client = NativeTransferClient(transport: api, chain: fixture.chain, isolation: "offline")
        let vector = fixture.vector, account = WalletAccount(profileID: profile, address: vector.payload.from)
        let profileInfo = try #require(AccountProfile.find(profile))
        let rates = try await client.bitcoinFeeEstimates()
        #expect(rates == [2: "4.502", 6: "1.25", 24: "0.75"])
        for max in [false, true] {
            let plan = try await client.prepare(account: account, recipient: vector.payload.to, amount: max ? "" : "0.01", sendMax: max)
            let review = try #require(plan.bitcoinFee)
            #expect(review.rate == "1.25")
            #expect(review.inputCount == 1 && review.extraFee == 0)
            #expect(plan.amount + plan.feeBudget + review.change == 2_000_000)
            #expect((review.change == 0) == max)
            #expect(plan.feeBudget == (BigUInt(review.vbytes) * 125 + 99) / 100)
            if profile == "btc.segwit" {
                #expect(review.vbytes == (max ? 110 : 141))
                #expect(plan.feeBudget == (max ? 138 : 177))
            }
            try await client.revalidate(plan, account: account)
            let signed = try MultichainCrypto.execute(.init(action: "transferSign", profile: profileInfo, key: vector.material, transfer: plan.payload))
            let archive = try TransactionArchive(activityID: UUID(), walletID: UUID(), plan: plan,
                                                  signed: .init(hash: try #require(signed.hash), family: .bitcoin,
                                                                chainID: fixture.chain.id, encoded: try #require(signed.signed)))
            let actual = try client.inspectUTXOArchive(archive)
            #expect(actual <= BigUInt(review.vbytes))
            #expect(plan.feeBudget * 100 >= actual * 125)
        }
    }

    @Test func customRateDoesNotRequireFeeServiceOrSpendReservedInputs() async throws {
        let fixture = try UTXOFixture(profile: "btc.segwit"), api = BitcoinSendAPI(fixture)
        let account = WalletAccount(profileID: fixture.vector.profile, address: fixture.archive.sender)
        let client = NativeTransferClient(transport: api, chain: fixture.chain, isolation: "offline")
        await api.set("limited")
        let plan = try await client.prepare(account: account, recipient: fixture.vector.payload.to, amount: "0.01999890", bitcoinFee: .custom("1"))
        #expect(plan.feeBudget == 110 && plan.bitcoinFee?.change == 0)
        #expect(await api.feeReads == 0)
        let reserved = NativeTransferClient(transport: api, chain: fixture.chain, isolation: "offline", reservedInputs: Set(plan.spentOutputs))
        await #expect(throws: WalletError.self) { try await reserved.revalidate(plan, account: account) }
        await #expect(throws: WalletError.self) {
            try await reserved.prepare(account: account, recipient: fixture.vector.payload.to, amount: "", bitcoinFee: .custom("1"), sendMax: true)
        }
        #expect(await api.proofReads == 1)
        await #expect(throws: WalletError.http(429)) {
            try await client.prepare(account: account, recipient: fixture.vector.payload.to, amount: "0.01")
        }
        for mode in ["missing", "wrongChain", "duplicate", "pending", "tampered"] {
            await api.set(mode)
            await #expect(throws: WalletError.self) {
                try await client.prepare(account: account, recipient: fixture.vector.payload.to, amount: "0.01")
            }
        }
        await api.set("spent")
        await #expect(throws: WalletError.self) { try await client.revalidate(plan, account: account) }
    }

    @Test func identityLimitsAndPreviewIntegrity() async throws {
        let fixture = try UTXOFixture(profile: "btc.segwit"), api = BitcoinSendAPI(fixture)
        let account = WalletAccount(profileID: fixture.vector.profile, address: fixture.archive.sender)
        let client = NativeTransferClient(transport: api, chain: fixture.chain, isolation: "offline")
        let recipient = fixture.vector.payload.to
        await api.set("genesisLimited")
        await #expect(throws: WalletError.invalid(L("message.invalid_amount"))) {
            try await client.prepare(account: account, recipient: recipient, amount: "21000000.00000001")
        }
        await #expect(throws: WalletError.invalid(L("btc.genesis_limited", 4))) {
            try await client.prepare(account: account, recipient: recipient, amount: "0.01", bitcoinFee: .custom("1"))
        }
        await api.set("")
        let plan = try await client.prepare(account: account, recipient: recipient, amount: "0.01")
        for variant in ["fee", "duplicate", "change"] {
            var payload = plan.payload
            if variant == "fee" { payload.fee = "1" }
            if variant == "duplicate" { payload.inputs.append(payload.inputs[0]) }
            if variant == "change" { payload.change = "0" }
            let changed = NativeTransferPlan(chainID: plan.chainID, profileID: plan.profileID, family: plan.family,
                                             sender: plan.sender, recipient: recipient, amount: plan.amount,
                                             feeBudget: plan.feeBudget, preparedAt: Date(), details: [],
                                             payload: payload, unsigned: plan.unsigned, bitcoinFee: plan.bitcoinFee)
            await #expect(throws: WalletError.invalid(L("message.the_native_transfer_preview_does_not_match_the_signing_data"))) {
                try await client.revalidate(changed, account: account)
            }
        }
    }

    @Test func selectionAccountsForRemainderAndUneconomicInputs() throws {
        let fixture = try UTXOFixture(profile: "btc.segwit")
        let size = try BitcoinSize(profile: #require(AccountProfile.find("btc.segwit")), recipient: fixture.vector.payload.to)
        let rate = try BitcoinFeeRate(custom: "1")
        func choose(_ values: [Int], _ amount: BigUInt?) throws -> BitcoinSelection {
            try BitcoinSelection.select(values.enumerated().map {
                UnspentOutput(txid: "fixture", index: UInt32($0.offset), value: BigUInt($0.element))
            }, amount: amount, rate: rate, size: size)
        }
        let exact = try choose([100_000, 11_000, 10_110], 10_000)
        #expect(exact.fee == 110 && exact.summary.change == 0)
        let dust = try choose([11_140], 10_000)
        #expect(dust.fee == 1140 && dust.summary.extraFee == 1030 && dust.summary.highFee)
        let boundary = try choose([11_141], 10_000)
        #expect(boundary.fee == 141 && boundary.summary.change == 1000)
        let maximum = try choose([10_000, 2000, 67], nil)
        #expect(maximum.summary.inputCount == 2 && maximum.summary.excluded == 1)
        #expect(maximum.amount == 12_000 - 178)
        let capped = try choose(Array(repeating: 5000, count: 21), nil)
        #expect(capped.inputs.count == 20 && capped.summary.excluded == 1)
        #expect(throws: WalletError.self) { try choose([1109], nil) }
        for text in ["", "0", "1.", "-1", "1e3", "1.0001", "1000000.001"] {
            #expect(throws: WalletError.self) { try BitcoinFeeRate(custom: text) }
        }
    }

    @Test func fractionalRatesSurviveReplacementAndChildReview() async throws {
        let fixture = try UTXOFixture(profile: "btc.segwit")
        let client = fixture.client()
        for action in [TransactionAction.speedUp, .cancel, .cpfp] {
            let review = try await client.prepareUTXOManagement(archive: fixture.archive, record: fixture.record,
                                                               action: action, rateText: "200.125")
            #expect(review.rateText == "200.125")
            let size: BigUInt = action == .speedUp ? 141 : 110
            let package = action == .cpfp ? fixture.size : 0
            let paid = action == .cpfp ? BigUInt(fixture.vector.payload.fee)! : 0
            #expect(review.plan.feeBudget + paid == ((package + size) * 200_125 + 999) / 1000)
            try await client.revalidateUTXOManagement(review)
        }
        let ltc = try UTXOFixture(profile: "ltc.segwit")
        await #expect(throws: WalletError.self) {
            try await ltc.client().prepareUTXOManagement(archive: ltc.archive, record: ltc.record, action: .speedUp, rateText: "1.25")
        }
    }

    @Test func sharedParentFetchedOnlyOnce() async throws {
        let fixture = try UTXOFixture(profile: "btc.segwit"), api = BitcoinSendAPI(fixture)
        let client = NativeTransferClient(transport: api, chain: fixture.chain, isolation: "offline")
        let txid = fixture.vector.payload.inputs[0].txid
        let inputs = try await client.provenInputs([.init(txid: txid, index: 1, value: 10), .init(txid: txid, index: 0, value: 20)])
        #expect(inputs.map(\.index) == [1, 0])
        #expect(await api.proofReads == 1)
    }
}

struct BitcoinCoinControlTests {
    @Test(arguments: ["btc.legacy", "btc.nested", "btc.segwit", "btc.taproot"])
    func manualSweepSpendsBothVerifiedOutputs(profile: String) async throws {
        let fixture = try UTXOFixture(profile: profile)
        let api = BitcoinSendAPI(fixture)
        let client = NativeTransferClient(transport: api, chain: fixture.chain, isolation: "offline")
        let account = WalletAccount(profileID: profile, address: fixture.vector.payload.from)
        let network = try #require(account.profile)
        var source = fixture.vector.payload
        source.to = source.from
        source.amount = "600000"
        source.change = "1399000"
        source.fee = "1000"
        let transaction = try MultichainCrypto.execute(.init(action: "transferSign", profile: network,
                                                            key: fixture.vector.material, transfer: source))
        let parent = try #require(transaction.hash)
        let first = UnspentOutput(txid: parent, index: 0, value: 600_000)
        let second = UnspentOutput(txid: parent, index: 1, value: 1_399_000)
        let other = UnspentOutput(txid: String(repeating: "b", count: 64), index: 4, value: 4_000_000)
        await api.setOutputs([first, second, other], sources: [parent: try #require(transaction.signed)])
        let inventory = try await client.bitcoinCoins(account: account)
        #expect(inventory.availableValue == 5_999_000)
        #expect(await api.reads == 1)
        #expect(await api.feeReads == 0)
        #expect(await api.proofReads == 0)
        for max in [false, true] {
            let amount = max ? "" : "0.004"
            let quote = try await inventory.estimate(profile: network, recipient: fixture.vector.payload.to,
                                                     amount: max ? nil : amount, rate: "1.25", selected: [first, second])
            let plan = try await client.prepare(account: account, recipient: fixture.vector.payload.to,
                                                amount: amount, sendMax: max, bitcoinInputs: [first, second])
            let fee = try #require(plan.bitcoinFee)
            #expect(fee.manual && fee.inputTotal == 1_999_000)
            #expect(fee.inputs == [second, first])
            #expect(plan.spentOutputs == [second.id, first.id])
            #expect(plan.feeBudget == quote.fee && plan.amount == quote.amount && fee.change == quote.summary.change)
            #expect(plan.amount + plan.feeBudget + fee.change == 1_999_000)
            #expect((fee.change == 0) == max)
            try await client.revalidate(plan, account: account)
            let signed = try MultichainCrypto.execute(.init(action: "transferSign", profile: network,
                                                          key: fixture.vector.material, transfer: plan.payload))
            let archive = try TransactionArchive(activityID: UUID(), walletID: UUID(), plan: plan,
                                                  signed: .init(hash: try #require(signed.hash), family: .bitcoin,
                                                                chainID: fixture.chain.id, encoded: try #require(signed.signed)))
            #expect(try client.inspectUTXOArchive(archive) <= BigUInt(fee.vbytes))
        }
        #expect(await api.proofReads == 2)
        #expect(await api.reads == 5)
        let only = try await client.prepare(account: account, recipient: fixture.vector.payload.to,
                                            amount: "", sendMax: true, bitcoinInputs: [first])
        #expect(only.spentOutputs == [first.id])
        #expect(only.amount + only.feeBudget == first.value)
        await #expect(throws: WalletError.invalid(L("btc.coins.insufficient"))) {
            try await client.prepare(account: account, recipient: fixture.vector.payload.to,
                                     amount: "0.007", bitcoinInputs: [first])
        }
    }

    @Test func neverSubstituteChangedPendingFrozenOrReservedOutputs() async throws {
        let fixture = try UTXOFixture(profile: "btc.segwit"), api = BitcoinSendAPI(fixture)
        let account = WalletAccount(profileID: fixture.vector.profile, address: fixture.vector.payload.from)
        let recipient = fixture.vector.payload.to
        let client = NativeTransferClient(transport: api, chain: fixture.chain, isolation: "offline")
        await api.set("wrongChain")
        await #expect(throws: WalletError.self) { try await client.bitcoinCoins(account: account) }
        #expect(await api.reads == 0)
        await api.set("")
        let coins = try await client.bitcoinCoins(account: account)
        let good = try #require(coins.available.first)
        let frozen = UnspentOutput(txid: good.txid, index: 2, value: 9_000_000)
        let reserved = UnspentOutput(txid: good.txid, index: 3, value: 8_000_000)
        let pending = UnspentOutput(txid: good.txid, index: 4, value: 7_000_000, confirmed: false)
        let zero = UnspentOutput(txid: good.txid, index: 5, value: 0)
        await api.setOutputs([frozen, pending, good, reserved, zero])
        let restricted = NativeTransferClient(transport: api, chain: fixture.chain, isolation: "offline",
                                              reservedInputs: [reserved.id], frozenInputs: [frozen.id])
        let inventory = try await restricted.bitcoinCoins(account: account)
        #expect(inventory.available == [good])
        #expect(inventory.state(of: frozen) == .frozen)
        #expect(inventory.state(of: reserved) == .reserved)
        #expect(inventory.state(of: pending) == .pending)
        #expect(inventory.state(of: zero) == .zero)
        let auto = try await restricted.prepare(account: account, recipient: recipient, amount: "", sendMax: true)
        #expect(auto.spentOutputs == [good.id])
        let locked = NativeTransferClient(transport: api, chain: fixture.chain, isolation: "offline", frozenInputs: [good.id])
        await #expect(throws: WalletError.invalid(L("btc.coins.frozen_error"))) { try await locked.revalidate(auto, account: account) }
        let changed = UnspentOutput(txid: good.txid, index: good.index, value: good.value + 1)
        let missing = UnspentOutput(txid: good.txid, index: 9, value: 1_000_000)
        for coin in [changed, missing, pending, frozen, reserved, zero] {
            await #expect(throws: WalletError.invalid(L("btc.coins.changed"))) {
                try await restricted.prepare(account: account, recipient: recipient, amount: "0.01", bitcoinInputs: [coin])
            }
        }
        let tooMany = Set((1...21).map { UnspentOutput(txid: good.txid, index: UInt32($0), value: 2000) })
        for invalid in [[], tooMany] {
            await #expect(throws: WalletError.invalid(L("btc.coins.limit"))) {
                try await restricted.prepare(account: account, recipient: recipient, amount: "", sendMax: true, bitcoinInputs: invalid)
            }
        }
        #expect(await api.proofReads == 1)
        await api.setOutputs([good, UnspentOutput(txid: good.txid, index: good.index, value: good.value, confirmed: false)])
        await #expect(throws: WalletError.self) { try await client.bitcoinCoins(account: account) }
        await api.setOutputs([good, UnspentOutput(txid: good.txid, index: 2, value: BitcoinSelection.maxMoney)])
        await #expect(throws: WalletError.self) { try await client.bitcoinCoins(account: account) }
    }

    @Test func chooseBetterPairsAndKeepExactUneconomicInputs() throws {
        let fixture = try UTXOFixture(profile: "btc.segwit")
        let size = try BitcoinSize(profile: #require(AccountProfile.find("btc.segwit")), recipient: fixture.vector.payload.to)
        let rate = try BitcoinFeeRate(custom: "1")
        func choose(_ values: [Int], _ amount: BigUInt?, exact: Bool = false) throws -> BitcoinSelection {
            try BitcoinSelection.select(values.enumerated().map {
                UnspentOutput(txid: "offline", index: UInt32($0.offset), value: BigUInt($0.element))
            }, amount: amount, rate: rate, size: size, exact: exact)
        }
        let pair = try choose([6000, 5200, 4978], 10_000)
        #expect(pair.fee == 178 && pair.summary.extraFee == 0 && pair.summary.change == 0)
        #expect(pair.inputs.map(\.index) == [1, 2])
        let sweep = try choose([10_000, 50], nil, exact: true)
        #expect(sweep.summary.uneconomic == 1 && sweep.summary.excluded == 0)
        #expect(sweep.amount == 10_050 - 178)
        let automatic = try choose([10_000, 50], nil)
        #expect(automatic.amount == 10_000 - 110)
        let large = try choose(Array(repeating: 6000, count: 9998) + [5200, 4978], 10_000)
        #expect(large.fee == 178)
    }

    @Test func automaticSelectionMatchesExhaustiveSinglesAndPairs() throws {
        let fixture = try UTXOFixture(profile: "btc.segwit")
        let size = try BitcoinSize(profile: #require(AccountProfile.find("btc.segwit")), recipient: fixture.vector.payload.to)
        let values = [16_300, 14_211, 13_750, 12_500, 11_989, 10_500, 10_500, 9_710, 7_123, 6_670, 4_680, 3_372, 1_940]
        let rows = values.enumerated().map {
            UnspentOutput(txid: "offline", index: UInt32($0.offset), value: BigUInt($0.element))
        }
        var pairs: [Int] = []
        for i in values.indices {
            for j in values.indices where j > i { pairs.append(values[i] + values[j]) }
        }
        for milli in [750, 1000, 2125, 8900] {
            let rate = try BitcoinFeeRate(custom: Ethereum.formatUnits(BigUInt(milli), decimals: 3))
            for payment in stride(from: 1050, through: 28_500, by: 137) {
                // Independent one- and two-input P2WPKH sizes. Exhaustively
                // price every subset at the first sufficient input count.
                for n in 1...2 {
                    let noChange = (milli * (n == 1 ? 110 : 178) + 999) / 1000
                    let withChange = (milli * (n == 1 ? 141 : 209) + 999) / 1000
                    var minimum = Int.max
                    for sum in n == 1 ? values : pairs {
                        let remainder = sum - payment
                        if remainder < noChange { continue }
                        minimum = min(minimum, remainder >= withChange + 1000 ? withChange : remainder)
                    }
                    guard minimum != Int.max else { continue }
                    let plan = try BitcoinSelection.select(rows, amount: BigUInt(payment), rate: rate, size: size)
                    #expect(plan.inputs.count == n)
                    #expect(plan.fee == BigUInt(minimum))
                    #expect(plan.summary.inputTotal == plan.amount + plan.fee + plan.summary.change)
                    #expect(plan.summary.change == 0 || plan.summary.change >= 1000)
                    break
                }
            }
        }
    }

    @Test func frozenOutpointSurvivesSealedStorageAndPreventsChild() async throws {
        var legacy = try JSONDecoder().decode(LocalStore.State.self, from: Data(#"{"chains":[],"tokens":[],"activities":[]}"#.utf8))
        #expect(legacy.frozenBitcoinOutputs == nil)
        let fixture = try UTXOFixture(profile: "btc.segwit")
        let lockedParent = NativeTransferClient(transport: fixture.client().transport, chain: fixture.chain, isolation: "offline",
                                                frozenInputs: Set(fixture.vector.payload.inputs.map { $0.txid + ":" + String($0.index) }))
        await #expect(throws: WalletError.invalid(L("btc.coins.frozen_error"))) {
            try await lockedParent.prepareUTXOManagement(archive: fixture.archive, record: fixture.record,
                                                        action: .speedUp, rateText: "150")
        }
        let child = try await fixture.client().prepareUTXOManagement(archive: fixture.archive, record: fixture.record,
                                                                      action: .cpfp, rateText: "150")
        legacy.frozenBitcoinOutputs = Set(child.plan.spentOutputs)
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = try LocalStore(url: dir.appendingPathComponent("local.sealed"), testingKey: Data.secureRandom(count: 32))
        try await store.save(legacy)
        let loaded = try await store.load()
        #expect(loaded.frozenBitcoinOutputs == legacy.frozenBitcoinOutputs)
        let locked = NativeTransferClient(transport: fixture.client().transport, chain: fixture.chain,
                                          isolation: "offline", frozenInputs: loaded.frozenBitcoinOutputs ?? [])
        await #expect(throws: WalletError.invalid(L("btc.coins.frozen_error"))) {
            try await locked.revalidateUTXOManagement(child)
        }
    }
}
