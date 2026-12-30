import Foundation

struct HackerNewsClient {
    private let session: URLSession
    private let firebaseRoot = URL(string: "https://hacker-news.firebaseio.com/v0/")!
    private let algoliaRoot = URL(string: "https://hn.algolia.com/api/v1/")!

    init(session: URLSession = .shared) {
        self.session = session
    }

    func fetchFeedIDs(_ feed: FeedKind) async throws -> [Int] {
        let url = firebaseRoot.appendingPathComponent("\(feed.endpoint).json")
        return try await get(url, as: [Int].self)
    }

    func fetchStory(id: Int) async throws -> Story {
        let url = firebaseRoot.appendingPathComponent("item/\(id).json")
        guard let story = try await getOptional(url, as: Story.self) else {
            throw NativeAppError.itemUnavailable(id)
        }
        return story
    }

    func fetchDiscussion(storyID: Int) async throws -> DiscussionData {
        let story = try await fetchStory(id: storyID)
        let comments = try await fetchComments(ids: story.kids ?? [])
        return DiscussionData(story: story, comments: comments)
    }

    /// Every visible comment and reply, depth first, preserving HN top-level ranking when available.
    func fetchThread(story: Story) async throws -> [ThreadComment] {
        let url = algoliaRoot.appendingPathComponent("items/\(story.id)")
        if let node = try? await get(url, as: ThreadNode.self) {
            let indexed = node.flattened(kidsOrder: story.kids)
            if !indexed.isEmpty { return indexed }
        }
        try Task.checkCancellation()
        let latest = try await fetchStory(id: story.id)
        return try await walk(ids: latest.kids ?? [], parent: nil, depth: 0)
    }

    private func walk(ids: [Int], parent: String?, depth: Int) async throws -> [ThreadComment] {
        var result: [ThreadComment] = []
        for comment in try await fetchComments(ids: ids) {
            let subreplies: [ThreadComment]
            if let kids = comment.kids, !kids.isEmpty {
                subreplies = try await walk(ids: kids, parent: comment.by, depth: depth + 1)
            } else {
                subreplies = []
            }
            if comment.isVisible, let text = comment.text {
                result.append(ThreadComment(
                    id: comment.id,
                    author: comment.by ?? "unknown",
                    parent: parent,
                    html: text,
                    replyCount: subreplies.count,
                    depth: depth
                ))
            }
            result += subreplies
        }
        return result
    }

    func fetchComment(id: Int) async throws -> Comment? {
        let url = firebaseRoot.appendingPathComponent("item/\(id).json")
        return try await getOptional(url, as: Comment.self)
    }

