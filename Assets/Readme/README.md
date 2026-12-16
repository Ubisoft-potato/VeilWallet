# README image provenance

The native v0.11.0 captures use offline public UI fixtures. Capture versions and image hashes are recorded in the manifest. These are not captures of a personal wallet.

- hero.svg is original vector artwork based on the [V glyph](../../Sources/VeilWallet/VeilGlyph.swift) and [wordmark](../../Sources/VeilWallet/VeilWordmark.swift) used in the native app. No external fonts, scripts or images are loaded.
- overview.png uses the native RootView with an explicit public-fixture banner and illustrative local balances/prices.
- bitcoin.png shows Bitcoin coin control with example UTXOs.
- swap.png and networks.png show the swap form and the network selector.
- bridge.png and contract.png show a fixed USDT route and a read-only USDC call using a public test account.
- transactions.png uses repeated synthetic hashes and public-fixture accounts.
- manifest.json records every shipped image's SHA256, dimensions and source scene. Each PNG also has an individual whole-file binary-review exception in the source-publication guard.

The PNG exporter converts native pixels to standard sRGB and retains image/color chunks only. EXIF and text chunks are removed. All seven screenshots were visually reviewed and checked for private-key blocks, encoded key formats, private notes, personal paths and email addresses with local OCR. Automated checks complement the public-fixture provenance; they cannot prove arbitrary secrets are absent from any image.

## Reproduce

From the repository root, after preparing the developer dependencies:

~~~bash
mkdir -p .build/readme/previews
./Scripts/swift.sh build --product VeilWallet
.build/debug/VeilWallet --render-preview .build/readme/previews/assets.png -VeilWallet.interfaceLanguage en
.build/debug/VeilWallet --render-preview .build/readme/previews/bitcoin.png --bitcoin-send-only -VeilWallet.interfaceLanguage en
~~~

Use only these explicit renderer outputs:

| Shipped file | Generated source |
|---|---|
| overview.png | readme-overview.png |
| bitcoin.png | bitcoin.coins.png |
| swap.png | dex-preview.png |
| networks.png | network-search-preview.png |
| transactions.png | transactions-preview.png |
| bridge.png | bridge-preview.png |
| contract.png | contract-preview.png |

The existing DEBUG renderer uses AppModel(previewMode: true), a published BIP39 standard vector and deterministic illustrative values. It does not open a user vault, read local transaction history, start Tor or broadcast. Preview entry points do not ship in Release.

Inspect every selected image before copying it here. No seed/backup/private-note view is included. Keep the explicit fixture label/caption, check PNG metadata and update the manifest and hash-bound audit entries after regeneration. Do not replace these files with screenshots of an actual wallet.

Source publication checks deliberately continue to reject PNG screenshots under Documentation. These specific reviewed product images live in this separate directory; no directory-wide binary exception is granted. Generated previews/caches remain ignored.

Original artwork/UI documentation uses the root [MIT license](../../LICENSE); embedded third-party asset logos retain their [artwork licenses and provenance](../../Documentation/ASSET_ARTWORK.json).
