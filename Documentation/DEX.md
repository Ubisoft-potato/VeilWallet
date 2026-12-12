# DEX swaps

Native Swift forms encode bounded, typed ABI locally, sign locally and quote/simulate/broadcast through bundled Tor. There is no embedded webpage. Protocol implementation, deployment verification, quote verification and full simulation are distinct from funded on-chain acceptance. No real funds were sent during this development validation.

## EVM matrix

82 deployments: nine original Uniswap V2 entries and 73 additional network/protocol versions. Exact deployments and official sources are in [dex-venues.json](../Sources/WalletCore/Resources/dex-venues.json). A catalog does not imply every protocol exists on every network.

| Protocol | Implemented path | Limits |
|---|---|---|
| Uniswap V2 | Router02 exact input on nine networks | Direct pair or two hops via wrapped native asset |
| Uniswap V3 | SwapRouter and SwapRouter02 | Common fee tiers, direct/two hops; Router02 deadline in outer multicall |
| Uniswap V4 | Ethereum, Base, Arbitrum, BNB Chain, Sepolia; Universal Router 2.1.2 | Single standard pool without hooks; known fee/tick spacing; native currency uses zero address |
| PancakeSwap | Eight V2/V3 deployments | V3 tiers 100/500/2500/10000; no Infinity |
| SushiSwap | V2 | No V3/RouteProcessor |
| QuickSwap | Polygon/Base V2; Polygon Algebra V1 | Fee-less packed Algebra path; no other Algebra versions |
| Aerodrome/Velodrome | V2 stable/volatile and Slipstream | Version-specific V1/V2/V3 factories/routers; bounded tick-spacing search |
| LFJ/Trader Joe | Avalanche V1; Liquidity Book V2.2 | LB single pool, discovered bin step; partial input fill rejected |
| Curve | Ethereum 3pool and ETH/stETH fixed pools | Direct pool coins only; no underlying/LP; these pools have no on-chain deadline |
| Balancer V3 | Fixed Router/Vault on six networks | User supplies/checks pool and hooks; registration/initialization/coins verified, hooks not audited; single-pool exact input, Permit2; no Boosted/Batch/V2 |

EVM quotes read contracts through RPC, without a remote aggregator. Fee parameter zero compares a finite set of known tiers; it does not search every pool, tick spacing or intermediary. Two-hop routes use the same fee/curve parameter. A 90-second local signing limit cannot add a missing protocol deadline to Curve.

## TRON matrix

- New TRON swap forms start with SunSwap V2. It verifies the router factory and wrapped native token, then reads getAmountsOut for a direct TRX/TRC20 pair. ABI names retain ETH/WETH despite using TRX.
- The optional SUN Universal Router on-chain V2 route uses that same single pool quote, explicitly encodes native TRX wrapping or unwrapping, and retains the pinned SUN Universal Router, manager checks and Permit2 authorization policy. It does not call the SUN quote service or compare multiple pools. A missing direct pool can still make the quote unavailable.
- SUN smart routing queries the official open.sun.io routerUniversal endpoint through Tor with pair, amount and slippage, without wallet identity. The service still learns trading intent.
- Accepted paths: adapted V1/V2/V3/V4, WTRX wrapping, eight fixed SunCurve flags and USDT 2.0 PSM, at most four hops. V4 requires standard concentrated liquidity without hooks. Unknown protocols/hooks, referral fees and inconsistent amounts/outputs are rejected.
- Candidate JSON is validated and Universal Router commands are built locally. Remote arbitrary calldata is never signed. Every step forbids allow-revert; final sweep fixes recipient and minimum output, and remaining route assets are refunded.
- Router/Permit2/PoolManager versions are pinned to matching official sun-kit/universal-router-sdk releases. Old documentation router addresses/PSM opcodes cannot be mixed with current SDK values.
- TRX/USDT/WTRX/USDD/SUN use fixed local identities and checked on-chain decimals; other TRC20 may be added. Generic TRC20 transfer forms remain unavailable.

TriggerSmartContract protobuf is built locally, not supplied by the node: TAPOS, expiry of at most 180 seconds and fee_limit. Swap transaction expiry is additionally capped at 15 seconds before the contract execution deadline. Recheck the selected network's pinned genesis, ordinary single-signature owner permissions, Energy simulation, Energy/bandwidth prices and balance. Explicit Nile test configuration uses a separate network ID, testnet flag, genesis and V2 deployments; SUN smart routing remains mainnet-only. fee_limit includes 50% Energy buffer; worst-case bandwidth is additional and is not part of fee_limit. Available resources may reduce actual cost.

