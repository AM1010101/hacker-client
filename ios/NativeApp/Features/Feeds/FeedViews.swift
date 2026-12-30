import SwiftUI

struct FeedRootView: View {
    var canPresent = true
    @EnvironmentObject private var store: AppStore

    @AppStorage("native.unreadOnly") private var unreadOnly = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var expanded = false
    @State private var detail: Story?
    @State private var page: StoryPage = .article

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lastHidden: Int?

    private func hide(_ id: Int) {
        ClientStyle.tap()
        withAnimation(reduceMotion ? nil : ClientStyle.motion) {
            store.history.hide(id)
            lastHidden = id
        }
    }

    private func visible(_ stories: [Story]) -> [Story] {
        stories.filter {
            !store.history.hidden.contains($0.id) && (!unreadOnly || store.history.read[$0.id] == nil)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let sidebar = ReadingLayout.sidebar(width: width, height: geometry.size.height,
                                                accessibility: typeSize.isAccessibilitySize)
            let split = sidebar != nil && !(expanded && detail != nil)
            let covered = !split && detail != nil
            // Keep both navigation stacks mounted during folding and window resizing.
            ZStack(alignment: .leading) {
                NavigationStack { feed }
                    .frame(width: split ? sidebar : width)
                    .opacity(covered ? 0 : 1)
                    .allowsHitTesting(!covered)
                    .accessibilityHidden(covered)
                if split {
                    Rectangle().fill(Color(uiColor: .separator)).frame(width: 1).padding(.leading, sidebar ?? 0)
                }
                if let story = detail {
                    detailPane(story, supportsSplit: sidebar != nil)
                        .padding(.leading, split ? (sidebar ?? 0) + 1 : 0)
                } else if let sidebar {
                    ClientNotice(symbol: "newspaper", title: "Choose a story", detail: "Select a headline or its comments to read alongside your feed.")
                        .padding(.leading, sidebar + 1)
                }
            }
            .frame(width: width, height: geometry.size.height, alignment: .leading)
        }
        .onChange(of: store.feedScrollToTopRequest) { _ in
            detail = nil
            expanded = false
        }
    }

