import Foundation
import BigInt

/// Approval authority is independent of market prices, routes and quote
/// deadlines. Keeping this intent through confirmations cannot age a quote.
public struct TronDexAuthorization: Sendable, Equatable {
    public let chainID: UInt64
    public let sender: String
    public let input: Token?
    public let amountIn: BigUInt
    public let mode: TronDexMode
    public init(chain: Chain, sender: String, input: Token?, amount: String, mode: TronDexMode) throws {
        _ = try TronNetwork.genesis(for: chain)
        guard TronAddress.validate(sender), input == nil || input?.chainID == chain.id,
              mode == .v2 || chain.id == TronAddress.chainID else { throw WalletError.invalid(L("message.invalid_tron_swap_network_assets_or_slippage")) }
        let units = try Ethereum.parseUnits(amount, decimals: input?.decimals ?? 6)
        guard units > 0, units.bitWidth <= 128 else { throw WalletError.invalid(L("message.tron_swap_amount_out_of_range")) }
        chainID = chain.id; self.sender = sender; self.input = input; amountIn = units; self.mode = mode
    }
    init(quote: TronDexQuote) { chainID = quote.chainID; sender = quote.sender; input = quote.input; amountIn = quote.amountIn; mode = quote.mode }
    public func matchesApproval(_ call: TronInvocation) -> Bool {
        guard let input, call.callValue == 0 else { return false }
        let spender = mode == .v2 ? (try? TronNetwork.v2Deployment(chainID).router) : TronDexClient.permit2
        if call.contract == input.contract, call.signature == "approve(address,uint256)", call.arguments.count == 2 {
            return call.arguments[0].lowercased() == spender.flatMap { try? TronAddress.evm($0) }?.lowercased()
        }
        if mode == .smart, call.contract == TronDexClient.permit2, call.signature == "approve(address,address,uint160,uint48)", call.arguments.count == 4 {
            return call.arguments[0].lowercased() == (try? TronAddress.evm(input.contract))?.lowercased() &&
                   call.arguments[1].lowercased() == (try? TronAddress.evm(TronDexClient.universalRouter))?.lowercased()
        }
        return false
    }
}
public extension TronDexQuote {
    var authorization: TronDexAuthorization { TronDexAuthorization(quote: self) }
}