Current preset TRON RPC is https://api.tronstack.io; the prior TronGrid default returned 403 through the tested Tor exit. New Ethereum configurations use https://ethereum-rpc.publicnode.com after a successful balance, Uniswap V3 and bridge retest. Existing dRPC selections stay unchanged. An earlier PublicNode Balancer disconnection remains a route-specific limitation. Only exact old defaults without an explicit choice migrate. Manually saved endpoints survive reload even when they match an older preset. There is no automatic provider rotation or direct fallback.

## Request limits and recovery

The Ethereum PublicNode button in settings fills the draft only. Saving is a separate action. The settings endpoint test uses Tor to check the draft EVM network identity or TRON genesis without saving the endpoint or querying the wallet. Latency includes Tor and any wait for the host. A successful identity check cannot establish quote or broadcast availability.

The trade form shows the remaining host cooldown for the selected RPC and, where applicable, the bridge destination or SUN service. On a SUN transport error, the user may select the SUN on-chain V2 route with the same spender or direct SunSwap V2 with a different spender. Switching discards the previous quote and local approval plan. A fresh authorization check precedes the new quote. Existing on-chain allowances remain unchanged.

EVM and TRON reuse successful chain and contract code checks within a single quote. New quotes and pre-signing checks start fresh. The V3 fee search verifies the quoter before parallel calls. A rate limit aborts the search instead of treating network errors as empty pools. See [request pacing](SECURITY.md#request-pacing-and-recovery).

## Approval, confirmation and signing

EVM and TRON share the asset pair selector. Reversing the pair clears the input amount. Percentage shortcuts use the last matching balance snapshot and round down in integer units. Native assets omit the 100% shortcut because fees are additional. A cached balance cannot guarantee spendable funds. The countdown uses the earlier of the current quote and the original signing preview for a new swap or bridge. Changing EVM fee fields requires fresh validation before signing.

Default slippage is 50 bps; range 1–1000. Show expected/minimum output, complete route/router and current recipient. Quotes last 90 seconds; supported protocol deadlines are at most five minutes. EVM quote deadlines may stay within a sufficient existing Permit2 allowance with at least 90 seconds remaining.

TRON fresh quotes retain an independent five-minute execution deadline. An existing Permit2 allowance must cover that full deadline; a short allowance triggers separate renewal instead of shortening the swap. TRON Permit2 renewal authorizes only the current input amount for 30 minutes, with the absolute expiry shown in review. TRON swaps require at least two minutes remaining after network revalidation, after password/key derivation and immediately before broadcast. The signed transaction expires at most three minutes after its TAPOS timestamp and at least 15 seconds before the swap deadline. Local quote freshness still expires after 90 seconds. Timing failures require a fresh quote and preview; no automatic resend occurs. A solidified `TransactionDeadlinePassed()` result is shown as a deadline failure in the transaction detail.

ERC20/TRC20 approval requests only the current input amount. An existing insufficient nonzero allowance requires a separately confirmed reset to zero. Permit2 requires an additional exact-amount, current-router, short-lived approval. Every step has its own preview/password check. Requote after confirmation. There is no automatic next signature, password reuse or unlimited approval; existing larger allowances are not automatically revoked.

### EVM continuation after approval

1. The action distinguishes reset, token approval, short router approval and swap simulation/preview. Approval alone never means a swap completed.
2. The approval screen shows the saved hash and actual queue/broadcast status, with a return/verify/continue action. Closing preserves form inputs and flow.
3. Returning from a saved approval starts read-only receipt checks with ten seconds between checks, for up to ten minutes. Cancel to pause and resume with the same hash. Verify the canonical approval group before continuing. EVM requires 15 confirmations on BSC or 12 elsewhere; this is an execution-chain policy, not L1 settlement. Only the original approval or a matching successful speed-up can continue. Cancellation/failure stops; unknown/reorged/consumed-nonce/queued/not-seen states wait.
4. Requote, check actual allowance and open the next approval/swap preview. Recheck output/fees and enter the password again.
5. Reopening the same account/token/spender restores unfinished approval context from encrypted archives, including resets and Permit2. Missing broadcast responses recover the exact archived hash; they do not permit duplicate signing.

### TRON: prepare authorizations before quoting

Both TRON modes use a price-independent authorization intent: selected network, sender, input token, exact input amount and mode. No market quote is requested while preparing reset-to-zero, exact token approval or short router approval. Existing sufficient steps are skipped; native TRX needs no token approval. The SUN router allowance must cover five minutes plus two minutes of quoting margin, or it is renewed separately.

Choose **Prepare approvals, then quote**. Each required step has its own fee preview and password confirmation. After a submitted approval is saved, its review closes and the form automatically checks its original archived hash through Tor. Only solidified execution success with matching owner, target, calldata and call_value advances to the next preparation step. A transaction body or accepted broadcast alone is insufficient. Failed/expired/cancelled results stop; unknown/queued/not-seen results wait without a replacement signature or rebroadcast. Status and pause controls stay visible outside the scrolling form.

Checks repeat with an eight-second pause, stop after ten minutes per approval and can be paused/resumed. Closing or switching account/network/profile/session cancels stale work; reopening detects matching unresolved approvals in the encrypted archive before preparing another one. No password is retained between steps. Resetting the form does not delete saved transactions.

Only after required approvals are ready does the wallet obtain a fresh market quote, with its own five-minute deadline and 90-second local freshness limit. Allowance is checked again after routing; a change or impending expiry discards that quote and returns to authorization preparation. The swap retains a separate simulation, review and signature. Authorization confirmation time therefore does not consume the final quote's lifetime.

This flow uses separate on-chain approvals from an ordinary TRON account; it is not an atomic multicall. SUN's off-chain `PERMIT2_PERMIT` plus swap commands are not implemented here. Account/network/profile changes prevent late responses from updating a new form.

Confirmed sufficient allowance can be reused for the same account/token/spender. Changing protocol or spender requires another query.

## Validation and limits

[Catalog regression](DEX_REGRESSION_0.9.1.json) covers all 82 EVM deployments, deployment/quote constraints and 6/18-decimal approval sequences through reset, exact approval, required Permit2 approval, requote and final swap preview. Every configured EVM network has confirmation-threshold checks. TRON covers both modes, 13 SUN route variants, recipient/minimum-output constraints, solidified receipt binding and unknown-state blocking.

These are mocks/public vectors; they are not a guarantee of liquidity or funded execution for every token/pool. Separate [live results](dex-0.9.1-live-report.json) distinguish deployment, quote and simulation checks.

Authorization preparation tests simulate all three prerequisite confirmations and assert that no routing request occurs until they finish. They also cover sufficient/short allowances, native-asset skipping and testnet spender isolation. The DEBUG native check uses a public watch-only fixture to exercise pause/reset, language changes and visible controls without networking. A read-only Tor probe checks public burn-address prerequisites without requesting a market quote or broadcasting:

~~~bash
./Scripts/swift.sh test
.build/out/Products/Debug/VeilWallet --verify-tron-preparation .build/tron-preparation-ui/report.json
.build/out/Products/Debug/TorSmoke "$PWD/Vendor/Tor" --tron-preparation
~~~

[Execution acceptance](PROTOCOL_ACCEPTANCE.md) records actual ETH/BSC fork transactions for all 15 deployments and a public Nile V2 round trip. Other networks and SUN smart routing do not inherit that result. Contract previews now additionally simulate with the actual signing gas limit, retry a bounded higher limit if the provider underestimates execution, and repeat that bounded simulation before signing. Paused Balancer pools are rejected before producing a quote.

Before signing, re-simulate, verify network/balance/allowance/expiry/deployments and compare rebuilt calldata against recipient/path/amount. Save hash before broadcast; timeout means unverified, with no automatic retry. Cancelable requests run blocking libcurl off Swift's cooperative pool. V3/native and V4 unsettled native inputs are explicitly refunded.

Quotes/simulations depend on nodes and do not remove MEV, manipulation or contract risk. No generic fee-on-transfer/rebase support, arbitrary V4 hooks, 1inch/0x aggregation, LP management, limit orders, DApp/WalletConnect or MEV protection is implemented. Bridges use a separate adapter.

## Primary implementation sources

- [Uniswap](https://docs.uniswap.org/contracts/overview), [Universal Router](https://github.com/Uniswap/universal-router), [V4 Periphery](https://github.com/Uniswap/v4-periphery), [Permit2](https://developers.uniswap.org/docs/protocols/permit2/concepts/allowance-transfer)
- [PancakeSwap](https://developer.pancakeswap.finance/contracts/v3/addresses), [Sushi](https://github.com/sushi-labs/sushi), [QuickSwap](https://docs.quickswap.exchange/technical-reference/smart-contracts)
- [Aerodrome](https://github.com/aerodrome-finance/slipstream), [Velodrome](https://github.com/velodrome-finance/slipstream), [LFJ](https://github.com/lfj-gg/joe-v2)
- [Balancer deployments](https://github.com/balancer/balancer-deployments), [Curve](https://docs.curve.finance/)
- [SUN SDK](https://github.com/sun-protocol/sun-kit), [Universal Router SDK](https://github.com/sun-protocol/universal-router-sdk), [routing service](https://docs.sun.io/protocols/universal-router/reference/calculation-service/)
- [TRON simulation](https://developers.tron.network/reference/triggerconstantcontract), [solidified receipts](https://developers.tron.network/reference/gettransactioninfobyid-1)
