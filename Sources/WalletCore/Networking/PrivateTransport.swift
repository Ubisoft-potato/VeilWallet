import Foundation
import CPrivacyTransport

public struct PrivateRequest: Sendable {
    public enum MediaType: Int32, Sendable { case json = 0, text = 1, aptosBCS = 2 }
    enum Policy { case single, read, managedRead }
    let policy: Policy
    public let url: URL
    public let body: Data?
    public let isolation: String
    public let mediaType: MediaType
    public init(url: URL, body: Data? = nil, isolation: String, mediaType: MediaType = .json) throws {
        try self.init(url: url, body: body, isolation: isolation, mediaType: mediaType, policy: body == nil ? .read : .single)
    }
    init(url: URL, body: Data? = nil, isolation: String, mediaType: MediaType = .json, policy: Policy) throws {
        try Self.validate(url)
        self.policy = policy
        self.url = url; self.body = body; self.isolation = isolation; self.mediaType = mediaType
    }
    // Some JSON-RPC providers return a throttling error with HTTP 200.
    // Ignore unbound errors, ordinary execution failures and log-range limits.
    enum Throttle { case none, partial, all }
    static func throttledRow(_ row: JSONValue) -> Bool {
        guard row["jsonrpc"] == .string("2.0"), row["result"] == nil,
              let error = row["error"], case .number(let code) = error["code"] else { return false }
        let message = error["message"]?.string?.lowercased() ?? ""
        return code == 429 || ([-32005, -32016, -32000].contains(code) &&
            (message.contains("rate limit") || message.contains("too many requests")))
    }
    func throttle(_ reply: TorReply) -> Throttle {
        guard policy == .read, reply.status == 200, reply.data.count <= 256 * 1024,
              let body, mediaType == .json, reply.data.range(of: Data(#""error""#.utf8)) != nil,
              let value = try? JSONDecoder().decode(JSONValue.self, from: reply.data),
              let sent = try? JSONDecoder().decode(JSONValue.self, from: body) else { return .none }
        if case .array(let calls) = sent, case .array(let rows) = value {
            let ids = Set(calls.compactMap { $0["id"]?.string })
            guard ids.count == calls.count, !rows.isEmpty, rows.count <= calls.count else { return .none }
            var seen = Set<String>(), limited = 0
            for row in rows {
                guard row["jsonrpc"] == .string("2.0"), let id = row["id"]?.string,
                      ids.contains(id), seen.insert(id).inserted else { return .none }
                if Self.throttledRow(row) { limited += 1 }
            }
            guard limited > 0 else { return .none }
            return limited == calls.count ? .all : .partial
        }
        guard let id = value["id"]?.string, sent["id"] == .string(id), Self.throttledRow(value) else { return .none }
        return .all
    }
    public static func validate(_ url: URL) throws {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme == "https", parts.user == nil, parts.password == nil,
              parts.fragment == nil, parts.port == nil || parts.port == 443,
              let host = parts.host?.lowercased(), host.contains("."), host.count <= 253,
              !host.hasSuffix(".local"), !host.hasSuffix(".localhost"), !host.hasSuffix(".internal"),
              host != "localhost", host.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }),
              host.split(separator: ".").contains(where: { $0.contains(where: { $0.isLetter }) }) else {
            throw WalletError.invalid(L("message.endpoints_require_an_https_domain_and_port_443_local_hosts"))
        }
    }
}
public protocol PrivateRequesting: Sendable { func execute(_ request: PrivateRequest) async throws -> Data }
private final class Cancellation: @unchecked Sendable {
    let pointer: OpaquePointer
    init() throws {
        guard let value = veil_cancel_create() else { throw WalletError.invalid(L("message.could_not_allocate_a_network_task")) }; pointer = value
    }
    func cancel() { veil_cancel_set(pointer) }
    deinit { veil_cancel_destroy(pointer) }
}
// Access under NetworkGate.lock. Removing a handle before use gives one
// blocking curl transfer exclusive ownership, including during cancellation.
struct TorReadPool {
    struct Key: Equatable {
        let transport: UUID
        let host: String
        let isolation: [UInt8]
        init?(_ request: PrivateRequest, transport: UUID) {
            guard request.policy == .read, request.mediaType == .json,
                  let host = request.url.host?.lowercased(), !request.isolation.isEmpty,
                  request.isolation.utf8.count <= 255, !request.isolation.utf8.contains(0) else { return nil }
            self.transport = transport
            self.host = host
            isolation = Array(request.isolation.utf8)
        }
    }
    final class Handle {
        let pointer: OpaquePointer
        init?() {
            guard let pointer = veil_read_create() else { return nil }
            self.pointer = pointer
        }
        deinit { veil_read_destroy(pointer) }
    }

    private var idle: [(key: Key, handle: Handle, expires: ContinuousClock.Instant)] = []
    private(set) var completed = 0
    private(set) var reused = 0

    mutating func take(_ key: Key, now: ContinuousClock.Instant = .now) -> Handle? {
        idle.removeAll { $0.expires <= now }
        guard let index = idle.lastIndex(where: { $0.key == key }) else { return nil }
        return idle.remove(at: index).handle
    }
    mutating func put(_ handle: Handle, key: Key, reused: Bool, now: ContinuousClock.Instant = .now) {
        completed += 1
        if reused { self.reused += 1 }
        idle.removeAll { $0.expires <= now }
        if idle.count >= 16 { idle.removeFirst() }
        idle.append((key, handle, now + .seconds(12)))
    }
    mutating func discard(_ transport: UUID) { idle.removeAll { $0.key.transport == transport } }
}