    private func detailPane(_ story: Story, supportsSplit: Bool) -> some View {
        NavigationStack {
            StoryPages(story: story, page: $page)
                .id(story.id)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button {
                            detail = nil
                            expanded = false
                        } label: {
                            Label("Back to feed", systemImage: supportsSplit ? "xmark" : "chevron.backward")
                        }.keyboardShortcut(.escape, modifiers: [])
                    }
                    if supportsSplit {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button { expanded.toggle() } label: {
                                Image(systemName: "sidebar.leading")
                            }
                            .accessibilityLabel(expanded ? "Show feed" : "Hide feed")
                            .keyboardShortcut("s", modifiers: [.command, .control])
                        }
                    }
                }
        }
    }

    @AppStorage("native.personalSelection") private var selection = ""
    @ObservedObject private var request = FeedRequest.shared
    @State private var editor: PersonalFeed?

    private var selected: PersonalFeed? {
        store.personalFeeds.first { $0.id.uuidString == selection }
    }

    private func save(_ profile: PersonalFeed) {
        if let index = store.personalFeeds.firstIndex(where: { $0.id == profile.id }) {
            store.personalFeeds[index] = profile
        } else {
            store.personalFeeds.append(profile)
        }
        selection = profile.id.uuidString
    }

    @ViewBuilder
    private var personalMenu: some View {
        Section("For You") {
            ForEach(store.personalFeeds) { profile in
                Button(profile.name) { selection = profile.id.uuidString }
            }
            Button {
                var draft = PersonalFeed()
                if !store.personalFeeds.isEmpty { draft.name = "" }
                editor = draft
            } label: {
                Label("Create personal feed", systemImage: "sparkles")
            }
        }
    }

    private func personalList(_ profile: PersonalFeed) -> some View {
        let picks = store.picks(for: profile, unread: unreadOnly)
        return List {
            Section {
                Button { editor = profile } label: {
                    Label("Edit interests", systemImage: "slider.horizontal.3")
                }
                if let message = store.curatorError {
                    Text(message).foregroundColor(.secondary)
                    Button("Retry") { Task { await store.refreshCandidates() } }
                }
                if store.curating { ProgressView("Checking five Hacker News feeds…") }
                if !store.curating && !store.candidates.isEmpty && picks.isEmpty {
                    Text("No matching stories in this batch. Try broader topics or allow discovery.")
                    if unreadOnly { Button("Include read stories") { unreadOnly = false } }
                }
            } footer: {
                Text("Ranked on this device from Top, New, Best, Ask and Show HN.")
            }
            ForEach(Array(picks.enumerated()), id: \.element.id) { index, pick in
                VStack(alignment: .leading) {
                    HStack {
                        Label(pick.reason, systemImage: "sparkles")
                            .font(.caption).foregroundColor(.secondary)
                        Spacer()
                        Menu {
                            Button("More like this") { feedback(profile, pick.story, 1) }
                            Button("Less like this") { feedback(profile, pick.story, -1) }
                            if let host = pick.story.sourceDomain {
                                Button("Hide " + host) {
                                    var updated = profile
                                    updated.blocked.insert(host)
                                    save(updated)
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle").frame(width: 44, height: 44)
                        }.accessibilityLabel("Tune recommendation")
                    }
                    StoryRow(story: pick.story, rank: index + 1, openDetail: selectDetail)
                }
                .frame(maxWidth: 720).frame(maxWidth: .infinity)
                .listRowBackground(rowBackground(pick.id))
                .swipeActions(edge: .leading) {
                    Button { ClientStyle.tap(); store.toggleBookmark(pick.story) } label: {
                        Label(store.bookmarkedIDs.contains(pick.id) ? "Unsave" : "Save", systemImage: "bookmark")
                    }.tint(.blue)
                }
                .swipeActions {
                    Button { hide(pick.id) } label: {
                        Label("Hide", systemImage: "eye.slash")
                    }.tint(.orange)
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(profile.name)
        .toolbar {
            ToolbarItem(placement: .navigationBarLeading) {
                Menu {
                    Button("Back to " + store.selectedFeed.title) { selection = "" }
                    Toggle("Unread only", isOn: $unreadOnly)
                    if !store.history.hidden.isEmpty {
                        Button("Restore hidden stories") { store.history.restore() }
                    }
                    personalMenu
                } label: { Label("Feeds", systemImage: "list.bullet") }
            }
            ToolbarItem(placement: .navigationBarTrailing) {
                Button { Task { await store.refreshCandidates() } } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }.disabled(store.curating)
            }
        }
        .refreshable { await store.refreshCandidates() }
        .task { if store.candidates.isEmpty { await store.refreshCandidates() } }
    }

    private func feedback(_ profile: PersonalFeed, _ story: Story, _ value: Int) {
        var updated = profile
        updated.feedback(story, direction: value)
        save(updated)
    }

    private var feed: some View {
        Group {
            if let selected { personalList(selected).id(selected.id) }
            else { standardFeed }
        }
        .safeAreaInset(edge: .bottom) {
            if let id = lastHidden, store.history.hidden.contains(id) {
                HStack {
                    Label("Story hidden", systemImage: "eye.slash")
                    Spacer()
                    Button("Undo") {
                        withAnimation(reduceMotion ? nil : ClientStyle.motion) {
                            store.history.unhide(id)
                            lastHidden = nil
                        }
                    }.font(.headline).frame(minHeight: 44)
                }
                .padding(.horizontal).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                .padding(8)
                .task(id: id) {
                    try? await Task.sleep(nanoseconds: 7_000_000_000)
                    if !Task.isCancelled && lastHidden == id { lastHidden = nil }
                }
            }
        }
        .sheet(item: $editor) { draft in
            FeedEditor(draft: draft, existing: store.personalFeeds.contains { $0.id == draft.id }, save: save) {
                store.personalFeeds.removeAll { $0.id == draft.id }
                selection = ""
            }
        }
        .task(id: canPresent && editor == nil ? request.draft?.id : nil) {
            if canPresent, let draft = request.draft, editor == nil {
                var incoming = draft
                if !store.personalFeeds.isEmpty { incoming.name = "" }
                editor = incoming
                request.draft = nil
            }
        }
    }

    private var standardFeed: some View {
        let stories = store.stories
        let rows = visible(stories)
        let visibleIDs = Set(rows.map(\.id))
        return Group {
            ScrollViewReader { scrollProxy in
                List {
                    if let error = store.errorMessage {
                        VStack(alignment: .leading, spacing: 8) {
                            ClientNotice(symbol: "wifi.exclamationmark", title: "Couldn’t update this feed", detail: error)
                            Button("Retry") { Task { await store.loadFeed(refresh: true) } }
                        }
                    }
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, story in
                        StoryRow(story: story, rank: index + 1, openDetail: selectDetail)
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button { ClientStyle.tap(); store.toggleBookmark(story) } label: {
                                    Label(store.bookmarkedIDs.contains(story.id) ? "Unsave" : "Save", systemImage: "bookmark")
                                }.tint(.blue)
                            }
                            .swipeActions(edge: .trailing) {
                                Button { hide(story.id) } label: {
                                    Label("Hide", systemImage: "eye.slash")
                                }.tint(.orange)
                                let read = store.history.read[story.id] != nil
                                Button { store.history.mark(story.id, read: !read) } label: {
                                    Label(read ? "Unread" : "Read", systemImage: read ? "circle" : "checkmark.circle")
                                }.tint(.indigo)
                            }
                            .listRowBackground(rowBackground(story.id))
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
                    if rows.isEmpty && !stories.isEmpty {
                        Text("No stories match your feed filters.").foregroundColor(.secondary)
                        if unreadOnly { Button("Include read stories") { unreadOnly = false } }
                        if !store.history.hidden.isEmpty {
                            Button("Restore hidden stories") { store.history.restore() }
                        }
                    }
                    if store.isLoading && stories.isEmpty {
                        LoadingStories()
                    }
                    if store.isLoading && !stories.isEmpty {
                        ProgressView().frame(maxWidth: .infinity)
                            .listRowSeparator(.hidden)
                    }
                    if !store.isLoading && store.hasMoreContent {
                        Button("Load more stories") { Task { await store.loadFeed(refresh: false) } }
                            .frame(maxWidth: .infinity)
                    }
                    if !store.isLoading && stories.isEmpty && store.errorMessage == nil && !store.hasMoreContent {
                        Text("No stories are available.")
                            .foregroundColor(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                }
                .coordinateSpace(name: "feedList")
                .onPreferenceChange(VisibleStoryOffsets.self) { offsets in
                    if let first = offsets.lazy.filter({ visibleIDs.contains($0.key) && $0.value >= 0 }).min(by: { $0.value < $1.value }) {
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
                    withAnimation(reduceMotion ? nil : ClientStyle.motion) { scrollProxy.scrollTo(firstStory.id, anchor: .top) }
                }
                .listStyle(.plain)
                .navigationTitle(store.selectedFeed == .top ? "Hacker Client" : store.selectedFeed.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Menu {
                            Toggle("Unread only", isOn: $unreadOnly)
                            if !store.history.hidden.isEmpty {
                                Button("Restore hidden stories") { store.history.restore() }
                            }
                            personalMenu
                            Divider()
                            ForEach(FeedKind.allCases.filter { store.visibleFeeds.contains($0) || $0 == .top }) { feed in
                                Button(feed.title) {
                                    if store.selectedFeed == feed, let first = rows.first {
                                        withAnimation(reduceMotion ? nil : ClientStyle.motion) { scrollProxy.scrollTo(first.id, anchor: .top) }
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

    private func rowBackground(_ id: Int) -> Color {
        detail?.id == id ? Color.accentColor.opacity(0.12) : Color(uiColor: .systemBackground)
    }

    private func selectDetail(_ story: Story, _ comments: Bool) {
        detail = story
        page = comments || story.webURL == nil ? .comments : .article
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
    @Environment(\.openURL) private var openURL
    let story: Story
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        let muted = Color.primary.opacity(0.68)
        let read = store.history.read[story.id] != nil
        let metadata = [domain, author, relativeTime].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: 2) {
            Button {
                if let openDetail { openDetail(currentStory, false) }
                else { showStory = true }
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("\(rank)").font(.subheadline.bold().monospacedDigit()).foregroundStyle(.tint)
                        Text(currentStory.title)
                            .font(.headline)
                            .foregroundColor(read ? muted : .primary)
                        if read {
                            Image(systemName: "checkmark.circle.fill").font(.caption)
                                .foregroundColor(muted).accessibilityLabel("Read")
                        }
                    }
                    Text(metadata).font(.caption).foregroundColor(muted)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let tags = store.history.tags[story.id] {
                Label(tags, systemImage: "tag").font(.caption)
            }
            HStack(spacing: 16) {
                Button {
                    guard account.isSignedIn else { showAccount = true; return }
                    Task {
                        do { _ = try await account.toggleVote(itemID: currentStory.id); ClientStyle.tap() }
                        catch { voteError = error.localizedDescription }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: account.votedIDs.contains(currentStory.id) ? "arrow.up.circle.fill" : "arrow.up.circle")
                        Text(score, format: .number)
                    }
                    .foregroundColor(account.votedIDs.contains(currentStory.id) ? Color.accentColor : muted)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(account.votedIDs.contains(currentStory.id) ? "Undo upvote" : "Upvote")
                .accessibilityValue("\(score) points")
                Button {
                    if let openDetail { openDetail(currentStory, true) }
                    else { showDiscussion = true }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "bubble.left")
                        Text(currentStory.descendants ?? 0, format: .number)
                    }
                        .foregroundColor(muted)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open discussion, \(currentStory.descendants ?? 0) comments")
                .sheet(isPresented: $showDiscussion, onDismiss: { store.history.mark(story.id, read: true) }) {
                    NavigationView {
                        StoryDestination(story: currentStory, comments: true)
                            .toolbar {
                                ToolbarItem(placement: .navigationBarLeading) {
                                    Button("Done") { showDiscussion = false }
                                }
                            }
                    }
                    .navigationViewStyle(.stack)
                }
                Spacer(minLength: 0)
                Button { ClientStyle.tap(); store.toggleBookmark(currentStory) } label: {
                    Image(systemName: store.bookmarkedIDs.contains(currentStory.id) ? "bookmark.fill" : "bookmark")
                        .foregroundColor(store.bookmarkedIDs.contains(currentStory.id) ? .accentColor : muted)
                        .scaleEffect(store.bookmarkedIDs.contains(currentStory.id) ? 1.12 : 1)
                        .animation(reduceMotion ? nil : ClientStyle.motion, value: store.bookmarkedIDs.contains(currentStory.id))
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(store.bookmarkedIDs.contains(currentStory.id) ? "Remove saved story" : "Save story")
                Menu {
                    if let reportURL = URL(string: "https://news.ycombinator.com/item?id=\(currentStory.id)") {
                        Button { openURL(reportURL) } label: {
                            Label("Report on Hacker News", systemImage: "flag")
                        }
                    }
                    if let authorName = currentStory.by, !authorName.isEmpty {
                        Button(role: .destructive) {
                            ClientStyle.tap()
                            store.blockUser(authorName)
                        } label: {
                            Label("Block \(authorName)", systemImage: "hand.raised")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundColor(muted)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("More actions")
            }
            .font(.subheadline.weight(.medium))
        }
        .contextMenu {
            Button { ClientStyle.tap(); store.toggleBookmark(currentStory) } label: {
                Label(store.bookmarkedIDs.contains(currentStory.id) ? "Unsave" : "Save", systemImage: "bookmark")
            }
            if let reportURL = URL(string: "https://news.ycombinator.com/item?id=\(currentStory.id)") {
                Button { openURL(reportURL) } label: {
                    Label("Report on Hacker News", systemImage: "flag")
                }
            }
            if let authorName = currentStory.by, !authorName.isEmpty {
                Button(role: .destructive) {
                    ClientStyle.tap()
                    store.blockUser(authorName)
                } label: {
                    Label("Block \(authorName)", systemImage: "hand.raised")
                }
            }
        }
        .frame(maxWidth: 720, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.top, 12)
        .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .alignmentGuide(.listRowSeparatorTrailing) { $0.width }
        .alert("Vote failed", isPresented: Binding(get: { voteError != nil }, set: { if !$0 { voteError = nil } })) {
            Button("OK", role: .cancel) { voteError = nil }
        } message: { Text(voteError ?? "Please try again.") }
        .sheet(isPresented: $showAccount) {
            NavigationStack { AccountView() }.environmentObject(account)
        }
        .sheet(isPresented: $showStory, onDismiss: { store.history.mark(story.id, read: true) }) {
            NavigationView {
                StoryDestination(story: currentStory)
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

private enum StoryPage: Hashable {
    case article, comments, ai
}

struct StoryDestination: View {
    let story: Story
    let offline: Bool
    @State private var page: StoryPage

    init(story: Story, comments: Bool = false, offline: Bool = false) {
        self.story = story
        self.offline = offline
        _page = State(initialValue: comments || story.webURL == nil ? .comments : .article)
    }

    var body: some View {
        StoryPages(story: story, page: $page, isOffline: offline)
    }
}

private struct StoryPages: View {
    let story: Story
    @Binding var page: StoryPage
    var isOffline = false
    @AppStorage("native.storyOpening") private var opening = "Reader"
    @EnvironmentObject private var offline: OfflineSnapshotManager
    @StateObject private var sources = StorySources()
    @State private var visited: Set<StoryPage> = []
    @State private var lastPage: StoryPage = .comments

    private var discussion: Bool {
        page == .comments || (page == .ai && lastPage == .comments)
    }

    private var pages: [StoryPage] {
        story.webURL == nil ? [.comments, .ai] : [.article, .comments, .ai]
    }

    private var source: String { discussion ? sources.comments : sources.article }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Story view", selection: $page) {
                if story.webURL != nil { Text("Article").tag(StoryPage.article) }
                Text("Comments").tag(StoryPage.comments)
                Text("AI").tag(StoryPage.ai)
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 520)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            Divider()
            GeometryReader { geometry in
                ScrollView(.horizontal, showsIndicators: false) {
                    // A plain HStack keeps every visited page's scroll position and collapsed threads.
                    HStack(spacing: 0) {
                        ForEach(pages, id: \.self) { target in
                            pageContent(target)
                                .frame(width: geometry.size.width, height: geometry.size.height)
                                .clipped()
                                .accessibilityHidden(page != target)
                        }
                    }
                    .background(PageScroller(index: pages.firstIndex(of: page) ?? 0, width: geometry.size.width) { index in
                        if pages.indices.contains(index) { page = pages[index] }
                    })
                }
            }
        }
        .environmentObject(sources)
        .modifier(ReadingSource(source: source))
        .navigationTitle(page == .ai ? "AI" : page == .comments ? "Discussion" : story.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            select(page)
            sources.prefetchThread(story: story, isOffline: isOffline, offline: offline)
        }
        .onChange(of: page) { select($0) }
        .onDisappear { sources.cancelPrefetch() }
    }

    private func select(_ selected: StoryPage) {
        visited.insert(selected)
        guard selected == .ai else { lastPage = selected; return }
        // AI summarises the article too, so load it even if it hasn't been opened.
        if story.webURL != nil {
            visited.insert(.article)
            if isOffline, offline.article(for: story.id) == nil { sources.articleFailed = true }
        } else if let text = story.text, sources.article.isEmpty {
            sources.article = CommentText.render(text, font: .systemFont(ofSize: 17), offline: true).string
        }
    }

    // Only load a page once it, or AI which reads it, is selected.
    @ViewBuilder
    private func pageContent(_ target: StoryPage) -> some View {
        if page == target || visited.contains(target) {
            switch target {
            case .article: article
            case .comments: DiscussionView(story: story, isActive: page == .comments, isOffline: isOffline)
            case .ai: insights
            }
        } else {
            ProgressView()
        }
    }

    private var insights: some View {
        InsightPanel(story: story, isActive: page == .ai, isOffline: isOffline,
                     hasArticle: story.webURL != nil || story.text?.isEmpty == false)
    }

    @ViewBuilder
    private var article: some View {
        if isOffline {
            if let article = offline.article(for: story.id), let fileURL = offline.articleFileURL(for: story.id) {
                ReaderView(story: story, isActive: page == .article, offlineHTMLURL: fileURL, offlineTitle: article.title,
                           offlineByline: article.byline, offlinePlainText: article.plainText)
            } else {
                ClientNotice(symbol: "doc.text.magnifyingglass", title: "Article unavailable",
                             detail: "The article was not saved in this snapshot. Tap Comments to read the discussion.")
            }
        } else if opening == "Original site" {
            if page == .article {
                ExternalStoryView(story: story)
            } else if visited.contains(.ai), sources.article.isEmpty {
                ReaderView(story: story, isActive: false)
            }
        } else {
            ReaderView(story: story, isActive: page == .article)
        }
    }
}

// Pages the enclosing horizontal ScrollView. SwiftUI's own paging needs iOS 17, and a paged TabView discards distant pages.
private struct PageScroller: UIViewRepresentable {
    let index: Int
    let width: CGFloat
    let select: (Int) -> Void

    func makeUIView(context: Context) -> Marker { Marker() }

    func updateUIView(_ marker: Marker, context: Context) {
        marker.select = select
        marker.move(to: index, width: width, animated: !context.environment.accessibilityReduceMotion)
    }

    final class Marker: UIView {
        var select: (Int) -> Void = { _ in }
        private var index = 0
        private var width: CGFloat = 0
        private weak var scroll: UIScrollView?
        private var observation: NSKeyValueObservation?

        func move(to index: Int, width: CGFloat, animated: Bool) {
            let resized = width != self.width
            let changed = index != self.index
            self.index = index
            self.width = width
            if resized { setNeedsLayout() } else if changed { align(animated: animated) }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            var view = superview
            while let current = view, !(current is UIScrollView) { view = current.superview }
            guard let found = view as? UIScrollView, found !== scroll else { return }
            scroll = found
            found.isPagingEnabled = true
            observation = found.observe(\.contentOffset) { [weak self] scroll, _ in self?.scrolled(scroll) }
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            align(animated: false)
        }

        private func align(animated: Bool) {
            guard let scroll, width > 0, !scroll.isTracking, !scroll.isDecelerating else { return }
            let target = CGPoint(x: CGFloat(index) * width, y: scroll.contentOffset.y)
            if abs(scroll.contentOffset.x - target.x) > 0.5 { scroll.setContentOffset(target, animated: animated) }
        }

        private func scrolled(_ scroll: UIScrollView) {
            if !scroll.isPagingEnabled { scroll.isPagingEnabled = true }
            // Ignore offsets changed by rotation or by tapping a tab.
            guard width > 0, scroll.isTracking || scroll.isDecelerating else { return }
            let next = Int((scroll.contentOffset.x / width).rounded())
            guard next != index, next >= 0 else { return }
            index = next
            DispatchQueue.main.async { [weak self] in self?.select(next) }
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
        .onAppear { if let url = story.webURL { openURL(url) } }
    }
}

private struct FeedEditor: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: AppStore
    @State var draft: PersonalFeed
    let existing: Bool
    let save: (PersonalFeed) -> Void
    let remove: () -> Void
    @State private var interpreting = false
    @State private var status = ""
    @State private var confirmRemoval = false
    @State private var reviewed = ""

    private var name: String { draft.name.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var duplicate: Bool {
        store.personalFeeds.contains { $0.id != draft.id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Feed name", text: $draft.name)
                    if duplicate { Text("Choose another name for this feed.").foregroundColor(.secondary) }
                    TextField("Show me Swift and robotics. Avoid crypto.", text: $draft.prompt, axis: .vertical)
                        .lineLimit(2...5)
                        .accessibilityLabel("Reading preferences")
                        .disabled(interpreting)
                    Button {
                        interpreting = true
                    } label: {
                        if interpreting { ProgressView("Finding topics…") }
                        else { Label(draft.topics.isEmpty ? "Find topics" : "Update topics", systemImage: "sparkles") }
                    }.disabled(interpreting || draft.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if draft.prompt.count > 600 {
                        Text("Only the first 600 characters are used for suggestions.").font(.footnote)
                    }
                    if !draft.prompt.isEmpty && draft.prompt != reviewed && !interpreting {
                        Text(draft.topics.isEmpty ? "Find topics to preview your feed settings." : "Updating topics replaces the lists below.").font(.footnote)
                    } else if !status.isEmpty { Text(status).font(.footnote) }
                } header: {
                    Text("What do you want to read?")
                }
                Section {
                    TextField("Topics to include", text: $draft.topics, axis: .vertical)
                        .accessibilityLabel("Topics to include")
                    TextField("Topics to avoid", text: $draft.avoid, axis: .vertical)
                        .accessibilityLabel("Topics to avoid")
                } header: {
                    Text("Topics")
                } footer: {
                    Text("Separate topics with commas. Stories matching an avoided topic stay hidden.")
                }.disabled(interpreting)
                Section {
                    Picker("Discovery", selection: $draft.discovery) {
                        Text("Matches only").tag(0)
                        Text("A little").tag(10)
                        Text("Some").tag(20)
                        Text("More").tag(33)
                    }
                    Toggle("Learn from reads and bookmarks", isOn: $draft.learn)
                } footer: {
                    Text("Discovery mixes in popular stories beyond your topics. Learning uses titles available on this device. Turn it off to ignore this history.")
                }
                if !draft.weights.isEmpty || !draft.blocked.isEmpty {
                    Section("Feedback") {
                        ForEach(draft.blocked.sorted(), id: \.self) { domain in
                            Button("Unblock " + domain) { draft.blocked.remove(domain) }
                        }
                        ForEach(draft.weights.keys.sorted(), id: \.self) { word in
                            HStack {
                                Text(word)
                                Spacer()
                                Text((draft.weights[word] ?? 0) > 0 ? "More" : "Less")
                                Button("Clear") { draft.weights[word] = nil }
                            }
                        }
                        Button("Reset feedback") {
                            draft.weights.removeAll()
                            draft.blocked.removeAll()
                        }
                    }
                }
                if existing {
                    Button("Delete feed", role: .destructive) { confirmRemoval = true }
                        .confirmationDialog("Delete this feed and its feedback?", isPresented: $confirmRemoval) {
                            Button("Delete feed", role: .destructive) { remove(); dismiss() }
                        }
                }
            }
            .navigationTitle(existing ? "Edit feed" : "Create personal feed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        draft.name = name
                        save(draft)
                        dismiss()
                    }.disabled(interpreting || name.isEmpty || duplicate || PersonalFeed.words(draft.topics).isEmpty ||
                               (!draft.prompt.isEmpty && reviewed != draft.prompt))
                }
            }
            .onAppear {
                if existing { reviewed = draft.prompt }
                else if !draft.prompt.isEmpty { interpreting = true }
            }
            .onChange(of: draft.prompt) { _ in status = "" }
            .task(id: interpreting) {
                guard interpreting else { return }
                let result = await FeedInterpreter.interpret(draft.prompt)
                guard !Task.isCancelled else { return }
                draft.topics = result.0
                draft.avoid = result.1
                reviewed = draft.prompt
                status = result.2 ? "Edit the suggested topics below, then save." : "Check the keywords below, then save."
                interpreting = false
            }
        }
    }
}
