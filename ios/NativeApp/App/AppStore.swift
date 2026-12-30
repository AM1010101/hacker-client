import SwiftUI

@MainActor
final class AppStore: ObservableObject {
    @Published var personalFeeds = (try? JSONDecoder().decode([PersonalFeed].self,
        from: UserDefaults.standard.data(forKey: "native.personalFeeds") ?? Data())) ?? [] {
        didSet {
            if let data = try? JSONEncoder().encode(personalFeeds) {
                UserDefaults.standard.set(data, forKey: "native.personalFeeds")
            }
        }
    }
    @Published private(set) var blockedUsers: Set<String> = Set(
        (UserDefaults.standard.stringArray(forKey: "native.blockedUsers") ?? []).map { $0.lowercased() }
    ) {
        didSet {
            cachedPicks = nil
            UserDefaults.standard.set(Array(blockedUsers).sorted(), forKey: "native.blockedUsers")
        }
    }
    @Published private(set) var candidates: [Story] = [] { didSet { cachedPicks = nil } }
    @Published private(set) var curating = false
    @Published private(set) var curatorError: String?

    func refreshCandidates() async {
        guard !curating else { return }
        curating = true
        curatorError = nil
        defer { curating = false }
        var ids = [Int]()
        var seen = Set<Int>()
        var partial = false
        for feed in [FeedKind.top, .new, .best, .ask, .show] {
            guard !Task.isCancelled else { return }
            do {
                let source = try await client.fetchFeedIDs(feed)
                let limit = ids.count + 12
                for id in source where seen.insert(id).inserted {
                    ids.append(id)
                    if ids.count == limit { break }
                }
            } catch { partial = true }
        }
        var loaded = [Story]()
        for start in stride(from: 0, to: ids.count, by: 20) {
            guard !Task.isCancelled else { return }
            do {
                let page = Array(ids[start..<min(start + 20, ids.count)])
                loaded += try await client.fetchStories(ids: page)
            } catch { partial = true }
        }
        guard !Task.isCancelled else { return }
        if loaded.isEmpty {
            curatorError = "Couldn’t refresh stories. Check your connection and try again."
        } else {
            loaded.forEach(upsertStory)
            candidates = loaded
            if partial { curatorError = "Some sources didn’t load. Pull down to retry." }
        }
    }

    private var cachedPicks: (feed: PersonalFeed, unread: Bool, rows: [PersonalFeed.Pick])?

    func picks(for feed: PersonalFeed, unread: Bool) -> [PersonalFeed.Pick] {
        if let cachedPicks, cachedPicks.feed == feed, cachedPicks.unread == unread { return cachedPicks.rows }
        var interests = [String: Int]()
        if feed.learn {
            for story in storiesByID.values {
                guard history.read[story.id] != nil || bookmarkedIDs.contains(story.id) else { continue }
                let value = (bookmarkedIDs.contains(story.id) ? 3 : 0) + (history.read[story.id] == nil ? 0 : 1)
                guard !history.hidden.contains(story.id) else { continue }
                for word in Set(PersonalFeed.words(story.title)) {
                    interests[word, default: 0] += value
                }
            }
        }
        let pool = candidates.filter {
            !history.hidden.contains($0.id)
                && !isUserBlocked($0.by)
                && (!unread || history.read[$0.id] == nil)
        }
        let rows = feed.rank(pool, interests: interests)
        cachedPicks = (feed, unread, rows)
        return rows
    }

