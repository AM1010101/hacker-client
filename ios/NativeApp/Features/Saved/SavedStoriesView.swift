import SwiftUI

struct SavedStoriesView: View {
    @EnvironmentObject private var store: AppStore

    @State private var filter = ""

    private var stories: [Story] {
        let term = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.bookmarks.values.filter { story in
            !store.isUserBlocked(story.by) && (
                term.isEmpty || store.history.tags[story.id]?.localizedStandardContains(term) == true || story.title.localizedStandardContains(term)
                    || story.by?.localizedStandardContains(term) == true
                    || story.sourceDomain?.localizedStandardContains(term) == true
            )
        }.sorted { ($0.time ?? 0) > ($1.time ?? 0) }
    }

    var body: some View {
        NavigationView {
            let matches = stories
            List {
                if store.bookmarkedIDs.isEmpty {
                    ClientNotice(symbol: "bookmark", title: "Your reading list", detail: "Swipe right on a story in Feeds to save it here.")
                } else if matches.isEmpty {
                    ClientNotice(symbol: "magnifyingglass", title: "No matches", detail: "Try a different title, domain, author or tag.")
                    Button("Clear filter") { filter = "" }
                }
                ForEach(Array(matches.enumerated()), id: \.element.id) { index, story in
                    StoryRow(story: story, rank: index + 1)
                }
            }
            .listStyle(.plain)
            .navigationTitle("Saved Stories")
            .searchable(text: $filter, prompt: "Title, author, domain or tag")
        }
        .navigationViewStyle(.stack)
    }
}
