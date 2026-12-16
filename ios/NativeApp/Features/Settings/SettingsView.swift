import SwiftUI

struct SettingsView: View {
    @AppStorage("native.appearance") private var appearance = "System"
    @AppStorage("native.storyOpening") private var storyOpening = "Reader"
    @AppStorage("native.didTour") private var didTour = false
    @EnvironmentObject private var store: AppStore

    var body: some View {
        NavigationView {
            Form {
                Section("Getting started") {
                    Button("Replay the welcome tour") { didTour = false }
                }
                Section("Appearance") {
                    Picker("Theme", selection: $appearance) {
                        Text("System").font(.body).tag("System")
                        Text("Light").font(.body).tag("Light")
                        Text("Dark").font(.body).tag("Dark")
                    }
                    .font(.body)
                }
                Section("Open stories") {
                    Picker("Story destination", selection: $storyOpening) {
                        Text("Reader").font(.body).tag("Reader")
                        Text("Original site").font(.body).tag("Original site")
                    }
                    .font(.body)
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
            .navigationTitle("Settings")
        }
        .navigationViewStyle(.stack)
    }
}
