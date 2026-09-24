import SwiftUI

@main
struct HackerClientNativeApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            FeedRootView()
                .environmentObject(store)
        }
    }
}

@MainActor
final class AppStore: ObservableObject {
    @Published var selectedFeed: FeedKind = .top
    @Published private(set) var feedStates: [FeedKind: FeedState] = [:]

    private let client = HackerNewsClient()
    private let pageSize = 20

    var stories: [Story] { feedStates[selectedFeed]?.stories ?? [] }
    var isLoading: Bool { feedStates[selectedFeed]?.isLoading ?? false }
    var errorMessage: String? { feedStates[selectedFeed]?.errorMessage }

    func select(_ feed: FeedKind) async {
        selectedFeed = feed
        await loadFeed(refresh: feedStates[feed]?.stories.isEmpty ?? true)
    }

    func loadFeed(refresh: Bool) async {
        var state = feedStates[selectedFeed] ?? FeedState()
        guard !state.isLoading else { return }
        state.isLoading = true
        state.errorMessage = nil
        feedStates[selectedFeed] = state
        let feed = selectedFeed

        defer {
            var finished = feedStates[feed] ?? FeedState()
            finished.isLoading = false
            feedStates[feed] = finished
        }
        do {
            if refresh || state.ids.isEmpty {
                state.ids = try await client.fetchFeedIDs(feed)
                state.stories = []
                state.nextIndex = 0
            }
            let end = min(state.nextIndex + pageSize, state.ids.count)
            guard state.nextIndex < end else {
                feedStates[feed] = state
                return
            }
            let page = Array(state.ids[state.nextIndex..<end])
            let loaded = try await client.fetchStories(ids: page)
            state.stories.append(contentsOf: loaded)
            state.nextIndex = end
            feedStates[feed] = state
        } catch {
            state.errorMessage = error.localizedDescription
            feedStates[feed] = state
        }
    }
}

struct FeedState {
    var ids: [Int] = []
    var stories: [Story] = []
    var nextIndex = 0
    var isLoading = false
    var errorMessage: String?
}

struct FeedRootView: View {
    @EnvironmentObject private var store: AppStore

    var body: some View {
        NavigationView {
            List {
                if let error = store.errorMessage {
                    Text(error).foregroundColor(.red)
                }
                ForEach(Array(store.stories.enumerated()), id: \.element.id) { index, story in
                    NavigationLink(destination: DiscussionView(story: story)) {
                        StoryRow(story: story, rank: index + 1)
                    }
                    .foregroundColor(.primary)
                        .onAppear {
                            if story.id == store.stories.last?.id {
                                Task { await store.loadFeed(refresh: false) }
                            }
                        }
                }
                if store.isLoading && store.stories.isEmpty {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
            .listStyle(.plain)
            .navigationTitle("Hacker Client")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Menu {
                        ForEach(FeedKind.allCases) { feed in
                            Button(feed.title) { Task { await store.select(feed) } }
                        }
                    } label: {
                        Label(store.selectedFeed.title, systemImage: "line.3.horizontal.decrease")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await store.loadFeed(refresh: true) }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(store.isLoading)
                }
            }
            .refreshable { await store.loadFeed(refresh: true) }
        }
        .navigationViewStyle(.stack)
        .task { await store.loadFeed(refresh: true) }
    }
}

private struct StoryRow: View {
    let story: Story
    let rank: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(rank). \(story.title)")
                .font(.body)
                .foregroundColor(.primary)
            HStack(spacing: 8) {
                Text("▲ \(story.score ?? 0)")
                Text("by \(story.by ?? "unknown")")
                Text(story.time.map { Date(timeIntervalSince1970: TimeInterval($0)).formatted(.relative(presentation: .named)) } ?? "")
                Spacer(minLength: 4)
                Label("\(story.descendants ?? 0)", systemImage: "text.bubble")
            }
            .font(.caption)
            .foregroundColor(.secondary)
        }
        .padding(.vertical, 5)
    }
}
