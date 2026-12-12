import Foundation
import Testing
@testable import WalletCore

actor CountingReads: PrivateRequesting {
    let base: any PrivateRequesting
    var calls: [String: Int] = [:]
    init(_ base: any PrivateRequesting) { self.base = base }
    func execute(_ request: PrivateRequest) async throws -> Data {
        #expect(request.policy == .read)
        let method = try request.body.flatMap { try JSONDecoder().decode(JSONValue.self, from: $0)["method"]?.string }
        calls[method ?? request.url.path, default: 0] += 1
        return try await base.execute(request)
    }
}

private actor Replies {
    private var replies: [TorReply]
    private(set) var count = 0
    init(_ replies: [TorReply]) { self.replies = replies }
    func next() throws -> TorReply {
        count += 1
        guard !replies.isEmpty else { throw WalletError.invalid("Unexpected attempt") }
        return replies.removeFirst()
    }
}

private struct RejectSubmission: PrivateRequesting {
    func execute(_ request: PrivateRequest) async throws -> Data {
        #expect(request.policy == .single)
        throw WalletError.http(429)
    }
}

struct TorSchedulingTests {
    @Test func broadcastPoliciesAreSingleShot() async throws {
        let rpc = RPCClient(transport: RejectSubmission(), chain: Chain.defaults[0], isolation: "fixture")
        await #expect(throws: WalletError.http(429)) { _ = try await rpc.call("eth_sendRawTransaction", params: []) }
        for family: NetworkFamily in [.tron, .aptos, .cosmos, .bitcoin, .litecoin, .solana] {
            let chain = try #require(NetworkCatalog.nativeChains.first { $0.family == family && $0.configured })
            let client = NativeTransferClient(transport: RejectSubmission(), chain: chain, isolation: "fixture")
            let sample = NativeSignedTransfer(hash: "", family: family, chainID: chain.id, encoded: "01")
            await #expect(throws: WalletError.http(429)) { _ = try await client.broadcast(sample) }
        }
    }

