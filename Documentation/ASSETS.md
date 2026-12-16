# Assets, prices and preferences

Wallet preferences are encrypted in local.sealed. Language is the exception: a non-sensitive app-local UserDefaults choice available before unlock and applied immediately. English is the default.

## Editing and selection

Asset menus match names, symbols and contract addresses. A selection uses the full token ID. The amount and transaction recipient update immediately. Long list filters wait 100 ms for typing to settle and clear immediately. Token validation runs when the bundled catalog is decoded. Plans are reused only with the same wallet, account selection, chains, scope and custom tokens. The in-memory balance index still requires a matching address, endpoint, token ID and precision. Locking clears both indexes.

If the Sui endpoint fails, the asset panel accepts a trusted mainnet GraphQL endpoint. The wallet verifies chain identity over Tor before saving it and refreshing the selected wallet. No compatibility JSON-RPC endpoint is selected automatically.

## Locking and updates

Idle lock defaults to 30 minutes, with 1/5/10/15/30/60/120-minute choices. Switching apps does not lock immediately. Sleep, manual lock and exit stop Tor/runtimes. ContinuousClock prevents wall-clock changes from extending a session. Background queries do not reset the timer; backup/note views hide secrets when focus leaves.

Automatic asset updates default to five minutes; choose 1/5/10/15 minutes or disable them. Requests require unlock and Tor bootstrap. Default scope: 16 popular EVM networks, compatible configured native networks and the selected network. Current-network/all-configured-network modes are available. Only the selected wallet is queried. A refresh runs up to eight concurrent tasks, at most two per host, preferring idle hosts. The selected network is scheduled first. Bitcoin, Litecoin, TRON and Solana reuse verified network identity for one pass. Address reads remain separate. A blocked host leaves capacity for other networks. Closing the network gate or cancelling a scan stops pending work.

EVM native balances are requested separately. After checking chain identity, up to three tokens from one account are grouped into a JSON-RPC request containing only code, decimals and balance getters. Match each reply by ID and require valid code, precision and a complete balance word. Duplicate or foreign IDs invalidate the batch. An omitted result cannot become zero. Explicitly unsupported batches can use sequential calls on the same endpoint. A 429 never causes a fan-out into individual calls.

The selected network and account come first in the balance queue, including the selected BTC address type. Use **… → Refresh this balance** on an individual holding to check just that account and asset. The wallet rechecks the current wallet, network, provider, account and token before scheduling the request. A node cooldown appears in the menu when active. No network or wallet selection changes.

The current-network filter applies to manual refresh. To recover, cancel a slow scan or retry failed entries from the assets page. Transient errors use exponential backoff starting at 45 seconds for automatic refresh and respect longer rate-limit delays. The issue panel shows the next automatic retry for each affected network in the current scan scope. Manual queries reschedule this timer without changing the normal refresh interval. A manually chosen node stays selected across restarts. New Ethereum configurations use PublicNode. For a failed Ethereum query on a different endpoint the user may explicitly choose to save PublicNode and refresh that network. This changes the Ethereum RPC for transactions too. The new node is checked before saving.

If Bitcoin or Aptos queries fail, the assets page offers to save a separate balance endpoint and refresh that network. Bitcoin uses btcscan.org and Aptos uses aptos-rest.publicnode.com only after explicit selection. This setting applies to that network across wallets. The selected service receives the relevant address queries through Tor. Fees, transfers and broadcasts retain the original endpoint. Saving the main endpoint again in advanced network settings clears the separate selection. Cached values are scoped to the actual balance endpoint.

The assets page groups failures by network, shows the attempt time and any active host cooldown, and lets you retry only failed assets on that chain. A Tor identity test targets the actual balance endpoint, including an explicitly selected alternate. The same test in advanced settings targets the draft endpoint. It checks EVM chain ID, Bitcoin/Litecoin/Solana/TRON genesis, Aptos ledger identity or Sui GraphQL chain identifier without sending a wallet address or saving changes. A node can pass this check yet deny a specific account query. For HTTP 403, check endpoint access in Settings. For 429, let the countdown finish before retrying.

The overview, grouped balances and individual holdings show up to six decimal places without rounding up. Positive balances below one millionth display as `<0.000001`. Hover over a shortened amount to see the exact value. Grouping and USD valuation use the original integers before display formatting.

