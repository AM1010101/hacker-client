import SwiftUI
import UIKit

enum CommentSort: String, CaseIterable, Identifiable {
    case hackerNews = "HN order"
    case newest = "Newest"
    case oldest = "Oldest"
    var id: String { rawValue }
}

struct DiscussionView: View {
    let story: Story
    let isOffline: Bool
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var offline: OfflineSnapshotManager
    @EnvironmentObject private var store: AppStore
    @State private var currentStory: Story
    @State private var comments: [Comment] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showComposer = false
    @State private var showAccount = false
    @State private var voteError: String?
    @AppStorage("native.commentSort") private var sortRawValue = CommentSort.hackerNews.rawValue

    private let client = HackerNewsClient()

    init(story: Story, isOffline: Bool = false) {
        self.story = story
        self.isOffline = isOffline
        _currentStory = State(initialValue: story)
    }

    private var sort: CommentSort {
        CommentSort(rawValue: sortRawValue) ?? .hackerNews
    }

    @State private var query = ""
    private var orderedComments: [Comment] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let comments = term.isEmpty ? self.comments : self.comments.filter {
            $0.by?.localizedStandardContains(term) == true || $0.text?.localizedStandardContains(term) == true
        }
        switch sort {
        case .hackerNews: return comments
        case .newest: return comments.sorted { ($0.time ?? 0) > ($1.time ?? 0) }
        case .oldest: return comments.sorted { ($0.time ?? 0) < ($1.time ?? 0) }
        }
    }

    @State private var baseline: Date?
    @State private var currentThread: Int?
    @State private var recordedVisit = false

    @State private var excerpt = ""
    private var sample: String {
        comments.lazy.filter { $0.isVisible && $0.id > 0 }.compactMap(\.text).prefix(20)
            .map { String($0.prefix(400)).replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression) }
            .joined(separator: "\n---\n")
    }

    private var shareItems: [Any] {
        var items: [Any] = []
        if let url = story.webURL { items.append(url) }
        if let discussionURL = URL(string: "https://news.ycombinator.com/item?id=\(story.id)") { items.append(discussionURL) }
        return items
    }

    var body: some View {
        let threads = orderedComments
        ScrollViewReader { proxy in
            threadList(threads).safeAreaInset(edge: .bottom) { threadControls(proxy, threads: threads) }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Top-level comments or authors")
        .navigationTitle("Discussion")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                ShareButton(items: shareItems)
                Button {
                    Task { await refresh() }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .disabled(isLoading)
            }
        }
        .refreshable { await refresh() }
        .task { await refresh() }
        .onChange(of: comments) { _ in excerpt = sample }
        .onChange(of: offline.comments(for: story.id)) { latestComments in
            if isOffline { comments = latestComments }
        }
        .onChange(of: offline.stories().first(where: { $0.id == story.id })) { latest in
            if isOffline, let latest { currentStory = latest }
        }
        .sheet(isPresented: $showComposer) {
            CommentComposerView(parentID: currentStory.id, isReply: false) { text in
                let count = currentStory.descendants ?? comments.count
                comments.append(.pending(author: account.username ?? "", body: text))
                currentStory.descendants = count + 1
                store.upsertStory(currentStory)
            }
                .environmentObject(account)
        }
        .sheet(isPresented: $showAccount) {
            NavigationStack { AccountView() }.environmentObject(account)
        }
        .alert("Vote failed", isPresented: Binding(get: { voteError != nil }, set: { if !$0 { voteError = nil } })) {
            Button("OK", role: .cancel) { voteError = nil }
        } message: { Text(voteError ?? "Please try again.") }
    }

    private func threadList(_ threads: [Comment]) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(currentStory.title).font(.title3.bold())
                    if let host = currentStory.webURL?.host {
                        Text(host).font(.subheadline).foregroundColor(.secondary)
                    }
                    HStack {
                        if !isOffline {
                            Button {
                                guard account.isSignedIn else { showAccount = true; return }
                                Task {
                                    do { _ = try await account.toggleVote(itemID: currentStory.id); ClientStyle.tap() }
                                    catch { voteError = error.localizedDescription }
                                }
                            } label: {
                                Image(systemName: account.votedIDs.contains(currentStory.id) ? "arrow.up.circle.fill" : "arrow.up.circle")
                                    .foregroundColor(account.votedIDs.contains(currentStory.id) ? .orange : .secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(account.votedIDs.contains(currentStory.id) ? "Undo story upvote" : "Upvote story")
                        }
                        Text("\(currentStory.score ?? 0) points")
                        Text("by \(currentStory.by ?? "unknown")")
                        Spacer()
                        Label("\(currentStory.descendants ?? comments.count)", systemImage: "text.bubble")
                        if !isOffline {
                            Button { ClientStyle.tap(); store.toggleBookmark(currentStory) } label: {
                                Image(systemName: !store.bookmarkedIDs.contains(currentStory.id) ? "bookmark" : "bookmark.fill")
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(!store.bookmarkedIDs.contains(currentStory.id) ? "Save story" : "Remove saved story")
                        }
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)
                    if let text = currentStory.text, !text.isEmpty {
                        HTMLTextView(html: text, isOffline: isOffline)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                Picker("Sort", selection: $sortRawValue) {
                    ForEach(CommentSort.allCases) { option in
                        Text(option.rawValue).tag(option.rawValue)
                    }
                }
                .pickerStyle(.segmented)
                if let errorMessage {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(errorMessage).foregroundColor(.secondary)
                        Button("Try again") { Task { await refresh() } }
                            .buttonStyle(.bordered)
                    }
                }
                if !query.isEmpty && threads.isEmpty && !comments.isEmpty {
                    ClientNotice(symbol: "magnifyingglass", title: "No matching threads", detail: "Search the text or author of a top-level comment.")
                }
                ForEach(threads) { comment in
                    CommentBranch(
                        comment: comment,
                        storyID: currentStory.id,
                        sort: sort,
                        author: currentStory.by,
                        depth: 0,
                        baseline: baseline,
                        isOffline: isOffline,
                        onReplyPosted: {
                            currentStory.descendants = (currentStory.descendants ?? comments.count) + 1
                        }
                    )
                        .id(comment.id)
                        .background(GeometryReader { geo in
                            Color.clear.preference(key: ThreadFrames.self, value: [comment.id: geo.frame(in: .named("threads"))])
                        })
                        .listRowInsets(EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12))
                }
                if comments.isEmpty && !isLoading && errorMessage == nil {
                    ClientNotice(symbol: "bubble.left.and.bubble.right", title: "No comments yet", detail: isOffline ? "There are no comments in this snapshot." : "Be the first to join the conversation.")
                }
            } header: {
                HStack {
                    Text("Comments (\(currentStory.descendants ?? comments.count))")
                    Spacer()
                    if isOffline {
                        EmptyView()
                    } else if account.isSignedIn {
                        Button("Add comment") { showComposer = true }
                    } else {
                        Button("Sign in") { showAccount = true }
                    }
                    if isLoading { ProgressView().scaleEffect(0.8) }
                }
            }
        }
        .coordinateSpace(name: "threads")
        .onPreferenceChange(ThreadFrames.self) { frames in
            let next = frames.lazy.filter { $0.value.maxY > 0 }.min { $0.value.minY < $1.value.minY }?.key
            if currentThread != next { currentThread = next }
        }
        .listStyle(.insetGrouped)
    }

    @ViewBuilder
    private func threadControls(_ proxy: ScrollViewProxy, threads: [Comment]) -> some View {
        if !comments.isEmpty {
            let index = threads.firstIndex { $0.id == currentThread } ?? -1
            let fresh = threads.filter { $0.isNew(since: baseline) }
            HStack {
                Button {
                    if index > 0 { proxy.scrollTo(threads[index - 1].id, anchor: .top) }
                } label: { Image(systemName: "chevron.up").frame(width: 44, height: 44) }
                .disabled(index <= 0).accessibilityLabel("Previous thread")
                Spacer()
                if fresh.isEmpty {
                    Text(index >= 0 ? "\(index + 1) of \(threads.count)" : "Threads").font(.subheadline).monospacedDigit()
                } else {
                    Button("\(fresh.count) new") {
                        if let next = threads.dropFirst(index + 1).first(where: { $0.isNew(since: baseline) }) ?? fresh.first {
                            proxy.scrollTo(next.id, anchor: .top)
                        }
                    }
                    .accessibilityHint("Jump to the next new top-level comment")
                }
                Spacer()
                Button {
                    if index + 1 < threads.count { proxy.scrollTo(threads[index + 1].id, anchor: .top) }
                } label: { Image(systemName: "chevron.down").frame(width: 44, height: 44) }
                .disabled(index + 1 >= threads.count).accessibilityLabel("Next thread")
                if !excerpt.isEmpty {
                    InsightButton(storyID: story.id, source: excerpt, discussion: true)
                        .frame(width: 44, height: 44)
                }
            }.padding(.horizontal).background(.bar)
        }
    }

    @MainActor
    private func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        if isOffline {
            currentStory = offline.stories().first(where: { $0.id == story.id }) ?? story
            comments = offline.comments(for: story.id)
            return
        }
        do {
            let latest = try await client.fetchDiscussion(storyID: story.id)
            if !recordedVisit {
                baseline = store.history.visits[story.id]
                store.history.visit(story.id, at: Date())
                recordedVisit = true
            }
            currentStory = latest.story
            store.upsertStory(latest.story)
            comments = latest.comments
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct CommentBranch: View {
    let comment: Comment
    let storyID: Int
    let sort: CommentSort
    let author: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let depth: Int
    let baseline: Date?
    let isOffline: Bool
    let onReplyPosted: () -> Void
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var offline: OfflineSnapshotManager
    @EnvironmentObject private var store: AppStore

    @State private var isExpanded = false
    @State private var isCollapsed = false
    @State private var isLoading = false
    @State private var loadedIDs: [Int] = []
    @State private var pendingReplies: [Comment] = []
    @State private var children: [Comment] = []
    @State private var errorMessage: String?
    @State private var showReply = false
    @State private var showAccount = false
    @State private var voteError: String?
    private let client = HackerNewsClient()

    private func toggleCollapse() {
        ClientStyle.tap()
        withAnimation(reduceMotion ? nil : ClientStyle.motion) { isCollapsed.toggle() }
    }

    private var orderedChildren: [Comment] {
        let children = self.children + pendingReplies
        switch sort {
        case .hackerNews: return children
        case .newest: return children.sorted { ($0.time ?? 0) > ($1.time ?? 0) }
        case .oldest: return children.sorted { ($0.time ?? 0) < ($1.time ?? 0) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    toggleCollapse()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.caption.weight(.bold)).foregroundColor(.orange)
                        if comment.isNew(since: baseline) {
                            Text("New").font(.caption.bold()).padding(4).background(Color.orange.opacity(0.2), in: Capsule())
                        }
                        Text(comment.by ?? "[deleted]").font(.subheadline.weight(.semibold))
                        if let name = comment.by, !name.isEmpty {
                            if name == account.username {
                                Text("You").font(.caption.bold()).foregroundStyle(.tint)
                            }
                            if name == author {
                                Text("OP").font(.caption.bold()).accessibilityLabel("Story author")
                                    .padding(4).background(Color.teal.opacity(0.18), in: Capsule())
                            }
                        }
                        if let time = comment.time {
                            Text(Date(timeIntervalSince1970: TimeInterval(time)), style: .relative)
                                .font(.caption).foregroundColor(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint(isCollapsed ? "Expand comment" : "Collapse comment")
            }
            if !isCollapsed {
                if comment.isVisible, let text = comment.text {
                    HTMLTextView(html: text, isOffline: isOffline)
                } else {
                    Text(comment.deleted == true ? "[deleted]" : "[dead]")
                        .font(.caption).foregroundColor(.secondary)
                }
                HStack(spacing: 16) {
                    if !isOffline, comment.id > 0 {
                        Button {
                            guard account.isSignedIn else { showAccount = true; return }
                            Task {
                                do { _ = try await account.toggleVote(itemID: comment.id); ClientStyle.tap() }
                                catch { voteError = error.localizedDescription }
                            }
                        } label: {
                            Image(systemName: account.votedIDs.contains(comment.id) ? "arrow.up.circle.fill" : "arrow.up.circle")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                                .foregroundColor(account.votedIDs.contains(comment.id) ? .orange : .secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(account.votedIDs.contains(comment.id) ? "Undo comment upvote" : "Upvote comment")
                    }
                    if !isOffline, comment.id > 0, account.isSignedIn, comment.isVisible {
                        Button { showReply = true } label: { Text("Reply").frame(minHeight: 44) }
                            .buttonStyle(.borderless)
                    }
                    let count = (comment.kids?.count ?? 0) + pendingReplies.count
                    if count > 0 {
                        Spacer(minLength: 0)
                        Button {
                            Task { await toggleReplies() }
                        } label: {
                            if isLoading {
                                ProgressView()
                            } else {
                                let title = count == 1 ? "1 reply" : "\(count) replies"
                                Label(isExpanded ? "Hide replies" : title,
                                      systemImage: isExpanded ? "chevron.up" : "chevron.down")
                                    .frame(minHeight: 44)
                            }
                        }
                        .buttonStyle(.borderless)
                        .disabled(isLoading)
                    }
                }
                .font(.subheadline)
                .foregroundColor(.accentColor)
                if let errorMessage {
                    Text(errorMessage).font(.caption).foregroundColor(.red)
                    Button("Retry loading replies") { Task { await loadReplies() } }
                        .buttonStyle(.borderless)
                }
                if isExpanded && isOffline && children.isEmpty {
                    Text("Replies unavailable offline").font(.caption).foregroundColor(.secondary)
                }
                if isExpanded {
                    ForEach(orderedChildren) { child in
                        CommentBranch(
                            comment: child,
                            storyID: storyID,
                            sort: sort,
                            author: author,
                            depth: depth + 1,
                            baseline: baseline,
                            isOffline: isOffline,
                            onReplyPosted: onReplyPosted
                        )
                            .padding(.leading, depth < 5 ? 12 : 0)
                            .overlay(alignment: .leading) {
                                if depth < 5 {
                                    Capsule().fill(ClientStyle.rails[depth % ClientStyle.rails.count].opacity(0.65)).frame(width: 2)
                                }
                            }
                    }
                }
            }
        }
        .swipeActions(edge: .trailing) {
            if depth == 0 {
                Button { toggleCollapse() } label: {
                    Label(isCollapsed ? "Expand" : "Collapse", systemImage: isCollapsed ? "plus" : "minus")
                }.tint(.indigo)
            }
        }
        .sheet(isPresented: $showReply) {
            CommentComposerView(parentID: comment.id, isReply: true) { text in
                pendingReplies.append(.pending(author: account.username ?? "", body: text))
                isExpanded = true
                store.incrementReplyCount(for: storyID)
                onReplyPosted()
                Task { await loadReplies() }
            }
                .environmentObject(account)
        }
        .sheet(isPresented: $showAccount) {
            NavigationStack { AccountView() }.environmentObject(account)
        }
        .alert("Vote failed", isPresented: Binding(get: { voteError != nil }, set: { if !$0 { voteError = nil } })) {
            Button("OK", role: .cancel) { voteError = nil }
        } message: { Text(voteError ?? "Please try again.") }
        .onChange(of: offline.comments(for: comment.id)) { latestComments in
            if isOffline, isExpanded { children = latestComments }
        }
    }

    @MainActor
    private func toggleReplies() async {
        if isExpanded { isExpanded = false; return }
        isExpanded = true
        await loadReplies()
    }

    @MainActor
    private func loadReplies() async {
        let ids = comment.kids ?? []
        if isOffline {
            children = offline.comments(for: comment.id)
            return
        }
        guard loadedIDs != ids, !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            children = try await client.fetchComments(ids: ids)
            loadedIDs = ids
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct HTMLTextView: UIViewRepresentable {
    let html: String
    var isOffline = false
    @Environment(\.openURL) private var openURL

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    @Environment(\.sizeCategory) private var sizeCategory

    @available(iOS 16.0, *)
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        let height = uiView.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height
        return CGSize(width: width, height: ceil(height))
    }

    func updateUIView(_ view: UITextView, context: Context) {
        let coordinator = context.coordinator
        coordinator.openURL = openURL
        guard coordinator.html != html || coordinator.isOffline != isOffline ||
                coordinator.sizeCategory != sizeCategory else { return }
        coordinator.html = html
        coordinator.sizeCategory = sizeCategory
        coordinator.isOffline = isOffline
        let renderedHTML = ReaderHTMLSanitizer.sanitize(html, allowRemoteImages: !isOffline)
        let source = (try? NSAttributedString(
            data: Data(renderedHTML.utf8),
            options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
            documentAttributes: nil
        )) ?? NSAttributedString(string: html)
        let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: view.traitCollection)
        let result = NSMutableAttributedString(attributedString: source)
        let range = NSRange(location: 0, length: source.length)
        result.addAttribute(.foregroundColor, value: UIColor.label, range: range)
        source.enumerateAttribute(.font, in: range) { value, run, _ in
            let traits = (value as? UIFont)?.fontDescriptor.symbolicTraits ?? []
            let base = traits.contains(.traitMonoSpace)
                ? UIFont.monospacedSystemFont(ofSize: body.pointSize, weight: .regular)
                : body
            let emphasis = traits.intersection([.traitBold, .traitItalic])
            let descriptor = base.fontDescriptor.withSymbolicTraits(
                base.fontDescriptor.symbolicTraits.union(emphasis)
            ) ?? base.fontDescriptor
            result.addAttribute(.font, value: UIFont(descriptor: descriptor, size: body.pointSize), range: run)
        }
        view.attributedText = result
        view.invalidateIntrinsicContentSize()
    }

    func makeCoordinator() -> Coordinator { Coordinator(openURL: openURL, isOffline: isOffline) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var html: String?
        var sizeCategory: ContentSizeCategory?
        var openURL: OpenURLAction
        var isOffline: Bool
        init(openURL: OpenURLAction, isOffline: Bool) { self.openURL = openURL; self.isOffline = isOffline }
        func textView(_ textView: UITextView, shouldInteractWith url: URL, in characterRange: NSRange, interaction: UITextItemInteraction) -> Bool {
            guard !isOffline, let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), url.host != nil else { return false }
            openURL(url)
            return false
        }
    }
}

private struct ThreadFrames: PreferenceKey {
    static var defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

extension Comment {
    func isNew(since baseline: Date?) -> Bool {
        guard id > 0, isVisible, let baseline, let time else { return false }
        return TimeInterval(time) > baseline.timeIntervalSince1970
    }
}
