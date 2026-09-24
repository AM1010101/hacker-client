import SwiftUI
import WebKit
import UIKit

private enum ArticleSessionCache {
    struct Entry { let title: String; let byline: String; let html: String; let plainText: String }
    static var entries: [URL: Entry] = [:]

    static func save(_ entry: Entry, for url: URL) {
        entries[url] = entry
        if entries.count > 50, let oldestKey = entries.keys.first(where: { $0 != url }) { entries.removeValue(forKey: oldestKey) }
    }
}

struct ReaderView: View {
    let story: Story
    let offlineHTMLURL: URL?
    @State private var articleHTML: String?
    @State private var articlePlainText: String?
    @State private var extractedTitle: String?
    @State private var extractedByline: String?
    @State private var isLoading = true
    @State private var extractionFailed = false
    @Environment(\.openURL) private var openURL

    init(story: Story, offlineHTMLURL: URL? = nil, offlineTitle: String? = nil, offlineByline: String? = nil, offlinePlainText: String? = nil) {
        self.story = story
        self.offlineHTMLURL = offlineHTMLURL
        let cached = offlineHTMLURL == nil ? story.webURL.flatMap { ArticleSessionCache.entries[$0] } : nil
        _articleHTML = State(initialValue: cached?.html)
        _articlePlainText = State(initialValue: offlinePlainText ?? cached?.plainText)
        _extractedTitle = State(initialValue: offlineTitle ?? cached?.title)
        _extractedByline = State(initialValue: offlineByline ?? cached?.byline)
        _isLoading = State(initialValue: offlineHTMLURL == nil)
    }

    var body: some View {
        Group {
            if let url = story.webURL {
                ReaderWebView(url: url, offlineHTMLURL: offlineHTMLURL, articleHTML: $articleHTML, articlePlainText: $articlePlainText, extractedTitle: $extractedTitle, extractedByline: $extractedByline, isLoading: $isLoading, extractionFailed: $extractionFailed)
                    .overlay(alignment: .top) {
                        if extractionFailed {
                            HStack {
                                Text("Reader view is unavailable.")
                                Spacer()
                                if offlineHTMLURL == nil {
                                    Button("Open original") { openURL(url) }
                                }
                            }
                            .font(.footnote)
                            .padding(10)
                            .background(.regularMaterial)
                        } else if isLoading {
                            ProgressView().padding(8).background(.regularMaterial, in: Capsule()).padding(.top, 8)
                        }
                    }
            } else {
                Text("This story has no article link.")
            }
        }
        .navigationTitle(extractedTitle ?? story.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                Button {
                    let parts = [extractedTitle ?? story.title, articlePlainText].compactMap { $0 }.filter { !$0.isEmpty }
                    UIPasteboard.general.string = parts.joined(separator: "\n\n")
                } label: { Image(systemName: "doc.on.doc") }
                .accessibilityLabel("Copy article text")
                if let url = story.webURL {
                    ShareButton(items: [url])
                    if offlineHTMLURL == nil {
                        Button { openURL(url) } label: { Image(systemName: "safari") }
                            .accessibilityLabel("Open original article")
                    }
                }
            }
        }
    }
}

