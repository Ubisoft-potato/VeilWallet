import Foundation
import BigInt

public struct PortfolioClient: Sendable {
    let transport: any PrivateRequesting
    let isolation: String
    public init(transport: any PrivateRequesting, isolation: String) { self.transport = transport; self.isolation = isolation }
    public func balance(_ query: AssetQuery) async throws -> BigUInt {
        var result: Reading?
        try await scan([query]) { _, reading in result = reading }
        guard let result else { throw WalletError.invalid(L("message.rpc_response_does_not_match")) }
        return try result.get()
    }
}
