import Foundation

extension PortfolioClient {
    private struct Work: Sendable {
        let queries: [AssetQuery]
        let prepared: NativeBalanceClient?
        var host: String { URL(string: queries[0].chain.balanceNetwork.rpcURL)?.host?.lowercased() ?? "" }
    }
    private struct Completion: Sendable {
        let host: String
        var children: [Work] = []
        var blocked: WalletError?
    }

    /// Run unrelated providers in parallel. Give the selected chain, then major
    /// native networks a first slot even in an all-network EVM-heavy portfolio.
    public func refresh(_ queries: [AssetQuery],
                        started: @Sendable @escaping ([String]) async throws -> Void = { _ in },
                        receive: @Sendable @escaping (AssetQuery, Reading) async throws -> Void) async throws {
        guard let first = queries.first else { return }
        guard queries.allSatisfy({ $0.walletID == first.walletID && $0.automatic }),
              Set(queries.map(\.id)).count == queries.count else { throw WalletError.invalid(L("message.invalid_address")) }
        let shared = NativeBalanceClient.identityFamilies
        var queues = [[AssetQuery]]()
        var offsets = [Chain: Int]()
        for batch in PortfolioPlanner.batches(queries) {
            let chain = batch[0].chain
            if shared.contains(chain.family), let index = offsets[chain] {
                queues[index].append(contentsOf: batch)
            } else {
                offsets[chain] = queues.count
                queues.append(batch)
            }
        }
        func rank(_ chain: Chain) -> Int {
            if chain.id == first.chain.id { return 0 }
            if shared.contains(chain.family) || [1, 56].contains(chain.id) { return 1 }
            return 2
        }
        var pending = queues.sorted { rank($0[0].chain) < rank($1[0].chain) }.map { Work(queries: $0, prepared: nil) }
        var running: [String: Int] = [:], blocked: [String: WalletError] = [:]
        try await withThrowingTaskGroup(of: Completion.self) { group in
            var count = 0
            while !pending.isEmpty || count > 0 {
                try Task.checkCancellation()
                while count < 8 {
                    // Prefer a free provider, but allow two independent reads to
                    // the same host when capacity would otherwise be idle.
                    let next = pending.firstIndex { running[$0.host, default: 0] == 0 }
                        ?? pending.firstIndex { running[$0.host, default: 0] < 2 }
                    guard let next else { break }
                    let work = pending.remove(at: next), host = work.host
                    if work.prepared == nil { try await started(work.queries.map(\.id)) }
                    if let cause = blocked[host] {
                        for query in work.queries { try await receive(query, .failure(cause)) }
                        continue
                    }
                    running[host, default: 0] += 1
                    count += 1
                    group.addTask {
                        let first = work.queries[0], chain = first.chain
                        var remaining = Set(work.queries.map(\.id))
                        do {
                            try Task.checkCancellation()
                            if work.prepared == nil, shared.contains(chain.family), work.queries.count > 1 {
                                let key = isolation + ":" + first.walletID.uuidString + ":" + String(chain.id)
                                let client = NativeBalanceClient(transport: transport, chain: chain.balanceNetwork, isolation: key)
                                let verified = try await client.preparedForScan()
                                return Completion(host: host, children: work.queries.map { Work(queries: [$0], prepared: verified) })
                            }
                            try await scan(work.queries, prepared: work.prepared) { query, reading in
                                try Task.checkCancellation()
                                try await receive(query, reading)
                                remaining.remove(query.id)
                            }
                            return Completion(host: host)
                        } catch is CancellationError { throw CancellationError() }
                        catch {
                            try Task.checkCancellation()
                            let cause = (error as? WalletError) ?? .invalid(L("message.rpc_response_does_not_match"))
                            if cause == .networkBlocked { throw cause }
                            for query in work.queries where remaining.contains(query.id) {
                                try await receive(query, .failure(cause))
                            }
                            switch cause {
                            case .http(429), .rpcRejected(429), .rateLimited: return Completion(host: host, blocked: cause)
                            default: return Completion(host: host)
                            }
                        }
                    }
                }
                if let completed = try await group.next() {
                    count -= 1
                    running[completed.host, default: 0] -= 1
                    if let cause = completed.blocked { blocked[completed.host] = cause }
                    pending.insert(contentsOf: completed.children, at: 0)
                }
            }
        }
    }
}
