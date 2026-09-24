import SwiftUI

struct SavedStoriesView: View {
    @EnvironmentObject private var store: AppStore

    private var stories: [Story] {
        store.bookmarks.values.sorted { ($0.time ?? 0) > ($1.time ?? 0) }
    }

    var body: some View {
        NavigationView {
            List {
                if stories.isEmpty {
                    Text("Stories you save will appear here.").foregroundColor(.secondary)
                }
                ForEach(Array(stories.enumerated()), id: \.element.id) { index, story in
                    StoryRow(story: story, rank: index + 1)
                }
            }
            .listStyle(.plain)
            .nativeTabBarBackground()
            .navigationTitle("Saved Stories")
        }
        .navigationViewStyle(.stack)
    }
}
