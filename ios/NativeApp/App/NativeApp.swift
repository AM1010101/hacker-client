import SwiftUI

@main
struct HackerClientNativeApp: App {
    @StateObject private var store = AppStore()
    @StateObject private var account = AccountStore()

    var body: some Scene {
        WindowGroup {
            NativeRootView()
                .environmentObject(store)
                .environmentObject(account)
        }
    }
}

@MainActor
final class AppStore: ObservableObject {
    @Published var selectedFeed: FeedKind = .top
    @Published private(set) var feedStates: [FeedKind: FeedState] = [:]
    @Published private(set) var bookmarks: [Int: Story] = [:]
    @Published private(set) var visibleFeeds: Set<FeedKind> = Set(FeedKind.allCases)

    private let client = HackerNewsClient()
    private let pageSize = 20

    init() {
        if let data = UserDefaults.standard.data(forKey: "native.bookmarks"),
           let saved = try? JSONDecoder().decode([Story].self, from: data) {
            bookmarks = Dictionary(uniqueKeysWithValues: saved.map { ($0.id, $0) })
        }
        if let savedFeeds = UserDefaults.standard.stringArray(forKey: "native.visibleFeeds") {
            visibleFeeds = Set(savedFeeds.compactMap(FeedKind.init(rawValue:)))
            visibleFeeds.insert(.top)
        }
    }

    var stories: [Story] { feedStates[selectedFeed]?.stories ?? [] }
    var isLoading: Bool { feedStates[selectedFeed]?.isLoading ?? false }
    var errorMessage: String? { feedStates[selectedFeed]?.errorMessage }

    func select(_ feed: FeedKind) async {
        selectedFeed = feed
        await loadFeed(refresh: feedStates[feed]?.stories.isEmpty ?? true)
    }

    func loadFeed(refresh: Bool) async {
        var state = feedStates[selectedFeed] ?? FeedState()
        guard !state.isLoading else { return }
        state.isLoading = true
        state.errorMessage = nil
        feedStates[selectedFeed] = state
        let feed = selectedFeed

        defer {
            var finished = feedStates[feed] ?? FeedState()
            finished.isLoading = false
            feedStates[feed] = finished
        }
        do {
            if refresh || (state.ids.isEmpty && state.stories.isEmpty) {
                state.stories = []
                state.nextIndex = 0
                if feed == .launch || feed == .arxiv {
                    state.searchPage = 0
                    state.hasMoreSearchPages = true
                    let response = try await client.themedStories(feed == .launch ? "Launch HN" : "arxiv.org", page: 0)
                    state.ids = filteredIDs(response.hits, for: feed)
                    state.hasMoreSearchPages = response.page + 1 < response.nbPages
                    state.searchPage = 1
                } else {
                    state.ids = try await client.fetchFeedIDs(feed)
                }
            } else if feed == .launch || feed == .arxiv,
                      state.nextIndex >= state.ids.count,
                      state.hasMoreSearchPages {
                let response = try await client.themedStories(feed == .launch ? "Launch HN" : "arxiv.org", page: state.searchPage)
                state.ids.append(contentsOf: filteredIDs(response.hits, for: feed))
                state.hasMoreSearchPages = response.page + 1 < response.nbPages
                state.searchPage += 1
            }
            let end = min(state.nextIndex + pageSize, state.ids.count)
            guard state.nextIndex < end else {
                feedStates[feed] = state
                return
            }
            let page = Array(state.ids[state.nextIndex..<end])
            let loaded = try await client.fetchStories(ids: page)
            state.stories.append(contentsOf: loaded)
            state.nextIndex = end
            feedStates[feed] = state
        } catch {
            state.errorMessage = error.localizedDescription
            feedStates[feed] = state
        }
    }

    func toggleBookmark(_ story: Story) {
        if bookmarks[story.id] == nil { bookmarks[story.id] = story }
        else { bookmarks.removeValue(forKey: story.id) }
        let saved = bookmarks.values.sorted { ($0.time ?? 0) > ($1.time ?? 0) }
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: "native.bookmarks")
        }
    }

    func setFeed(_ feed: FeedKind, visible: Bool) {
        guard feed != .top else { return }
        if visible { visibleFeeds.insert(feed) }
        else { visibleFeeds.remove(feed) }
        UserDefaults.standard.set(visibleFeeds.map(\.rawValue), forKey: "native.visibleFeeds")
    }

    private func filteredIDs(_ hits: [AlgoliaHit], for feed: FeedKind) -> [Int] {
        hits.compactMap { hit in
            guard let id = Int(hit.objectID) else { return nil }
            if feed == .launch {
                return hit.title?.localizedCaseInsensitiveContains("Launch HN") == true ? id : nil
            }
            return hit.url?.host?.localizedCaseInsensitiveContains("arxiv.org") == true ? id : nil
        }
    }
}

