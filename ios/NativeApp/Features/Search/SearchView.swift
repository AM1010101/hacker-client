import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var store: AppStore
    @State private var query = ""
    @State private var stories: [Story] = []
    @State private var isLoading = false
    @State private var completedSearch = false
    @State private var page = 0
    @State private var hasMore = false
    @State private var errorMessage: String?
    @State private var debounceTask: Task<Void, Never>?
    @State private var requestID = 0

    private let client = HackerNewsClient()

    var body: some View {
        NavigationView {
            List {
                Section {
                    TextField("Search Hacker News", text: $query, axis: .vertical)
                        .font(.body)
                        .lineLimit(1...3)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .accessibilityLabel("Search Hacker News")
                        .accessibilityHint("Type a query and submit to search Hacker News.")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .onChange(of: query) { value in
                            debounceTask?.cancel()
                            requestID += 1
                            let currentRequestID = requestID
                            completedSearch = false
                            stories = []
                            page = 0
                            hasMore = false
                            errorMessage = nil
                            isLoading = false
                            guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                            debounceTask = Task {
                                try? await Task.sleep(nanoseconds: 350_000_000)
                                if !Task.isCancelled { await search(nextPage: false, requestID: currentRequestID) }
                            }
                        }
                        .onSubmit {
                            debounceTask?.cancel()
                            requestID += 1
                            let currentRequestID = requestID
                            Task { await search(nextPage: false, requestID: currentRequestID) }
                        }
                }
                if let errorMessage {
                    ClientNotice(symbol: "wifi.exclamationmark", title: "Couldn’t load results", detail: errorMessage)
                    Button("Retry") {
                        Task { await search(nextPage: hasMore, requestID: requestID) }
                    }
                }
                let visibleStories = stories.filter { !store.isUserBlocked($0.by) }
                ForEach(Array(visibleStories.enumerated()), id: \.element.id) { index, story in
                    StoryRow(story: story, rank: index + 1)
                        .onAppear {
                            if story.id == visibleStories.last?.id && hasMore {
                                Task { await search(nextPage: true, requestID: requestID) }
                            }
                        }
                }
                if hasMore && !isLoading && errorMessage == nil {
                    Button("Load more results") { Task { await search(nextPage: true, requestID: requestID) } }
                        .frame(maxWidth: .infinity)
                }
                if isLoading && stories.isEmpty { LoadingStories() }
                else if isLoading { ProgressView().frame(maxWidth: .infinity) }
                if completedSearch && !isLoading && stories.isEmpty && errorMessage == nil && !hasMore {
                    ClientNotice(symbol: "magnifyingglass", title: "No stories found", detail: "Try a shorter phrase or a different spelling.")
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .listStyle(.plain)
            .navigationTitle("Search")
        }
        .navigationViewStyle(.stack)
    }

    @MainActor
    private func search(nextPage: Bool, requestID: Int) async {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard requestID == self.requestID, !normalized.isEmpty else { return }
        if nextPage {
            guard !isLoading, hasMore else { return }
        }
        isLoading = true
        errorMessage = nil
        defer { if requestID == self.requestID { isLoading = false } }
        do {
            let requestedPage = nextPage ? page : 0
            let response = try await client.searchStories(normalized, page: requestedPage)
            guard requestID == self.requestID, normalized == query.trimmingCharacters(in: .whitespacesAndNewlines) else { return }
            var seen = Set<Int>()
            if nextPage { seen = Set(stories.map(\.id)) }
            let unique = response.stories.filter { seen.insert($0.id).inserted }
            if nextPage { stories.append(contentsOf: unique) }
            else { stories = unique }
            completedSearch = true
            page = response.page + 1
            hasMore = page < response.pageCount
        } catch {
            if requestID == self.requestID { errorMessage = error.localizedDescription }
        }
    }
}
