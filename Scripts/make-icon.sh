#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
dest=.build/branding
mkdir -p "$dest"
swiftc -module-cache-path "$PWD/.build/icon-module-cache" Sources/VeilWallet/VeilGlyph.swift Scripts/make-icon.swift -o "$dest/make-icon"
"$dest/make-icon" "$dest/Veil.iconset"
iconutil -c icns "$dest/Veil.iconset" -o "$dest/AppIcon.icns"
cp "$dest/AppIcon.icns" Configuration/AppIcon.icns
