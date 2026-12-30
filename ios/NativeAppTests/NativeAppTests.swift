import UIKit
import XCTest
import Foundation
@testable import NativeApp

final class HNHTMLParserTests: XCTestCase {
    private func fixture(_ name: String) throws -> String {
        let url = Bundle(for: Self.self).url(forResource: name, withExtension: "html", subdirectory: "Fixtures")!
        return try String(contentsOf: url, encoding: .utf8)
    }

    func testParsesSignedInUser() throws {
        XCTAssertEqual(HNHTMLParser.loggedInUser(in: try fixture("login")), "ada")
    }

    func testParsesHMACAndSubmissionToken() throws {
        let comment = try fixture("comment-form")
        let submit = try fixture("submit-form")
        XCTAssertEqual(HNHTMLParser.inputValue(in: comment, name: "hmac"), "token-123")
        XCTAssertEqual(HNHTMLParser.inputValue(in: submit, name: "fnid"), "submit-456")
    }

    func testParsesSignedUpvoteAndUndoLinks() throws {
        let html = try fixture("vote-links")
        XCTAssertEqual(HNHTMLParser.anchorHref(in: html, id: "up_101"), "vote?id=101&how=up&auth=abc")
        XCTAssertEqual(HNHTMLParser.anchorHref(in: html, id: "un_101"), "vote?id=101&how=un&auth=def")
        XCTAssertNil(HNHTMLParser.anchorHref(in: html, id: "up_999"))
    }
}

final class HackerNewsClientTests: XCTestCase {
    func testReadsFeedAndCurrentStoryCountsFromFixtures() async throws {
        FixtureURLProtocol.reset(responses: [
            "/v0/topstories.json": try Data(contentsOf: fixtureURL("topstories", extension: "json")),
            "/v0/item/101.json": try Data(contentsOf: fixtureURL("story", extension: "json"))
        ])
        let client = HackerNewsClient(session: fixtureSession())
        let ids = try await client.fetchFeedIDs(.top)
        let stories = try await client.fetchStoriesStrict(ids: [ids[0]])
        XCTAssertEqual(ids, [101, 102])
        XCTAssertEqual(stories.first?.descendants, 12)
        XCTAssertEqual(stories.first?.kids, [201])
    }

    func testOpeningDiscussionUsesLatestCountAndCommentIDs() async throws {
        FixtureURLProtocol.reset(responses: [
            "/v0/item/101.json": try Data(contentsOf: fixtureURL("story-refreshed", extension: "json")),
            "/v0/item/201.json": try Data(contentsOf: fixtureURL("comment-201", extension: "json")),
            "/v0/item/202.json": try Data(contentsOf: fixtureURL("comment-202", extension: "json"))
        ])

        let discussion = try await HackerNewsClient(session: fixtureSession()).fetchDiscussion(storyID: 101)

        XCTAssertEqual(discussion.story.descendants, 14)
        XCTAssertEqual(discussion.story.kids, [201, 202])
        XCTAssertEqual(discussion.comments.map(\.id), [201, 202])
    }

    func testDecodesAlgoliaSearchPage() async throws {
        FixtureURLProtocol.reset(responses: [
            "/api/v1/search": try Data(contentsOf: fixtureURL("algolia", extension: "json")),
            "/v0/item/101.json": try Data(contentsOf: fixtureURL("story", extension: "json"))
        ])
        let response = try await HackerNewsClient(session: fixtureSession()).searchStories("native iOS")
        XCTAssertEqual(response.stories.first?.id, 101)
        XCTAssertEqual(response.stories.first?.descendants, 12)
        XCTAssertEqual(response.pageCount, 4)
    }

    private func fixtureURL(_ name: String, extension ext: String) -> URL {
        Bundle(for: Self.self).url(forResource: name, withExtension: ext, subdirectory: "Fixtures")!
    }

    private func fixtureSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

final class FeedRefreshTests: XCTestCase {
    @MainActor
    func testPersonalCandidatesDeduplicateAndSurviveFailedRefresh() async throws {
        var responses = ["/v0/item/101.json": try Data(contentsOf: fixtureURL("story", extension: "json"))]
        for feed in [FeedKind.top, .best, .show, .new, .ask] {
            responses["/v0/\(feed.endpoint).json"] = Data("[101]".utf8)
        }
        FixtureURLProtocol.reset(responses: responses)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = NativeDatabase(databaseURL: directory.appendingPathComponent("bookmarks.sqlite"))
        let store = AppStore(client: HackerNewsClient(session: fixtureSession()), database: database)
        await store.refreshCandidates()
        XCTAssertEqual(store.candidates.map(\.id), [101])
        let previousHistory = store.history
        defer { store.history = previousHistory }
        store.history = ReadingHistory()
        let profile = PersonalFeed()
        XCTAssertEqual(store.picks(for: profile, unread: false).map(\.id), [101])
        store.history.hide(101)
        XCTAssertTrue(store.picks(for: profile, unread: false).isEmpty)
        store.history.unhide(101)
        XCTAssertEqual(store.picks(for: profile, unread: false).map(\.id), [101])
        XCTAssertNil(store.curatorError)
        XCTAssertTrue(store.stories.isEmpty)
        XCTAssertEqual(FixtureURLProtocol.recordedRequests.filter { $0.url?.path == "/v0/item/101.json" }.count, 1)
        FixtureURLProtocol.reset()
        await store.refreshCandidates()
        XCTAssertNotNil(store.curatorError)
        XCTAssertFalse(store.curating)
        XCTAssertEqual(store.candidates.map(\.id), [101])
    }

    @MainActor
    func testFailedRefreshKeepsStoriesAndCanRecover() async throws {
        let responses = [
            "/v0/topstories.json": Data("[101]".utf8),
            "/v0/item/101.json": try Data(contentsOf: fixtureURL("story", extension: "json"))
        ]
        FixtureURLProtocol.reset(responses: responses)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = NativeDatabase(databaseURL: directory.appendingPathComponent("bookmarks.sqlite"))
        let store = AppStore(client: HackerNewsClient(session: fixtureSession()), database: database)
        await store.select(.top)
        XCTAssertEqual(store.stories.map(\.id), [101])

        FixtureURLProtocol.reset()
        await store.loadFeed(refresh: true)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertFalse(store.isLoading)
        XCTAssertEqual(store.stories.map(\.id), [101])
        XCTAssertFalse(store.hasMoreContent)

        FixtureURLProtocol.reset(responses: responses)
        await store.loadFeed(refresh: true)
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.stories.map(\.id), [101])
    }

