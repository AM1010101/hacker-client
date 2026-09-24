import SwiftUI

struct SettingsView: View {
    @AppStorage("native.appearance") private var appearance = "System"
    @AppStorage("native.storyOpening") private var storyOpening = "Reader"
    @EnvironmentObject private var store: AppStore

    var body: some View {
        NavigationView {
            Form {
                Section("Appearance") {
                    Picker("Theme", selection: $appearance) {
                        Text("System").tag("System")
                        Text("Light").tag("Light")
                        Text("Dark").tag("Dark")
                    }
                }
                Section("Open stories") {
                    Picker("Story destination", selection: $storyOpening) {
                        Text("Reader").tag("Reader")
                        Text("Original site").tag("Original site")
                    }
                }
                Section("Account") {
                    NavigationLink("Hacker News account") { AccountView() }
                }
                Section("Feed") {
                    ForEach(FeedKind.allCases.filter { $0 != .top }) { feed in
                        Toggle(feed.title, isOn: Binding(
                            get: { store.visibleFeeds.contains(feed) },
                            set: { store.setFeed(feed, visible: $0) }
                        ))
                    }
                    Text("Top is always available. Pull down on a feed to refresh current stories and reply counts.")
                        .font(.footnote).foregroundColor(.secondary)
                    Toggle("Saved tab", isOn: Binding(get: { store.showSavedTab }, set: store.setSavedTabVisible))
                    Toggle("Offline tab", isOn: Binding(get: { store.showOfflineTab }, set: store.setOfflineTabVisible))
                }
            }
            .nativeTabBarBackground()
            .navigationTitle("Settings")
        }
        .navigationViewStyle(.stack)
    }
}
