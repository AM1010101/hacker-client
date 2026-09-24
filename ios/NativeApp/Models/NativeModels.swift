import Foundation

enum FeedKind: String, CaseIterable, Identifiable, Codable {
    case top
    case new
    case best
    case ask
    case show
    case launch
    case arxiv

    var id: String { rawValue }
    var title: String {
        switch self {
        case .launch: return "Launch HN"
        case .arxiv: return "arXiv"
        default: return rawValue.capitalized
        }
    }

    var endpoint: String {
        switch self {
        case .top: return "topstories"
        case .new: return "newstories"
        case .best: return "beststories"
        case .ask: return "askstories"
        case .show: return "showstories"
        case .launch, .arxiv: return ""
        }
    }
}

struct Story: Codable, Identifiable, Hashable {
    let id: Int
    var by: String?
    var title: String
    var url: URL?
    var text: String?
    var score: Int?
    var time: Int?
    var descendants: Int?
    var kids: [Int]?
    var type: String?
    var deleted: Bool?
    var dead: Bool?

    var webURL: URL? {
        guard let url,
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              url.host != nil else { return nil }
        return url
    }
    var isTextPost: Bool { webURL == nil && text != nil }
    var sourceDomain: String? {
        guard let host = webURL?.host else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

struct Comment: Codable, Identifiable, Hashable {
    let id: Int
    var by: String?
    var text: String?
    var time: Int?
    var kids: [Int]?
    var deleted: Bool?
    var dead: Bool?

    var isVisible: Bool { deleted != true && dead != true }

    static func pending(author: String, body: String) -> Comment {
        let paragraphs = body.trimmingCharacters(in: .whitespacesAndNewlines)
            .components(separatedBy: "\n\n")
            .map { paragraph in
                "<p>\(escapeCommentHTML(paragraph).replacingOccurrences(of: "\n", with: "<br>"))</p>"
            }
            .joined()
        return Comment(
            id: -Int.random(in: 1...Int.max),
            by: author,
            text: paragraphs,
            time: Int(Date().timeIntervalSince1970),
            kids: [],
            deleted: false,
            dead: false
        )
    }
}

private func escapeCommentHTML(_ value: String) -> String {
    value.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
        .replacingOccurrences(of: "'", with: "&#39;")
}

struct AlgoliaHit: Decodable, Identifiable {
    let objectID: String
    let title: String?
    let url: URL?
    let author: String?
    let points: Int?
    let createdAtI: Int?
    let numComments: Int?

    var id: String { objectID }
}

struct AlgoliaResponse: Decodable {
    let hits: [AlgoliaHit]
    let page: Int
    let nbPages: Int
}

struct OfflineArticle: Codable {
    var title: String
    var byline: String?
    var html: String
    var plainText: String
    var relativeHTMLPath: String
}

struct OfflineSnapshot: Codable {
    var id: UUID = UUID()
    var createdAt: Date = Date()
    var sourceFeed: FeedKind = .top
    var requestedStoryCount: Int = 20
    var includesBookmarks = false
    var sourceStoryIDs: [Int]?
    var includedBookmarks: [Story]?
    var stories: [Story] = []
    var commentsByParent: [Int: [Comment]] = [:]
    var articlesByStory: [Int: OfflineArticle] = [:]
    var completedStoryIDs: Set<Int> = []
    var phase = "Ready"
    var isComplete = false
    var errorMessage: String?
}

enum NativeAppError: LocalizedError {
    case invalidResponse
    case httpStatus(Int)
    case itemUnavailable(Int)
    case accountMessage(String)

    var errorDescription: String? {
        switch self {
        case .invalidResponse: return "The server returned an invalid response."
        case .httpStatus(let status): return "The server returned HTTP \(status)."
        case .itemUnavailable(let id): return "Hacker News item \(id) is unavailable."
        case .accountMessage(let message): return message
        }
    }
}
