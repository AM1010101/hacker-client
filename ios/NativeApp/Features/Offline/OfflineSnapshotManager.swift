import Foundation
import Combine

@MainActor
final class OfflineSnapshotManager: ObservableObject {
    @Published private(set) var snapshot: OfflineSnapshot?
    @Published private(set) var isDownloading = false

    private let root: URL
    private let manifestURL: URL
    private let client: HackerNewsClient
    private let articleExtractor: @MainActor (URL) async -> ExtractedOfflineArticle?
    private let maxSavedImageBytes: Int
    private var downloadTask: Task<Void, Never>?

    init(
        storageRoot: URL? = nil,
        client: HackerNewsClient = HackerNewsClient(),
        maxSavedImageBytes: Int = 250 * 1024 * 1024,
        articleExtractor: @escaping @MainActor (URL) async -> ExtractedOfflineArticle? = { url in
            await WebArticleExtractor().extract(url: url)
        }
    ) {
        self.client = client
        self.maxSavedImageBytes = max(0, maxSavedImageBytes)
        self.articleExtractor = articleExtractor
        if let storageRoot {
            root = storageRoot
        } else {
            let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            root = support.appendingPathComponent("NativeHackerClient/Offline", isDirectory: true)
        }
        manifestURL = root.appendingPathComponent("snapshot.json")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        excludeFromBackup()
        if let data = try? Data(contentsOf: manifestURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let saved = try? decoder.decode(OfflineSnapshot.self, from: data) { snapshot = saved }
        }
    }

