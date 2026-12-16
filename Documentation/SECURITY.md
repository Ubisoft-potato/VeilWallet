# Threat model and security boundaries

This is a development preview without independent security audit or production-funds acceptance. Cryptographic, desktop, supply-chain, network and protocol review remain required.

## Protected data and intent

- Mnemonics, BIP39 passphrases, keys and passwords stay local; no application logging or network upload. Explicit backup copy has a limited clipboard-clearing policy, not protection against other software.
- RPC source IP is routed through the app's own Tor SOCKS proxy, with no direct fallback. Target domains are sent as SOCKS domain names rather than locally resolved.
- Local history, node API keys, prices and balances are encrypted.
- Signing previews show chain, complete recipient/contract, amount, nonce and fees. Only implemented structured encodings are exposed.

## Keys, vault and persistence

BIP39 uses Security randomness, SHA256 checksum, NFKD and CommonCrypto PBKDF2-HMAC-SHA512 with a bundled English list. BIP32 uses HMAC-SHA512 and Bitcoin Core libsecp256k1, rejecting invalid scalars/indices rather than nonstandard modular reduction. Pinned offline OKX/btcd code handles supported multichain encoding behind a bounded serialized C ABI with no network/file/process/logging entry or arbitrary-byte signing. Swift implements derivation policy using pinned upstream primitives.

ECDSA uses upstream deterministic nonces/low-S and randomized context blinding. RLP/Keccak/signatures are cross-checked with independent implementations. No custom cryptographic primitives are introduced.

The vault uses a random 32-byte salt, PBKDF2-HMAC-SHA256 at 600,000 rounds, random-nonce AES-256-GCM and version-bound AAD. Versions, KDF parameters and file sizes are bounded; disk input cannot choose arbitrary iteration counts. Encrypted bytes are atomically replaced, with 0700 directories/0600 files.

Explicit Complete file-protection flags returned EPERM on the tested native macOS environment; filesystem protection classes are left to the OS. App locking releases decrypted references but does not guarantee filesystem unreadability on system lock or reliable zeroization of Swift/CryptoKit/FFI/string copies. Keys remain in memory while unlocked.

Separate local metadata/transaction archives use a random non-syncing Keychain AES key. Vault/password or mnemonic recovery does not depend on that metadata key, but archives/settings do. Every signature, backup display, wallet removal and password change re-authenticates. Password rotation uses a new salt and rolls back memory state on write failure. Watch-only wallets cannot sign.

