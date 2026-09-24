import SwiftUI

import SwiftUI

struct NativeRootView: View {
    @AppStorage("native.appearance") private var appearance = "System"
    @EnvironmentObject private var store: AppStore

    var body: some View {
        TabView {
            Group {
                FeedRootView()
                    .tabItem { Label("Feeds", systemImage: "list.number") }
                if store.showSavedTab {
                    SavedStoriesView()
                        .tabItem { Label("Saved", systemImage: "bookmark") }
                }
                SearchView()
                    .tabItem { Label("Search", systemImage: "magnifyingglass") }
                if store.showOfflineTab {
                    OfflineView()
                        .tabItem { Label("Offline", systemImage: "arrow.down.circle") }
                }
                SettingsView()
                    .tabItem { Label("Settings", systemImage: "gearshape") }
            }
        }
        .tint(Color(red: 0.0, green: 0.25, blue: 0.5))
        .preferredColorScheme(appearance == "Light" ? .light : appearance == "Dark" ? .dark : nil)
    }
}

extension View {
    @ViewBuilder
    func avoidTabBarOverlap() -> some View {
        if #available(iOS 26.0, *) {
            safeAreaInset(edge: .bottom, spacing: 0) {
                Color(uiColor: .systemBackground)
                    .frame(height: 84)
                    .accessibilityHidden(true)
            }
        } else {
            self
        }
    }
}
