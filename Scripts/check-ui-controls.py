"""Flag native controls introduced outside the shared macOS control views."""
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parents[1] / "Sources" / "VeilWallet"
rules = [
    (r"\b(?:Picker|Menu|NSPopUpButton|NSComboBox)\s*[(\{]", set()),
    (r"\b(?:TextEditor|SecureField)\s*\(", {"WalletChoice.swift"}),
    (r"\bTextField\s*\(", {"WalletChoice.swift", "TradeControls.swift"}),
    (r"\bNSTextField\s*\(", {"MnemonicInputGrid.swift", "WalletChoice.swift"}),
    (r"\bNSSecureTextField\s*\(", {"MnemonicInputGrid.swift"}),
    (r"\.(?:buttonStyle|textFieldStyle)\(\.(?:borderedProminent|bordered|roundedBorder)\)", set()),
    (r"\.(?:toggleStyle|pickerStyle|menuStyle)\(", {"Theme.swift"}),
]
errors = []
for path in sorted(root.rglob("*.swift")):
    source = path.read_text(encoding="utf-8")
    for pattern, allowed in rules:
        if path.name in allowed:
            continue
        for match in re.finditer(pattern, source):
            line = source.count("\n", 0, match.start()) + 1
            errors.append(f"{path.name}:{line} use the shared wallet controls")
    if path.name in {"RootView.swift", "WalletSheets.swift"} and ".walletControls()" not in source:
        errors.append(f"{path.name} is missing the shared control styles")
if errors:
    sys.exit("\n".join(errors))
print("Wallet control style checks passed")
