import Foundation

enum ReaderHTMLSanitizer {
    static func sanitize(_ input: String, allowRemoteImages: Bool) -> String {
        var html = input
        let blockPatterns = [
            #"(?is)<(script|style|form|button|textarea|select|option|frame|frameset|iframe|object|applet|embed|video|audio|source|link|meta|base|svg)\b[^>]*>.*?</\1\s*>"#,
            #"(?is)<(script|style|form|button|input|textarea|select|option|frame|frameset|iframe|object|applet|embed|video|audio|source|link|meta|base|svg)\b[^>]*/?>"#
        ]
        for pattern in blockPatterns {
            html = html.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }

        html = html.replacingOccurrences(
            of: #"(?i)\s+on[a-z]+\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#,
            with: "",
            options: .regularExpression
        )
        html = html.replacingOccurrences(
            of: #"(?i)\s+(style|srcdoc|srcset|poster|background|action|formaction)\s*=\s*(?:"[^"]*"|'[^']*'|[^\s>]+)"#,
            with: "",
            options: .regularExpression
        )
        html = html.replacingOccurrences(
            of: #"(?i)\s+(href|src|xlink:href)\s*=\s*(["']?)\s*(javascript:|vbscript:|data:)[^\s"'>]*\2"#,
            with: "",
            options: .regularExpression
        )
        if !allowRemoteImages {
            html = html.replacingOccurrences(
                of: #"(?i)\s+src\s*=\s*(["'])(?:https?:|//|file:)[^"']*\1"#,
                with: "",
                options: .regularExpression
            )
        }
        return html
    }
}