Known positive balances show asset, network and address. Search asset/contract/address, filter network, include all assets, copy or open supported receive/send flows. Errors retain last known values and original times. Unknown, failed and zero balances differ. Changing wallet/network, signing or locking cancels old scans. Cache is not proof of current state.

Discovery covers native coins, 59 presets and manually added tokens, not arbitrary token indexing, NFTs or full history. XMR requires a manual scan; automatic updates never start full recovery. MWEB never submits scan keys. EOS/Starknet require bindings; networks without endpoints are skipped.

## USD prices

[DefiLlama](https://api-docs.defillama.com/llms-free.txt) supplies quotes from coins.llama.fi through Tor/HTTPS. Refresh every five minutes or manually; disable independently. Balance/price timestamps are separate.

The catalog contains 119 network identities, 115 native mappings, 82 distinct native price IDs and 59 token IDs: 141 fixed queries. Built-in requests do not vary by holdings or wallet. Manually added contracts extend the network query; the service sees identifiers/timing, not wallet addresses, IDs or balances. Serial batches contain at most 25 IDs.

Identity uses network namespace/full contract, never ticker matching. TRON case is preserved. Gas mappings avoid pricing ETH with OP/ARB governance assets. Response decimals must match. Unmapped/testnet/missing quotes display an em dash.

Decimal JSON becomes 18-decimal USD integers; BigUInt handles balances/multiplication/sums, without Double. Holdings display cents or <$0.01; unit prices retain more precision. Aggregate before cent rounding. Stablecoins use market prices, not assumed dollar pegs.

Totals follow wallet and all/current-network scope, independent of search/balance/error filters. Exclude testnets, retain unknown balances, count omitted unpriced holdings and deduplicate equivalent LTC/same-chain addresses. Known scanned XMR total balance can contribute.

Require positive bounded prices, confidence ≥0.9 and matching decimals. Reject source times over 24 hours old or 120 seconds ahead. Accepted/cache quotes over 15 minutes old are labeled historical. Failed refreshes retain original values/times. Historical data may contribute to clearly labeled reference totals; valuation is not an executable DEX quote and never changes signing, balance or fee checks.

The [historical report](market-live-report.json) recorded 137 usable quotes of 141, 129 within 15 minutes. Comdex/Fantom/Kujira and MegaETH USDT0 lacked accepted quotes then. Morph's identity discrepancy, unverified OKT mapping and unsupported Arc/Tempo native assets remain unmapped. Coverage changes.

## Presets and icons

59 presets across 32 networks pin chain ID, contract, decimals, identity, issuance/bridge/legacy labels and icon. Verify chain, code and decimals before displaying amounts. See [sources](TOKEN_SOURCES.json).

Presets include Ethereum USDT/USDC/WETH/DAI/WBTC, BSC Binance-Peg USDT/USDC/WBNB, verified native Circle USDC and USDT0 deployments. No guessed Base USDT. USDC.e and USDC stay distinct.

TRON includes USDT, current USDD, SUN, JST, WTRX and labeled USDDOLD/USDCOLD. Current USDD: TXDk8mbtRbXeYuMNS83CfKPaYYT8XWv9Hz. Legacy assets are not current issuance. Check [USDD deployments](https://docs.usdd.io/developers/deployment-addresses.md) and [Circle's discontinuation](https://www.circle.com/blog/circle-is-discontinuing-support-for-usdc-on-the-tron-blockchain) before moving them.

Presets do not expand signing scope: generic TRC20/SPL/non-EVM transfer forms remain unavailable. TRC20 DEX/bridge approvals are separate adapters.

Icons are PNGs fetched at development time from pinned commits, bundled locally and signed. Runtime downloads no artwork/fonts/lists. [ASSET_ARTWORK.json](ASSET_ARTWORK.json) records sources/hashes. Unknown assets use initials. Logos do not establish identity/endorsement.

The network picker searches name/symbol/chain ID and filters all/popular/with-assets/testnet. Ethereum mainnet is default. Research used [OKX asset management](https://www.okx.com/en-sg/help/how-do-i-manage-my-assets-in-my-okx-wallet-app) without claiming equivalence.
