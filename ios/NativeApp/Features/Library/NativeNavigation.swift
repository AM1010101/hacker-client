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
    @State private var requestID = 0

    private let client = HackerNewsClient()

    var body: some View {
        NavigationView {
            List {
                if let errorMessage { Text(errorMessage).foregroundColor(.red) }
                ForEach(Array(stories.enumerated()), id: \.element.id) { index, story in
                    StoryRow(story: story, rank: index + 1)
                        .onAppear {
                            if story.id == stories.last?.id && hasMore {
                                Task { await search(nextPage: true, requestID: requestID) }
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
                requestID += 1
                let currentRequestID = requestID
                stories = []
                page = 0
                hasMore = false
                errorMessage = nil
                isLoading = false
                guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                debounceTask = Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    if !Task.isCancelled { await search(nextPage: false, requestID: currentRequestID) }
                }
            }
            .onSubmit(of: .search) {
                debounceTask?.cancel()
                requestID += 1
                let currentRequestID = requestID
                Task { await search(nextPage: false, requestID: currentRequestID) }
            }
        }
        .navigationViewStyle(.stack)
    }

    @MainActor
    private func search(nextPage: Bool, requestID: Int) async {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return }
        if nextPage {
            guard !isLoading, hasMore else { return }
        }
        isLoading = true
        errorMessage = nil
        defer { if requestID == self.requestID { isLoading = false } }
        do {
            let requestedPage = nextPage ? page : 0
            let response = try await client.search(normalized, page: requestedPage)
            guard requestID == self.requestID, normalized == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            let ids = response.hits.compactMap { Int($0.objectID) }
            let loaded = try await client.fetchStories(ids: ids)
            guard requestID == self.requestID, normalized == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            if nextPage { stories.append(contentsOf: loaded) }
            else { stories = loaded }
            page = response.page + 1
            hasMore = page < response.nbPages
        } catch {
            if requestID == self.requestID { errorMessage = error.localizedDescription }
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
