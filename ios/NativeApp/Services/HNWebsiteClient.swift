import Foundation

struct HNWebsiteClient {
    private let root = URL(string: "https://news.ycombinator.com")!
    private let session: URLSession

    init(session: URLSession = .shared) { self.session = session }

    func login(username: String, password: String) async throws -> String {
        let html = try await postForm("/login", fields: ["acct": username, "pw": password, "goto": "news"])
        if let user = HNHTMLParser.loggedInUser(in: html) { return user }
        if html.range(of: "Bad login", options: .caseInsensitive) != nil {
            throw NativeAppError.account("Incorrect username or password.")
        }
        if let user = try? await whoAmI() { return user }
        throw NativeAppError.account("Login failed. Check your details and try again.")
    }

    func whoAmI() async throws -> String {
        let html = try await get("/news", cache: .reloadIgnoringLocalCacheData)
        guard let user = HNHTMLParser.loggedInUser(in: html) else { throw NativeAppError.account("Hacker News session has expired.") }
        return user
    }

    func logout() async {
        if let html = try? await get("/news"), let href = HNHTMLParser.anchorHref(in: html, id: "logout") {
            _ = try? await get(href)
        }
        let cookieStorage = session.configuration.httpCookieStorage ?? HTTPCookieStorage.shared
        if let cookies = cookieStorage.cookies(for: root) {
            for cookie in cookies { cookieStorage.deleteCookie(cookie) }
        }
    }

