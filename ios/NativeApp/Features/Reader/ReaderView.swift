import SwiftUI
import WebKit
import UIKit

struct ReaderView: View {
    let story: Story
    @State private var articleHTML: String?
    @State private var articlePlainText: String?
    @State private var extractedTitle: String?
    @State private var isLoading = true
    @State private var extractionFailed = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if let url = story.url {
                ReaderWebView(url: url, articleHTML: $articleHTML, articlePlainText: $articlePlainText, extractedTitle: $extractedTitle, isLoading: $isLoading, extractionFailed: $extractionFailed)
                    .overlay(alignment: .top) {
                        if extractionFailed {
                            HStack {
                                Text("Reader view is unavailable.")
                                Spacer()
                                Button("Open original") { openURL(url) }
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
                    UIPasteboard.general.string = articlePlainText
                } label: { Image(systemName: "doc.on.doc") }
                .accessibilityLabel("Copy article text")
                if let url = story.url {
                    ShareButton(items: [url])
                    Button { openURL(url) } label: { Image(systemName: "safari") }
                        .accessibilityLabel("Open original article")
                }
            }
        }
    }
}

private struct ReaderWebView: UIViewRepresentable {
    let url: URL
    @Binding var articleHTML: String?
    @Binding var articlePlainText: String?
    @Binding var extractedTitle: String?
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
        webView.load(URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad))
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
                return
            }
            let extraction = """
            (() => {
              try {
                const parsed = new Readability(document.cloneNode(true)).parse();
                if (!parsed || !parsed.content) return null;
                return {title: parsed.title || document.title, content: parsed.content, text: parsed.textContent || ''};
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
                    self.parent.articlePlainText = result["text"]
                    self.parent.articleHTML = "<html><head><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><style>body{font:-apple-system-body;line-height:1.55;padding:18px;max-width:760px;margin:auto}img{max-width:100%;height:auto}pre{white-space:pre-wrap;overflow-wrap:anywhere}a{color:#d97706}</style></head><body>\(content)</body></html>"
                }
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

private struct ShareButton: View {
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
