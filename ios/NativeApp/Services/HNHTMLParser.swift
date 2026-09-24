import Foundation

enum HNHTMLParser {
    static func loggedInUser(in html: String) -> String? {
        guard let tag = firstMatch(in: html, pattern: #"<a\b[^>]*\bid=[\"']me[\"'][^>]*>"#),
              let href = attribute("href", in: tag),
              let components = URLComponents(string: "https://news.ycombinator.com/\(href)"),
              components.path.hasSuffix("user"),
              let name = components.queryItems?.first(where: { $0.name == "id" })?.value else { return nil }
        return name
    }

    static func anchorHref(in html: String, id: String) -> String? {
        let escapedID = NSRegularExpression.escapedPattern(for: id)
        guard let tag = firstMatch(in: html, pattern: #"<a\b(?=[^>]*\bid=[\"']"# + escapedID + #"[\"'])[^>]*>"#) else { return nil }
        return attribute("href", in: tag)
    }

    static func inputValue(in html: String, name: String) -> String? {
        let escapedName = NSRegularExpression.escapedPattern(for: name)
        guard let tag = firstMatch(in: html, pattern: #"<input\b(?=[^>]*\bname=[\"']"# + escapedName + #"[\"'])[^>]*>"#) else { return nil }
        return attribute("value", in: tag)
    }

    private static func attribute(_ name: String, in tag: String) -> String? {
        let escapedName = NSRegularExpression.escapedPattern(for: name)
        guard let value = firstCapture(in: tag, pattern: #"\b"# + escapedName + #"\s*=\s*[\"']([^\"']*)[\"']"#) else { return nil }
        return value.replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&#x2F;", with: "/")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }

    private static func firstMatch(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        return String(text[range])
    }

    private static func firstCapture(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
