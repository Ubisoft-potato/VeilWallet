# Protocol execution acceptance

These results cover specific deployments, fixtures and dates. They cannot
guarantee future liquidity, RPC access, message delivery or production safety.

## 2026-12-13 execution run

The [per-deployment results](protocol-checks-2026-12-13.json) separate
signed test transactions from unsigned public probes. The local fork rows
include successful setup and approval transactions.

| Flow | Evidence | Limits |
|---|---|---|
| TRON Nile · SunSwap V2 | A new test TRX purchase, authorization and sale of half the received test USDT all solidified. Exact token debit and TRX output including the receipt fee passed. | Testnet V2 only. |
| Ethereum and BSC DEX | 14 of 15 venues passed on isolated forks, with 72 locally confirmed transactions across those runs. All six BSC venues and eight Ethereum venues passed. | The Ethereum Balancer V3 Vault and all 30 sampled pools reported paused. The PRL/WETH trade stopped before signing. |
| Stargate ETH ↔ BSC and Allbridge ETH → TRON | All three source flows passed on isolated forks, including nine local transactions, USDT debits and source GUIDs. | No cross-fork relay. No TRON source transaction. |
| Classic native pools | All eight local cases passed deposit, synchronization, proof, withdrawal, payout and replay rejection using genuine verifier code. | Fresh history on isolated ETH and BSC chains. No TRON pools or mainnet withdrawals. |

After the signing checks changed, both Stargate directions and Allbridge
ETH to TRON passed a fresh isolated source run. Each case included the
purchase, approval and send, for nine local transactions. The gateway
blocked two batches. Its original diagnostic grouped invalid batch sizes,
unknown methods and writes, so their specific cause is unknown. The gateway
now reports those reasons separately and still rejects the entire batch.
A fresh run on standalone ETH and BSC chains passed all eight pool cases
again, including 16 deposit and withdrawal transactions and eight replay
rejections.

### TRON bridge preparation

`TorSmoke --tron-bridge-preparation` (with the Tor bundle path as the first
argument) verified the mainnet Allbridge quote and allowance using a public
burn address. It simulated the exact USDT approval, built the unsigned
transaction and revalidated its fees and execution over Tor.

The isolated signing test uses a temporary vault and simulated network
responses. It signs an allowance reset, an exact approval and the bridge
call after a fresh quote. A reduced output is rejected before signing.
Neither test broadcasts a TRON bridge transfer.

### Public testnet receipt checks

* **Stargate Sepolia → BSC Testnet remains unverified.** The original
  source receipt and GUID were recovered, but historical receipts were
  intermittently unavailable. The recipient balance increase met the minimum.
  No matching GUID event was found in the checked ranges. A separate
  recipient-filtered scan of BSC Testnet blocks 142,110,879 through
  148,194,529 (122 pages) returned no qualifying USDT credit. The testnet
  index returned HTTP 403. A follow-up scan for the GUID from 148,194,530
  through 148,196,337 also returned no match. The original packet nonce
  and pinned path reproduced the confirmed GUID. The destination channel
  had reached that nonce and its stored payload hash was empty. A second
  check on the BNB Chain testnet dataseed confirmed the balance threshold,
  but historical state was unavailable and the log request failed with
  RPC code -32005. An independent OnFinality check also lacked archive
  state and returned no matching GUID in the first 67 pages through
  block 142,320,253. A separate scan of LayerZero PacketDelivered events
  on BSC Testnet covered blocks 142,110,879 through 148,200,278 in 122
  pages. None of the four events returned by that provider matched the
  complete path and nonce. RPC history may be incomplete. These observations
  cannot prove delivery or failure. No transfer was repeated.
* **Sepolia Uniswap V2/V3/V4 passed historical verification.** All ten
  original transactions were checked against canonical blocks using
  `ethereum-sepolia.publicnode.com` over Tor. The node rejected old balance
  queries with code 4444. For V2 and V3, the verifier rebuilt the complete
  sale calldata and verified wrapped-native withdrawal events. For V4 it
  checked the original live balances against gas and minimum output.
  No new Sepolia transactions were sent.

### Read-only probes and build

The ordinary regression suite passed 214 tests in 37 suites. Public execution
and fork tests are opt-in and are counted separately. The privacy boundary
check and the ad-hoc signed macOS development build passed.

