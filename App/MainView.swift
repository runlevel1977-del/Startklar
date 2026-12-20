import SwiftUI

struct MainView: View {
    @State private var language = L10n.language

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                DevicesView()
                    .tabItem { Text(L10n.t("tab.devices")) }
                SecureBootView()
                    .tabItem { Text(L10n.t("tab.secureBoot")) }
            }
            Divider()
            HStack(spacing: 6) {
                Text(L10n.t("footer.more"))
                    .foregroundStyle(.secondary)
                Link(L10n.t("footer.link"), destination: URL(string: "https://github.com/runlevel1977-del")!)
                Spacer(minLength: 0)
            }
            .font(.caption)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .frame(minWidth: 560, minHeight: 700)
        .id(language)
        .onReceive(NotificationCenter.default.publisher(for: .startklarChanged)) { _ in
            language = L10n.language
        }
    }
}
