import SwiftUI
import WalletCore

struct WalletExperienceSettings: View {
    @EnvironmentObject private var model: AppModel
    private func preference<Value>(_ key: WritableKeyPath<WalletPreferences, Value>) -> Binding<Value> {
        Binding(get: { model.preferences[keyPath: key] }, set: { value in
            Task { await model.setPreferences { $0[keyPath: key] = value } }
        })
    }

    private func minuteChoice(_ minutes: Int) -> (Int, String, String) {
        (minutes, String(minutes), L("message.0_minutes", minutes))
    }
    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 18) {
                Label(L("message.auto_lock_and_asset_updates"), systemImage: "lock.clock").font(.system(size: 17, weight: .medium))
                HStack {
                    Label(L("message.lock_after_inactivity"), systemImage: "lock.clock")
                    Spacer()
                    WalletChoiceField(title: L("message.lock_timeout"),
                                      value: preference(\.autoLockMinutes),
                                      choices: WalletPreferences.lockIntervals.map(minuteChoice), showTitle: false).frame(width: 160)
                }
                Text(L("message.default_30_minutes_switching_apps_does_not_lock_immediately_user")).font(.system(size: 12)).foregroundStyle(.secondary).lineSpacing(4)
                Divider()
                Toggle(L("message.discover_and_refresh_assets_automatically_after_unlock_and_tor_connection"), isOn: preference(\.autoRefreshAssets))
                HStack {
                    WalletChoiceField(title: L("message.query_scope"),
                                      value: preference(\.scanScope),
                                      choices: AssetScanScope.allCases.map { ($0, $0.rawValue, $0.label) })
                    WalletChoiceField(title: L("message.refresh_interval"),
                                      value: preference(\.refreshMinutes),
                                      choices: [1, 5, 10, 15].map(minuteChoice))
                }
                Text(L("message.queries_native_assets_and_bundled_or_manually_added_tokens_showing")).font(.system(size: 12)).foregroundStyle(.secondary).lineSpacing(4)
                Divider()
                Toggle(L("message.fetch_usd_prices_via_tor"), isOn: preference(\.fetchUSDPrices))
                Text(L("message.defillama_prices_refresh_every_5_minutes_bundled_assets_use_a")).font(.system(size: 12)).foregroundStyle(.secondary).lineSpacing(4)
            }.disabled(model.busy)
        }
    }
}
