import Foundation
import BigInt

/// Quote freshness, Permit2 authorization lifetime and transaction expiry are
/// separate limits. A short authorization must never shorten a fresh swap.
public enum TronSwapTiming {
    static let quoteLifetime: BigUInt = 300
    static let permitLifetime: BigUInt = 1800
    static let minimumRemaining: BigUInt = 120
    static let expiryMargin: BigUInt = 15
    static func seconds(_ date: Date) -> BigUInt { BigUInt(max(0, Int(date.timeIntervalSince1970))) }
    static func hasTime(deadline: BigUInt, at date: Date = Date()) -> Bool { deadline >= seconds(date) + minimumRemaining }
    static func validate(_ quote: TronDexQuote, at date: Date = Date()) throws {
        guard (0...90).contains(date.timeIntervalSince(quote.quotedAt)), hasTime(deadline: quote.deadline, at: date) else { throw WalletError.invalid(L("tron.swap_deadline_too_close")) }
    }
    static func expiration(blockTimestamp: BigUInt, deadline: BigUInt) throws -> BigUInt {
        guard deadline > expiryMargin else { throw WalletError.invalid(L("tron.swap_deadline_too_close")) }
        return min(blockTimestamp + 180_000, (deadline - expiryMargin) * 1000)
    }
}
public extension NativeTransferPlan {
    /// Run again after network requests, password derivation and local archive
    /// writes. No network call or signing is performed by this check.
    func validateTronSwapTiming(at date: Date = Date()) throws {
        guard let quote = swap else { return }
        try TronSwapTiming.validate(quote, at: date)
        guard family == .tron, chainID == quote.chainID, sender == quote.sender,
              contract == quote.invocation, payload.contractData == quote.invocation.data.hexString,
              let expiry = BigUInt(payload.expiration), let timestamp = BigUInt(payload.timestamp),
              expiry <= (quote.deadline - TronSwapTiming.expiryMargin) * 1000,
              expiry <= timestamp + 180_000, expiry > TronSwapTiming.seconds(date) * 1000 + 30_000 else {
            throw WalletError.invalid(L("tron.swap_expiration_mismatch"))
        }
    }
}