    @Test func persistentThrottleStopsAfterOneRetry() async throws {
        let scheduler = TorRequestScheduler()
        let request = try PrivateRequest(url: url, isolation: "one")
        let replies = Replies([TorReply(429), TorReply(429), TorReply(200)])
        await #expect(throws: WalletError.rateLimited(4)) {
            _ = try await scheduler.execute(request, validate: {}) { try await replies.next() }
        }
        #expect(await replies.count == 2)
        let post = try PrivateRequest(url: url, body: Data([1]), isolation: "other")
        await #expect(throws: WalletError.self) {
            _ = try await scheduler.execute(post, validate: {}) { try await replies.next() }
        }
        #expect(await replies.count == 2)
    }

    private let url = URL(string: "https://node.invalid/")!

    @Test func throttledReadRetriesOnceAndClearsCooldown() async throws {
        let scheduler = TorRequestScheduler()
        let request = try PrivateRequest(url: url, isolation: "one")
        let replies = Replies([TorReply(429), TorReply(200, data: Data([1]))])
        let start = ContinuousClock.now
        let value = try await scheduler.execute(request, validate: {}) { try await replies.next() }
        #expect(value == Data([1]))
        #expect(await replies.count == 2)
        #expect(start.duration(to: .now) >= .seconds(2))
        let recovered = ContinuousClock.now
        _ = try await scheduler.execute(request, validate: {}) { TorReply(200) }
        #expect(recovered.duration(to: .now) >= .milliseconds(900))
        let post = try PrivateRequest(url: url, body: Data([1]), isolation: "other")
        _ = try await scheduler.execute(post, validate: {}) { TorReply(200) }
    }

    @Test func retryAfterIsSharedAcrossPathsWithoutBlockingOtherHosts() async throws {
        let scheduler = TorRequestScheduler()
        let a = try PrivateRequest(url: url, isolation: "one")
        let b = try PrivateRequest(url: URL(string: "https://NODE.invalid/other")!, isolation: "two")
        let replies = Replies([TorReply(429, retryAfter: 600)])
        for request in [a, b] {
            do {
                _ = try await scheduler.execute(request, validate: {}) { try await replies.next() }
                Issue.record("Throttled read succeeded")
            } catch WalletError.rateLimited(let seconds) { #expect(seconds >= 590) }
        }
        #expect(await replies.count == 1)
        let c = try PrivateRequest(url: URL(string: "https://other.invalid/")!, isolation: "one")
        _ = try await scheduler.execute(c, validate: {}) { TorReply(200) }
    }

    @Test(arguments: [429, 503, 403])
    func unknownPostNeverReplays(status: Int) async throws {
        let scheduler = TorRequestScheduler()
        let request = try PrivateRequest(url: url, body: Data([1]), isolation: "one")
        let replies = Replies([TorReply(status), TorReply(200)])
        await #expect(throws: WalletError.self) {
            _ = try await scheduler.execute(request, validate: {}) { try await replies.next() }
        }
        #expect(await replies.count == 1)
    }

    @Test func cancellationInterruptsRetry() async throws {
        let scheduler = TorRequestScheduler()
        let request = try PrivateRequest(url: url, isolation: "one")
        let replies = Replies([TorReply(429, retryAfter: 5)])
        let task = Task { try await scheduler.execute(request, validate: {}) { try await replies.next() } }
        for _ in 0..<100 {
            if await scheduler.cooldown(for: ["node.invalid"]) > 0 { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await scheduler.cooldown(for: ["node.invalid"]) > 0)
        task.cancel()
        await #expect(throws: CancellationError.self) { _ = try await task.value }
        #expect(await replies.count == 1)
    }

    @Test(arguments: [28, 52, 56]) func transientReceiveFailureRetriesOnlyForReads(code: Int) async throws {
        let scheduler = TorRequestScheduler()
        let read = try PrivateRequest(url: url, isolation: "one")
        let replies = Replies([TorReply(0), TorReply(200)])
        _ = try await scheduler.execute(read, validate: {}) {
            let reply = try await replies.next()
            if reply.status == 0 { throw WalletError.transport(code) }
            return reply
        }
        #expect(await replies.count == 2)
        let post = try PrivateRequest(url: url, body: Data([1]), isolation: "one")
        let writes = Replies([TorReply(0), TorReply(200)])
        await #expect(throws: WalletError.transport(code)) {
            _ = try await scheduler.execute(post, validate: {}) {
                _ = try await writes.next()
                throw WalletError.transport(code)
            }
        }
        #expect(await writes.count == 1)
    }

    @Test func closedGateRejectsQueuedRetry() async throws {
        let scheduler = TorRequestScheduler()
        let gate = NetworkGate()
        gate.open(port: 1)
        let request = try PrivateRequest(url: url, isolation: "one")
        let replies = Replies([TorReply(503), TorReply(200)])
        let task = Task {
            try await scheduler.execute(request, validate: {
                guard gate.isReady else { throw WalletError.networkBlocked }
            }) { try await replies.next() }
        }
        while await replies.count == 0 { await Task.yield() }
        gate.close()
        await #expect(throws: WalletError.networkBlocked) { _ = try await task.value }
        #expect(await replies.count == 1)
    }

    @Test func readConnectionsAreExclusiveAndBoundToClientHostAndExactIsolation() throws {
        var pool = TorReadPool()
        let transport = UUID(), now = ContinuousClock.now
        let read = try PrivateRequest(url: url, isolation: "one")
        let key = try #require(TorReadPool.Key(read, transport: transport))
        let handle = try #require(TorReadPool.Handle())
        pool.put(handle, key: key, reused: false, now: now)
        let anotherClient = try #require(TorReadPool.Key(read, transport: UUID()))
        #expect(pool.take(anotherClient, now: now) == nil)
        let otherHost = try PrivateRequest(url: URL(string: "https://other.invalid/")!, isolation: "one")
        let otherWallet = try PrivateRequest(url: url, isolation: "two")
        for request in [otherHost, otherWallet] {
            let otherKey = try #require(TorReadPool.Key(request, transport: transport))
            #expect(pool.take(otherKey, now: now) == nil)
        }
        let post = try PrivateRequest(url: url, body: Data([1]), isolation: "one")
        #expect(TorReadPool.Key(post, transport: transport) == nil)
        #expect(pool.take(key, now: now) === handle)
        #expect(pool.take(key, now: now) == nil)
        pool.put(handle, key: key, reused: true, now: now)
        #expect(pool.take(key, now: now + .seconds(12)) == nil)
        pool.put(handle, key: key, reused: false, now: now)
        pool.discard(transport)
        #expect(pool.take(key, now: now) == nil)
    }

    @Test func rpcThrottleRequiresBoundIDAndExplicitLimit() throws {
        let request = try PrivateRequest(url: url, body: Data(#"{"id":"a","method":"eth_call"}"#.utf8), isolation: "one", policy: .read)
        func reply(_ id: String, _ message: String) -> TorReply {
            TorReply(200, data: Data(#"{"jsonrpc":"2.0","id":"\#(id)","error":{"code":-32005,"message":"\#(message)"}}"#.utf8))
        }
        #expect(request.throttle(reply("a", "Rate limit exceeded")) == .all)
        #expect(request.throttle(reply("b", "Rate limit exceeded")) == .none)
        #expect(request.throttle(reply("a", "Block range limit exceeded")) == .none)
    }

    @Test func mixedBatchCooldownPreservesSuccessWithoutReplaying() async throws {
        let request = try PrivateRequest(url: url, body: Data(#"[{"id":"a"},{"id":"b"}]"#.utf8), isolation: "one", policy: .read)
        let a = #"{"jsonrpc":"2.0","id":"a","error":{"code":429}}"#
        let b = #"{"jsonrpc":"2.0","id":"b","error":{"code":-32005,"message":"rate limit"}}"#
        let ok = #"{"jsonrpc":"2.0","id":"b","result":"0x1"}"#
        func batch(_ rows: [String]) -> TorReply {
            TorReply(200, retryAfter: 300, data: Data(("[" + rows.joined(separator: ",") + "]").utf8))
        }
        #expect(request.throttle(batch([a, a])) == .none)
        #expect(request.throttle(batch([b, a])) == .all)
        let mixed = batch([ok, a])
        #expect(request.throttle(mixed) == .partial)
        let scheduler = TorRequestScheduler(), replies = Replies([mixed])
        let data = try await scheduler.execute(request, validate: {}) { try await replies.next() }
        #expect(data == mixed.data)
        #expect(await replies.count == 1)
        #expect(await scheduler.cooldown(for: ["node.invalid"]) > 290)
    }
}