Public read-only checks through bundled Tor covered all six bridge quotes
and the eight pool contracts. A public proof passed on each of ETH and BSC.
Of 82 EVM DEX deployments, 54 passed swap simulation, four reached quote
only and 20 reached deployment verification only. Four checks failed twice.
The Ethereum Balancer Vault was paused, the Arbitrum LFJ pair had no quote,
and the Blast node failed through Tor for Sushi V2 and Uniswap V3. A separate
Blast PublicNode check returned HTTP 403 for both. Four further Blast
endpoints failed with HTTP 400, a Tor transport error, HTTP 404 and a
second Tor transport error. A combined chain and venue probe at
81457.rpc.thirdweb.com also failed with HTTP 403 at chain ID verification.
No endpoint change was applied. On Arbitrum, LFJ could not fill the full
0.001 ETH or 0.00001 ETH input. A partial quote stays ineligible for signing.

TRON V2 and SUN Universal Router with the explicit on-chain V2 path passed
simulation twice. Independent token and Permit2 preparation passed without
a quote. The SUN smart route service returned HTTP 403 on both attempts.
A subsequent run with `--dex-ids tron --tron-recovery` reproduced that
denial and passed a full simulation using the on-chain V2 alternative.
The service and the alternative have separate results. The alternative
keeps the SUN Universal Router, spender and slippage. The app labels it
at quote and review time. No TRON mainnet transaction was signed.

The initial Ethereum fork returned control or RPC errors. The successful
Ethereum cases used a new fork through Ethereum PublicNode over Tor.
Pausing is an upstream protocol condition. A blocked trade counts as an
execution failure even when the client correctly refuses to sign.

## 2026-11-11 baseline

The ordinary regression run including asset grouping passed 152 Swift tests in 31 suites, with
public execution tests opt-in. The source-audit tooling's 14 tests also passed.
Privacy source checks, 1,667 matching localization keys and repository-relative
documentation checks passed. Bundled Tor smoke testing verified its exit route,
the default EVM chain identity and request blocking after Tor stopped.

### Verified execution scope in November

| Area | Environment | Evidence and limits |
|---|---|---|
| TRON SunSwap V2 | Public Nile testnet, bundled Tor | TRX → test USDT, separate approval, test USDT → TRX; three solidified successful receipts and token balance changes. Uses the official Nile router, factory, wrapped TRX and explicit Nile genesis identity. |
| ETH/BSC DEX | Isolated Anvil forks of real deployments | All 15 configured ETH/BSC venues executed swaps with successful receipts and input/output balance checks, including nonzero allowance reset, exact approvals and Permit2 where required. |
| Ethereum Sepolia DEX | Public testnet, bundled Tor | Uniswap V2, V3 and V4 native-to-test-USDC and return swaps; ten transactions canonically confirmed with exact approvals, Permit2 where required, and balance checks. A TLS failure and a read timeout were recovered by original hash without duplicate sends. |
| Classic native pools | Standalone local chains, genuine upstream contracts and verifiers | All eight denominations executed deposit, complete fixture-history synchronization, offline proof, withdrawal to a separate gas-paying account and duplicate-withdrawal rejection. Pool state is freshly initialized; this does not test existing mainnet history or anonymity. |
| Stargate ETH → BSC / BSC → ETH | Isolated forks | Real USDT acquisition, exact bridge approval, source send, source balance debit and OFTSent GUID extraction. Destination remains explicitly unverified. |
| Allbridge ETH → TRON | ETH isolated fork plus read-only TRON metadata over Tor | Real source USDT acquisition, approval, send, balance debit and OFTSent GUID extraction. TRON source execution and destination delivery remain unverified. |
| Stargate Sepolia → BSC Testnet | Public testnets, bundled Tor | Official EIDs, peers, asset mapping and quote checked; test-token mint, exact approval and source send canonically confirmed. Destination was not delivered within the observation window: source had 73 confirmations against the required 2, but the required DVN had not submitted its proof. This route has not passed end-to-end acceptance. |

The ETH/BSC venue set is Curve 3pool and ETH/stETH, Balancer V3 on ETH,
and Uniswap V2/V3/V4, PancakeSwap V2/V3 and Sushi V2 on both ETH and BSC.
Other catalog networks are covered by encoding/validation regressions and
read-only probes, not by this execution matrix.

