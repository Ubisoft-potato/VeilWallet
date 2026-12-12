# Contract calls on EVM and TRON

Open **Contract call** from Assets or Discover on an EVM or TRON network. The form supports offline interface configuration, read-only requests and separately confirmed write transactions. Watch-only accounts can read but cannot sign.

## Common contracts

The picker uses the same pinned [token catalog](../Sources/WalletCore/Models/TokenCatalog.swift) as the asset list. It includes chain-specific USDT, USDC, DAI, wrapped native assets and other catalog tokens where available; TRON includes USDT, USDD, SUN and JST. Search by name, symbol or contract. Mainnet presets never appear on test networks. Check the full network and contract address before using a function.

Selecting a preset loads a **standard ERC20/TRC20 interface** with name, symbol, decimals, totalSupply, balanceOf, allowance, transfer, approve and transferFrom. This is a partial standard interface, not the complete implementation ABI. Optional metadata and boolean returns vary between deployments; load the deployment ABI for its exact outputs and additional functions.

## Loading an ABI

- **Standard token interface** is bundled and needs no network request.
- **Paste or import ABI** parses local JSON: an ABI array, a Solidity artifact's `abi`, or a TRON `abi.entrys` response. Importing does not upload the file.
- **EVM lookup** first checks the selected RPC's chain and current contract code, then queries Sourcify API v2 over Tor. Sourcify must identify the same chain/address and report a runtime match. On HTTP 403/404/429, temporary transport/server errors or an unverified record, the wallet tries a pinned independent Blockscout instance where configured. Blockscout must report a verified contract and return deployed code identical to the selected RPC; changed code, bytecode-twin substitutions and identity mismatches are rejected. A recoverable Sourcify failure permits at most one retry after a short delay using a new SOCKS isolation key; this does not guarantee a different Tor exit. No API key or direct-network fallback is used.
- **TRON lookup** requests the selected node's `wallet/getcontract` ABI over Tor after genesis and contract-code checks. A node may omit the ABI. This metadata is node supplied and is not independent source-code verification.

Proxy contracts may require a manually imported implementation ABI. The wallet never redirects the target to an implementation address. Any ABI can misdescribe what a contract actually does; inspect the full target, arguments and simulation in the transaction preview.

The interface is bound to the full selected network, endpoint and target. Changing the target or network clears the old interface and results. Changing call inputs invalidates previews. Language changes preserve the current form.

Independent Blockscout fallback is pinned for Ethereum, Sepolia, OP Mainnet, Base, Arbitrum One and Gnosis. Other EVM networks retain the bounded Sourcify retry and local import. A service denial is never replaced with a partial standard ABI and reported as a successful full lookup. ABI sources still depend on the providers having verified the requested contract.

Successful EVM lookups use an in-memory cache of at most 16 entries for one hour. Each reuse rechecks the selected RPC's chain and runtime-code fingerprint; changing the endpoint or code misses the cache. Locking clears it and prevents in-flight results from refilling it. Nothing is written to disk. The form identifies the actual provider and cache use. Only contract identifiers/code are queried, never the wallet's address or balance; a fallback discloses the same contract to the independent provider through Tor.

## Functions and values

Expand the selected function to browse, search or filter read/write functions. Selecting a row closes the browser to leave room for its parameters. Overloads retain their complete canonical signatures. Each input generates a field; booleans use a selector, and tuple/array values use nested JSON **string arrays**. For example, an `address[]` uses `["address1","address2"]`; a `(address,uint256)` uses `["address","1000000"]`. TRON address fields and nested address values use `T…` Base58 addresses, which are converted locally for ABI encoding.

Integer inputs are always **raw base units**, not human-readable token amounts. A six-decimal token's one-token amount is `1000000`. Native-asset attachment appears only for payable functions, or in advanced manual mode. Nonpayable ABI functions reject nonzero native value. Typed read results include their output names/types; raw return bytes remain available, including when typed decoding fails.

The bounded encoder/decoder supports addresses, booleans, `uint`/`int` widths, fixed/dynamic bytes, UTF-8 strings, tuples and fixed/dynamic arrays. Limits include 512 KiB ABI JSON, 512 entries, 256 functions, 32 parameters, nesting depth six and 64 array elements. Return decoding also caps visited values at 4,096 and cumulative decoded text at 1 MiB to bound malicious aliased offsets. Unsupported functions are excluded with a visible count; ambiguous signatures and selector collisions reject the interface. Invalid padding, offsets, widths and trailing return data do not become decoded values. Events, constructors, fallback/receive calls, ABI fixed-point/function types and raw-calldata signing are not supported.

Advanced manual mode retains canonical-signature plus JSON arguments. A TRON no-return setting is available for legacy void functions; it does not bypass VM success, energy, balance or transaction-review checks.

## Signing and validation

Read functions use the selected Tor-routed RPC. Writes require simulation and the existing EVM or TRON review, password and revalidation flow. ABI import, lookup or function selection never broadcasts a transaction. Simulation is not a guarantee of successful execution or a contract-security audit.

~~~bash
./Scripts/swift.sh test
.build/out/Products/Debug/VeilWallet --verify-contract-forms .build/contract-interface-ui/report.json
.build/out/Products/Debug/TorSmoke "$PWD/Vendor/Tor" --contract-interfaces
# To check TRON independently of the optional EVM ABI service:
.build/out/Products/Debug/TorSmoke "$PWD/Vendor/Tor" --tron-contract-interface
.build/out/Products/Debug/TorSmoke "$PWD/Vendor/Tor" --abi-fallback
~~~

Tests compare nested encoding/decoding against independent Ethers ABI vectors and cover malformed interfaces/results, target binding, preset isolation, Tor gating and TRON void-call simulation. The DEBUG native form check uses public watch-only burn addresses without vault access or networking. The Tor probe reads public Ethereum/TRON contracts without keys, signing or broadcasting. These checks do not establish funded write acceptance for every contract.

Sources: [Solidity ABI specification](https://docs.soliditylang.org/en/latest/abi-spec.html), [Sourcify API v2](https://docs.sourcify.dev/docs/api/), [Blockscout instance APIs](https://docs.blockscout.com/devs/apis/rpc), [Blockscout contract response implementation](https://github.com/blockscout/blockscout/blob/master/apps/block_scout_web/lib/block_scout_web/views/api/v2/smart_contract_view.ex), [TRON contract interaction](https://developers.tron.network/docs/smart-contract-interaction).