    var completedStoryCount: Int { snapshot?.completedStoryIDs.count ?? 0 }
    var totalStoryCount: Int { snapshot?.stories.count ?? 0 }
    var savedCommentCount: Int { snapshot?.commentsByParent.values.reduce(0) { $0 + $1.count } ?? 0 }
    var savedArticleCount: Int { snapshot?.articlesByStory.count ?? 0 }
    var storageBytes: Int64 {
        guard let files = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(Int64(0)) { total, item in
            guard let url = item as? URL,
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey]) else { return total }
            return total + Int64(values.fileSize ?? 0)
        }
    }

    func stories() -> [Story] { snapshot?.stories ?? [] }
    func comments(for parentID: Int) -> [Comment] { snapshot?.commentsByParent[parentID] ?? [] }
    func article(for storyID: Int) -> OfflineArticle? { snapshot?.articlesByStory[storyID] }
    func articleFileURL(for storyID: Int) -> URL? {
        guard let article = article(for: storyID) else { return nil }
        return root.appendingPathComponent(article.relativeHTMLPath)
    }

    func start(feed: FeedKind, count: Int, includeBookmarks: Bool, bookmarks: [Story]) {
        guard !isDownloading else { return }
        downloadTask = Task { await download(feed: feed, count: count, includeBookmarks: includeBookmarks, bookmarks: bookmarks) }
    }

    func cancel() { downloadTask?.cancel() }
    func pauseForBackground() { downloadTask?.cancel() }

    func deleteSnapshot() {
        downloadTask?.cancel()
        downloadTask = nil
        isDownloading = false
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        excludeFromBackup()
        snapshot = nil
    }

    private func download(feed: FeedKind, count: Int, includeBookmarks: Bool, bookmarks: [Story]) async {
        isDownloading = true
        defer { isDownloading = false; downloadTask = nil }
        do {
            var working: OfflineSnapshot
            if let existing = snapshot, !existing.isComplete,
               existing.sourceFeed == feed, existing.requestedStoryCount == count,
               existing.includesBookmarks == includeBookmarks {
                working = existing
            } else {
                try FileManager.default.removeItem(at: root)
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                excludeFromBackup()
                working = OfflineSnapshot(sourceFeed: feed, requestedStoryCount: count, includesBookmarks: includeBookmarks)
                snapshot = working
                try persist(working)
            }

            working.phase = "Loading stories"
            snapshot = working
            try persist(working)

            let selectedIDs: [Int]
            if let savedIDs = working.sourceStoryIDs {
                selectedIDs = savedIDs
            } else {
                let ids = try await client.fetchFeedIDs(feed)
                try Task.checkCancellation()
                selectedIDs = Array(ids.prefix(count))
                working.sourceStoryIDs = selectedIDs
                snapshot = working
                try persist(working)
            }

            let selectedBookmarks: [Story]
            if includeBookmarks {
                if let savedBookmarks = working.includedBookmarks {
                    selectedBookmarks = savedBookmarks
                } else {
                    selectedBookmarks = bookmarks
                    working.includedBookmarks = selectedBookmarks
                    snapshot = working
                    try persist(working)
                }
            } else {
                selectedBookmarks = []
            }

            var stories: [Story] = []
            for start in stride(from: 0, to: selectedIDs.count, by: 20) {
                try Task.checkCancellation()
                let end = min(start + 20, selectedIDs.count)
                stories.append(contentsOf: try await client.fetchStoriesStrict(ids: Array(selectedIDs[start..<end])))
                working.stories = stories
                snapshot = working
                try persist(working)
            }
            if includeBookmarks {
                let existingIDs = Set(stories.map(\.id))
                stories.append(contentsOf: selectedBookmarks.filter { !existingIDs.contains($0.id) })
            }
            working.stories = stories
            working.isComplete = false
            working.errorMessage = nil
            snapshot = working
            try persist(working)

            for story in stories where !working.completedStoryIDs.contains(story.id) {
                try Task.checkCancellation()
                working.phase = "Saving comments for \(story.title)"
                snapshot = working
                try persist(working)

                let latestStory = (try? await client.fetchStory(id: story.id)) ?? story
                working.stories[working.stories.firstIndex(where: { $0.id == story.id }) ?? 0] = latestStory
                try await downloadCommentTree(story: latestStory, snapshot: &working)
                try Task.checkCancellation()

                if let url = latestStory.webURL {
                    working.phase = "Saving article for \(latestStory.title)"
                    snapshot = working
                    try persist(working)
                    if let extracted = await articleExtractor(url), !Task.isCancelled {
                        let article = try await saveArticle(extracted, storyID: latestStory.id, directory: root)
                        working.articlesByStory[latestStory.id] = article
                    }
                }

                try Task.checkCancellation()
                working.completedStoryIDs.insert(story.id)
                snapshot = working
                try persist(working)
            }
            try Task.checkCancellation()
            working.phase = "Complete"
            working.isComplete = true
            snapshot = working
            try persist(working)
        } catch {
            if var partial = snapshot {
                partial.phase = Task.isCancelled ? "Paused" : "Stopped"
                partial.errorMessage = Task.isCancelled ? nil : error.localizedDescription
                snapshot = partial
                try? persist(partial)
            }
        }
    }

    private func downloadCommentTree(story: Story, snapshot: inout OfflineSnapshot) async throws {
        var pending: [(Int, [Int])] = [(story.id, story.kids ?? [])]
        while !pending.isEmpty {
            try Task.checkCancellation()
            let (parentID, childIDs) = pending.removeFirst()
            var loaded: [Comment] = []
            for start in stride(from: 0, to: childIDs.count, by: 20) {
                try Task.checkCancellation()
                let end = min(start + 20, childIDs.count)
                loaded.append(contentsOf: try await client.fetchComments(ids: Array(childIDs[start..<end])))
            }
            snapshot.commentsByParent[parentID] = loaded
            for comment in loaded where !(comment.kids ?? []).isEmpty {
                pending.append((comment.id, comment.kids ?? []))
            }
            self.snapshot = snapshot
            try persist(snapshot)
        }
    }

    private func saveArticle(_ extracted: ExtractedOfflineArticle, storyID: Int, directory: URL) async throws -> OfflineArticle {
        let storyDirectory = directory.appendingPathComponent("articles/\(storyID)", isDirectory: true)
        try FileManager.default.createDirectory(at: storyDirectory, withIntermediateDirectories: true)
        var html = extracted.html
        let imagePattern = #"(?is)(<img\b[^>]*\bsrc=[\"'])([^\"']+)([\"'][^>]*>)"#
        let regex = try NSRegularExpression(pattern: imagePattern)
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html)).reversed()
        var imageIndex = 0
        var imageBytes = 0
        var remainingSnapshotImageBytes = max(0, maxSavedImageBytes - savedImageBytes(in: directory))
        for match in matches {
            try Task.checkCancellation()
            guard let fullRange = Range(match.range, in: html),
                  let sourceRange = Range(match.range(at: 2), in: html),
                  let imageURL = URL(string: String(html[sourceRange]), relativeTo: extracted.sourceURL)?.absoluteURL,
                  imageURL.scheme == "https" || imageURL.scheme == "http" else { continue }
            let prefix = String(html[fullRange.lowerBound..<sourceRange.lowerBound])
            let suffix = String(html[sourceRange.upperBound..<fullRange.upperBound])
            if imageIndex >= 30 || imageBytes >= 20_000_000 || remainingSnapshotImageBytes == 0 {
                html.replaceSubrange(fullRange, with: "")
                continue
            }
            do {
                var request = URLRequest(url: imageURL)
                request.timeoutInterval = 12
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                      data.count <= 3_000_000,
                      data.count <= remainingSnapshotImageBytes,
                      let mime = http.mimeType, mime.hasPrefix("image/") else { throw NativeAppError.invalidResponse }
                let ext = imageURL.pathExtension.isEmpty ? "img" : imageURL.pathExtension
                let fileName = "image-\(imageIndex).\(ext)"
                try data.write(to: storyDirectory.appendingPathComponent(fileName), options: .atomic)
                html.replaceSubrange(fullRange, with: prefix + fileName + suffix)
                imageIndex += 1
                imageBytes += data.count
                remainingSnapshotImageBytes -= data.count
            } catch {
                html.replaceSubrange(fullRange, with: "")
            }
        }

        html = ReaderHTMLSanitizer.sanitize(html, allowRemoteImages: false)
        let byline = extracted.byline.isEmpty ? "" : "<div class=\"reader-byline\">\(escapeOfflineHTML(extracted.byline))</div>"
        let safeHTML = "<html><head><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><style>body{font:-apple-system-body;line-height:1.55;padding:18px;max-width:760px;margin:auto}.reader-byline{color:#777;font-size:.92em;margin:0 0 20px}img{max-width:100%;height:auto}pre{white-space:pre-wrap;overflow-wrap:anywhere}a{color:#d97706}</style></head><body>\(byline)\(html)</body></html>"
        let htmlFile = storyDirectory.appendingPathComponent("index.html")
        try Data(safeHTML.utf8).write(to: htmlFile, options: .atomic)
        return OfflineArticle(title: extracted.title, byline: extracted.byline, html: safeHTML, plainText: extracted.plainText, relativeHTMLPath: "articles/\(storyID)/index.html")
    }

    private func excludeFromBackup() {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var directory = root
        try? directory.setResourceValues(values)
    }

    private func persist(_ snapshot: OfflineSnapshot) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(snapshot)
        try data.write(to: manifestURL, options: .atomic)
    }

    private func savedImageBytes(in directory: URL) -> Int {
        guard let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(0) { total, item in
            guard let url = item as? URL, url.lastPathComponent.hasPrefix("image-"),
                  let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return total }
            return total + size
        }
    }
}

private func escapeOfflineHTML(_ value: String) -> String {
    value.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
        .replacingOccurrences(of: "'", with: "&#39;")
}
