# Validation record

Tests use public disposable vectors, mocks and isolated local infrastructure. No real user vault is opened and no funded mainnet transaction is signed/broadcast. A test pass, read-only RPC simulation, native preview or ad-hoc signature does not establish production safety.

## Shared macOS controls — development, 2026-12-12

The trade form check also renders short menus without a search field using four wallet choices and the two configured Ethereum bridge routes. It samples the edge and fill of each row to catch inherited focus rings and extra highlighted rows. A click on the trailing space of a different option must return that option's ID. The resulting captures are `evm-wallet-menu.png` and `evm-protocol-menu.png`.

The Swift run passed 203 tests in 37 suites. Eight offline window checks passed. The general interaction check now clicks inside field padding, verifies focus moves from a secure input to a multiline editor, inserts two lines and checks the binding. It also exercises segment and checkbox clicks, disabled controls and optional choices with unknown IDs. The hover check samples the button padding with injected enter and exit signals. It does not measure physical pointer tracking or frame rate.

The checks used disposable fixtures without opening a user vault or starting the wallet network. Native previews included the 1080 × 740 transaction window, wallet import, network search, settings, EVM and TRON forms. The source check flags direct uses of platform controls outside the shared components.

~~~bash
python3 Scripts/check-ui-controls.py
./Scripts/swift.sh test
.build/debug/VeilWallet --verify-trade-forms .build/unified-forms
for check in ui hover mnemonic i18n asset-groups contract-forms tron-preparation; do
    .build/debug/VeilWallet "--verify-$check" ".build/unified-forms/$check.json" || exit 1
done
.build/debug/VeilWallet --render-preview .build/unified-forms/overview.png
~~~

## Form interaction and RPC recovery — development, 2026-12-12

The full Swift run passed 203 tests in 37 suites. Six offline window checks passed for swaps and bridges, the asset list, contract calls, TRON preparation, general UI controls and live language changes. For Ethereum and TRON, the amount test inserted 1234.005600 one character at a time and triggered a model refresh in the middle. The editor kept focus and the exact string, including trailing zeros. Reversing the pair cleared the amount. Each asset menu filtered to USDT and accepted a native pointer click on the result. These checks verify behavior, not a frame-rate benchmark or every input method.

With the BTC and Aptos balance alternatives explicitly selected, a repeat public Tor run completed 76/76 queries across 32 networks in 20 seconds after bootstrap, with 78/111 successful reads using existing connections. Sui passed on the original GraphQL service in this run. Its earlier 403s can recur. Three JSON-RPC candidates failed with HTTP 400, 403 or a deprecated-method error. None was added to the app.

Direct TRON SunSwap V2 and the explicit SUN Universal Router on-chain V2 route passed a public TRX-to-USDT quote and full simulation via Tor. The separate multi-pool service still refused the request with 403. Local tests cover the two native token directions, expected spender, call value and slippage minimum. No funds or signing were involved.

~~~bash
.build/debug/TorSmoke "$PWD/Vendor/Tor" --dex-ids tron
.build/debug/TorSmoke "$PWD/Vendor/Tor" --parallel-balances --alternate-balances
.build/debug/VeilWallet --verify-trade-forms .build/controls-forms
~~~

## RPC connections and recovery — development, 2026-12-12

The full Swift run passed 201 tests across 37 suites. Coverage includes exclusive read-handle checkout, client and SOCKS isolation, host separation, expiry, broadcast exclusion, partial and full batch throttling, slower post-429 pacing and an address-free Sui identity probe. The offline native asset window passed nine checks including separate failed networks and removal after recovery.

The initial read-reuse test with BTC and Aptos balance alternatives completed 75/76 public fixture checks across 32 networks in 22 seconds after Tor bootstrap. Of 110 successful eligible reads, 78 used an existing connection. TRON passed 8/8 and Sui returned 403. A separate Sui provider candidate returned 403 during an address-free identity check and was excluded. The previous 50-second fixture and this run used different Tor sessions. These observations are not a controlled benchmark.