private struct ReaderWebView: UIViewRepresentable {
    let url: URL
    let offlineHTMLURL: URL?
    @Binding var articleHTML: String?
    @Binding var articlePlainText: String?
    @Binding var extractedTitle: String?
    @Binding var extractedByline: String?
    @Binding var isLoading: Bool
    @Binding var extractionFailed: Bool

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> WKWebView {
        let contentController = WKUserContentController()
        if let scriptURL = Bundle.main.url(forResource: "Readability", withExtension: "js"),
           let source = try? String(contentsOf: scriptURL, encoding: .utf8) {
            contentController.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        let configuration = WKWebViewConfiguration()
        configuration.userContentController = contentController
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        if let offlineHTMLURL {
            context.coordinator.renderingExtractedArticle = true
            webView.loadFileURL(offlineHTMLURL, allowingReadAccessTo: offlineHTMLURL.deletingLastPathComponent())
        } else if let articleHTML {
            context.coordinator.lastHTML = articleHTML
            context.coordinator.renderingExtractedArticle = true
            webView.loadHTMLString(articleHTML, baseURL: url)
        } else {
            webView.load(URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad))
        }
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        if let html = articleHTML, context.coordinator.lastHTML != html {
            context.coordinator.lastHTML = html
            context.coordinator.renderingExtractedArticle = true
            webView.loadHTMLString(html, baseURL: url)
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var parent: ReaderWebView
        var lastHTML: String?
        var renderingExtractedArticle = false
        init(parent: ReaderWebView) { self.parent = parent }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if renderingExtractedArticle {
                renderingExtractedArticle = false
                parent.isLoading = false
                return
            }
            let extraction = """
            (() => {
              try {
                const parsed = new Readability(document.cloneNode(true)).parse();
                if (!parsed || !parsed.content) return null;
                return {title: parsed.title || document.title, byline: parsed.byline || '', content: parsed.content, text: parsed.textContent || ''};
              } catch (_) { return null; }
            })()
            """
            webView.evaluateJavaScript(extraction) { [weak self] value, _ in
                guard let self else { return }
                DispatchQueue.main.async {
                    self.parent.isLoading = false
                    guard let result = value as? [String: String], let content = result["content"] else {
                        self.parent.extractionFailed = true
                        return
                    }
                    self.parent.extractedTitle = result["title"]
                    self.parent.extractedByline = result["byline"]
                    self.parent.articlePlainText = result["text"]
                    let byline = result["byline"].map { "<div class=\"reader-byline\">\(escapeHTML($0))</div>" } ?? ""
                    let safeContent = ReaderHTMLSanitizer.sanitize(content, allowRemoteImages: true)
                    let html = "<html><head><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><style>body{font:-apple-system-body;line-height:1.55;padding:18px;max-width:760px;margin:auto}.reader-byline{color:#777;font-size:.92em;margin:0 0 20px}img{max-width:100%;height:auto}pre{white-space:pre-wrap;overflow-wrap:anywhere}a{color:#d97706}</style></head><body>\(byline)\(safeContent)</body></html>"
                    self.parent.articleHTML = html
                    if let title = result["title"], let text = result["text"] {
                        let url = self.parent.url
                        ArticleSessionCache.save(ArticleSessionCache.Entry(title: title, byline: result["byline"] ?? "", html: html, plainText: text), for: url)
                    }
                }
            }
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let target = navigationAction.request.url else {
                decisionHandler(.cancel)
                return
            }

            if let offlineHTMLURL = parent.offlineHTMLURL {
                let directory = offlineHTMLURL.deletingLastPathComponent().standardizedFileURL.path + "/"
                let targetPath = target.standardizedFileURL.path
                guard target.isFileURL, targetPath.hasPrefix(directory), navigationAction.navigationType != .linkActivated else {
                    decisionHandler(.cancel)
                    return
                }
                decisionHandler(.allow)
                return
            }

            guard let scheme = target.scheme?.lowercased(), ["http", "https"].contains(scheme), target.host != nil else {
                decisionHandler(.cancel)
                return
            }
            if navigationAction.navigationType == .linkActivated {
                UIApplication.shared.open(target, options: [:])
                decisionHandler(.cancel)
            } else {
                decisionHandler(.allow)
            }
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            parent.isLoading = false
            parent.extractionFailed = true
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            parent.isLoading = false
            parent.extractionFailed = true
        }
    }
}

private func escapeHTML(_ value: String) -> String {
    value.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
        .replacingOccurrences(of: "'", with: "&#39;")
}

struct ShareButton: View {
    let items: [Any]
    @State private var isPresented = false
    var body: some View {
        Button { isPresented = true } label: { Image(systemName: "square.and.arrow.up") }
            .sheet(isPresented: $isPresented) { ActivityView(items: items) }
    }
}

private struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
