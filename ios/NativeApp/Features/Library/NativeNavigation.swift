import SwiftUI

struct NativeRootView: View {
    @AppStorage("native.appearance") private var appearance = "System"
    @EnvironmentObject private var store: AppStore

    var body: some View {
        TabView {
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
        .preferredColorScheme(appearance == "Light" ? .light : appearance == "Dark" ? .dark : nil)
    }
}

struct SavedStoriesView: View {
    @EnvironmentObject private var store: AppStore

    private var stories: [Story] {
        store.bookmarks.values.sorted { ($0.time ?? 0) > ($1.time ?? 0) }
    }

    var body: some View {
        NavigationView {
            List {
                if stories.isEmpty {
                    Text("Stories you save will appear here.").foregroundColor(.secondary)
                }
                ForEach(Array(stories.enumerated()), id: \.element.id) { index, story in
                    StoryRow(story: story, rank: index + 1)
                }
            }
            .listStyle(.plain)
            .navigationTitle("Saved Stories")
        }
        .navigationViewStyle(.stack)
    }
}

struct SearchView: View {
    @State private var query = ""
    @State private var stories: [Story] = []
    @State private var isLoading = false
    @State private var page = 0
    @State private var hasMore = false
    @State private var errorMessage: String?
    @State private var debounceTask: Task<Void, Never>?

    private let client = HackerNewsClient()

    var body: some View {
        NavigationView {
            List {
                if let errorMessage { Text(errorMessage).foregroundColor(.red) }
                ForEach(Array(stories.enumerated()), id: \.element.id) { index, story in
                    StoryRow(story: story, rank: index + 1)
                        .onAppear {
                            if story.id == stories.last?.id && hasMore {
                                Task { await search(nextPage: true) }
                            }
                        }
                }
                if isLoading { ProgressView().frame(maxWidth: .infinity) }
                if !isLoading && !query.isEmpty && stories.isEmpty && errorMessage == nil {
                    Text("No stories found.").foregroundColor(.secondary)
                }
            }
            .listStyle(.plain)
            .navigationTitle("Search")
            .searchable(text: $query, prompt: "Search Hacker News")
            .onChange(of: query) { value in
                debounceTask?.cancel()
                debounceTask = Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    if !Task.isCancelled { await search(nextPage: false) }
                }
            }
            .onSubmit(of: .search) { debounceTask?.cancel(); Task { await search(nextPage: false) } }
        }
        .navigationViewStyle(.stack)
    }

    @MainActor
    private func search(nextPage: Bool) async {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        if !nextPage { stories = []; page = 0 }
        do {
            let response = try await client.search(normalized, page: page)
            let ids = response.hits.compactMap { Int($0.objectID) }
            stories.append(contentsOf: try await client.fetchStories(ids: ids))
            page = response.page + 1
            hasMore = page < response.nbPages
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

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
            .navigationTitle("Settings")
        }
        .navigationViewStyle(.stack)
    }
}