    @MainActor
    func testRefreshingFeedReplacesStoryWithCurrentReplyCount() async throws {
        FixtureURLProtocol.reset(
            responses: ["/v0/topstories.json": Data("[101]".utf8)],
            sequences: ["/v0/item/101.json": [
                try Data(contentsOf: fixtureURL("story", extension: "json")),
                try Data(contentsOf: fixtureURL("story-refreshed", extension: "json"))
            ]]
        )
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = NativeDatabase(databaseURL: directory.appendingPathComponent("bookmarks.sqlite"))
        let store = AppStore(client: HackerNewsClient(session: fixtureSession()), database: database)

        await store.select(.top)
        XCTAssertEqual(store.stories.first?.descendants, 12)
        await store.loadFeed(refresh: true)
        XCTAssertEqual(store.stories.first?.descendants, 14)
    }

    @MainActor
    func testThemedFeedCanContinuePastAnEmptyAlgoliaPage() async throws {
        FixtureURLProtocol.reset(responses: [
            "/api/v1/search_by_date": Data(#"{"hits":[],"page":0,"nbPages":2}"#.utf8)
        ])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = NativeDatabase(databaseURL: directory.appendingPathComponent("bookmarks.sqlite"))
        let store = AppStore(client: HackerNewsClient(session: fixtureSession()), database: database)

        await store.select(.launch)
        XCTAssertTrue(store.stories.isEmpty)
        XCTAssertTrue(store.hasMoreContent)

        await store.loadFeed(refresh: false)

        XCTAssertTrue(FixtureURLProtocol.recordedRequests.contains { request in
            URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.contains { $0.name == "page" && $0.value == "1" } == true
        })
        XCTAssertTrue(store.hasMoreContent)
    }

    @MainActor
    func testOptimisticCommentCountUpdatesFeedAndSavedStory() async throws {
        FixtureURLProtocol.reset(responses: [
            "/v0/topstories.json": Data("[101]".utf8),
            "/v0/item/101.json": try Data(contentsOf: fixtureURL("story", extension: "json"))
        ])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = NativeDatabase(databaseURL: directory.appendingPathComponent("bookmarks.sqlite"))
        let store = AppStore(client: HackerNewsClient(session: fixtureSession()), database: database)

        await store.select(.top)
        let story = try XCTUnwrap(store.stories.first)
        store.toggleBookmark(story)
        store.incrementReplyCount(for: story.id)

        XCTAssertEqual(store.stories.first?.descendants, 13)
        XCTAssertEqual(store.bookmarks[story.id]?.descendants, 13)
        XCTAssertEqual(database.bookmarks().first?.descendants, 13)
    }

    @MainActor
    func testSwitchingFeedsRestoresLoadedStoriesAndScrollAnchor() async throws {
        FixtureURLProtocol.reset(responses: [
            "/v0/topstories.json": Data("[101]".utf8),
            "/v0/newstories.json": Data("[102]".utf8),
            "/v0/item/101.json": try Data(contentsOf: fixtureURL("story", extension: "json")),
            "/v0/item/102.json": Data(#"{"id":102,"by":"grace","title":"New story","url":"https://example.com/new","score":8,"time":1735689601,"descendants":1,"kids":[],"type":"story"}"#.utf8)
        ])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = NativeDatabase(databaseURL: directory.appendingPathComponent("bookmarks.sqlite"))
        let store = AppStore(client: HackerNewsClient(session: fixtureSession()), database: database)

        await store.select(.top)
        store.setScrollAnchor(101, for: .top)
        await store.select(.new)
        XCTAssertEqual(store.stories.map(\.id), [102])
        await store.select(.top)

        XCTAssertEqual(store.stories.map(\.id), [101])
        XCTAssertEqual(store.scrollAnchors[.top], 101)
    }

    @MainActor
    func testReturningToLoadedFeedDoesNotFetchAnotherPage() async throws {
        FixtureURLProtocol.reset(responses: [
            "/v0/topstories.json": try JSONSerialization.data(withJSONObject: Array(1...21)),
            "/v0/newstories.json": Data("[101]".utf8)
        ])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = NativeDatabase(databaseURL: directory.appendingPathComponent("bookmarks.sqlite"))
        let store = AppStore(client: HackerNewsClient(session: fixtureSession()), database: database)

        await store.select(.top)
        await store.select(.new)
        await store.select(.top)

        XCTAssertEqual(FixtureURLProtocol.recordedRequests.filter { $0.url?.path == "/v0/topstories.json" }.count, 1)
    }

    @MainActor
    func testOneStoryRecordKeepsFeedAndBookmarkCountsInSync() async throws {
        FixtureURLProtocol.reset(
            responses: [
                "/v0/topstories.json": Data("[101]".utf8),
                "/v0/newstories.json": Data("[101]".utf8)
            ],
            sequences: ["/v0/item/101.json": [
                try Data(contentsOf: fixtureURL("story", extension: "json")),
                try Data(contentsOf: fixtureURL("story-refreshed", extension: "json"))
            ]]
        )
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = NativeDatabase(databaseURL: directory.appendingPathComponent("bookmarks.sqlite"))
        let store = AppStore(client: HackerNewsClient(session: fixtureSession()), database: database)

        await store.select(.top)
        store.toggleBookmark(try XCTUnwrap(store.stories.first))
        await store.select(.new)

        XCTAssertEqual(store.stories.first?.descendants, 14)
        XCTAssertEqual(store.bookmarks[101]?.descendants, 14)
        await store.select(.top)
        XCTAssertEqual(store.stories.first?.descendants, 14)
    }

    private func fixtureURL(_ name: String, extension ext: String) -> URL {
        Bundle(for: Self.self).url(forResource: name, withExtension: ext, subdirectory: "Fixtures")!
    }

    private func fixtureSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

final class OfflineSnapshotManagerTests: XCTestCase {
    @MainActor
    func testSnapshotCompletesPersistsAndRestoresStoriesAndComments() async throws {
        FixtureURLProtocol.reset(responses: try snapshotResponses())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = OfflineSnapshotManager(storageRoot: root, client: HackerNewsClient(session: fixtureSession()), articleExtractor: { _ in nil })

        manager.start(feed: .top, count: 20, includeBookmarks: false, bookmarks: [])
        for _ in 0..<500 {
            if manager.snapshot?.isComplete == true { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertTrue(manager.snapshot?.isComplete == true)
        XCTAssertEqual(manager.completedStoryCount, 1)
        XCTAssertEqual(manager.comments(for: 101).map(\.id), [201, 202])
        let restored = OfflineSnapshotManager(storageRoot: root, client: HackerNewsClient(session: fixtureSession()), articleExtractor: { _ in nil })
        XCTAssertTrue(restored.snapshot?.isComplete == true)
        XCTAssertEqual(restored.comments(for: 101).map(\.id), [201, 202])
    }

    @MainActor
    func testSnapshotPreservesSourceFeedRankingOrder() async throws {
        FixtureURLProtocol.reset(responses: [
            "/v0/topstories.json": Data("[102,101]".utf8),
            "/v0/item/102.json": Data(#"{"id":102,"by":"grace","title":"Ranked first","url":null,"text":"first","score":20,"time":1700000000,"descendants":0,"kids":[],"type":"story"}"#.utf8),
            "/v0/item/101.json": try Data(contentsOf: fixtureURL("story", extension: "json")),
            "/v0/item/201.json": try Data(contentsOf: fixtureURL("comment-201", extension: "json"))
        ])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = OfflineSnapshotManager(storageRoot: root, client: HackerNewsClient(session: fixtureSession()), articleExtractor: { _ in nil })

        manager.start(feed: .top, count: 20, includeBookmarks: false, bookmarks: [])
        for _ in 0..<500 {
            if manager.snapshot?.isComplete == true { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertTrue(manager.snapshot?.isComplete == true)
        XCTAssertEqual(manager.stories().map(\.id), [102, 101])
    }

    @MainActor
    func testSnapshotDownloadsNestedCommentReplies() async throws {
        FixtureURLProtocol.reset(responses: [
            "/v0/topstories.json": Data("[101]".utf8),
            "/v0/item/101.json": Data(#"{"id":101,"by":"ada","title":"Nested discussion","url":null,"text":"Post body","score":1,"time":1700000000,"descendants":2,"kids":[201],"type":"story"}"#.utf8),
            "/v0/item/201.json": Data(#"{"id":201,"by":"lin","text":"First reply","time":1700000001,"kids":[203],"type":"comment"}"#.utf8),
            "/v0/item/203.json": Data(#"{"id":203,"by":"sam","text":"Nested reply","time":1700000002,"kids":[],"type":"comment"}"#.utf8)
        ])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = OfflineSnapshotManager(storageRoot: root, client: HackerNewsClient(session: fixtureSession()), articleExtractor: { _ in nil })

        manager.start(feed: .top, count: 20, includeBookmarks: false, bookmarks: [])
        for _ in 0..<500 {
            if manager.snapshot?.isComplete == true { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertTrue(manager.snapshot?.isComplete == true)
        XCTAssertEqual(manager.comments(for: 101).map(\.id), [201])
        XCTAssertEqual(manager.comments(for: 201).map(\.id), [203])
    }

    @MainActor
    func testBackgroundPauseKeepsDownloadedCommentsForResume() async throws {
        FixtureURLProtocol.reset(responses: try snapshotResponses())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let bookmark = Story(id: 900, by: "ada", title: "Saved bookmark", url: nil, text: nil, score: 1, time: 1, descendants: 0, kids: [], type: "story", deleted: nil, dead: nil)
        let manager = OfflineSnapshotManager(storageRoot: root, client: HackerNewsClient(session: fixtureSession()), articleExtractor: { _ in
            do { try await Task.sleep(nanoseconds: 30_000_000_000) } catch { return nil }
            return nil
        })

        manager.start(feed: .top, count: 20, includeBookmarks: true, bookmarks: [bookmark])
        for _ in 0..<500 {
            if manager.snapshot?.phase.hasPrefix("Saving article") == true { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertTrue(manager.snapshot?.phase.hasPrefix("Saving article") == true)
        manager.pauseForBackground()
        for _ in 0..<100 {
            if !manager.isDownloading { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertFalse(manager.isDownloading)
        XCTAssertEqual(manager.snapshot?.phase, "Paused")
        XCTAssertTrue(manager.snapshot?.completedStoryIDs.isEmpty == true)
        XCTAssertEqual(manager.comments(for: 101).map(\.id), [201, 202])
        let restored = OfflineSnapshotManager(storageRoot: root, client: HackerNewsClient(session: fixtureSession()), articleExtractor: { _ in nil })
        XCTAssertEqual(restored.comments(for: 101).map(\.id), [201, 202])

        var changedFeedResponses = try snapshotResponses()
        changedFeedResponses["/v0/topstories.json"] = Data("[102]".utf8)
        FixtureURLProtocol.reset(responses: changedFeedResponses)
        restored.start(feed: .top, count: 20, includeBookmarks: true, bookmarks: [])
        for _ in 0..<500 {
            if restored.snapshot?.isComplete == true { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertTrue(restored.snapshot?.isComplete == true)
        XCTAssertEqual(restored.completedStoryCount, 2)
        XCTAssertEqual(restored.stories().map(\.id), [101, 900])
        XCTAssertEqual(restored.comments(for: 101).map(\.id), [201, 202])
    }

    @MainActor
    func testImageStorageLimitKeepsArticleTextAndComments() async throws {
        FixtureURLProtocol.reset(responses: try snapshotResponses())
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = OfflineSnapshotManager(
            storageRoot: root,
            client: HackerNewsClient(session: fixtureSession()),
            maxSavedImageBytes: 0,
            articleExtractor: { url in
                ExtractedOfflineArticle(sourceURL: url, title: "Saved article", byline: "Author", html: "<p>Keep this text.</p><img src=\"https://example.com/image.jpg\">", plainText: "Keep this text.")
            }
        )

        manager.start(feed: .top, count: 20, includeBookmarks: false, bookmarks: [])
        for _ in 0..<500 {
            if manager.snapshot?.isComplete == true { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertTrue(manager.snapshot?.isComplete == true)
        XCTAssertEqual(manager.article(for: 101)?.plainText, "Keep this text.")
        XCTAssertFalse(manager.article(for: 101)?.html.contains("<img") == true)
        XCTAssertEqual(manager.comments(for: 101).map(\.id), [201, 202])
    }

    private func snapshotResponses() throws -> [String: Data] {
        [
            "/v0/topstories.json": Data("[101]".utf8),
            "/v0/item/101.json": try Data(contentsOf: fixtureURL("story-refreshed", extension: "json")),
            "/v0/item/201.json": try Data(contentsOf: fixtureURL("comment-201", extension: "json")),
            "/v0/item/202.json": try Data(contentsOf: fixtureURL("comment-202", extension: "json"))
        ]
    }

    private func fixtureURL(_ name: String, extension ext: String) -> URL {
        Bundle(for: Self.self).url(forResource: name, withExtension: ext, subdirectory: "Fixtures")!
    }

    private func fixtureSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

final class NativeDatabaseTests: XCTestCase {
    func testBookmarksCanBeSavedUpdatedLoadedAndRemoved() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = NativeDatabase(databaseURL: directory.appendingPathComponent("test.sqlite"))
        let original = Story(id: 801, by: "ada", title: "Original", url: nil, text: nil, score: 10, time: 1, descendants: 2, kids: [901], type: "story", deleted: nil, dead: nil)
        let updated = Story(id: 801, by: "ada", title: "Updated", url: nil, text: nil, score: 11, time: 1, descendants: 3, kids: [901, 902], type: "story", deleted: nil, dead: nil)

        database.saveBookmark(original)
        XCTAssertEqual(database.bookmarks(), [original])
        database.saveBookmark(updated)
        XCTAssertEqual(database.bookmarks(), [updated])
        database.removeBookmark(id: updated.id)
        XCTAssertTrue(database.bookmarks().isEmpty)
    }

    func testStableHashIsDeterministicAndSummaryCacheRoundTrips() {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = NativeDatabase(databaseURL: directory.appendingPathComponent("cache.sqlite"))

        let hashA = NativeDatabase.stableHash("Summarize the article")
        let hashA2 = NativeDatabase.stableHash("Summarize the article")
        let hashB = NativeDatabase.stableHash("Different prompt")
        XCTAssertEqual(hashA, hashA2)
        XCTAssertEqual(hashA.count, 64)
        XCTAssertNotEqual(hashA, hashB)

        let entry = CachedSummary(
            storyID: 42,
            kind: "comments",
            promptHash: hashA,
            osVersion: "26.0.0",
            text: "**Verdict:** Mostly positive [1].",
            skipped: 0,
            commentCount: 120,
            coveredCount: 28,
            updatedAt: 1700000000
        )
        database.saveCachedSummary(entry)

        let loaded = database.cachedSummary(storyID: 42, kind: "comments", promptHash: hashA, osVersion: "26.0.0")
        XCTAssertEqual(loaded, entry)
        XCTAssertNil(database.cachedSummary(storyID: 42, kind: "comments", promptHash: hashB, osVersion: "26.0.0"))
        XCTAssertNil(database.cachedSummary(storyID: 42, kind: "comments", promptHash: hashA, osVersion: "27.0.0"))
        XCTAssertNil(database.cachedSummary(storyID: 42, kind: "article", promptHash: hashA, osVersion: "26.0.0"))

        var updated = entry
        updated.text = "**Verdict:** Updated verdict [2]."
        updated.commentCount = 145
        database.saveCachedSummary(updated)
        XCTAssertEqual(database.cachedSummary(storyID: 42, kind: "comments", promptHash: hashA, osVersion: "26.0.0"), updated)

        database.removeCachedSummary(storyID: 42, kind: "comments")
        XCTAssertNil(database.cachedSummary(storyID: 42, kind: "comments", promptHash: hashA, osVersion: "26.0.0"))
    }
}

final class CommentModelTests: XCTestCase {
    func testPendingCommentFormatsPlainTextAsSafeHTML() {
        let comment = Comment.pending(author: "ada", body: "First <script>alert(1)</script>\nline\n\nsecond & final")

        XCTAssertEqual(comment.by, "ada")
        XCTAssertTrue(comment.id < 0)
        XCTAssertTrue(comment.isVisible)
        XCTAssertEqual(comment.text, "<p>First &lt;script&gt;alert(1)&lt;/script&gt;<br>line</p><p>second &amp; final</p>")
    }
}

final class HNWebsiteClientTests: XCTestCase {
    func testLoginKeepsSessionCookieAndLogoutClearsIt() async throws {
        let cookieRoot = URL(string: "https://news.ycombinator.com")!
        for cookie in HTTPCookieStorage.shared.cookies(for: cookieRoot) ?? [] { HTTPCookieStorage.shared.deleteCookie(cookie) }
        defer { for cookie in HTTPCookieStorage.shared.cookies(for: cookieRoot) ?? [] { HTTPCookieStorage.shared.deleteCookie(cookie) } }
        FixtureURLProtocol.reset(
            responses: ["/login": try Data(contentsOf: fixtureURL("login", extension: "html")), "/news": try Data(contentsOf: fixtureURL("login", extension: "html"))],
            headers: ["/login": ["Set-Cookie": "user=ada; Path=/; Secure"]]
        )
        let session = fixtureSession(sharesCookieStorage: true)
        let client = HNWebsiteClient(session: session)

        let signedInAs = try await client.login(username: "ada", password: "secret")
        XCTAssertEqual(signedInAs, "ada")
        let currentUser = try await client.whoAmI()
        XCTAssertEqual(currentUser, "ada")
        let cookieStorage = try XCTUnwrap(session.configuration.httpCookieStorage)
        XCTAssertTrue(cookieStorage.cookies(for: cookieRoot)?.contains { $0.name == "user" && $0.value == "ada" } == true)

        await client.logout()
        XCTAssertFalse((cookieStorage.cookies(for: cookieRoot) ?? []).contains { $0.name == "user" })
    }

    func testCommentAndStorySubmissionEncodeHackerNewsFormFields() async throws {
        FixtureURLProtocol.reset(responses: [
            "/reply?id=42": try Data(contentsOf: fixtureURL("comment-form", extension: "html")),
            "/comment": Data("<html><body><table id=\"hnmain\"><tr><td>posted</td></tr></table></body></html>".utf8),
            "/submit": try Data(contentsOf: fixtureURL("submit-form", extension: "html")),
            "/r": Data("<html><body><table id=\"hnmain\"><tr><td>submitted</td></tr></table></body></html>".utf8)
        ])
        let client = HNWebsiteClient(session: fixtureSession())

        try await client.postComment(parentID: 42, text: "A reply", isReply: true)
        try await client.submitStory(title: "Native testing", url: "https://example.com/story", text: "")

        let commentRequest = try XCTUnwrap(FixtureURLProtocol.recordedRequests.first { $0.url?.path == "/comment" })
        let commentBody = try XCTUnwrap(FixtureURLProtocol.recordedBodies["/comment"])
        XCTAssertEqual(commentRequest.httpMethod, "POST")
        let decodedCommentBody = try XCTUnwrap(decodeFormBody(commentBody))
        XCTAssertEqual(decodedCommentBody["parent"], "42")
        XCTAssertEqual(decodedCommentBody["hmac"], "token-123")
        XCTAssertEqual(decodedCommentBody["text"], "A reply")
        let submissionRequest = try XCTUnwrap(FixtureURLProtocol.recordedRequests.first { $0.url?.path == "/r" })
        let submissionBody = try XCTUnwrap(FixtureURLProtocol.recordedBodies["/r"])
        XCTAssertEqual(submissionRequest.httpMethod, "POST")
        let decodedSubmissionBody = try XCTUnwrap(decodeFormBody(submissionBody))
        XCTAssertEqual(decodedSubmissionBody["fnid"], "submit-456")
        XCTAssertEqual(decodedSubmissionBody["fnop"], "submit-page")
        XCTAssertEqual(decodedSubmissionBody["title"], "Native testing")
        XCTAssertEqual(decodedSubmissionBody["url"], "https://example.com/story")
    }

    func testExpiredSessionAndRejectedCommentReturnClearErrors() async throws {
        FixtureURLProtocol.reset(responses: [
            "/news": Data("<html>signed out</html>".utf8),
            "/item?id=42": try Data(contentsOf: fixtureURL("comment-form", extension: "html")),
            "/comment": Data("Please try again".utf8)
        ])
        let client = HNWebsiteClient(session: fixtureSession())

        do {
            _ = try await client.whoAmI()
            XCTFail("An unsigned Hacker News response must not restore an account session.")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Hacker News session has expired.")
        }

        do {
            try await client.postComment(parentID: 42, text: "Rejected", isReply: false)
            XCTFail("A rejected Hacker News response must be reported.")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Hacker News rejected the comment. Try again.")
        }
    }

    func testVoteUsesSignedLinkAndConfirmsResult() async throws {
        FixtureURLProtocol.reset(sequences: [
            "/item?id=101": [try Data(contentsOf: fixtureURL("vote-unvoted", extension: "html")), try Data(contentsOf: fixtureURL("vote-upvoted", extension: "html"))],
            "/vote?id=101&how=up&auth=abc": [Data("<html>voted</html>".utf8)]
        ])
        let client = HNWebsiteClient(session: fixtureSession())

        let isUpvoted = try await client.vote(itemID: 101, wantUpvoted: true)
        XCTAssertTrue(isUpvoted)
        XCTAssertEqual(FixtureURLProtocol.recordedRequests.map { $0.url?.path }, ["/item", "/vote", "/item"])
    }

    func testVoteRejectsAnOffsiteSignedLink() async throws {
        FixtureURLProtocol.reset(responses: [
            "/item?id=101": Data(#"<a id="me" href="user?id=ada">ada</a><a id="up_101" href="https://evil.example/vote?id=101&amp;how=up&amp;auth=stale">vote</a>"#.utf8)
        ])
        let client = HNWebsiteClient(session: fixtureSession())

        do {
            _ = try await client.vote(itemID: 101, wantUpvoted: true)
            XCTFail("The client must reject signed vote links from another origin.")
        } catch {
            XCTAssertEqual(error.localizedDescription, "Hacker News did not provide a valid vote link.")
        }

        XCTAssertEqual(FixtureURLProtocol.recordedRequests.count, 1)
    }

    private func fixtureURL(_ name: String, extension ext: String) -> URL {
        Bundle(for: Self.self).url(forResource: name, withExtension: ext, subdirectory: "Fixtures")!
    }

    private func fixtureSession(sharesCookieStorage: Bool = false) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureURLProtocol.self]
        if sharesCookieStorage {
            configuration.httpCookieStorage = HTTPCookieStorage.shared
            configuration.httpShouldSetCookies = true
        }
        return URLSession(configuration: configuration)
    }

    private func decodeFormBody(_ body: Data) -> [String: String]? {
        guard let bodyString = String(data: body, encoding: .utf8),
              let components = URLComponents(string: "https://example.com/?\(bodyString)") else { return nil }
        return Dictionary(components.queryItems?.map { ($0.name, $0.value ?? "") } ?? [], uniquingKeysWith: { _, last in last })
    }
}

final class AccountStoreTests: XCTestCase {
    @MainActor
    func testNetworkFailureDoesNotClearSavedAccountName() async {
        UserDefaults.standard.set("ada", forKey: "native.hnUser")
        defer { UserDefaults.standard.removeObject(forKey: "native.hnUser") }
        FixtureURLProtocol.reset()
        let store = AccountStore(client: HNWebsiteClient(session: fixtureSession()))

        await store.restoreSession()

        XCTAssertEqual(store.username, "ada")
        XCTAssertEqual(UserDefaults.standard.string(forKey: "native.hnUser"), "ada")
    }

    @MainActor
    func testConfirmedExpiredSessionClearsSavedAccountName() async {
        UserDefaults.standard.set("ada", forKey: "native.hnUser")
        defer { UserDefaults.standard.removeObject(forKey: "native.hnUser") }
        FixtureURLProtocol.reset(responses: ["/news": Data("<html>signed out</html>".utf8)])
        let store = AccountStore(client: HNWebsiteClient(session: fixtureSession()))

        await store.restoreSession()

        XCTAssertNil(store.username)
        XCTAssertNil(UserDefaults.standard.string(forKey: "native.hnUser"))
    }

    private func fixtureSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureURLProtocol.self]
        return URLSession(configuration: configuration)
    }
}

final class NativeModelTests: XCTestCase {
    func testStoryShowsCleanSourceDomain() {
        let story = Story(id: 1, by: nil, title: "A story", url: URL(string: "https://www.example.com/article"), text: nil, score: nil, time: nil, descendants: nil, kids: nil, type: nil, deleted: nil, dead: nil)
        XCTAssertEqual(story.sourceDomain, "example.com")
    }

    func testStoryNavigationOnlyAcceptsHTTPAndHTTPSURLs() {
        let javascriptStory = Story(id: 1, by: nil, title: "Unsafe", url: URL(string: "javascript:alert(1)"), text: nil, score: nil, time: nil, descendants: nil, kids: nil, type: nil, deleted: nil, dead: nil)
        let fileStory = Story(id: 2, by: nil, title: "Local file", url: URL(fileURLWithPath: "/private/test"), text: nil, score: nil, time: nil, descendants: nil, kids: nil, type: nil, deleted: nil, dead: nil)
        let webStory = Story(id: 3, by: nil, title: "Web", url: URL(string: "https://example.com/story"), text: nil, score: nil, time: nil, descendants: nil, kids: nil, type: nil, deleted: nil, dead: nil)

        XCTAssertNil(javascriptStory.webURL)
        XCTAssertNil(fileStory.webURL)
        XCTAssertNil(javascriptStory.sourceDomain)
        XCTAssertEqual(webStory.webURL?.absoluteString, "https://example.com/story")
    }
}

final class ReaderHTMLSanitizerTests: XCTestCase {
    func testRemovesExecutableAndInteractiveMarkupAndBlocksOfflineImages() {
        let input = "<article><script>alert(1)</script><style>@import url(https://bad.example/x.css)</style><p onclick=run() style='color:red'>Read this</p><a href=\"javascript:alert(2)\">unsafe</a><img src=\"https://bad.example/image.jpg\"><img src=\"image-0.jpg\"><form><button>Send</button></form></article>"

        let safe = ReaderHTMLSanitizer.sanitize(input, allowRemoteImages: false)

        XCTAssertFalse(safe.contains("<script"))
        XCTAssertFalse(safe.contains("@import"))
        XCTAssertFalse(safe.contains("onclick"))
        XCTAssertFalse(safe.contains("style="))
        XCTAssertFalse(safe.contains("javascript:"))
        XCTAssertFalse(safe.contains("bad.example"))
        XCTAssertFalse(safe.contains("<form"))
        XCTAssertTrue(safe.contains("Read this"))
        XCTAssertTrue(safe.contains("image-0.jpg"))
    }

    func testLiveReaderCanKeepRemoteArticleImages() {
        let input = "<p>Story</p><img src=\"https://example.com/photo.jpg\">"
        XCTAssertTrue(ReaderHTMLSanitizer.sanitize(input, allowRemoteImages: true).contains("https://example.com/photo.jpg"))
    }
}

private final class FixtureURLProtocol: URLProtocol {
    static var responses: [String: Data] = [:]
    static var sequences: [String: [Data]] = [:]
    static var responseHeaders: [String: [String: String]] = [:]
    static var recordedRequests: [URLRequest] = []
    static var recordedBodies: [String: Data] = [:]
    private static let lock = NSLock()

    static func reset(responses: [String: Data] = [:], sequences: [String: [Data]] = [:], headers: [String: [String: String]] = [:]) {
        lock.lock()
        self.responses = responses
        self.sequences = sequences
        self.responseHeaders = headers
        recordedRequests = []
        recordedBodies = [:]
        lock.unlock()
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: NativeAppError.invalidResponse)
            return
        }
        let route = url.path + (url.query.map { "?\($0)" } ?? "")
        let body = Self.bodyData(from: request)
        Self.lock.lock()
        Self.recordedRequests.append(request)
        if let body { Self.recordedBodies[route] = body }
        let data = Self.sequences[route]?.isEmpty == false ? Self.sequences[route]!.removeFirst() : (Self.responses[route] ?? Self.responses[url.path])
        let headers = Self.responseHeaders[route] ?? Self.responseHeaders[url.path] ?? [:]
        Self.lock.unlock()
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: url)
        if !cookies.isEmpty {
            HTTPCookieStorage.shared.setCookies(cookies, for: url, mainDocumentURL: nil)
        }
        guard let data,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "text/html"] .merging(headers, uniquingKeysWith: { _, new in new })) else {
            client?.urlProtocol(self, didFailWithError: NativeAppError.invalidResponse)
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}

    private static func bodyData(from request: URLRequest) -> Data? {
        if let body = request.httpBody { return body }
        guard let stream = request.httpBodyStream else { return nil }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return data.isEmpty ? nil : data
    }
}

final class ReadingHistoryTests: XCTestCase {
    func testLocalReadingStateRoundTrip() throws {
        var history = ReadingHistory()
        history.mark(1, read: true)
        history.hide(2)
        history.tags[1] = "Swift"
        history.visit(1, at: Date(timeIntervalSince1970: 100))
        var restored = try JSONDecoder().decode(ReadingHistory.self, from: JSONEncoder().encode(history))
        XCTAssertNotNil(restored.read[1])
        XCTAssertTrue(restored.hidden.contains(2))
        XCTAssertEqual(restored.tags[1], "Swift")
        XCTAssertEqual(restored.visits[1]?.timeIntervalSince1970, 100)
        restored.hide(3)
        restored.unhide(2)
        XCTAssertEqual(restored.hidden, [3])
        restored.restore()
        restored.mark(1, read: false)
        XCTAssertTrue(restored.hidden.isEmpty)
        XCTAssertNil(restored.read[1])
    }

    func testFreshCommentsRequirePriorVisitAndVisibleServerComment() {
        let date = Date(timeIntervalSince1970: 100)
        var comment = Comment(id: 1, time: 101)
        XCTAssertFalse(comment.isNew(since: nil))
        XCTAssertTrue(comment.isNew(since: date))
        comment.time = 100
        XCTAssertFalse(comment.isNew(since: date))
        comment.time = 102
        comment.deleted = true
        XCTAssertFalse(comment.isNew(since: date))
        XCTAssertFalse(Comment.pending(author: "me", body: "hello").isNew(since: date))
    }
}

final class ReadingLayoutTests: XCTestCase {
    func testSidebarAdaptsToAvailableSpace() {
        XCTAssertNil(ReadingLayout.sidebar(width: 466, height: 678, accessibility: false))
        XCTAssertNil(ReadingLayout.sidebar(width: 620, height: 900, accessibility: false))
        XCTAssertNil(ReadingLayout.sidebar(width: 860, height: 375, accessibility: false))
        XCTAssertNil(ReadingLayout.sidebar(width: 890, height: 626, accessibility: true))
        XCTAssertEqual(ReadingLayout.sidebar(width: 890, height: 626, accessibility: false), 356)
        XCTAssertEqual(ReadingLayout.sidebar(width: 768, height: 1024, accessibility: false), 320)
        XCTAssertEqual(ReadingLayout.sidebar(width: 1366, height: 1024, accessibility: true), 460)
    }

    func testReadingProgressIgnoresInvalidLayoutsAndClampsBounce() {
        XCTAssertNil(ReadingLayout.percent(offset: 0, distance: 0))
        XCTAssertNil(ReadingLayout.percent(offset: .nan, distance: 100))
        XCTAssertEqual(ReadingLayout.percent(offset: -24, distance: 500), 0)
        XCTAssertEqual(ReadingLayout.percent(offset: 100, distance: 500), 20)
        XCTAssertEqual(ReadingLayout.percent(offset: 530, distance: 500), 100)
    }
}

final class PersonalFeedTests: XCTestCase {
    func testPhrasesRespectBoundariesAndDomains() {
        var feed = PersonalFeed()
        feed.topics = "open source, swift team"
        feed.discovery = 0
        let rows = [
            Story(id: 1, title: "Open sourcing a project"),
            Story(id: 2, title: "Open source project"),
            Story(id: 3, title: "Swift", url: URL(string: "https://team.org")),
            Story(id: 4, title: "News", url: URL(string: "https://swift-team.org"))
        ]
        XCTAssertEqual(feed.rank(rows).map(\.id), [2, 4])
    }

    func testInstructionsAndBoundaries() {
        let rules = PersonalFeed.rules("Show me Swift and AI. Avoid crypto and funding.")
        XCTAssertEqual(rules.0, "swift, ai")
        XCTAssertEqual(rules.1, "crypto, funding")
        var feed = PersonalFeed()
        feed.topics = rules.0
        feed.avoid = rules.1
        feed.discovery = 0
        let stories = [
            Story(id: 1, title: "Mail server internals"),
            Story(id: 2, title: "AI funding"),
            Story(id: 3, title: "Swift and AI"),
            Story(id: 3, title: "Swift and AI"),
            Story(id: 4, title: "Swift", deleted: true)
        ]
        XCTAssertEqual(feed.rank(stories).map(\.id), [3])
    }

    func testExclusionsAndSourceBlocksOverrideDiscoveryAndLearning() {
        var feed = PersonalFeed()
        feed.topics = "swift"
        feed.learn = true
        feed.blocked = ["example.org"]
        feed.avoid = "token sales"
        let stories = [
            Story(id: 1, title: "Token sales in Swift"),
            Story(id: 2, title: "Swift", url: URL(string: "https://www.example.org/story")),
            Story(id: 3, title: "A garden")
        ]
        XCTAssertEqual(feed.rank(stories, interests: ["swift": 10]).map(\.id), [3])
    }

    func testLearningIsOptionalAndFeedbackPersists() throws {
        var feed = PersonalFeed()
        feed.discovery = 0
        feed.topics = "robots"
        let story = Story(id: 1, title: "Orchids")
        let history = ["orchids": 2]
        XCTAssertTrue(feed.rank([story], interests: history).isEmpty)
        feed.learn = true
        XCTAssertEqual(feed.rank([story], interests: history).first?.id, 1)
        feed.learn = false
        feed.feedback(story, direction: 1)
        let copy = try JSONDecoder().decode(PersonalFeed.self, from: JSONEncoder().encode(feed))
        XCTAssertEqual(copy, feed)
        XCTAssertEqual(copy.rank([story]).first?.id, 1)
        feed.feedback(story, direction: -1)
        XCTAssertTrue(feed.rank([story]).isEmpty)
    }

    func testDiscoveryInterleavesAndRanksMatches() {
        var feed = PersonalFeed()
        feed.topics = "open source, swift"
        let stories = [Story(id: 1, title: "Travel"), Story(id: 2, title: "Swift"),
                       Story(id: 3, title: "Open source Swift"), Story(id: 4, title: "Open source"),
                       Story(id: 5, title: "Swift libraries")]
        XCTAssertEqual(feed.rank(stories).map(\.id), [3, 2, 4, 5, 1])
        feed.discovery = 0
        XCTAssertEqual(feed.rank(stories).map(\.id), [3, 2, 4, 5])
    }
}

final class CommentTextTests: XCTestCase {
    func testFormattingAndLinks() throws {
        let html = #"A &amp; B<p><i>hi</i><br><a href="https://example.org/?x=1&amp;y=2" rel="nofollow">link</a><pre><code>&lt;x&gt;</code></pre>"#
        let text = CommentText.render(html, font: .systemFont(ofSize: 18), offline: false)
        XCTAssertEqual(text.string, "A & B\n\nhi\nlink\n\n<x>")
        let font = try XCTUnwrap(text.attribute(.font, at: 7, effectiveRange: nil) as? UIFont)
        XCTAssertTrue(font.fontDescriptor.symbolicTraits.contains(.traitItalic))
        XCTAssertEqual((text.attribute(.link, at: 10, effectiveRange: nil) as? URL)?.absoluteString, "https://example.org/?x=1&y=2")
        let offline = CommentText.render(html, font: .systemFont(ofSize: 18), offline: true)
        XCTAssertNil(offline.attribute(.link, at: 10, effectiveRange: nil))
    }

    func testPendingParagraphsAndEntities() {
        let body = "Hello 👋\nIt's <code>\n\nMore & more"
        let html = Comment.pending(author: "someone", body: body).text!
        XCTAssertEqual(CommentText.render(html, font: .systemFont(ofSize: 17), offline: false).string, body)
    }
}

final class ReadingAssistantTests: XCTestCase {
    func testExcerptsRespectCommentBoundaries() {
        let sample = " First\nsecond line\n---\n\n---\nNext"
        XCTAssertEqual(ReadingAssistant.excerpts(sample, discussion: true), ["First\nsecond line", "Next"])
    }

    func testChunksKeepEveryCharacter() {
        let pieces = [String(repeating: "a", count: 2500), "short", "", String(repeating: "b", count: 900)]
        let chunks = ReadingAssistant.chunks(pieces, limit: 1000)
        XCTAssertTrue(chunks.allSatisfy { $0.count <= 1000 })
        XCTAssertEqual(chunks.joined().replacingOccurrences(of: "\n---\n", with: ""), pieces.joined())
    }

    func testThreadKeepsNestedReplies() throws {
        let json = #"{"author":"op","children":[{"author":"a","text":"one","children":[{"author":null,"text":null,"children":[{"author":"c","text":"deep","children":[]}]},{"author":"b","text":"two","children":[]}]}]}"#
        let thread = try JSONDecoder().decode(ThreadNode.self, from: Data(json.utf8)).flattened()
        XCTAssertEqual(thread.map(\.html), ["one", "deep", "two"])
        XCTAssertEqual(thread.map(\.parent), [nil, nil, "a"])
    }

    func testRelevantCommentsMatchTheQuestion() {
        let picked = ReadingAssistant.relevant(["About cats", "Battery life is poor", "Nothing"], to: "How is the battery?", limit: 100)
        XCTAssertEqual(picked, "Battery life is poor")
    }

    func testLongArticlePreviewIsBounded() {
        let paragraph = String(repeating: "a", count: 401)
        let result = ReadingAssistant.excerpts(Array(repeating: paragraph, count: 8).joined(separator: "\n"), discussion: false)
        XCTAssertEqual(result.count, 5)
        XCTAssertEqual(result.first, String(paragraph.prefix(400)) + "…")
    }

    func testThreadFlatteningPreservesHNKidsRankingOrder() throws {
        let json = """
        {
          "id": 100,
          "author": "op",
          "children": [
            {"id": 3, "author": "third", "text": "Third ranked comment", "children": []},
            {"id": 1, "author": "first", "text": "First ranked comment", "children": [
              {"id": 11, "author": "replier", "text": "Reply to first", "children": []}
            ]},
            {"id": 2, "author": "second", "text": "Second ranked comment", "children": []},
            {"id": 99, "author": "extra", "text": "Unranked extra comment", "children": []}
          ]
        }
        """
        let node = try JSONDecoder().decode(ThreadNode.self, from: Data(json.utf8))
        let flattened = node.flattened(kidsOrder: [1, 2, 3])
        XCTAssertEqual(flattened.map(\.id), [1, 11, 2, 3, 99])
        XCTAssertEqual(flattened[0].depth, 0)
        XCTAssertEqual(flattened[0].replyCount, 1)
        XCTAssertEqual(flattened[1].depth, 1)
        XCTAssertEqual(flattened[1].parent, "first")
    }

    func testAlgoliaThreadIsUsedDirectlyWithoutFirebaseWalkWhenNonEmpty() async throws {
        let algoliaJSON = """
        {"id":101,"author":"op","children":[{"id":202,"author":"bob","text":"Second","children":[]},{"id":201,"author":"ada","text":"First","children":[]}]}
        """
        FixtureURLProtocol.reset(responses: [
            "/api/v1/items/101": Data(algoliaJSON.utf8)
        ])
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FixtureURLProtocol.self]
        let client = HackerNewsClient(session: URLSession(configuration: configuration))
        // Expected descendants = 100 (Algolia only has 2, well below 90%), yet Algolia should still be used without Firebase fallback.
        let story = Story(id: 101, by: "op", title: "Hot story", url: nil, text: nil, score: 500, time: 1, descendants: 100, kids: [201, 202], type: "story", deleted: nil, dead: nil)
        let thread = try await client.fetchThread(story: story)
        XCTAssertEqual(thread.map(\.id), [201, 202])
        XCTAssertEqual(FixtureURLProtocol.recordedRequests.map { $0.url?.path }, ["/api/v1/items/101"])
    }

    func testCommentSelectionRanksFormatsIncludesBestReplyAndExpertiseSlots() {
        var comments: [ThreadComment] = [
            // Short low-signal comment should be skipped when substantive comments exist.
            ThreadComment(id: 10, author: "shorty", parent: nil, html: "Nice!", replyCount: 0, depth: 0)
        ]
        // 16 substantive top-level comments (1..16).
        for idx in 1...16 {
            comments.append(ThreadComment(
                id: 100 + idx,
                author: "user\(idx)",
                parent: nil,
                html: "This is substantive comment number \(idx) discussing the architecture and tradeoffs in detail.",
                replyCount: idx == 1 ? 3 : 0,
                depth: 0
            ))
            if idx == 1 {
                comments.append(ThreadComment(id: 201, author: "smallreply", parent: "user1", html: "Agreed.", replyCount: 0, depth: 1))
                comments.append(ThreadComment(id: 202, author: "bigreply", parent: "user1", html: "Counterpoint: benchmarks show memory overhead doubles under load.", replyCount: 5, depth: 1))
            }
        }
        // 17th comment outside top 15 with first-hand expertise signal.
        comments.append(ThreadComment(
            id: 999,
            author: "maintainer",
            parent: nil,
            html: "I'm the author of this library and we built the scheduler specifically to avoid lock contention.",
            replyCount: 2,
            depth: 0
        ))

        let selection = ReadingAssistant.selectComments(comments, limit: 9000, renderHTML: { $0 })
        XCTAssertFalse(selection.formattedText.contains("shorty"))
        XCTAssertTrue(selection.formattedText.contains("[1] user1 (3 replies):"))
        XCTAssertTrue(selection.formattedText.contains("[1a] bigreply → user1:"))
        XCTAssertTrue(selection.formattedText.contains("maintainer"))
        XCTAssertEqual(selection.citationMap[1], 101)
        XCTAssertEqual(selection.totalCount, comments.count)
        XCTAssertGreaterThan(selection.selectedCount, 15)
        XCTAssertLessThanOrEqual(selection.formattedText.count, 9000)
    }

    func testQARetrievalRespectsWholeWordsShortTermsStopWordsAndFallback() {
        let pieces = [
            "I trust this approach for general systems.",
            "Rust gives memory safety without a garbage collector.",
            "We benchmarked C++ and Go on an iOS GPU for LLM inference.",
            "SQLite WAL mode improved write throughput dramatically."
        ]

        // Whole-word match: "rust" must NOT match "trust".
        let rustMatch = ReadingAssistant.relevant(pieces, to: "What do people think about Rust?", limit: 500)
        XCTAssertEqual(rustMatch, "Rust gives memory safety without a garbage collector.")

        // Short technical terms ("C++", "Go", "GPU", "LLM", "iOS").
        let shortMatch = ReadingAssistant.relevant(pieces, to: "How does C++ and GPU perform for LLM?", limit: 500)
        XCTAssertEqual(shortMatch, "We benchmarked C++ and Go on an iOS GPU for LLM inference.")

        // Fallback to top comments when nothing matches.
        let noMatchEmpty = ReadingAssistant.relevant(pieces, to: "What about quantum computing?", limit: 200, fallbackToTop: false)
        XCTAssertEqual(noMatchEmpty, "")
        let noMatchFallback = ReadingAssistant.relevant(pieces, to: "What about quantum computing?", limit: 200, fallbackToTop: true)
        XCTAssertTrue(noMatchFallback.contains("I trust this approach"))
    }
}

final class WebsiteResponseValidationTests: XCTestCase {
    func testCommentValidationAcceptsHNPageAndRejectsRateLimitsAndBareErrors() {
        XCTAssertNoThrow(try HNWebsiteClient.validateCommentResponse(#"<html><body><table id="hnmain"><tr><td><a id="me">ada</a></td></tr></table></body></html>"#))
        XCTAssertThrowsError(try HNWebsiteClient.validateCommentResponse("You're posting too fast. Please slow down. Thanks."))
        XCTAssertThrowsError(try HNWebsiteClient.validateCommentResponse("Unknown or expired link."))
        XCTAssertThrowsError(try HNWebsiteClient.validateCommentResponse(#"<html><body><table id="hnmain"><form action="login"></form></table></body></html>"#))
    }

    func testSubmissionValidationAcceptsHNPageAndRejectsDuplicatesAndErrors() {
        XCTAssertNoThrow(try HNWebsiteClient.validateSubmissionResponse(#"<html><body><table id="hnmain"><tr><td><a id="me">ada</a></td></tr></table></body></html>"#))
        XCTAssertThrowsError(try HNWebsiteClient.validateSubmissionResponse("That URL has already been submitted."))
        XCTAssertThrowsError(try HNWebsiteClient.validateSubmissionResponse("You're posting too fast. Please slow down."))
        XCTAssertThrowsError(try HNWebsiteClient.validateSubmissionResponse(#"<html><body><table id="hnmain"><input name="fnop" value="submit-page"></table></body></html>"#))
        XCTAssertThrowsError(try HNWebsiteClient.validateSubmissionResponse("Something went wrong."))
    }
}
