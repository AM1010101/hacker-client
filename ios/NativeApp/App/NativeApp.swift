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
    @Published var stories: [Story] = []
    @Published var isLoading = false
    @Published var errorMessage: String?

    private let client = HackerNewsClient()
    private var feedIDs: [Int] = []
    private var nextIndex = 0
    private let pageSize = 20

    func select(_ feed: FeedKind) async {
        selectedFeed = feed
        await loadFeed(refresh: stories.isEmpty)
    }

    func loadFeed(refresh: Bool) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            if refresh || feedIDs.isEmpty {
                feedIDs = try await client.fetchFeedIDs(selectedFeed)
                stories = []
                nextIndex = 0
            }
            let end = min(nextIndex + pageSize, feedIDs.count)
            guard nextIndex < end else { return }
            let page = Array(feedIDs[nextIndex..<end])
            let loaded = try await client.fetchStories(ids: page)
            stories.append(contentsOf: loaded)
            nextIndex = end
        } catch {
            errorMessage = error.localizedDescription
        }
    }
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
                    StoryRow(story: story, rank: index + 1)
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
