import SwiftUI

struct OfflineView: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var offline: OfflineSnapshotManager
    @State private var storyCount = 50
    @State private var includeBookmarks = true
    @State private var restoredSnapshotOptions = false

    var body: some View {
        NavigationView {
            List {
                Section {
                    HStack {
                        Text("Source feed")
                        Spacer()
                        Text(sourceFeed.title).foregroundColor(.primary)
                    }
                    Picker("Story count", selection: $storyCount) {
                        ForEach([20, 50, 100, 200], id: \.self) { count in Text("\(count) stories").tag(count) }
                    }
                    Toggle("Include saved stories", isOn: $includeBookmarks)
                    if offline.isDownloading {
                        ProgressView(value: Double(offline.completedStoryCount), total: Double(max(offline.totalStoryCount, 1)))
                        Text(offline.snapshot?.phase ?? "Preparing")
                            .font(.footnote).foregroundColor(.secondary)
                        Text("\(offline.completedStoryCount) of \(offline.totalStoryCount) stories ready")
                            .font(.caption).foregroundColor(.secondary)
                        Text("\(offline.savedCommentCount) comments · \(offline.savedArticleCount) articles")
                            .font(.caption).foregroundColor(.secondary)
                        Text("\(ByteCountFormatter.string(fromByteCount: offline.storageBytes, countStyle: .file)) used")
                            .font(.caption).foregroundColor(.secondary)
                        Button("Cancel download", role: .destructive) { offline.cancel() }
                    } else {
                        Button(downloadButtonTitle) {
                            offline.start(feed: sourceFeed, count: storyCount, includeBookmarks: includeBookmarks, bookmarks: Array(store.bookmarks.values))
                        }
                        .disabled(store.isLoading)
                        if let snapshot = offline.snapshot {
                            Text("\(snapshot.phase) · \(offline.completedStoryCount) of \(offline.totalStoryCount) stories")
                                .font(.footnote).foregroundColor(.secondary)
                            Text("\(offline.savedCommentCount) comments · \(offline.savedArticleCount) articles")
                                .font(.caption).foregroundColor(.secondary)
                            Text("\(ByteCountFormatter.string(fromByteCount: offline.storageBytes, countStyle: .file)) used")
                                .font(.caption).foregroundColor(.secondary)
                            if let error = snapshot.errorMessage {
                                Text(error).font(.footnote).foregroundColor(.red)
                            }
                            Button("Delete snapshot", role: .destructive) { offline.deleteSnapshot() }
                        }
                    }
                } header: {
                    Text("Snapshot").foregroundColor(.primary)
                }

                if !offline.stories().isEmpty {
                    Section {
                        ForEach(Array(offline.stories().enumerated()), id: \.element.id) { index, story in
                            OfflineStoryRow(story: story, rank: index + 1)
                        }
                    } header: {
                        Text("Available offline").foregroundColor(.primary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Offline")
        }
        .navigationViewStyle(.stack)
        .onAppear {
            if !restoredSnapshotOptions, let snapshot = offline.snapshot, !snapshot.isComplete {
                storyCount = snapshot.requestedStoryCount
                includeBookmarks = snapshot.includesBookmarks
            }
            restoredSnapshotOptions = true
        }
    }

    private var sourceFeed: FeedKind {
        if let snapshot = offline.snapshot, !snapshot.isComplete { return snapshot.sourceFeed }
        return store.lastStandardFeed
    }

    private var downloadButtonTitle: String {
        guard let snapshot = offline.snapshot else { return "Download snapshot" }
        if snapshot.isComplete { return "Update snapshot" }
        let canResume = snapshot.sourceFeed == sourceFeed
            && snapshot.requestedStoryCount == storyCount
            && snapshot.includesBookmarks == includeBookmarks
        return canResume ? "Resume snapshot" : "Start new snapshot"
    }
}

private struct OfflineStoryRow: View {
    let story: Story
    let rank: Int
    @EnvironmentObject private var offline: OfflineSnapshotManager

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            NavigationLink(destination: OfflineStoryDestination(story: story)) {
                Text("\(rank). \(story.title)")
                    .multilineTextAlignment(.leading)
                    .foregroundColor(.primary)
            }
            HStack {
                Text("\(story.score ?? 0) points")
                Text("by \(story.by ?? "unknown")")
                Spacer()
                NavigationLink(destination: DiscussionView(story: story, isOffline: true)) {
                    Label("\(story.descendants ?? 0)", systemImage: "text.bubble")
                }
                .buttonStyle(.plain)
            }
            .font(.caption).foregroundColor(.secondary)
            if offline.snapshot?.completedStoryIDs.contains(story.id) != true {
                Text("Preparing this story…").font(.caption2).foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct OfflineStoryDestination: View {
    let story: Story
    @EnvironmentObject private var offline: OfflineSnapshotManager

    var body: some View {
        if story.isTextPost || story.webURL == nil {
            DiscussionView(story: story, isOffline: true)
        } else if let article = offline.article(for: story.id), let fileURL = offline.articleFileURL(for: story.id) {
            ReaderView(story: story, offlineHTMLURL: fileURL, offlineTitle: article.title, offlineByline: article.byline, offlinePlainText: article.plainText)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "doc.text.magnifyingglass").font(.largeTitle)
                Text("The article was not saved in this snapshot.")
                NavigationLink("Read discussion") { DiscussionView(story: story, isOffline: true) }
            }
            .padding().navigationTitle("Offline story")
        }
    }
}
