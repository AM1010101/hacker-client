import SwiftUI

struct FeedRootView: View {
    @EnvironmentObject private var store: AppStore

    @AppStorage("native.unreadOnly") private var unreadOnly = false
    @Environment(\.horizontalSizeClass) private var size
    @State private var detail: Story?
    @State private var discussion = false

    private var visible: [Story] {
        store.stories.filter {
            !store.history.hidden.contains($0.id) && (!unreadOnly || store.history.read[$0.id] == nil)
        }
    }

    var body: some View {
        if size == .regular {
            NavigationSplitView {
                feed.navigationSplitViewColumnWidth(min: 300, ideal: 380, max: 520)
            } detail: {
                NavigationStack {
                    if let story = detail {
                        Group {
                            if discussion { DiscussionView(story: story) }
                            else { StoryOpeningView(story: story) }
                        }
                        .id(story.id)
                        .safeAreaInset(edge: .bottom) {
                            if story.webURL != nil {
                                Picker("View", selection: $discussion) {
                                    Text("Article").tag(false)
                                    Text("Comments").tag(true)
                                }
                                .pickerStyle(.segmented).padding().background(.bar)
                            }
                        }
                    } else {
                        Label("Select a story to start reading", systemImage: "newspaper")
                            .foregroundColor(.secondary)
                    }
                }
            }
            .navigationSplitViewStyle(.balanced)
        } else {
            NavigationStack { feed }
        }
    }

    private var feed: some View {
        let rows = visible
        return Group {
            ScrollViewReader { scrollProxy in
                List {
                    if let error = store.errorMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(error).foregroundColor(.red)
                            Button("Retry") { Task { await store.loadFeed(refresh: true) } }
                        }
                    }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, story in
                        StoryRow(story: story, rank: index + 1, openDetail: size == .regular ? selectDetail : nil)
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button { store.toggleBookmark(story) } label: {
                                    Label(store.bookmarkedIDs.contains(story.id) ? "Unsave" : "Save", systemImage: "bookmark")
                                }.tint(.blue)
                            }
                            .swipeActions(edge: .trailing) {
                                Button { store.history.hide(story.id) } label: {
                                    Label("Hide", systemImage: "eye.slash")
                                }.tint(.orange)
                                let read = store.history.read[story.id] != nil
                                Button { store.history.mark(story.id, read: !read) } label: {
                                    Label(read ? "Unread" : "Read", systemImage: read ? "circle" : "checkmark.circle")
                                }.tint(.indigo)
                            }
                            .id(story.id)
                            .background(GeometryReader { geometry in
                                Color.clear.preference(key: VisibleStoryOffsets.self, value: [story.id: geometry.frame(in: .named("feedList")).minY])
                            })
                            .onAppear {
                                if story.id == rows.last?.id {
                                    Task { await store.loadFeed(refresh: false) }
                                }
                            }
                    }
                    if rows.isEmpty && !store.stories.isEmpty {
                        Text("No stories match your feed filters.").foregroundColor(.secondary)
                        if unreadOnly { Button("Include read stories") { unreadOnly = false } }
                        if !store.history.hidden.isEmpty {
                            Button("Restore hidden stories") { store.history.restore() }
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
                    let visibleIDs = Set(rows.map(\.id))
                    if let first = offsets.filter({ visibleIDs.contains($0.key) && $0.value >= 0 }).min(by: { $0.value < $1.value }) {
                        store.setScrollAnchor(first.key, for: store.selectedFeed)
                    }
                }
                .onChange(of: store.selectedFeed) { feed in
                    guard let id = store.scrollAnchors[feed], rows.contains(where: { $0.id == id }) else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        guard store.selectedFeed == feed else { return }
                        scrollProxy.scrollTo(id, anchor: .top)
                    }
                }
                .onChange(of: store.feedScrollToTopRequest) { _ in
                    guard let firstStory = rows.first else { return }
                    withAnimation { scrollProxy.scrollTo(firstStory.id, anchor: .top) }
                }
                .listStyle(.plain)
                .navigationTitle("Hacker Client")
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Menu {
                            Toggle("Unread only", isOn: $unreadOnly)
                            if !store.history.hidden.isEmpty {
                                Button("Restore hidden stories") { store.history.restore() }
                            }
                            Divider()
                            ForEach(FeedKind.allCases.filter { store.visibleFeeds.contains($0) || $0 == .top }) { feed in
                                Button(feed.title) {
                                    if store.selectedFeed == feed, let first = rows.first {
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
                .task { await store.select(store.selectedFeed) }
            }
        }
    }

    private func selectDetail(_ story: Story, _ comments: Bool) {
        detail = story
        discussion = comments || story.webURL == nil
        store.history.mark(story.id, read: true)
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
    var openDetail: ((Story, Bool) -> Void)? = nil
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
            Button {
                if let openDetail { openDetail(currentStory, false) }
                else { showStory = true }
            } label: {
                Text("\(rank). \(currentStory.title)")
                    .font(.headline)
                    .multilineTextAlignment(.leading)
                    .foregroundColor(.primary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if store.history.read[story.id] != nil {
                Label("Read", systemImage: "checkmark.circle").font(.caption).foregroundColor(.secondary)
            }
            if let tags = store.history.tags[story.id] {
                Label(tags, systemImage: "tag").font(.caption)
            }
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
                Button {
                    if let openDetail { openDetail(currentStory, true) }
                    else { showDiscussion = true }
                } label: {
                    Label("\(currentStory.descendants ?? 0)", systemImage: "text.bubble")
                        .foregroundColor(.primary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open discussion, \(currentStory.descendants ?? 0) comments")
                .sheet(isPresented: $showDiscussion, onDismiss: { store.history.mark(story.id, read: true) }) {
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
        .sheet(isPresented: $showStory, onDismiss: { store.history.mark(story.id, read: true) }) {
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
