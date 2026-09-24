import SwiftUI

@main
struct HackerClientNativeApp: App {
    @StateObject private var store = AppStore()
    @StateObject private var account = AccountStore()
    @StateObject private var offline = OfflineSnapshotManager()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            NativeRootView()
                .environmentObject(store)
                .environmentObject(account)
                .environmentObject(offline)
                .task { await account.restoreSession() }
                .onChange(of: scenePhase) { phase in
                    if phase != .active { offline.pauseForBackground() }
                }
        }
    }
}

@MainActor
final class AppStore: ObservableObject {
    @Published var selectedFeed: FeedKind = .top
    @Published private(set) var lastStandardFeed: FeedKind = .top
    @Published private(set) var feedStates: [FeedKind: FeedState] = [:]
    @Published private(set) var storiesByID: [Int: Story] = [:]
    @Published private(set) var bookmarkedIDs: Set<Int> = []
    @Published private(set) var visibleFeeds: Set<FeedKind> = Set(FeedKind.allCases)
    @Published private(set) var showSavedTab = true
    @Published private(set) var showOfflineTab = true
    @Published private(set) var scrollAnchors: [FeedKind: Int] = [:]

    private let client: HackerNewsClient
    private let database: NativeDatabase
    private let pageSize = 20

    init(client: HackerNewsClient = HackerNewsClient(), database: NativeDatabase = .shared) {
        self.client = client
        self.database = database
        let savedStories = database.bookmarks()
        storiesByID = Dictionary(uniqueKeysWithValues: savedStories.map { ($0.id, $0) })
        bookmarkedIDs = Set(savedStories.map(\.id))
        if let value = UserDefaults.standard.string(forKey: "native.lastStandardFeed"),
           let feed = FeedKind(rawValue: value), feed != .launch && feed != .arxiv {
            lastStandardFeed = feed
        }
        if let savedFeeds = UserDefaults.standard.stringArray(forKey: "native.visibleFeeds") {
            visibleFeeds = Set(savedFeeds.compactMap(FeedKind.init(rawValue:)))
            visibleFeeds.insert(.top)
        } else {
            visibleFeeds = Set(FeedKind.allCases)
        }
        showSavedTab = UserDefaults.standard.object(forKey: "native.showSaved") as? Bool ?? true
        showOfflineTab = UserDefaults.standard.object(forKey: "native.showOffline") as? Bool ?? true
    }

    var stories: [Story] {
        feedStates[selectedFeed]?.storyIDs.compactMap { storiesByID[$0] } ?? []
    }
    var bookmarks: [Int: Story] {
        Dictionary(uniqueKeysWithValues: bookmarkedIDs.compactMap { id in storiesByID[id].map { (id, $0) } })
    }
    var isLoading: Bool { feedStates[selectedFeed]?.isLoading ?? false }
    var errorMessage: String? { feedStates[selectedFeed]?.errorMessage }

    func select(_ feed: FeedKind) async {
        selectedFeed = feed
        if feed != .launch && feed != .arxiv {
            lastStandardFeed = feed
            UserDefaults.standard.set(feed.rawValue, forKey: "native.lastStandardFeed")
        }
        await loadFeed(refresh: feedStates[feed]?.storyIDs.isEmpty ?? true)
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
            if refresh || (state.ids.isEmpty && state.storyIDs.isEmpty) {
                state.storyIDs = []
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
            loaded.forEach(upsertStory)
            state.storyIDs.append(contentsOf: loaded.map(\.id))
            state.nextIndex = end
            feedStates[feed] = state
        } catch {
            state.errorMessage = error.localizedDescription
            feedStates[feed] = state
        }
    }

    func toggleBookmark(_ story: Story) {
        if bookmarkedIDs.contains(story.id) {
            bookmarkedIDs.remove(story.id)
            database.removeBookmark(id: story.id)
        } else {
            upsertStory(story)
            bookmarkedIDs.insert(story.id)
            if let current = storiesByID[story.id] { database.saveBookmark(current) }
        }
    }

    func upsertStory(_ story: Story) {
        storiesByID[story.id] = story
        if bookmarkedIDs.contains(story.id) {
            database.saveBookmark(story)
        }
    }

    func incrementReplyCount(for storyID: Int) {
        guard var story = storiesByID[storyID] else { return }
        story.descendants = (story.descendants ?? 0) + 1
        storiesByID[storyID] = story
        if bookmarkedIDs.contains(storyID) {
            database.saveBookmark(story)
        }
    }

    func story(for id: Int) -> Story? { storiesByID[id] }

    func setFeed(_ feed: FeedKind, visible: Bool) {
        guard feed != .top else { return }
        if visible { visibleFeeds.insert(feed) }
        else { visibleFeeds.remove(feed) }
        UserDefaults.standard.set(visibleFeeds.map(\.rawValue), forKey: "native.visibleFeeds")
    }