The original Balancer EIGEN fixture returned `PoolPaused`; the execution fixture
uses the on-chain-unpaused PRL/WETH pool. Paused pools now fail before quote/signing.
See the [official error index](https://github.com/balancer/balancer-v3-monorepo/blob/main/docs/error-index.md).
stETH balance checks allow at most two wei of integer share-conversion rounding;
ordinary ERC20 debits remain exact.

## Isolation and local records

All fixture keys, passwords and notes are newly generated and disposable. They
never come from the installed wallet, its data directory or Keychain. Keys and
notes remain in temporary password-encrypted vaults or the explicitly ignored
test-only credentials file. No private key, note, password or signed payload is
included in source, reports or console output.

Development fixtures, dependencies, public receipts and reports live beneath
the Git-ignored `.build/ProtocolAcceptance/` directory. The source runners and
tests are versioned; generated data is not. Treat every wallet generated for
this directory as test-only and never fund it on mainnet.

The fork gateway forwards only explicitly allowed read RPC methods through the
bundled Tor SOCKS proxy with remote DNS. Public broadcast/debug/admin methods
are rejected. Signed EVM transactions go only to literal-loopback Anvil nodes.
Loopback transport exists only in the test target; production HTTPS/Tor gates
are unchanged. Nile broadcasts use the normal Tor transport and explicit
testnet genesis validation.

Bridge source success is not destination success. Cross-fork messages are not
silently delivered by a mock relayer. Public Sepolia/BSC testnet funding and
verified protocol testnet routes remain required for public end-to-end bridge
acceptance. No mainnet funds were used.

## Reproduce local DEX and bridge-source execution

Install Anvil from the [official Foundry distribution](https://getfoundry.sh/).
Prepare the regular pinned project runtimes first. From the repository root:

~~~bash
mkdir -p .build/ProtocolAcceptance
npm install --prefix .build/ProtocolAcceptance --no-save --no-package-lock \
  --ignore-scripts --no-audit --no-fund \
  ethers@6.15.0 tronweb@6.1.0 socks-proxy-agent@8.0.5
node Tools/ProtocolAcceptance/local-forks.cjs
~~~

Keep that process running. In another terminal, use the exact
`VEIL_PROTOCOL_PORTS` path it prints:

~~~bash
node Tools/ProtocolAcceptance/check-fork-reads.cjs
VEIL_PROTOCOL_PORTS=.build/ProtocolAcceptance/fork-run-REPLACE/ports.json \
  ./Scripts/swift.sh test --filter ProtocolExecutionTests
VEIL_PROTOCOL_PORTS=.build/ProtocolAcceptance/fork-run-REPLACE/ports.json \
  VEIL_BRIDGE_EXECUTION=1 ./Scripts/swift.sh test --filter BridgeExecutionTests
~~~

Run Swift build/test commands sequentially. RPC availability, current pool state
and liquidity can change. The script rejects public writes even when a test
fails. Ctrl-C stops its own Anvil and Tor children; no system proxy/DNS changes
are made. Successful cases write public-hash-only JSON reports beside ports.json.

## Reproduce genuine privacy-pool execution

`privacy-chains.cjs` starts two standalone chains without any public upstream.
`prepare-privacy.cjs` checks the upstream ETHTornado artifact SHA256, uses the
pinned circomlib generator (`mimcsponge`, 220 rounds), deploys genuine contracts,
and installs fresh local pool state at the catalog addresses. It does not modify
public chain state or change the app's pinned deployment catalog.

The artifact comes from the [pinned Tornado CLI revision](https://github.com/tornadocash/tornado-cli/blob/378ddf8b8b92a4924037d7b64a94dbfd5a7dd6e8/build/contracts/ETHTornado.json).
Verifier fixture files contain each chain's public on-chain verifier address,
runtime bytecode and its SHA256, obtained through the read-only fork with
`export-verifiers.cjs`, which checks all four catalog pools on each chain. Use each
chain's own verifier; do not assume their deployed bytecode is identical.

~~~bash
mkdir -p .build/ProtocolAcceptance/contracts
curl -fL --output .build/ProtocolAcceptance/contracts/ETHTornado.json \
  https://raw.githubusercontent.com/tornadocash/tornado-cli/378ddf8b8b92a4924037d7b64a94dbfd5a7dd6e8/build/contracts/ETHTornado.json
node Tools/ProtocolAcceptance/privacy-chains.cjs
~~~

In a second terminal, export public verifiers from the running fork pair, then
initialize the separate standalone privacy chains:

~~~bash
VEIL_PROTOCOL_PORTS=.build/ProtocolAcceptance/fork-run-REPLACE/ports.json \
  node Tools/ProtocolAcceptance/export-verifiers.cjs
VEIL_PROTOCOL_PORTS=.build/ProtocolAcceptance/privacy-run-REPLACE/ports.json \
  VEIL_PRIVACY_CHAINS=1 \
  VEIL_PRIVACY_VERIFIER_CODE_FILE=.build/ProtocolAcceptance/contracts/verifier-code.json \
  node Tools/ProtocolAcceptance/prepare-privacy.cjs
VEIL_PROTOCOL_PORTS=.build/ProtocolAcceptance/privacy-run-REPLACE/ports.json \
  VEIL_PRIVACY_CHAINS=56 \
  VEIL_PRIVACY_VERIFIER_CODE_FILE=.build/ProtocolAcceptance/contracts/verifier-code-56.json \
  node Tools/ProtocolAcceptance/prepare-privacy.cjs
VEIL_PROTOCOL_PORTS=.build/ProtocolAcceptance/privacy-run-REPLACE/ports.json \
  VEIL_PRIVACY_EXECUTION=1 ./Scripts/swift.sh test --filter PrivacyExecutionTests
~~~

Fixture history starts at the saved initialization anchor. No historical
mainnet commitments are substituted for this fresh local tree. Tests execute
the bundled sandboxed prover, real on-chain verifier, vault authorization,
signing, archive-before-broadcast, receipt checks and balance assertions.

## Public Nile test

`create-test-wallets.cjs` creates independent test-only credentials in ignored
storage and refuses replacement. Fund only the testnet addresses in its
funding.json. `NileExecutionTests` requires the separate opt-in below; ordinary
regression tests never broadcast public transactions:

~~~bash
node Tools/ProtocolAcceptance/create-test-wallets.cjs
VEIL_NILE_EXECUTION=1 ./Scripts/swift.sh test --filter NileExecutionTests
~~~

The Nile runner records test hashes in `nile-pending.json` before broadcast.
If interrupted, inspect those hashes and the test account before archiving
the pending file. A new run refuses to spend while that file exists.
The return leg checks the exact token debit and the TRX increase after adding
back the solidified transaction fee. A missing fee fails this check.

SUN smart routing, TRON bridge-source execution, public bridge delivery and full existing-pool history acceptance remain outside
these successful execution results. Nile V2 success is not a SUN smart-router test.

## Opt-in public Sepolia and Stargate tests

The public Sepolia harness verifies the supplied funding hash, exact receiving
account, successful receipt, canonical block and at least 12 confirmations before
using the separate test key. Read-only quotes and actual execution are separate:

~~~bash
VEIL_SEPOLIA_VERIFY=1 VEIL_SEPOLIA_FUNDING_HASH=REPLACE_PUBLIC_TRANSACTION_HASH \
  ./Scripts/swift.sh test --filter SepoliaExecutionTests
VEIL_SEPOLIA_VERIFY=1 VEIL_SEPOLIA_EXECUTE=1 \
  VEIL_SEPOLIA_FUNDING_HASH=REPLACE_PUBLIC_TRANSACTION_HASH \
  ./Scripts/swift.sh test --filter SepoliaExecutionTests
~~~

Swaps use 0.0001 test ETH per initial purchase, exact token/Permit2 grants and
half of the received test USDC for the return leg. Maximum outlay is capped at
0.008 test ETH. Every successful final report requires canonical confirmations
and balance checks. A saved journal is rechecked by hash, sender, target and
canonical receipt before resuming. Completed steps are not sent again; prior
V2 completion also checks token transfer logs and historical native balances.
If the RPC rejects historical state for V2 or V3, the harness checks the exact
pinned-router calldata and canonical wrapped-native withdrawal event instead.
The report identifies which evidence was available.
An unknown or failed saved receipt blocks resumption.
Optional developer timings record only RPC method, public four-byte selector,
completion state and time in ignored local storage, never request/response bodies,
addresses, signatures or credentials. They are not part of the shipped app.

The separate Stargate harness first verifies both testnet chain IDs, on-chain
Endpoint EIDs, bidirectional TokenMessaging peers and quote. Test USDT uses the
official pinned protocol deployment, not mainnet USDT. Execution is opt-in and
capped at 0.008 test ETH:

~~~bash
VEIL_STARGATE_TESTNET=1 \
  ./Scripts/swift.sh test --filter BridgeTestnetExecutionTests
VEIL_STARGATE_TESTNET=1 VEIL_STARGATE_TESTNET_EXECUTE=1 \
  ./Scripts/swift.sh test --filter BridgeTestnetExecutionTests
~~~

The source leg sends 0.1 test USDT from Sepolia to BSC Testnet. Destination
verification discovers the OFTReceived event by source GUID, validates the
canonical destination receipt through the normal BridgeClient and checks the
receiving balance increase. A saved pending source is monitored by its original
hash without a second send. Receiving does not require test BNB; BSC-initiated
swaps or reverse transfers require separate test BNB for gas.

### Read-only receipt checks

These modes never create a signer or broadcast. They require the existing
test account metadata and completed swap journal or pending bridge record.
A missing step fails the check even if execution flags are also set.
The read-only swap check does not require the original funding receipt.
For a mined transaction with a missing direct receipt, the bridge and test
runner can retrieve block receipts from the same node. They check the
transaction hash and index, block height and hash, canonical confirmations,
execution result and protocol-specific evidence.

~~~bash
VEIL_SEPOLIA_VERIFY=1 VEIL_SEPOLIA_RECHECK=1 \
  ./Scripts/swift.sh test --filter SepoliaExecutionTests
VEIL_STARGATE_TESTNET=1 VEIL_STARGATE_RECHECK=1 VEIL_STARGATE_WAIT_SECONDS=60 \
  ./Scripts/swift.sh test --filter BridgeTestnetExecutionTests
~~~

Only in recheck mode, `VEIL_SEPOLIA_RECHECK_RPC` and
`VEIL_BSC_TESTNET_RECHECK_RPC` can select HTTPS endpoints over Tor.
The selected node sees the test queries and must pass chain ID checks.
For mined Sepolia transactions the recheck retries missing receipts up to
three times. Errors or inconsistent receipts do not trigger this retry.

With a saved test diagnostic matching the original hash, the GUID can be
used as a search hint. Setting `VEIL_STARGATE_TESTNET_INDEX=1` additionally
discloses the public source transaction hash to LayerZero Scan's testnet
index over Tor. Setting `VEIL_STARGATE_RECIPIENT_SCAN=1` instead of using
the default GUID log filter looks for token credits to the dedicated test
recipient on the selected destination RPC. That node sees the test address.
Both options exist only in the recheck test. A candidate transaction hash
cannot establish delivery without both chain receipts.

For older Stargate transfers, use a dedicated recipient with no other activity.
The recheck scans at most 128 pages of up to 50,000 blocks. It reduces
the page size for rejected ranges. After 20 pages it tries to narrow the
range using historical balances. If the node has pruned old state, the
scan continues from the first unchecked block. The recheck accepts
`VEIL_STARGATE_SCAN_FROM` as an inclusive decimal block height for resuming
a search. A scan that stops at its time or page limit cannot establish
non-delivery. The app's recent search remains limited to 2,000 blocks.
When there is no recent match, it can recheck a saved destination hash
bound to the same source. All canonical receipt checks still apply.
Set `VEIL_STARGATE_ARCHIVE_FIRST=1` to try the historical lookup before
the first page. With a matching diagnostic, `VEIL_STARGATE_PACKET_CHECK=1`
recomputes the GUID from the path and nonce and reads the destination
channel state. With `VEIL_STARGATE_PACKET_SCAN=1` the runner also searches
the [LayerZero endpoint events](https://github.com/LayerZero-Labs/LayerZero-v2/blob/main/packages/layerzero-v2/evm/protocol/contracts/interfaces/ILayerZeroEndpointV2.sol)
and matches the complete source path, nonce and receiver locally. It uses
the resulting transaction hash only as a candidate. A cleared payload
cannot establish delivery.
Stargate verification binds both pools to the catalog, checks the source
debit at shared precision, and requires an exact match between the net
amount in OFTSent and the OFTReceived credit after decimal conversion.
The test also verifies the GUID, chain, recipient, minimum and balance gain. Missing
archive data or an unrelated balance change can leave delivery unverified.

Public testnet transaction hashes and execution journals remain beneath ignored
`.build/ProtocolAcceptance/`; never publish test credentials or signed archives.
