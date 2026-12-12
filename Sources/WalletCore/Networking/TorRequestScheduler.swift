import Foundation

struct TorReply: Sendable {
    let status: Int
    let retryAfter: Int64
    let data: Data
    init(_ status: Int, retryAfter: Int64 = 0, data: Data = Data()) {
        self.status = status
        self.retryAfter = retryAfter
        self.data = data
    }
}

/// One instance per open gate. Keep only per-host pacing data, never URLs,
/// credentials, request contents, wallet identities or shared response caches.
actor TorRequestScheduler {
    private struct Host {
        var active = 0
        var next = ContinuousClock.now
        var until: ContinuousClock.Instant?
        var status = 0
        var failures = 0
        var slowUntil: ContinuousClock.Instant?
        var revision = 0
    }
    private var hosts: [String: Host] = [:]

    func cooldown(for hostsToCheck: [String]) -> Int {
        let now = ContinuousClock.now
        guard let end = hostsToCheck.compactMap({ hosts[$0]?.until }).max(), end > now else { return 0 }
        return Int(now.duration(to: end).components.seconds) + 1
    }

    func execute(_ request: PrivateRequest, validate: @Sendable () throws -> Void,
                 send: @Sendable () async throws -> TorReply) async throws -> Data {
        guard let host = request.url.host?.lowercased() else { throw WalletError.networkBlocked }
        let start = ContinuousClock.now
        let read = request.policy != .single
        for attempt in 0...1 {
            let revision = try await acquire(host, read: read, start: .now, validate: validate)
            let reply: TorReply
            do {
                try Task.checkCancellation()
                try validate()
                reply = try await send()
            } catch {
                hosts[host]?.active -= 1
                try Task.checkCancellation()
                try validate()
                // Short timeout, empty response or dropped receive. Never retry certificate,
                // SOCKS, policy, validation, or submission failures.
                if case WalletError.transport(let code) = error, [28, 52, 56].contains(code),
                   request.policy == .read, attempt == 0, start.duration(to: .now) < .seconds(60) {
                    try await Task.sleep(for: .seconds(1))
                    continue
                }
                throw error
            }
            hosts[host]?.active -= 1
            try Task.checkCancellation()
            try validate()
            let throttle = request.throttle(reply)
            let status = throttle == .none ? reply.status : 429
            if (200...299).contains(status) {
                // A concurrent success that predates a throttle must not clear it.
                if hosts[host]?.revision == revision {
                    hosts[host]?.failures = 0
                    hosts[host]?.until = nil
                }
                return reply.data
            }
            let transient = [408, 429, 502, 503, 504].contains(status)
            guard transient else { throw WalletError.http(status) }
            var state = hosts[host]!
            state.status = status
            state.revision += 1
            state.failures = min(6, state.failures + 1)
            let seconds = max(Int64(1 << state.failures), min(86_400, reply.retryAfter))
            let now = ContinuousClock.now
            state.until = max(state.until ?? now, now + .seconds(seconds))
            if status == 429 { state.slowUntil = state.until?.advanced(by: .seconds(30)) }
            hosts[host] = state
            // Preserve good rows. The portfolio adapter marks only affected
            // tokens as failed and stops further batches for this provider.
            if throttle == .partial { return reply.data }
            guard request.policy == .read, attempt == 0, seconds < 15, start.duration(to: now) + .seconds(seconds) < .seconds(60)
            else {
                if status == 429 { throw WalletError.rateLimited(cooldown(for: [host])) }
                throw WalletError.http(status)
            }
        }
        throw WalletError.networkBlocked
    }

    private func acquire(_ host: String, read: Bool, start: ContinuousClock.Instant,
                         validate: @Sendable () throws -> Void) async throws -> Int {
        while true {
            try Task.checkCancellation()
            try validate()
            var state = hosts[host] ?? Host()
            let now = ContinuousClock.now
            let recovering = state.slowUntil.map { $0 > now } ?? false
            if let until = state.until, until > now {
                // Never queue signed bytes for later transmission.
                if !read || start.duration(to: until) >= .seconds(15) {
                    if state.status != 429 { throw WalletError.http(state.status) }
                    throw WalletError.rateLimited(cooldown(for: [host]))
                }
            } else if !read || (state.active < (state.failures == 0 && !recovering ? 2 : 1) && now >= state.next) {
                state.active += 1
                state.next = now + .milliseconds(recovering ? 1000 : 350)
                hosts[host] = state
                return state.revision
            }
            guard start.duration(to: now) < .seconds(15) else { throw WalletError.invalid(L("network.busy")) }
            // Also observe gate close/reopen while no curl transfer is active.
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}