With final pacing and mixed-batch handling, the repeat run completed 75/76 in 20 seconds, with 78/110 successful reads reusing a connection. BTC 4/4, LTC 4/4, Ethereum 6/6, BNB Chain 4/4, TRON 8/8, Solana 2/2 and Aptos 1/1 passed. Sui returned 403, so the overall probe exited with a partial failure. Both runs explicitly selected the BTC and Aptos balance alternatives.

Uniswap V3 on Ethereum, PancakeSwap V3 on BNB Chain and TRON SunSwap V2 all passed the Tor quote and swap simulation checks. The SUN route service returned 403. Closing the gate prevented subsequent requests. No signature, broadcast or funded account was involved.

~~~bash
.build/debug/VeilWallet --verify-asset-groups .build/rpc-asset-ui.json
.build/debug/TorSmoke "$PWD/Vendor/Tor" --dex-ids uniswap-v3-1,pancake-v3-56,tron
.build/debug/TorSmoke "$PWD/Vendor/Tor" --parallel-balances --alternate-balances
~~~

## Concurrent balances — development, 2026-12-12

The full Swift run passed 197 tests in 37 suites. Draft node probes used no wallet accounts. The BTC and Aptos balance preference tests checked the original transaction endpoint, persistence, cache separation and return to the regular RPC. Mock providers reached eight concurrent tasks and at most two requests per host. Four BTC, two LTC and two Solana addresses used three network checks and eight address reads. A foreign BTC genesis prevented all four BTC address reads without interrupting LTC or Solana. Cancellation stopped pending work. Tests also cover reversed batch results, partial replies, duplicate and foreign IDs, unsupported batches, precision and code mismatches, historical balances and throttling.

On the public Tor fixture, dRPC returned the Ethereum native balance but rate limited the token batch. The explicit PublicNode check completed all six Ethereum balances. BSC passed 4/4 and TRON passed 8/8. New Ethereum configurations now use PublicNode. Existing dRPC configurations are preserved.

The first concurrent public fixture ran 76 checks over 32 configured networks in 55 seconds after bootstrap. 70 passed, including four LTC and two Solana addresses, six Ethereum balances, four BSC balances and eight TRON balances. BTC's Blockstream endpoint returned 429, and Sui and Aptos returned 403. The four BTC outcomes came from one failed network identity check. Only eligible public test-vector accounts and common mainnet EVM deployments were used. This run does not cover every deployment or user endpoint.

Repeating the default run returned 71/76 in 59 seconds. BTC remained throttled and Aptos returned 403. An earlier experiment with mempool.space and Aptos PublicNode returned 72/76 in 61 seconds, with BTC timing out. In a separate provider check, btcscan.org, mempool.emzy.de and mempool.bullbitcoin.com each passed BTC genesis, four public address reads and the six-block fee estimate. These fixtures used different Tor sessions. The timings exclude bootstrap and do not measure a speedup against a sequential baseline.

The final opt-in balance run used btcscan.org and Aptos PublicNode through the portfolio code and retained the regular transaction endpoints. It finished 74/76 in 50 seconds after bootstrap. Bitcoin and Litecoin each passed 4/4, Solana 2/2, Aptos 1/1, Ethereum 6/6, BNB Chain 4/4 and TRON 7/8. Sui returned 403 and the TRON USDDOLD query hit 429. The probe reported a partial failure. No wallet data, signatures or broadcasts were involved.

The offline asset-group window check passed all seven interactions including refresh and language changes while expanded. It used native pointer events without starting the network or opening a vault.

~~~bash
.build/debug/VeilWallet --verify-asset-groups .build/parallel-asset-groups.json
.build/debug/TorSmoke "$PWD/Vendor/Tor" --parallel-balances
.build/debug/TorSmoke "$PWD/Vendor/Tor" --bitcoin-providers
.build/debug/TorSmoke "$PWD/Vendor/Tor" --parallel-balances --alternate-balances
~~~

## Tor request scheduling and quote load — development, 2026-12-12

All 187 tests in 35 suites passed in the default Swift run. Scheduler fixtures cover Retry-After across paths, independent hosts, cancellation, gate closure, JSON-RPC identity matching, dropped responses, persistent throttling and single-attempt broadcasts for EVM, TRON, Solana, Bitcoin, Litecoin, Cosmos and Aptos. A denied SUN request requires an explicit choice before V2 can be quoted.

