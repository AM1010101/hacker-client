import SwiftUI

struct FeedRootView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        NavigationView {
            ScrollViewReader { scrollProxy in
                List {
                    if let error = store.errorMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(error).foregroundColor(.red)
                            Button("Retry") { Task { await store.loadFeed(refresh: true) } }
                        }
                    }
                    ForEach(Array(store.stories.enumerated()), id: \.element.id) { index, story in
                        StoryRow(story: story, rank: index + 1)
                            .id(story.id)
                            .background(GeometryReader { geometry in
                                Color.clear.preference(key: VisibleStoryOffsets.self, value: [story.id: geometry.frame(in: .named("feedList")).minY])
                            })
                            .onAppear {
                                if story.id == store.stories.last?.id {
                                    Task { await store.loadFeed(refresh: false) }
                                }
                            }
                    }
                    if store.isLoading && store.stories.isEmpty {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                    if store.isLoading && !store.stories.isEmpty {
                        ProgressView().frame(maxWidth: .infinity)
                            .listRowSeparator(.hidden)
                    }
                    if !store.isLoading && store.hasMoreContent {
                        Button("Load more stories") { Task { await store.loadFeed(refresh: false) } }
                            .frame(maxWidth: .infinity)
                    }
                    if !store.isLoading && store.stories.isEmpty && store.errorMessage == nil && !store.hasMoreContent {
                        Text("No stories are available.")
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                .coordinateSpace(name: "feedList")
                .onPreferenceChange(VisibleStoryOffsets.self) { offsets in
                    let visibleIDs = Set(store.stories.map(\.id))
                    if let first = offsets.filter({ visibleIDs.contains($0.key) && $0.value >= 0 }).min(by: { $0.value < $1.value }) {
                        store.setScrollAnchor(first.key, for: store.selectedFeed)
                    }
                }
                .onChange(of: store.selectedFeed) { feed in
                    guard let id = store.scrollAnchors[feed], store.stories.contains(where: { $0.id == id }) else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        guard store.selectedFeed == feed else { return }
                        scrollProxy.scrollTo(id, anchor: .top)
                    }
                }
                .onChange(of: store.feedScrollToTopRequest) { _ in
                    guard let firstStory = store.stories.first else { return }
                    withAnimation { scrollProxy.scrollTo(firstStory.id, anchor: .top) }
                }
                .listStyle(.plain)
                .navigationTitle("Hacker Client")
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Menu {
                            ForEach(FeedKind.allCases.filter { store.visibleFeeds.contains($0) || $0 == .top }) { feed in
                                Button(feed.title) {
                                    if store.selectedFeed == feed, let first = store.stories.first {
                                        withAnimation { scrollProxy.scrollTo(first.id, anchor: .top) }
                                    } else {
                                        Task { await store.select(feed) }
                                    }
                                }
                            }
                        } label: {
                            Label(store.selectedFeed.title, systemImage: "line.3.horizontal.decrease")
                        }
                    }
                    ToolbarItem(placement: .navigationBarTrailing) {
                        HStack {
                            NavigationLink(destination: SubmitStoryView()) {
                                Image(systemName: "square.and.pencil")
                            }
                            Button {
                                Task { await store.loadFeed(refresh: true) }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .disabled(store.isLoading)
                        }
                    }
                }
                .refreshable { await store.loadFeed(refresh: true) }
                .task { await store.loadFeed(refresh: true) }
            }
        }
        .navigationViewStyle(.stack)
    }
}

private struct VisibleStoryOffsets: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct StoryRow: View {
    @EnvironmentObject private var store: AppStore
    @EnvironmentObject private var account: AccountStore
    let story: Story
    let rank: Int
    @State private var voteError: String?
    @State private var showAccount = false
    @State private var showStory = false
    @State private var showDiscussion = false

    var body: some View {
        let currentStory = store.story(for: story.id) ?? story
        let score = currentStory.score ?? 0
        let author = currentStory.by ?? "unknown"
        let relativeTime = currentStory.time.map { Date(timeIntervalSince1970: TimeInterval($0)).formatted(.relative(presentation: .named)) } ?? ""
        let domain = currentStory.sourceDomain
        let metadata = Text("▲ \(score)").font(.subheadline.weight(.semibold))
            + Text(" · by \(author) · \(relativeTime)\(domain.map { " · \($0)" } ?? "")")
        VStack(alignment: .leading, spacing: 6) {
            Button { showStory = true } label: {
                Text("\(rank). \(currentStory.title)")
                    .font(.headline)
                    .multilineTextAlignment(.leading)
                    .foregroundColor(.primary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            metadata
            .font(.caption)
            .foregroundColor(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel("\(score) points, by \(author), \(relativeTime)\(domain.map { ", source: \($0)" } ?? "")")
            HStack(spacing: 8) {
                Spacer(minLength: 4)
                Button {
                    guard account.isSignedIn else { showAccount = true; return }
                    Task {
                        do { _ = try await account.toggleVote(itemID: currentStory.id) }
                        catch { voteError = error.localizedDescription }
                    }
                } label: {
                    Image(systemName: account.votedIDs.contains(currentStory.id) ? "arrow.up.circle.fill" : "arrow.up.circle")
                        .foregroundColor(account.votedIDs.contains(currentStory.id) ? Color(red: 0.65, green: 0.27, blue: 0.0) : .primary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(account.votedIDs.contains(currentStory.id) ? "Undo upvote" : "Upvote")
                Button { showDiscussion = true } label: {
                    Label("\(currentStory.descendants ?? 0)", systemImage: "text.bubble")
                        .foregroundColor(.primary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open discussion, \(currentStory.descendants ?? 0) comments")
                .sheet(isPresented: $showDiscussion) {
                    NavigationView {
                        DiscussionView(story: currentStory)
                            .toolbar {
                                ToolbarItem(placement: .navigationBarLeading) {
                                    Button("Done") { showDiscussion = false }
                                }
                            }
                    }
                    .navigationViewStyle(.stack)
                }
                Button { store.toggleBookmark(currentStory) } label: {
                    Image(systemName: store.bookmarkedIDs.contains(currentStory.id) ? "bookmark.fill" : "bookmark")
                        .foregroundColor(.primary)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(store.bookmarkedIDs.contains(currentStory.id) ? "Remove saved story" : "Save story")
            }
        }
        .frame(maxWidth: 720, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .alert("Vote failed", isPresented: Binding(get: { voteError != nil }, set: { if !$0 { voteError = nil } })) {
            Button("OK", role: .cancel) { voteError = nil }
        } message: { Text(voteError ?? "Please try again.") }
        .sheet(isPresented: $showAccount) {
            NavigationStack { AccountView() }.environmentObject(account)
        }
        .sheet(isPresented: $showStory) {
            NavigationView {
                StoryOpeningView(story: currentStory)
                    .toolbar {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button("Done") { showStory = false }
                        }
                    }
            }
            .navigationViewStyle(.stack)
        }
    }
}

private struct StoryOpeningView: View {
    let story: Story
    @AppStorage("native.storyOpening") private var opening = "Reader"

    var body: some View {
        if story.isTextPost || story.webURL == nil {
            DiscussionView(story: story)
        } else if opening == "Original site" {
            ExternalStoryView(story: story)
        } else {
            ReaderView(story: story)
        }
    }
}

private struct ExternalStoryView: View {
    let story: Story
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "safari").font(.largeTitle)
            Text("Open the original story")
            Button("Open in browser") { if let url = story.webURL { openURL(url) } }
        }
        .navigationTitle(story.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if let url = story.webURL { openURL(url) } }
    }
}