    func vote(itemID: Int, wantUpvoted: Bool) async throws -> Bool {
        let page = try await get("/item?id=\(itemID)", cache: .reloadIgnoringLocalCacheData)
        let isUpvoted = HNHTMLParser.anchorHref(in: page, id: "un_\(itemID)") != nil
        if isUpvoted == wantUpvoted { return isUpvoted }
        let linkID = wantUpvoted ? "up_\(itemID)" : "un_\(itemID)"
        guard let href = HNHTMLParser.anchorHref(in: page, id: linkID),
              let url = URL(string: href, relativeTo: root)?.absoluteURL,
              url.scheme == "https",
              url.host == root.host,
              url.path == "/vote",
              URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value == String(itemID),
              URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "how" })?.value == (wantUpvoted ? "up" : "un"),
              URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "auth" })?.value?.isEmpty == false else {
            if HNHTMLParser.loggedInUser(in: page) == nil { throw NativeAppError.account("Session expired. Sign in again.") }
            throw NativeAppError.account("Hacker News did not provide a valid vote link.")
        }
        _ = try await get(url.path + "?" + (URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery ?? ""))
        let confirmedPage = try await get("/item?id=\(itemID)", cache: .reloadIgnoringLocalCacheData)
        let confirmed = HNHTMLParser.anchorHref(in: confirmedPage, id: "un_\(itemID)") != nil
        guard confirmed == wantUpvoted else { throw NativeAppError.account("Hacker News did not confirm the vote.") }
        return confirmed
    }

    func postComment(parentID: Int, text: String, isReply: Bool) async throws {
        let formPage = isReply ? "/reply?id=\(parentID)" : "/item?id=\(parentID)"
        let html = try await get(formPage)
        guard let hmac = HNHTMLParser.inputValue(in: html, name: "hmac") else {
            if HNHTMLParser.loggedInUser(in: html) == nil { throw NativeAppError.account("Session expired. Sign in again.") }
            throw NativeAppError.account("Could not load the comment form.")
        }
        let result = try await postForm("/comment", fields: [
            "parent": String(parentID), "goto": "item?id=\(parentID)", "hmac": hmac, "text": text
        ])
        try Self.validateCommentResponse(result)
    }

    func submitStory(title: String, url: String, text: String) async throws {
        let page = try await get("/submit")
        guard let fnid = HNHTMLParser.inputValue(in: page, name: "fnid") else {
            if HNHTMLParser.loggedInUser(in: page) == nil { throw NativeAppError.account("Session expired. Sign in again.") }
            throw NativeAppError.account("Could not load the submission form.")
        }
        var fields = ["fnid": fnid, "fnop": "submit-page", "title": title]
        if !url.isEmpty { fields["url"] = url }
        if !text.isEmpty { fields["text"] = text }
        let result = try await postForm("/r", fields: fields)
        try Self.validateSubmissionResponse(result)
    }

    static func validateCommentResponse(_ html: String) throws {
        if html.range(of: "posting too fast|slow down", options: [.regularExpression, .caseInsensitive]) != nil {
            throw NativeAppError.account("You're posting too fast. Wait a moment and try again.")
        }
        if html.range(of: "please log in|you have to be logged in", options: [.regularExpression, .caseInsensitive]) != nil {
            throw NativeAppError.account("Session expired. Sign in again.")
        }
        if html.range(of: "please try again|that's not a valid|unknown or expired|comments are closed|no such item|text required", options: [.regularExpression, .caseInsensitive]) != nil {
            throw NativeAppError.account("Hacker News rejected the comment. Try again.")
        }
        let isHNPage = html.range(of: #"id=["']hnmain["']"#, options: [.regularExpression, .caseInsensitive]) != nil
        let isLoginOnly = html.range(of: #"action=["']login["']"#, options: [.regularExpression, .caseInsensitive]) != nil && HNHTMLParser.loggedInUser(in: html) == nil
        guard isHNPage, !isLoginOnly else {
            throw NativeAppError.account("Hacker News did not confirm the comment. Try again.")
        }
    }

    static func validateSubmissionResponse(_ html: String) throws {
        if html.range(of: "that url has already been submitted", options: .caseInsensitive) != nil {
            throw NativeAppError.account("That URL has already been submitted.")
        }
        if html.range(of: "posting too fast|slow down", options: [.regularExpression, .caseInsensitive]) != nil {
            throw NativeAppError.account("You're submitting too fast. Wait a moment and try again.")
        }
        if html.range(of: "please log in|you have to be logged in", options: [.regularExpression, .caseInsensitive]) != nil {
            throw NativeAppError.account("Session expired. Sign in again.")
        }
        if html.range(of: #"name=["']fnop["']\s+value=["']submit-page"#, options: .regularExpression) != nil {
            throw NativeAppError.account("Submission rejected. Check the title and URL.")
        }
        if html.range(of: "unknown or expired|please try again|that's not a valid", options: [.regularExpression, .caseInsensitive]) != nil {
            throw NativeAppError.account("Hacker News rejected the submission. Try again.")
        }
        let isHNPage = html.range(of: #"id=["']hnmain["']"#, options: [.regularExpression, .caseInsensitive]) != nil
        let isLoginOnly = html.range(of: #"action=["']login["']"#, options: [.regularExpression, .caseInsensitive]) != nil && HNHTMLParser.loggedInUser(in: html) == nil
        guard isHNPage, !isLoginOnly else {
            throw NativeAppError.account("Hacker News did not confirm the submission. Try again.")
        }
    }

    private func get(_ path: String, cache: URLRequest.CachePolicy = .useProtocolCachePolicy) async throws -> String {
        guard let url = URL(string: path, relativeTo: root) else { throw NativeAppError.invalidResponse }
        var request = URLRequest(url: url, cachePolicy: cache)
        request.setValue("text/html", forHTTPHeaderField: "Accept")
        return try await send(request)
    }

    private func postForm(_ path: String, fields: [String: String]) async throws -> String {
        guard let url = URL(string: path, relativeTo: root) else { throw NativeAppError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.encodedFormBody(fields: fields)
        return try await send(request)
    }

    static func encodedFormBody(fields: [String: String]) -> Data? {
        var components = URLComponents()
        components.queryItems = fields.map { URLQueryItem(name: $0.key, value: $0.value) }
        return components.percentEncodedQuery?.data(using: .utf8)
    }

    private func send(_ request: URLRequest) async throws -> String {
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw NativeAppError.invalidResponse }
        guard (200..<400).contains(response.statusCode) else { throw NativeAppError.httpStatus(response.statusCode) }
        return String(decoding: data, as: UTF8.self)
    }

}

extension NativeAppError {
    static func account(_ message: String) -> NativeAppError { .accountMessage(message) }
}