Two consecutive quotes verified that successful identity and code checks are reused only within one quote. In the native-to-token TRON V2 fixture, four getters now take seven requests instead of twelve. The BSC V3 fixture compares four fee tiers with a single chain-ID check, three distinct code checks and seven calls per quote, plus the latest block timestamp.

Read-only TorSmoke used public fixtures without signing or broadcast. The then-default Ethereum dRPC endpoint remained rate limited for Uniswap V3 after a bounded retry. An explicit Ethereum PublicNode run completed the quote and full simulation. BSC PancakeSwap V3 and TRON SunSwap V2 both completed quotes and simulations using their default RPCs. SUN smart routing returned HTTP 403. With the same explicit Ethereum endpoint, all six bridge quote directions passed over Tor (Ethereum and TRON, Ethereum and BSC, Sepolia and BSC Testnet, both directions each). The stopped Tor gate rejected subsequent requests. Both offline DEBUG window checks described below passed again. These are point-in-time results for those routes, not an availability guarantee.

~~~bash
.build/debug/TorSmoke "$PWD/Vendor/Tor" --dex-ids uniswap-v3-1,pancake-v3-56,tron
.build/debug/TorSmoke "$PWD/Vendor/Tor" --dex-ids uniswap-v3-1 --evm-rpc https://ethereum-rpc.publicnode.com
.build/debug/TorSmoke "$PWD/Vendor/Tor" --bridge-probe --ethereum-publicnode
~~~

## Trade forms, bridge tracking and deposit tree — development, 2026-12-12

The default Swift run passed 174 tests in 34 suites, with the separate opt-in execution cases disabled. Regression checks include pending-group priority, a stale quote beneath a fresh preview, missing tail deposits on first sync and cache reuse, and destination search with pending, ambiguous, removed, mismatched and reorganized results. The separate isolated pool run passed all eight denominations with real fixture contracts, offline proving, direct withdrawal and duplicate-spend rejection. See [protocol execution](PROTOCOL_ACCEPTANCE.md) for local fixture setup and limits.

The DEBUG window checks used in-memory language preferences and public watch-only fixtures. Native clicks reversed both EVM and TRON pairs and preserved the reversed selection through a language change. TRON pause, resume control visibility and draft reset were checked separately. These UI checks never opened a vault, started Tor or signed a transaction.

Read-only TorSmoke probes verified the Tor exit and default EVM chain ID. Both Sepolia and BSC Testnet source quotes succeeded, as did the BSC public proof and four pool getter checks. HTTP 429 prevented all four mainnet bridge quotes, Ethereum pool verification and the initial TRON preparation check. The separate public receipt probe also stopped on HTTP 429 before either chain completed. These results cover public fixtures only. No funded transfer or public destination delivery was tested.

The reviewed change to the hash-pinned PrivacyPoolClient adds a withdrawal sender check before preparing the call. The public signal checks, on-chain proof verification, JavaScript entry points and excluded code are unchanged. The offline dependency check passed with the updated Swift file digest.

~~~bash
./Scripts/swift.sh build
.build/debug/VeilWallet --verify-trade-forms .build/trade-forms
.build/debug/VeilWallet --verify-tron-preparation .build/trade-forms/approval.json
~~~

## TRON authorization preparation — development, 2026-11-12

171 Swift tests in 34 suites passed. Three new preparation tests simulate reset/token/Permit2 prerequisite changes and verify that no SUN market quote is requested before authorizations finish. They cover exact amounts and 30-minute router expiry, skipping sufficient allowances/native TRX, quoting-time margin and separate Nile spender matching. Existing solidified receipt and deadline tests remain applicable.

The DEBUG native-window check uses public watch-only fixtures without a real vault or networking. Native clicks pause a waiting flow while retaining its original hash, expose the resume control, reset the draft and switch languages without creating a quote. The controls stay visible outside the scrolling form.

A live read-only Tor probe queried USDT decimals and token/Permit2 allowances for a public burn-address fixture. It confirmed the required preparation steps without requesting a market quote, opening a vault, signing or broadcasting. These are preparation and read-only checks; no funded approval sequence or swap was executed for this change. Reproduction commands are in [DEX.md](DEX.md).