    func setSavedTabVisible(_ visible: Bool) {
        showSavedTab = visible
        UserDefaults.standard.set(visible, forKey: "native.showSaved")
    }

    func setOfflineTabVisible(_ visible: Bool) {
        showOfflineTab = visible
        UserDefaults.standard.set(visible, forKey: "native.showOffline")
    }

    func setScrollAnchor(_ storyID: Int, for feed: FeedKind) { scrollAnchors[feed] = storyID }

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
    var storyIDs: [Int] = []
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
            ScrollViewReader { scrollProxy in
                List {
                    if let error = store.errorMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(error).foregroundColor(.red)
                            Button("Retry") { Task { await store.loadFeed(refresh: true) } }
                        }
                    }
                    ForEach(Array(store.stories.enumerated()), id: \.element.id) { index, story in
                        StoryRow(story: story, rank: index + 1)
                            .id(story.id)
                            .background(GeometryReader { geometry in
                                Color.clear.preference(key: VisibleStoryOffsets.self, value: [story.id: geometry.frame(in: .named("feedList")).minY])
                            })
                            .onAppear {
                                if story.id == store.stories.last?.id {
                                    Task { await store.loadFeed(refresh: false) }
                                }
                            }
                    }
                    if store.isLoading && store.stories.isEmpty {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                    if !store.isLoading && store.stories.isEmpty && store.errorMessage == nil {
                        Text("No stories are available.")
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                .coordinateSpace(name: "feedList")
                .onPreferenceChange(VisibleStoryOffsets.self) { offsets in
                    let visibleIDs = Set(store.stories.map(\.id))
                    if let first = offsets.filter({ visibleIDs.contains($0.key) && $0.value >= 0 }).min(by: { $0.value < $1.value }) {
                        store.setScrollAnchor(first.key, for: store.selectedFeed)
                    }
                }
                .onChange(of: store.selectedFeed) { feed in
                    guard let id = store.scrollAnchors[feed], store.stories.contains(where: { $0.id == id }) else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        scrollProxy.scrollTo(id, anchor: .top)
                    }
                }
                .listStyle(.plain)
                .navigationTitle("Hacker Client")
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Menu {
                            ForEach(FeedKind.allCases.filter { store.visibleFeeds.contains($0) || $0 == .top }) { feed in
                                Button(feed.title) {
                                    if store.selectedFeed == feed, let first = store.stories.first {
                                        withAnimation { scrollProxy.scrollTo(first.id, anchor: .top) }
                                    } else {
                                        Task { await store.select(feed) }
                                    }
                                }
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
                .task { await store.loadFeed(refresh: true) }
            }
        }
        .navigationViewStyle(.stack)
    }
}

private struct VisibleStoryOffsets: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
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
        let currentStory = store.story(for: story.id) ?? story
        VStack(alignment: .leading, spacing: 6) {
            NavigationLink(destination: StoryOpeningView(story: currentStory)) {
                Text("\(rank). \(currentStory.title)")
                    .font(.body)
                    .multilineTextAlignment(.leading)
                    .foregroundColor(.primary)
            }
            HStack(spacing: 8) {
                Text("▲ \(currentStory.score ?? 0)")
                Text("by \(currentStory.by ?? "unknown")")
                Text(currentStory.time.map { Date(timeIntervalSince1970: TimeInterval($0)).formatted(.relative(presentation: .named)) } ?? "")
                if let domain = currentStory.sourceDomain { Text(domain).lineLimit(1) }
                Spacer(minLength: 4)
                Button {
                    guard account.isSignedIn else { showAccount = true; return }
                    Task {
                        do { _ = try await account.toggleVote(itemID: currentStory.id) }
                        catch { voteError = error.localizedDescription }
                    }
                } label: {
                    Image(systemName: account.votedIDs.contains(currentStory.id) ? "arrow.up.circle.fill" : "arrow.up.circle")
                        .foregroundColor(account.votedIDs.contains(currentStory.id) ? .orange : .secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(account.votedIDs.contains(currentStory.id) ? "Undo upvote" : "Upvote")
                NavigationLink(destination: DiscussionView(story: currentStory)) {
                    Label("\(currentStory.descendants ?? 0)", systemImage: "text.bubble")
                }
                .buttonStyle(.plain)
                Button { store.toggleBookmark(currentStory) } label: {
                    Image(systemName: store.bookmarkedIDs.contains(currentStory.id) ? "bookmark.fill" : "bookmark")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(store.bookmarkedIDs.contains(currentStory.id) ? "Remove saved story" : "Save story")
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
        .onAppear { if let url = story.url { openURL(url) } }
    }
}