struct FeedState {
    var ids: [Int] = []
    var stories: [Story] = []
    var nextIndex = 0
    var searchPage = 0
    var hasMoreSearchPages = true
    var isLoading = false
    var errorMessage: String?
}

struct FeedRootView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        NavigationView {
            List {
                if let error = store.errorMessage {
                    Text(error).foregroundColor(.red)
                }
                ForEach(Array(store.stories.enumerated()), id: \.element.id) { index, story in
                    StoryRow(story: story, rank: index + 1)
                        .onAppear {
                            if story.id == store.stories.last?.id {
                                Task { await store.loadFeed(refresh: false) }
                            }
                        }
                }
                if store.isLoading && store.stories.isEmpty {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .listStyle(.plain)
            .navigationTitle("Hacker Client")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Menu {
                        ForEach(FeedKind.allCases.filter { store.visibleFeeds.contains($0) || $0 == .top }) { feed in
                            Button(feed.title) { Task { await store.select(feed) } }
                        }
                    } label: {
                        Label(store.selectedFeed.title, systemImage: "line.3.horizontal.decrease")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    HStack {
                        NavigationLink(destination: SubmitStoryView()) {
                            Image(systemName: "square.and.pencil")
                        }
                        Button {
                            Task { await store.loadFeed(refresh: true) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .disabled(store.isLoading)
                    }
                }
            }
            .refreshable { await store.loadFeed(refresh: true) }
        }
        .navigationViewStyle(.stack)
        .task { await store.loadFeed(refresh: true) }
    }
}

struct StoryRow: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountStore
    let story: Story
    let rank: Int
    @State private var voteError: String?
    @State private var showAccount = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            NavigationLink(destination: StoryOpeningView(story: story)) {
                Text("\(rank). \(story.title)")
                    .font(.body)
                    .multilineTextAlignment(.leading)
                    .foregroundColor(.primary)
            }
            HStack(spacing: 8) {
                Text("▲ \(story.score ?? 0)")
                Text("by \(story.by ?? "unknown")")
                Text(story.time.map { Date(timeIntervalSince1970: TimeInterval($0)).formatted(.relative(presentation: .named)) } ?? "")
                Spacer(minLength: 4)
                Button {
                    guard account.isSignedIn else { showAccount = true; return }
                    Task {
                        do { _ = try await account.toggleVote(itemID: story.id) }
                        catch { voteError = error.localizedDescription }
                    }
                } label: {
                    Image(systemName: account.votedIDs.contains(story.id) ? "arrow.up.circle.fill" : "arrow.up.circle")
                        .foregroundColor(account.votedIDs.contains(story.id) ? .orange : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(account.votedIDs.contains(story.id) ? "Undo upvote" : "Upvote")
                NavigationLink(destination: DiscussionView(story: story)) {
                    Label("\(story.descendants ?? 0)", systemImage: "text.bubble")
                }
                .buttonStyle(.plain)
                Button { store.toggleBookmark(story) } label: {
                    Image(systemName: store.bookmarks[story.id] == nil ? "bookmark" : "bookmark.fill")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(store.bookmarks[story.id] == nil ? "Save story" : "Remove saved story")
            }
            .font(.caption)
            .foregroundColor(.secondary)
        }
        .padding(.vertical, 5)
        .alert("Vote failed", isPresented: Binding(get: { voteError != nil }, set: { if !$0 { voteError = nil } })) {
            Button("OK", role: .cancel) { voteError = nil }
        } message: { Text(voteError ?? "Please try again.") }
        .sheet(isPresented: $showAccount) {
            NavigationView { AccountView() }.environmentObject(account)
        }
    }
}

private struct StoryOpeningView: View {
    let story: Story
    @AppStorage("native.storyOpening") private var opening = "Reader"

    var body: some View {
        if story.isTextPost || story.url == nil {
            DiscussionView(story: story)
        } else if opening == "Original site" {
            ExternalStoryView(story: story)
        } else {
            ReaderView(story: story)
        }
    }
}

private struct ExternalStoryView: View {
    let story: Story
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "safari").font(.largeTitle)
            Text("Open the original story")
            Button("Open in browser") { if let url = story.url { openURL(url) } }
        }
        .navigationTitle(story.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