    @Published var history = (try? JSONDecoder().decode(ReadingHistory.self,
        from: UserDefaults.standard.data(forKey: "native.history") ?? Data())) ?? ReadingHistory() {
        didSet {
            cachedPicks = nil
            if let data = try? JSONEncoder().encode(history) {
                UserDefaults.standard.set(data, forKey: "native.history")
            }
        }
    }
    @Published var selectedFeed: FeedKind = .top
    @Published private(set) var lastStandardFeed: FeedKind = .top
    @Published private(set) var feedStates: [FeedKind: FeedState] = [:]
    @Published private(set) var storiesByID: [Int: Story] = [:]
    @Published private(set) var bookmarkedIDs: Set<Int> = [] { didSet { cachedPicks = nil } }
    @Published private(set) var visibleFeeds: Set<FeedKind> = Set(FeedKind.allCases)
    @Published private(set) var showSavedTab = true
    @Published private(set) var showOfflineTab = true
    private(set) var scrollAnchors: [FeedKind: Int] = [:]
    @Published private(set) var feedScrollToTopRequest = 0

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
        (feedStates[selectedFeed]?.storyIDs.compactMap { storiesByID[$0] } ?? [])
            .filter { !isUserBlocked($0.by) }
    }
    var bookmarks: [Int: Story] {
        Dictionary(uniqueKeysWithValues: bookmarkedIDs.compactMap { id in storiesByID[id].map { (id, $0) } })
    }
    var isLoading: Bool { feedStates[selectedFeed]?.isLoading ?? false }
    var errorMessage: String? { feedStates[selectedFeed]?.errorMessage }
    var hasMoreContent: Bool {
        guard let state = feedStates[selectedFeed] else { return false }
        if selectedFeed == .launch || selectedFeed == .arxiv {
            return state.nextIndex < state.ids.count || state.hasMoreSearchPages
        }
        return state.nextIndex < state.ids.count
    }

    func select(_ feed: FeedKind) async {
        selectedFeed = feed
        if feed != .launch && feed != .arxiv {
            lastStandardFeed = feed
            UserDefaults.standard.set(feed.rawValue, forKey: "native.lastStandardFeed")
        }
        if let state = feedStates[feed],
           state.nextIndex > 0 || !state.storyIDs.isEmpty || !state.ids.isEmpty || state.searchPage > 0 {
            return
        }
        await loadFeed(refresh: true)
    }

    func loadFeed(refresh: Bool) async {
        let previous = feedStates[selectedFeed] ?? FeedState()
        var state = previous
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
            let isThemedFeed = feed == .launch || feed == .arxiv
            if refresh || (state.ids.isEmpty && state.storyIDs.isEmpty && (!isThemedFeed || state.searchPage == 0)) {
                state.storyIDs = []
                state.nextIndex = 0
                if isThemedFeed {
                    state.searchPage = 0
                    state.hasMoreSearchPages = true
                    let response = try await client.themedStories(feed == .launch ? "Launch HN" : "arxiv.org", page: 0)
                    state.ids = filteredIDs(response.hits, for: feed)
                    state.hasMoreSearchPages = response.page + 1 < response.nbPages
                    state.searchPage = 1
                } else {
                    state.ids = try await client.fetchFeedIDs(feed)
                }
            } else if isThemedFeed,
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
            var seen = Set(state.storyIDs)
            state.storyIDs.append(contentsOf: loaded.map(\.id).filter { seen.insert($0).inserted })
            state.nextIndex = end
            feedStates[feed] = state
        } catch {
            state = previous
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
        if storiesByID[story.id] == story { return }
        cachedPicks = nil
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

    func isUserBlocked(_ username: String?) -> Bool {
        guard let normalized = Self.normalizedUsername(username) else { return false }
        return blockedUsers.contains(normalized)
    }

    func blockUser(_ username: String) {
        guard let normalized = Self.normalizedUsername(username) else { return }
        blockedUsers.insert(normalized)
    }

    func unblockUser(_ username: String) {
        guard let normalized = Self.normalizedUsername(username) else { return }
        blockedUsers.remove(normalized)
    }

    func clearReadingHistory() {
        history = ReadingHistory()
        UserDefaults.standard.removeObject(forKey: "native.history")
    }

    private static func normalizedUsername(_ username: String?) -> String? {
        guard let trimmed = username?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed.lowercased()
    }

    func setScrollAnchor(_ storyID: Int, for feed: FeedKind) {
        if scrollAnchors[feed] != storyID { scrollAnchors[feed] = storyID }
    }

    func requestFeedScrollToTop() { feedScrollToTopRequest += 1 }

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

struct ReadingHistory: Codable {
    private(set) var read: [Int: Date] = [:]
    private(set) var hidden: Set<Int> = []
    private(set) var visits: [Int: Date] = [:]
    var tags: [Int: String] = [:]

    mutating func mark(_ id: Int, read value: Bool) {
        read[id] = value ? Date() : nil
        if read.count > 3000, let oldest = read.min(by: { $0.value < $1.value }) {
            read.removeValue(forKey: oldest.key)
        }
    }

    mutating func hide(_ id: Int) { hidden.insert(id) }
    mutating func unhide(_ id: Int) { hidden.remove(id) }
    mutating func restore() { hidden.removeAll() }

    mutating func visit(_ id: Int, at date: Date) {
        visits[id] = date
        if visits.count > 1000, let oldest = visits.min(by: { $0.value < $1.value }) {
            visits.removeValue(forKey: oldest.key)
        }
    }
}
