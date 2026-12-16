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

struct PersonalFeed: Codable, Identifiable, Equatable {
    var id = UUID()
    var name = "For You"
    var prompt = ""
    var topics = ""
    var avoid = ""
    var discovery = 20
    var learn = false
    var weights: [String: Int] = [:]
    var blocked: Set<String> = []

    private static let filler = Set("""
        a an the and or with without in i im i'm want would like to read see show me articles news
        stories on of about please my interested for especially more from less any all that are
        give find love enjoy posts focus prefer include prioritise prioritize featuring related
        """.split(whereSeparator: { $0.isWhitespace }).map(String.init))

    static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "+" && $0 != "#" }
            .map(String.init).filter { $0.count > 1 && !filler.contains($0) }
    }

    static func rules(_ input: String) -> (String, String) {
        var wanted = [String]()
        var excluded = [String]()
        var negative = false
        for word in input.lowercased().split(whereSeparator: { $0.isWhitespace }) {
            let token = word.trimmingCharacters(in: .punctuationCharacters)
            if ["avoid", "exclude", "skip", "no", "without", "not", "ignore", "hide"].contains(token) {
                negative = true
            } else if ["include", "prefer", "prioritise", "prioritize", "show"].contains(token) {
                negative = false
            } else {
                for term in words(String(word)) {
                    if negative {
                        if !excluded.contains(term) { excluded.append(term) }
                    } else if !wanted.contains(term) { wanted.append(term) }
                }
            }
            if let last = word.last, ".!?;".contains(last) { negative = false }
        }
        return (wanted.joined(separator: ", "), excluded.joined(separator: ", "))
    }

    mutating func feedback(_ story: Story, direction: Int) {
        for term in Set(Self.words(story.title).prefix(10)) {
            let weight = min(6, max(-6, (weights[term] ?? 0) + direction * 2))
            weights[term] = weight == 0 ? nil : weight
        }
    }

    struct Pick: Identifiable {
        let story: Story
        let reason: String
        let score: Int
        var id: Int { story.id }
    }

    private static func phrases(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: ",;\n"))
            .map { words($0).joined(separator: " ") }.filter { !$0.isEmpty }
    }

    func rank(_ candidates: [Story], interests: [String: Int] = [:]) -> [Pick] {
        let include = Set(Self.phrases(topics)).sorted()
        let exclude = Self.phrases(avoid)
        let phrases = Dictionary(uniqueKeysWithValues: Set(include + exclude).filter { $0.contains(" ") }
            .map { ($0, $0.split(separator: " ").map(String.init)) })
        var seen = Set<Int>()
        var matches = [Pick]()
        var extras = [Pick]()
        for story in candidates {
            guard seen.insert(story.id).inserted, story.dead != true, story.deleted != true else { continue }
            let host = story.sourceDomain ?? ""
            guard !blocked.contains(host) else { continue }
            let title = Self.words(story.title)
            let domain = Self.words(host)
            let terms = Set(title)
            let tokens = terms.union(domain)
            func contains(_ term: String) -> Bool {
                guard let phrase = phrases[term] else { return tokens.contains(term) }
                guard let first = phrase.first, tokens.contains(first) else { return false }
                return title.indices.contains { title[$0...].starts(with: phrase) }
                    || domain.indices.contains { domain[$0...].starts(with: phrase) }
            }
            guard !exclude.contains(where: contains) else { continue }
            let hits = include.filter(contains)
            let votes = weights.isEmpty ? 0 : terms.reduce(0) { $0 + (weights[$1] ?? 0) }
            let learned = learn ? terms.reduce(0) { $0 + (interests[$1] ?? 0) } : 0
            let quality = min(8, max(0, story.score ?? 0) / 50) + min(4, (story.descendants ?? 0) / 25)
            let relevance = hits.count * 12 + votes * 3 + min(6, learned)
            if relevance > 0 {
                var reasons = Array(hits.prefix(3))
                if votes > 0 { reasons.append("your feedback") }
                if learned > 0 { reasons.append("reading history") }
                matches.append(Pick(story: story, reason: "Matches " + reasons.joined(separator: " · "), score: relevance + quality))
            } else if votes >= 0 {
                extras.append(Pick(story: story, reason: "Discovery · outside your topics", score: quality))
            }
        }
        matches.sort { $0.score > $1.score }
        extras.sort { $0.score > $1.score }
        guard discovery > 0 else { return matches }
        if matches.isEmpty { return Array(extras.prefix(5)) }
        var results = [Pick]()
        var extra = extras.makeIterator()
        for pick in matches {
            results.append(pick)
            if (results.count + 1) % max(2, 100 / discovery) == 0, let next = extra.next() {
                results.append(next)
            }
        }
        return results
    }
}

/// Base layout on usable window space, including narrow iPad windows.
enum ReadingLayout {
    static func sidebar(width: CGFloat, height: CGFloat, accessibility: Bool) -> CGFloat? {
        let minimum: CGFloat = accessibility ? 440 : 320
        let reading: CGFloat = accessibility ? 560 : 380
        guard height >= 420, width >= minimum + reading + 1 else { return nil }
        return min(width - reading - 1, max(minimum, min(460, (width * 0.4).rounded())))
    }

    static func percent(offset: CGFloat, distance: CGFloat) -> Int? {
        guard offset.isFinite, distance.isFinite, distance > 1 else { return nil }
        return Int((max(0, min(1, offset / distance)) * 100).rounded())
    }
}
