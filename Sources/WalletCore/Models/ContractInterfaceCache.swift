import Foundation

public enum ContractInterfaceSource: Sendable, Equatable { case sourcify, blockscout, tronNode
    public var labelKey: String {
        switch self { case .sourcify: return "contract.source_sourcify"; case .blockscout: return "contract.source_blockscout"; case .tronNode: return "contract.source_node" }
    }
}
public struct ContractInterfaceLookup: Sendable {
    public let interface: ContractInterface
    public let source: ContractInterfaceSource
    public let cached: Bool
    init(interface: ContractInterface, source: ContractInterfaceSource, cached: Bool = false) { self.interface = interface; self.source = source; self.cached = cached }
}

/// Session-only metadata, never written to disk. Locking changes the generation
/// so an in-flight request cannot repopulate the cache after it is cleared.
public final class ContractInterfaceCache: @unchecked Sendable {
    private struct Entry {
        let chain: Chain, address: String, codeHash: Data, lookup: ContractInterfaceLookup
        let inserted: ContinuousClock.Instant
    }
    private let lock = NSLock()
    private var entries: [Entry] = []
    private var generation = UUID()
    public init() {}
    public func clear() { lock.withLock { entries = []; generation = UUID() } }
    func token() -> UUID { lock.withLock { generation } }
    func lookup(chain: Chain, address: String, codeHash: Data) -> ContractInterfaceLookup? {
        lock.withLock {
            entries.removeAll { $0.inserted.duration(to: .now) >= .seconds(3600) }
            guard let entry = entries.first(where: { $0.chain == chain && $0.address == address && $0.codeHash == codeHash }) else { return nil }
            return ContractInterfaceLookup(interface: entry.lookup.interface, source: entry.lookup.source, cached: true)
        }
    }
    func insert(_ lookup: ContractInterfaceLookup, chain: Chain, address: String, codeHash: Data, token: UUID) {
        lock.withLock {
            guard token == generation else { return }
            entries.removeAll { $0.chain == chain && $0.address == address }
            if entries.count >= 16 { entries.removeFirst() }
            entries.append(Entry(chain: chain, address: address, codeHash: codeHash, lookup: lookup, inserted: .now))
        }
    }
}
