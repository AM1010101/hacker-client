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