The macOS query currently targets the legacy file-based Keychain: it does not set `kSecUseDataProtectionKeychain`. Its `ThisDeviceOnly` accessibility value is therefore not a verified device-binding guarantee. `kSecAttrSynchronizable = false` disables iCloud synchronization, not operating-system migration or backup copying. Migration Assistant may transfer the file-based Keychain and wallet directory. No two-Mac non-migration acceptance test has been completed. See [Apple's macOS Keychain implementation notes](https://developer.apple.com/documentation/technotes/tn3137-on-mac-keychains).

Before broadcast, save typed intent and signed payload/XMR metadata in UUID/AAD-bound encrypted archives. Persist the broadcast attempt before the network call. Timeout/crash recovery retains unverified state and reservations; no automatic resend. A process-level single-writer lock protects the data directory. See [transaction rules](TRANSACTIONS.md).

Language is a non-sensitive app-local UserDefaults preference with no synchronization. It updates displayed text immediately while retaining forms, passwords, session state and approved previews; it never triggers signing, requoting or broadcasting. Localization only changes display text; canonical IDs/legacy state decoding, amounts, addresses, signing bytes and existing vault schemas remain stable.

## Request boundaries

~~~mermaid
flowchart LR
  UI[Native user action] --> Protocol[Protocol and chain validation]
  Protocol --> Gate[Unlocked and Tor ready]
  Gate --> Curl[CPrivacyTransport libcurl]
  Curl -->|Loopback SOCKS5 with remote DNS| Tor[Bundled Tor process]
  Tor --> Relay[Tor relays]
  Relay --> RPC[HTTPS RPC]
~~~

No URLSession, WebView, WebSocket, remote images or telemetry SDK. libcurl fixes a random loopback socks5h port, clears NOPROXY, disables netrc/HTTP/redirects, verifies certificates/hostnames, requires TLS ≥1.2 and bounds responses/timeouts. Any failed option setup blocks the request.

SecureTransport trust evaluation can cause system trustd certificate fetches. Before global initialization, the app requires OpenSSL/LibreSSL and explicit bundled Mozilla roots, without native CA/AIA/online OCSP/CRL. Missing intermediates or unavailable backend fail closed. Roots require release updates. Future macOS implementations still need system-level capture validation.

obfs4 bridge endpoints accept literal IP/port only, preventing pre-bootstrap hostname DNS. Bridges remain process-local.

Tor runs ClientOnly on a random loopback SOCKS port, without ControlPort/DNSPort/TransPort, with SafeSocks/SafeLogging/IsolateSOCKSAuth. Only its own 100% bootstrap opens the gate. Exit/lock/sleep closes the gate and cancels requests. Guard/consensus state is retained to avoid unnecessary guard changes. Raw Tor logs/exit IPs are not application logs.

### Request pacing and recovery

Each open gate has a shared in-memory scheduler keyed by HTTPS hostname. Only request counts and timing/error state are retained. The scheduler never shares results or changes SOCKS credentials. Closing or reopening the gate cancels active transfers and invalidates queued requests. Read requests to the same host start at least 350 ms apart with at most two in flight. During recovery only one read may probe the host. For 30 seconds after a 429 cooldown, reads to that host start at least one second apart and run one at a time. Separate hosts can progress independently.

Ordinary JSON reads may reuse a live HTTPS connection via the same Tor proxy. The pool requires the same gate generation, transport instance, host and exact SOCKS isolation bytes. It retains at most 16 idle curl handles and rejects reuse after 12 seconds idle. A handle has one owner during a transfer. Each successful transfer resets curl options before releasing request buffers. The next request reapplies the complete proxy, trust, protocol and timeout policy. Failed HTTP/transport transfers discard the handle. Destroying a transport drops its idle handles. Closing or reopening the gate clears the pool and rejects old returns. Signed broadcasts, unclassified POSTs, managed ABI lookups and local Monero requests never use this pool. Reports count completed reads and connection reuse without logging identifiers.

HTTP 408, 429, 502, 503 and 504 start a shared cooldown. The delay doubles from 2 to 64 seconds on consecutive failures. A longer Retry-After value from libcurl takes precedence up to 24 hours in this session. Matching JSON-RPC throttle errors are recognized even under HTTP 200. For a mixed batch with valid unique response IDs, preserve good results, stop the next balance batch and apply host cooldown. Only a full set of matched throttle errors is eligible for transport replay. An ordinary range or contract error stays with the protocol adapter. Reads queue for up to 15 seconds per attempt. A read may retry once after a short delay within a 60-second retry window, including a short timeout or an empty or interrupted receive. In-flight curl timeouts still apply separately. The ABI lookup manages its own attempts. No certificate, proxy or HTTP 403 failure triggers a transport retry.

POSTs require explicit read classification. The transport never queues signed broadcasts for later transmission or retries them, including after an ambiguous response. During cooldown a submission is rejected locally. Keep the saved hash and check the original transaction before deciding on any further action. Long cooldowns fail promptly. No automatic RPC rotation, Tor restart or direct connection is used.

The optional BTC and Aptos balance services require an explicit saved selection per network. A service can link addresses queried through it and can misreport balances even after passing identity checks. Only portfolio reads use that selection. Saving the regular RPC clears it. Cached balances are keyed to the service used. The Ethereum recovery control changes the full Ethereum RPC, including transaction requests.

Bitcoin coin control queries the selected transaction RPC for the current
address. Only the freeze list (mainnet outpoints) is saved to encrypted local
settings. Selection and estimates live in the open send sheet. Freezes block
new uses of an output, including spending change for CPFP. A freeze does
not invalidate a prior signature, follow the seed to another Mac, or
prove that an output remains unspent.

### Monero exception

[MONERO.md](MONERO.md) documents fixed local Digest RPC plus an official monero-wallet-rpc process using SOCKS4a to a v3 onion daemon. Kernel sandbox rules deny network/Mach access except local wallet RPC inbound and the selected Tor port outbound; no-dns is enabled. No remote wallet RPC, scan-key upload or direct fallback exists. Secrets cross local RPC and encrypted cache only. Same-user malware remains outside protection. Source checks, proxy forwarding and kernel-port tests do not constitute a full packet-capture audit.

### Offline proof helper

[BRIDGES_PRIVACY.md](BRIDGES_PRIVACY.md) describes a separate bundled Node process. Random Classic notes live in the password vault, not mnemonic derivation, and survive wallet removal. Secrets use stdin, never RPC/argv/logs. Its kernel sandbox denies networking, extra execution and user-file content access/writes; only runtime/system resources, random device and required ancestor metadata are allowed. Native addons are disabled; two-worker/timeout/I/O bounds apply; lock/cancel terminates it.

Deposit self-tests use public test notes, never private commitment/nullifier pairs. Withdrawal downloads full pool events, checks roots/unspent/public inputs/verifier and requires a separate gas-paying signer. Timing/gas/behavior can still link deposits and withdrawals. Only verified canonical failed/cancelled results permit re-authenticated release of matching note sending records; the note remains.

## Protocol boundaries

- Network formats/paths are independent; a Solana key cannot become an EVM signer. Fresh previews expire after 90 seconds. Rebroadcast uses identical archived signatures, with password/account/state/expiry checks, not a new payment.
- EVM/BTC/LTC/TRON/Solana/Sui/Aptos/Starknet/Polkadot validate supported chain identities. Cosmos checks denomination and fixed sending chain ID/key/sequence. TON/NEAR/Stacks/Cardano/EOS/WAX balance trust depends on configured mainnet endpoints; sending is unavailable. All balances depend on nodes, not light-client proofs.
- EOS/WAX permission keys and Starknet public keys are not receive account names/contracts. Manual binding is local metadata, not proof of signing control.
- EVM fees distinguish Legacy/EIP-1559. Priority-fee fallback requires explicit method-not-found, never rate-limit/network errors. OP/Scroll/Mantle ABI and additional fees are checked/re-read. Local 20% buffers are not protocol-enforced caps. Unknown OP versions block; unsupported L2 additions are disclosed. ETHW also verifies genesis because chain ID 10001 is shared with smartBCH testnet.
- Generic contracts accept typed bounded calls, not raw calldata/arbitrary RPC/DApp signing. Simulation can still authorize a malicious contract and does not guarantee future success.
- TRON DEX deadlines remain independent from Permit2 authorization expiry. Exact-amount Permit2 renewals last 30 minutes and require separate confirmation; five-minute swap deadlines are not shortened to fit old allowances. Network checks, password/key derivation and broadcast each recheck timing, requiring two minutes remaining. Signed swap expiry precedes the contract deadline by at least 15 seconds, within the ordinary three-minute TAPOS lifetime. Failed or stale swaps are never resent automatically.
- TRON authorization preparation keeps no market quote during reset/token/Permit2 confirmations. Automatic work checks the original saved hash only; solidified execution success with matching account/network/call is required before presenting the next approval. Each signature requires its own review/password. Checks can be paused, time out after ten minutes per approval and never rebroadcast. Wallet/profile/network/session changes cancel the flow. A fresh quote and separate swap review follow all prerequisites; changed allowances return to preparation.
- [ABI interfaces](CONTRACTS.md) are bound to the selected network/endpoint/contract and never redirect proxy targets. Local import stays offline. Explicit EVM lookup checks chain/code through the selected RPC, then sends contract identifiers through Tor to Sourcify and, on recoverable failure, a pinned independent Blockscout instance where configured. Blockscout must report verified code matching the selected RPC. Requests never contain wallet addresses/balances. A bounded in-memory cache rechecks chain/code on reuse and clears on lock; in-flight requests cannot refill a cleared cache. TRON node ABI lookup uses its selected Tor-routed RPC. ABI metadata is not a contract audit, and node-supplied TRON ABI is not independent verification.
- EVM DEX uses fixed deployments/local encoding without a remote aggregator. SUN's Tor-based routing service learns pair/amount; local policy rejects unknown commands/hooks/referral fees and fixes recipient/minimum output. Exact token and Permit2 approvals are separate. See [DEX limits](DEX.md).
- Bridges use fixed USDT routes and dual-chain GUID/recipient/amount verification. An explicit recent-delivery lookup shares the public GUID with the chosen EVM destination RPC. A matching log alone cannot mark a delivery verified. Source confirmation is not delivery. Allbridge proportional slippage is not an absolute minimum. USDT administrators/upgrades/freeze and message execution remain risks.
- LTC validates mainnet/checksum/witness rules and MWEB public points. Old 3… prefixes cannot establish chain intent; equivalent M… is queried. MWEB derivation uses pinned BLAKE3/libsecp256k1; no public balance/scan-key service or MWEB send is implemented.

## Asset and session privacy

Default idle lock is 30 minutes, configurable 1–120; switching apps keeps the session, while secret views hide content. ContinuousClock and activation/interaction/10-second checks enforce expiry; background refresh does not extend it. Sleep/manual lock/exit stop Tor, Monero, proofs and pending requests.

After unlock/Tor, automatic queries use configured scope and at most eight concurrent balance tasks with a per-host limit of two. EVM batch reads are restricted to a single chain, wallet, endpoint and address. Only derived/bound addresses and configured tokens are queried; no address set is uploaded to an indexer. Nodes still learn queried addresses. XMR full scan is manual; MWEB public queries are prohibited.

Token identities pin chain/contract/decimals; mismatches block numeric display. Issued/bridged/legacy identities stay distinct. Failed queries retain timestamps and stale values rather than zero. Wallet/node/account changes cancel old scans. Icons are bundled from pinned sources, not downloaded at runtime.

USD quotes use fixed coins.llama.fi identifiers plus manually added token contracts, without wallet address/balance/ID. Timing/contracts remain visible to the price provider; separate random isolation is used. BigUInt performs local valuation. Invalid/low-confidence/stale/future values are rejected/labeled. Quotes never enter signing/fee/balance authority.

## Outside protection

Public transaction graphs, same-address cross-chain linkage, amount/timing/fingerprints, node queries, global correlation, colluding Tor relays and recognition of Tor use remain possible. A compromised OS, same-user malware, accessibility/capture/keylogging software, swap/diagnostics/backups and binary/library replacement are outside the model.

Gatekeeper, notarization, Apple services and other apps are not routed/controlled here. No system VPN/DNS change is made. Random ports and child-process ownership reduce accidental collisions, not hostile-user isolation.

The kill switch is application-level fail-closed gating/cancellation, not a system firewall. libcurl cancellation can have scheduling delay. Already sent transactions cannot be recalled.

## Outstanding acceptance

Independent cryptographic/network review; cross-version DNS/TLS/process capture; crash/sleep/proxy failure matrix; hardware signing; memory protection; independent simulations/allowance risk controls; complete remaining protocols/L2 fees; full production-funds acceptance; full XMR recovery; Developer ID/notarization; reproducible builds and supply-chain/redistribution review remain outstanding. [Protocol execution acceptance](PROTOCOL_ACCEPTANCE.md) documents the narrower local-chain and public Nile results and remaining bridge-delivery gaps.
