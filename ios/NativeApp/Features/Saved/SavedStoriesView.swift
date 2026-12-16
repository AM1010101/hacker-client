import SwiftUI

struct SavedStoriesView: View {
    @EnvironmentObject private var store: AppStore

    @State private var filter = ""

    private var stories: [Story] {
        let term = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.bookmarks.values.filter { story in
            term.isEmpty || store.history.tags[story.id]?.localizedStandardContains(term) == true || story.title.localizedStandardContains(term)
                || story.by?.localizedStandardContains(term) == true
                || story.sourceDomain?.localizedStandardContains(term) == true
        }.sorted { ($0.time ?? 0) > ($1.time ?? 0) }
    }

    var body: some View {
        NavigationView {
            let matches = stories
            List {
                if store.bookmarkedIDs.isEmpty {
                    Text("Stories you save will appear here.").foregroundColor(.primary)
                } else if matches.isEmpty {
                    Text("No matching saved stories.").foregroundColor(.secondary)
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