## TRON swap timing — development, 2026-11-12

168 Swift tests in 34 suites passed after 19.114 seconds. Constructed timing regressions cover rejecting nearly expired swaps before network/simulation, retaining fresh swap deadlines when existing Permit2 authorization is short, exact-amount 30-minute renewal, a transaction expiry before the contract deadline, and invalidation across slow signing. Solidified receipt tests recognize `TransactionDeadlinePassed()` as failed execution with an actionable detail.

A read-only Tor inspection confirmed that custom error in a solidified SUN Universal Router receipt. Transaction identifiers, account addresses, raw signed transactions and personal receipt data remain outside the publication tree. No transaction was resent and no mainnet signing or broadcast was performed. Changes preserve router, recipient, exact input, slippage and minimum-output policy.

## ABI availability follow-up — development, 2026-11-12

165 Swift tests in 33 suites passed after 20.868 seconds. Five new resilience tests cover forced primary 403, independent verified ABI fallback, runtime-code/chain/endpoint matching, cache reuse/invalidation, bounded retry, cancellation, TLS failure and clearing while a request is in flight. The Python publication, packaging and localization suites passed 14, 23 and 11 checks. The privacy and native language-catalog guards passed.

A live Tor diagnostic reproduced Sourcify HTTP 403 while Blockscout returned verified contract ABI and deployed code. The Ethereum USDT acceptance tool then deliberately denied the primary request and used real Tor-routed RPC/Blockscout requests: runtime code matched, the complete callable ABI included owner and the legacy void transfer output definition, decimals returned the catalog precision, and a second lookup reused the session cache only after chain/code rechecks. Tor shutdown blocked subsequent requests. This was a read-only test, with no user vault, private keys, signature or broadcast. Run `--abi-fallback` as documented in [CONTRACTS.md](CONTRACTS.md).

## Contract interfaces — development, 2026-11-12

160 Swift tests in 32 suites passed for the EVM/TRON ABI interface change, including eight new tests using independent Ethers return vectors, malformed/ambiguous ABI cases, nested TRON address conversion, target/endpoint isolation, decoder work budgets and mocked void-call preview/revalidation. The source-audit, packaging and localization Python suites passed 14, 23 and 11 checks respectively.

The offline DEBUG native-window check expanded the function browser, selected an entire function row, verified generated parameters remain visible after selection, switched networks and changed English/Chinese without losing the selected form. It used public watch-only burn addresses, with no real vault, user-preference change or network startup. See the reproducible commands in [CONTRACTS.md](CONTRACTS.md).

Read-only Tor runs retrieved and parsed a verified Ethereum deposit-contract ABI from Sourcify, called its view and decoded the return; TRON node ABI lookup and USDT decimals decoding also passed. A separate TRON run confirmed transfer/approve/transferFrom output types and decimals agree with the bundled standard interface. Subsequent Sourcify requests received HTTP 403 from some Tor requests, so lookup availability is not guaranteed. Offline presets and local ABI import remain available; requests never fall back to direct networking. No funded generic write transaction was signed or broadcast for this change.

## 0.10.1 — 2026-11-04

132 tests in 23 suites passed after 22.114 seconds. Nine language/documentation tool checks, seven packaging checks and twelve publication-guard checks passed. Both native language catalogs contain 1,638 matching stable keys. The source checker verifies argument counts and rejects translated Swift literals and direct interface text.

The new native check clicks the actual Settings language buttons in the same window, English to Simplified Chinese and back. Sidebar text and previously initialized account-profile labels update immediately; edited input, view identity, selected page and session state remain. The test uses an in-memory preference store/public preview model, without actual vault access, user-preference modification or network startup. See [I18N_0.10.1.json](I18N_0.10.1.json) and [i18n configuration](I18N.md).

The 0.10.0 previews below used separate processes and did not test an in-process language change. That validation gap is now covered. Native resource files replace sentence literals in Swift; legacy transaction labels remain fixed compatibility data.

## 0.10.0 — 2026-11-04