public final class NetworkGate: @unchecked Sendable {
    private var reads = TorReadPool()
    public var readConnectionCounts: (completed: Int, reused: Int) {
        lock.withLock { (reads.completed, reads.reused) }
    }
    fileprivate func checkout(_ key: TorReadPool.Key, generation expected: UUID) throws -> TorReadPool.Handle? {
        try lock.withLock {
            guard generation == expected, port != nil else { throw WalletError.networkBlocked }
            return reads.take(key) ?? TorReadPool.Handle()
        }
    }
    fileprivate func recycle(_ handle: TorReadPool.Handle, for key: TorReadPool.Key, generation expected: UUID, reused: Bool) {
        lock.withLock {
            guard generation == expected, port != nil else { return }
            reads.put(handle, key: key, reused: reused)
        }
    }
    fileprivate func discard(_ transport: UUID) { lock.withLock { reads.discard(transport) } }
    private let lock = NSLock()
    private var port: UInt16?
    private var generation = UUID()
    private var scheduler = TorRequestScheduler()
    private var requests: [UUID: Cancellation] = [:]
    public init() {}
    public var isReady: Bool { lock.withLock { port != nil } }
    public func cooldown(for endpoints: [String]) async -> Int {
        let current = lock.withLock { scheduler }
        let hosts = endpoints.compactMap { URL(string: $0)?.host?.lowercased() }
        return await current.cooldown(for: hosts)
    }
    public func moneroProxyPort() throws -> UInt16 { try lock.withLock { guard let port else { throw WalletError.networkBlocked }; return port } }
    public func open(port: UInt16) {
        lock.withLock {
            requests.values.forEach { $0.cancel() }
            self.port = port; generation = UUID(); scheduler = TorRequestScheduler(); reads = TorReadPool()
        }
    }
    public func close() {
        lock.withLock {
            port = nil; generation = UUID(); scheduler = TorRequestScheduler(); reads = TorReadPool()
            requests.values.forEach { $0.cancel() }
        }
    }
    fileprivate func acquire(_ token: Cancellation, id: UUID) throws -> (UInt16, UUID, TorRequestScheduler) {
        try lock.withLock {
            guard let port else { throw WalletError.networkBlocked }
            requests[id] = token; return (port, generation, scheduler)
        }
    }
    fileprivate func validate(generation expected: UUID) throws {
        try lock.withLock {
            guard generation == expected, port != nil else { throw WalletError.networkBlocked }
        }
    }
    fileprivate func release(_ id: UUID) { _ = lock.withLock { requests.removeValue(forKey: id) } }
}
public final class TorTransport: PrivateRequesting {
    private let scope = UUID()
    deinit { gate.discard(scope) }
    private let gate: NetworkGate
    public init(gate: NetworkGate) { self.gate = gate }
    public func execute(_ request: PrivateRequest) async throws -> Data {
        try Task.checkCancellation()
        guard let ca = Bundle.module.url(forResource: "cacert", withExtension: "pem") else { throw WalletError.invalid(L("message.bundled_ca_certificates_are_missing_networking_is_blocked")) }
        let cancellation = try Cancellation(); let id = UUID()
        let (port, generation, scheduler) = try gate.acquire(cancellation, id: id)
        defer { gate.release(id) }
        return try await withTaskCancellationHandler {
            try await scheduler.execute(request, validate: { try gate.validate(generation: generation) }) {
                try await perform(request, port: port, ca: ca, generation: generation, cancellation: cancellation)
            }
        } onCancel: { cancellation.cancel() }
    }
    private func perform(_ request: PrivateRequest, port: UInt16, ca: URL, generation: UUID, cancellation: Cancellation) async throws -> TorReply {
        // curl_easy_perform blocks. Keep it off Swift's cooperative executor so
        // concurrent fee quotes cannot starve their own cancellation/timer tasks.
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { [self] in
                do {
                    let key = TorReadPool.Key(request, transport: scope)
                    let handle = try key.flatMap { try gate.checkout($0, generation: generation) }
                    let response = request.url.absoluteString.withCString { url in request.isolation.withCString { identity in ca.path.withCString { caPath in
                        func transfer(_ bytes: UnsafePointer<UInt8>?, _ length: Int) -> veil_response {
                            if let handle {
                                return veil_read_json(handle.pointer, url, bytes, length, port, identity, caPath, cancellation.pointer)
                            }
                            return veil_request_typed(url, bytes, length, port, identity, caPath, cancellation.pointer, request.mediaType.rawValue)
                        }
                        if let body = request.body {
                            return body.withUnsafeBytes { transfer($0.bindMemory(to: UInt8.self).baseAddress, body.count) }
                        }
                        return transfer(nil, 0)
                    } } }
                    defer { veil_response_free(response) }
                    guard response.code == 0 else { throw WalletError.transport(Int(response.code)) }
                    let data = (200...299).contains(response.status) ? response.bytes.map { Data(bytes: $0, count: response.length) } : nil
                    if let key, let handle, (200...299).contains(response.status) {
                        gate.recycle(handle, for: key, generation: generation, reused: response.reused_connection != 0)
                    }
                    continuation.resume(returning: TorReply(Int(response.status), retryAfter: response.retry_after, data: data ?? Data()))
                } catch { continuation.resume(throwing: error) }
            }
        }
    }
}
