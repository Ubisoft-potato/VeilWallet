import SwiftUI
import WalletCore

struct LanguagePreferenceView: View {
    var compact = false
    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 12) {
            HStack {
                if !compact {
                    Label(L("settings.language.title"), systemImage: "globe")
                    Spacer()
                }
                WalletSegments(title: L("settings.language.title"),
                               selection: Binding(get: { WalletLanguage.current }, set: { WalletLanguage.select($0) }),
                               options: WalletLanguage.allCases.map { ($0, $0.name) },
                               probe: { "language.option." + $0.rawValue })
                    .frame(width: compact ? 200 : 240)
                    .interactionFrame("language.control")
            }
            if !compact {
                Text(L("settings.language.live_notice"))
                    .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
