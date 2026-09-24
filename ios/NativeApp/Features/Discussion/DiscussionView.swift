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

    private var orderedComments: [Comment] {
        switch sort {
        case .hackerNews: return comments
        case .newest: return comments.sorted { ($0.time ?? 0) > ($1.time ?? 0) }
        case .oldest: return comments.sorted { ($0.time ?? 0) < ($1.time ?? 0) }
        }
    }

    private var shareItems: [Any] {
        var items: [Any] = []
        if let url = story.webURL { items.append(url) }
        if let discussionURL = URL(string: "https://news.ycombinator.com/item?id=\(story.id)") { items.append(discussionURL) }
        return items
    }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(currentStory.title).font(.headline)
                    HStack {
                        if !isOffline {
                            Button {
                                guard account.isSignedIn else { showAccount = true; return }
                                Task {
                                    do { _ = try await account.toggleVote(itemID: currentStory.id) }
                                    catch { voteError = error.localizedDescription }
                                }
                            } label: {
                                Image(systemName: account.votedIDs.contains(currentStory.id) ? "arrow.up.circle.fill" : "arrow.up.circle")
                                    .foregroundColor(account.votedIDs.contains(currentStory.id) ? .orange : .secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        Text("\(currentStory.score ?? 0) points")
                        Text("by \(currentStory.by ?? "unknown")")
                        Spacer()
                        Label("\(currentStory.descendants ?? comments.count)", systemImage: "text.bubble")
                        if !isOffline {
                            Button { store.toggleBookmark(currentStory) } label: {
                                Image(systemName: store.bookmarks[currentStory.id] == nil ? "bookmark" : "bookmark.fill")
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(store.bookmarks[currentStory.id] == nil ? "Save story" : "Remove saved story")
                        }
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)
                    if let text = currentStory.text, !text.isEmpty {
                        HTMLTextView(html: text, isOffline: isOffline).frame(minHeight: 30, maxHeight: 240)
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
                    Text(errorMessage).foregroundColor(.red)
                }
                ForEach(orderedComments) { comment in
                    CommentBranch(
                        comment: comment,
                        storyID: currentStory.id,
                        sort: sort,
                        depth: 0,
                        isOffline: isOffline,
                        onReplyPosted: {
                            currentStory.descendants = (currentStory.descendants ?? comments.count) + 1
                        }
                    )
                        .listRowInsets(EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12))
                }
                if comments.isEmpty && !isLoading && errorMessage == nil {
                    Text("No comments yet.").foregroundColor(.secondary)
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
        .listStyle(.insetGrouped)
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
        .onChange(of: offline.comments(for: story.id).count) { _ in
            if isOffline { comments = offline.comments(for: story.id) }
        }
        .onChange(of: offline.stories().first(where: { $0.id == story.id })?.descendants ?? -1) { _ in
            if isOffline, let latest = offline.stories().first(where: { $0.id == story.id }) { currentStory = latest }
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
            NavigationView { AccountView() }.environmentObject(account)
        }
        .alert("Vote failed", isPresented: Binding(get: { voteError != nil }, set: { if !$0 { voteError = nil } })) {
            Button("OK", role: .cancel) { voteError = nil }
        } message: { Text(voteError ?? "Please try again.") }
    }

    @MainActor
    private func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        if isOffline {
            currentStory = story
            comments = offline.comments(for: story.id)
            return
        }
        do {
            let latest = try await client.fetchDiscussion(storyID: story.id)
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
    let depth: Int
    let isOffline: Bool
    let onReplyPosted: () -> Void
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var offline: OfflineSnapshotManager
    @EnvironmentObject private var store: AppStore

    @State private var isExpanded = false
    @State private var isCollapsed = false
    @State private var isLoading = false
    @State private var children: [Comment] = []
    @State private var errorMessage: String?
    @State private var showReply = false
    @State private var showAccount = false
    @State private var voteError: String?
    private let client = HackerNewsClient()

    private var orderedChildren: [Comment] {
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
                    withAnimation(.easeInOut(duration: 0.15)) { isCollapsed.toggle() }
                } label: {
                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.caption2).frame(width: 15)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isCollapsed ? "Expand comment" : "Collapse comment")
                Text(comment.by ?? "[deleted]").font(.caption.weight(.semibold))
                Text(comment.time.map { Date(timeIntervalSince1970: TimeInterval($0)).formatted(.relative(presentation: .named)) } ?? "")
                    .font(.caption2).foregroundColor(.secondary)
                Spacer()
                if !isOffline, comment.id > 0 {
                    Button {
                        guard account.isSignedIn else { showAccount = true; return }
                        Task {
                            do { _ = try await account.toggleVote(itemID: comment.id) }
                            catch { voteError = error.localizedDescription }
                        }
                    } label: {
                        Image(systemName: account.votedIDs.contains(comment.id) ? "arrow.up.circle.fill" : "arrow.up.circle")
                            .foregroundColor(account.votedIDs.contains(comment.id) ? .orange : .secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(account.votedIDs.contains(comment.id) ? "Undo comment upvote" : "Upvote comment")
                }
                if !isOffline, comment.id > 0, account.isSignedIn, comment.isVisible {
                    Button("Reply") { showReply = true }.font(.caption)
                }
                if let kids = comment.kids, !kids.isEmpty {
                    Button {
                        Task { await toggleReplies() }
                    } label: {
                        HStack(spacing: 3) {
                            if isLoading { ProgressView().scaleEffect(0.65) }
                            Text(isExpanded ? "Hide replies" : "\(kids.count) replies")
                        }
                        .font(.caption)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isExpanded ? "Hide replies" : "Show \(kids.count) replies")
                }
            }
            if !isCollapsed {
                if comment.isVisible, let text = comment.text {
                    HTMLTextView(html: text, isOffline: isOffline).frame(minHeight: 24, maxHeight: 500)
                } else {
                    Text(comment.deleted == true ? "[deleted]" : "[dead]")
                        .font(.caption).foregroundColor(.secondary)
                }
                if let errorMessage {
                    Text(errorMessage).font(.caption).foregroundColor(.red)
                }
                if isExpanded {
                    ForEach(orderedChildren) { child in
                        CommentBranch(
                            comment: child,
                            storyID: storyID,
                            sort: sort,
                            depth: depth + 1,
                            isOffline: isOffline,
                            onReplyPosted: onReplyPosted
                        )
                            .padding(.leading, 14)
                            .overlay(alignment: .leading) {
                                Rectangle().fill(Color.secondary.opacity(0.18)).frame(width: 1)
                            }
                    }
                }
            }
        }
        .padding(.leading, min(CGFloat(depth) * 3, 18))
        .sheet(isPresented: $showReply) {
            CommentComposerView(parentID: comment.id, isReply: true) { text in
                children.append(.pending(author: account.username ?? "", body: text))
                isExpanded = true
                store.incrementReplyCount(for: storyID)
                onReplyPosted()
            }
                .environmentObject(account)
        }
        .sheet(isPresented: $showAccount) {
            NavigationView { AccountView() }.environmentObject(account)
        }
        .alert("Vote failed", isPresented: Binding(get: { voteError != nil }, set: { if !$0 { voteError = nil } })) {
            Button("OK", role: .cancel) { voteError = nil }
        } message: { Text(voteError ?? "Please try again.") }
        .onChange(of: offline.comments(for: comment.id).count) { _ in
            if isOffline, isExpanded { children = offline.comments(for: comment.id) }
        }
    }

    @MainActor
    private func toggleReplies() async {
        if isExpanded { isExpanded = false; return }
        if !children.isEmpty { isExpanded = true; return }
        if isOffline {
            children = offline.comments(for: comment.id)
            isExpanded = true
            return
        }
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            children = try await client.fetchComments(ids: comment.kids ?? [])
            isExpanded = true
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

    func updateUIView(_ view: UITextView, context: Context) {
        let renderedHTML = ReaderHTMLSanitizer.sanitize(html, allowRemoteImages: !isOffline)
        view.attributedText = (try? NSAttributedString(
            data: Data(renderedHTML.utf8),
            options: [.documentType: NSAttributedString.DocumentType.html, .characterEncoding: String.Encoding.utf8.rawValue],
            documentAttributes: nil
        )) ?? NSAttributedString(string: html)
        context.coordinator.openURL = openURL
        context.coordinator.isOffline = isOffline
    }

    func makeCoordinator() -> Coordinator { Coordinator(openURL: openURL, isOffline: isOffline) }

    final class Coordinator: NSObject, UITextViewDelegate {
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