132 tests in 23 suites passed after 20.674 seconds for the English/Chinese implementation, including four localization tests. They verify bundled catalog loading/English values, placeholder parity and reordering, literal fallback, unchanged interpolated values, malformed-template rejection and canonical legacy transaction-state compatibility. Final layout and package checks are recorded in [LOCALIZATION_0.10.0.json](LOCALIZATION_0.10.0.json).

The default interface is English; the offline unlock screen and Settings offer Simplified Chinese. Language changes require restart and use non-sensitive local preferences. Vault schemas, stable identifiers, protocol bytes, amounts and legacy status decoding remain unchanged. App-generated historical descriptions are translated only for display when recognized.

All first-party Markdown is English. Documentation paths/relative links and English catalog coverage have automated checks; original third-party notices/provenance remain untouched. Historical report descriptions were translated without changing measured results.

## Recent historical validation

| Version | Automated result | Scope and evidence |
|---|---|---|
| 0.9.3 | 128 tests, 22 suites, 21.809s; 12 native click scenarios; seven hover rendering classes | [Clicks](UI_INTERACTION_0.9.3.json), [hover](UI_HOVER_0.9.3.json). Injected DEBUG phases drive the real handler; this does not validate OS pointer tracking. |
| 0.9.2 | 128 tests, 22 suites, 22.467s; 12 click scenarios | [Native clicks](UI_INTERACTION_0.9.2.json): sidebar whitespace, disclosure/input/state, disabled controls and wrapping independent buttons. |
| 0.9.1 | 128 tests, 22 suites, 19.642s | [82-deployment regression](DEX_REGRESSION_0.9.1.json), TRON two-mode continuation, 13 SUN variants, receipt binding and unknown-state blocking. Independent Node verification was not enabled for this run. |
| 0.9.0 | 122 tests, 22 suites, 18.97s, independent Node enabled | Exact price/identity/decimals, stale/partial/unknown valuation, deduplication, migration/cache; [live](market-live-report.json), [package](market-package-report.json). |
| 0.8.1 | 116 tests, 21 suites, 18.55s, independent Node enabled | BSC exact USDT approvals, reset/Permit2 continuation, all 15 phase outcomes and receipt thresholds; [live](dex-continuation-live-report.json), [package](dex-continuation-package-report.json). |
| 0.8.0 | 111 tests, 20 suites, 17.34s, independent Node enabled | Idle lock, 59 presets/32 networks, 92 icons, asset scope/cache/migrations; [live](assets-live-report.json), [package](assets-package-report.json). |
| 0.7.0 | 106 tests, 19 suites, about 17s, independent Node enabled | Queues/archive/crash recovery/replacements/expiry/notes; [live](transactions-live-report.json), [package](transactions-package-report.json). |
| 0.6.0 | 91 tests, 15 suites, 16.8s | Bridges, random notes, full public Groth16 proof and offline kernel sandbox; [live](bridge-privacy-live-report.json), [packaged proof](privacy-packaged-report.json). |
| 0.5.0 | 82 tests, 13 suites, independent Node enabled | Protocol-specific DEX ABI/deployments, exact/Permit2 approvals, SUN validation, cancellation/concurrency; [read-only DEX](dex-live-report.json). |
| 0.4.0 | 68 tests, ten suites | UTXO proofs/signatures, non-EVM transfer bytes, Monero import/runtime and typed contracts; no funded acceptance. |
| 0.3.0 and earlier | 55 tests, eight suites | BIP39/BIP32, EIP55, exact amounts, signatures/vault/migration/import/network boundaries. |

Reports are version-specific snapshots, not current package hashes. Generated screenshots are not committed; all examples are published fixtures. Old ZIP files were removed from local delivery, while their historical checksums in JSON remain evidence for those historical snapshots.

## Read-only network evidence

The 0.9.1 full catalog run has 84 deduplicated outcomes: 58 deployment/quote/full simulations, four deployment/quote checks, 22 deployment-only checks and zero unresolved probe failures after documented retests. This covers 82 EVM entries and two TRON modes, not liquidity for every token/pool or funded swap success. Initial interrupted/no-liquidity probes remain in the [report](dex-0.9.1-live-report.json).

