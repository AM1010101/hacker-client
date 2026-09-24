import Foundation
import WebKit

struct ExtractedOfflineArticle {
    var sourceURL: URL
    var title: String
    var byline: String
    var html: String
    var plainText: String
}

@MainActor
final class WebArticleExtractor: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<ExtractedOfflineArticle?, Never>?

    func extract(url: URL) async -> ExtractedOfflineArticle? {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                self.continuation = continuation
                let configuration = WKWebViewConfiguration()
                let controller = WKUserContentController()
                if let scriptURL = Bundle.main.url(forResource: "Readability", withExtension: "js"),
                   let source = try? String(contentsOf: scriptURL, encoding: .utf8) {
                    controller.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
                }
                configuration.userContentController = controller
                let view = WKWebView(frame: .zero, configuration: configuration)
                view.navigationDelegate = self
                webView = view
                view.load(URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad))
                DispatchQueue.main.asyncAfter(deadline: .now() + 25) { [weak self] in self?.finish(nil) }
            }
        } onCancel: { [weak self] in
            Task { @MainActor in self?.finish(nil) }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let script = """
        (() => {
          try {
            const article = new Readability(document.cloneNode(true)).parse();
            return article && article.content ? {title: article.title || document.title, byline: article.byline || '', html: article.content, text: article.textContent || ''} : null;
          } catch (_) { return null; }
        })()
        """
        webView.evaluateJavaScript(script) { [weak self] value, _ in
            guard let self else { return }
            let article: ExtractedOfflineArticle?
            if let result = value as? [String: String], let html = result["html"] {
                article = ExtractedOfflineArticle(sourceURL: self.webView?.url ?? URL(string: "https://news.ycombinator.com")!, title: result["title"] ?? "Article", byline: result["byline"] ?? "", html: html, plainText: result["text"] ?? "")
            } else { article = nil }
            self.finish(article)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(nil) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(nil) }

    private func finish(_ article: ExtractedOfflineArticle?) {
        guard continuation != nil else { return }
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView = nil
        continuation?.resume(returning: article)
        continuation = nil
    }
}