    func fetchStories(ids: [Int]) async throws -> [Story] {
        try await withThrowingTaskGroup(of: (Int, Story?).self) { group in
            for (index, id) in ids.enumerated() {
                group.addTask {
                    do { return (index, try await fetchStory(id: id)) }
                    catch { return (index, nil) }
                }
            }
            var indexed: [(Int, Story)] = []
            for try await (index, story) in group {
                if let story { indexed.append((index, story)) }
            }
            return indexed.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    func fetchStoriesStrict(ids: [Int]) async throws -> [Story] {
        try await withThrowingTaskGroup(of: (Int, Story).self) { group in
            for (index, id) in ids.enumerated() {
                group.addTask { (index, try await fetchStory(id: id)) }
            }
            var indexed: [(Int, Story)] = []
            for try await result in group { indexed.append(result) }
            return indexed.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    func fetchComments(ids: [Int]) async throws -> [Comment] {
        var comments: [Comment] = []
        for start in stride(from: 0, to: ids.count, by: 20) {
            let end = min(start + 20, ids.count)
            let batch = Array(ids[start..<end])
            let loaded = try await withThrowingTaskGroup(of: (Int, Comment?).self) { group in
                for (index, id) in batch.enumerated() {
                    group.addTask { (index, try await fetchComment(id: id)) }
                }
                var indexed: [(Int, Comment)] = []
                for try await (index, comment) in group {
                    if let comment { indexed.append((index, comment)) }
                }
                return indexed.sorted { $0.0 < $1.0 }.map(\.1)
            }
            comments.append(contentsOf: loaded)
        }
        return comments
    }

    func search(_ query: String, page: Int = 0) async throws -> AlgoliaResponse {
        var components = URLComponents(url: algoliaRoot.appendingPathComponent("search"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "query", value: query),
            URLQueryItem(name: "tags", value: "story"),
            URLQueryItem(name: "page", value: String(page))
        ]
        return try await get(components.url!, as: AlgoliaResponse.self)
    }

    func searchStories(_ query: String, page: Int = 0) async throws -> HydratedSearchPage {
        let response = try await search(query, page: page)
        let ids = response.hits.compactMap { Int($0.objectID) }
        let stories = try await fetchStories(ids: ids)
        return HydratedSearchPage(stories: stories, page: response.page, pageCount: response.nbPages)
    }

    func themedStories(_ tag: String, page: Int = 0) async throws -> AlgoliaResponse {
        var components = URLComponents(url: algoliaRoot.appendingPathComponent("search_by_date"), resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "query", value: tag),
            URLQueryItem(name: "tags", value: "story"),
            URLQueryItem(name: "page", value: String(page))
        ]
        return try await get(components.url!, as: AlgoliaResponse.self)
    }

    private func get<T: Decodable>(_ url: URL, as type: T.Type) async throws -> T {
        guard let value = try await getOptional(url, as: type) else { throw NativeAppError.invalidResponse }
        return value
    }

    private func getOptional<T: Decodable>(_ url: URL, as type: T.Type) async throws -> T? {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw NativeAppError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else { throw NativeAppError.httpStatus(response.statusCode) }
        if data.isEmpty || data == Data("null".utf8) { return nil }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(type, from: data)
    }
}

struct HydratedSearchPage {
    var stories: [Story]
    var page: Int
    var pageCount: Int
}

struct DiscussionData {
    var story: Story
    var comments: [Comment]
}

struct ThreadComment: Equatable {
    var id: Int? = nil
    var author: String
    var parent: String?
    var html: String
    var replyCount: Int = 0
    var depth: Int = 0
}

struct ThreadNode: Decodable {
    var id: Int?
    var author: String?
    var text: String?
    var children: [ThreadNode]?

    private func visibleDescendantCount() -> Int {
        (children ?? []).reduce(0) { total, child in
            total + (child.text != nil ? 1 : 0) + child.visibleDescendantCount()
        }
    }

    /// Replies below this node. The node itself is the story or the parent comment.
    /// When `isStory` is true and `kidsOrder` is provided, top-level comments are sorted to match HN's ranking.
    func flattened(isStory: Bool = true, kidsOrder: [Int]? = nil, depth: Int = 0) -> [ThreadComment] {
        let rawChildren = children ?? []
        let orderedChildren: [ThreadNode]
        if isStory, let kidsOrder, !kidsOrder.isEmpty {
            let rank = Dictionary(uniqueKeysWithValues: kidsOrder.enumerated().map { ($0.element, $0.offset) })
            orderedChildren = rawChildren.enumerated().sorted { lhs, rhs in
                let lRank = lhs.element.id.flatMap { rank[$0] } ?? Int.max
                let rRank = rhs.element.id.flatMap { rank[$0] } ?? Int.max
                if lRank != rRank { return lRank < rRank }
                return lhs.offset < rhs.offset
            }.map(\.element)
        } else {
            orderedChildren = rawChildren
        }
        return orderedChildren.flatMap { child -> [ThreadComment] in
            let own = child.text.map {
                [ThreadComment(
                    id: child.id,
                    author: child.author ?? "unknown",
                    parent: isStory ? nil : author,
                    html: $0,
                    replyCount: child.visibleDescendantCount(),
                    depth: depth
                )]
            } ?? []
            return own + child.flattened(isStory: false, kidsOrder: nil, depth: depth + 1)
        }
    }
}