Price probing checked 141 IDs: 137 usable, 129 within 15 minutes. Missing/historical data retained its actual status. Preset-token probing verified 15 Ethereum/BSC/TRON tokens for identity/code/decimals and public-fixture balance calls. No user holdings were sent to a price provider.

Four USDT bridge directions were quoted through Tor: Allbridge ETH→TRON/TRON→ETH and Stargate ETH→BSC/BSC→ETH. Eight fixed pools passed denomination/levels/verifier checks and public-proof verification. Full pool-history restoration and funded deposits/withdrawals were not accepted.

EVM 0.3.0 probing checked 56 prioritized mainnets plus ETHW: 49 passed, six partial, Flare unavailable (403). Manta/Metis/Morph/Hemi additional fees were incomplete; Abstract/zkSync burn-address gas estimation reverted. See [per-node report](EVM_RPC_REPORT.md), [raw results](evm-rpc-report.json) and [packaged checks](evm-packaged-report.json).

Earlier native balance checks passed for BTC, five transparent LTC profiles, SOL, TRON, APT, TON, NEAR, Stacks, Cardano, Polkadot Ed25519, Cosmos Hub, Osmosis, Celestia, Injective and Sei. Sui's public GraphQL endpoint returned 403 through the tested exit; no direct bypass was used. EOS/WAX/Starknet account-linked live balances and unconfigured Cosmos endpoints were not accepted. MWEB public queries are blocked before networking.

Tor checks reached 100% bootstrap, verified IsTor and Sepolia, and rejected new requests after stopping. Exit IPs were not logged. Endpoint success is time/exit-specific, not a permanent availability claim.

## Independent encodings and local-chain checks

Published fixtures cross-check 24 address/profile families with pinned bitcoinjs/noble/scure/TON/Cardano libraries. ethers 6.15.0 checks EIP-1559/Legacy signed bytes, typed ABI and bridge/proof calls. Taproot Schnorr signatures receive independent verification when VEIL_VERIFY_NODE=1. Development reference dependencies do not ship.

LTC tests include Core valid/invalid encodings, script-only watching, legacy prefix conversion, MWEB indices 0/1/10, invalid points/checksums and vault migration. Monero official offline runtime checks derived addresses and SOCKS4a forwarding; kernel tests allow only the selected proxy port.

Anvil 1.5.1 runs isolated loopback/random-port/no-mining without a fork or upstream: nonce queues, speed-up, cancellation, dropped responses and no duplicate payment. BTC/LTC tests model RBF/CPFP/descendants/conflicts; real mainnet mempool/package acceptance is outstanding. Optional checks skip if dependencies are absent and must not be counted as live-chain acceptance.

The proof helper generated a public-test Groth16 proof under its real macOS sandbox, including after signed Node packaging. Canary reads/writes/network were denied. Secret inputs were not logged. Packaging fixes avoid circular nested-runtime hashes.

## Native macOS and packaging

The macOS vault EPERM issue was isolated to explicit Complete file protection. Atomic encrypted replacement plus 0700/0600 permissions passed vault/password/tamper/migration checks; filesystem protection classes remain OS-controlled.

Native click tests target only our own test window, without system injection/accessibility access. Hover checks inject non-replayed phase signals and sample real background pixels; they are not OS-pointer acceptance. [UI.md](UI.md) records dimensions and limits.

Release validation checks architecture, nested signatures, resource inventories, fixed protocol catalogs, artwork/licenses, absence of test bundles/native addons, local paths and user wallet data. DMG verification mounts read-only and compares App files/permissions/links; source snapshots match the staged tree. Builds remain ad-hoc signed and unnotarized. Packaging does not constitute redistribution clearance.

## Outstanding acceptance

Complete system DNS/TLS/process capture across macOS versions, Intel hardware, hostile-network/sleep/crash matrix, funded testnet native/ERC20/non-EVM flows and recovery, full XMR restore, all self-configured endpoints, mainnet replacement/package policy, privacy-pool funded closure, independent audit, Developer ID/notarization and licensing/supply-chain review remain outstanding. Current behavior is described in [PRODUCT_SCOPE.md](PRODUCT_SCOPE.md), not inferred from older validation snapshots.
