import XCTest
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
        FixtureURLProtocol.responses = [
            "/v0/topstories.json": try Data(contentsOf: fixtureURL("topstories", extension: "json")),
            "/v0/item/101.json": try Data(contentsOf: fixtureURL("story", extension: "json"))
        ]
        let client = HackerNewsClient(session: fixtureSession())
        let ids = try await client.fetchFeedIDs(.top)
        let stories = try await client.fetchStoriesStrict(ids: [ids[0]])
        XCTAssertEqual(ids, [101, 102])
        XCTAssertEqual(stories.first?.descendants, 12)
        XCTAssertEqual(stories.first?.kids, [201])
    }

    func testOpeningDiscussionUsesLatestCountAndCommentIDs() async throws {
        FixtureURLProtocol.responses = [
            "/v0/item/101.json": try Data(contentsOf: fixtureURL("story-refreshed", extension: "json")),
            "/v0/item/201.json": try Data(contentsOf: fixtureURL("comment-201", extension: "json")),
            "/v0/item/202.json": try Data(contentsOf: fixtureURL("comment-202", extension: "json"))
        ]

        let discussion = try await HackerNewsClient(session: fixtureSession()).fetchDiscussion(storyID: 101)

        XCTAssertEqual(discussion.story.descendants, 14)
        XCTAssertEqual(discussion.story.kids, [201, 202])
        XCTAssertEqual(discussion.comments.map(\.id), [201, 202])
    }

    func testDecodesAlgoliaSearchPage() async throws {
        FixtureURLProtocol.responses = [
            "/api/v1/search": try Data(contentsOf: fixtureURL("algolia", extension: "json"))
        ]
        let response = try await HackerNewsClient(session: fixtureSession()).search("native iOS")
        XCTAssertEqual(response.hits.first?.objectID, "101")
        XCTAssertEqual(response.hits.first?.numComments, 12)
        XCTAssertEqual(response.nbPages, 4)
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
}

final class NativeModelTests: XCTestCase {
    func testStoryShowsCleanSourceDomain() {
        let story = Story(id: 1, by: nil, title: "A story", url: URL(string: "https://www.example.com/article"), text: nil, score: nil, time: nil, descendants: nil, kids: nil, type: nil, deleted: nil, dead: nil)
        XCTAssertEqual(story.sourceDomain, "example.com")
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

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let path = request.url?.path, let data = Self.responses[path],
              let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"]) else {
            client?.urlProtocol(self, didFailWithError: NativeAppError.invalidResponse)
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
