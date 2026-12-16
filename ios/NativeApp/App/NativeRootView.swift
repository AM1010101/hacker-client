import SwiftUI
import UIKit

private enum NativeTab: String, CaseIterable, Hashable {
    case feeds
    case saved
    case search
    case offline
    case settings

    var title: String {
        switch self {
        case .feeds: return "Feeds"
        case .saved: return "Saved"
        case .search: return "Search"
        case .offline: return "Offline"
        case .settings: return "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .feeds: return "list.number"
        case .saved: return "bookmark"
        case .search: return "magnifyingglass"
        case .offline: return "arrow.down.circle"
        case .settings: return "gearshape"
        }
    }
}

struct NativeRootView: View {
    @AppStorage("native.appearance") private var appearance = "System"
    @EnvironmentObject private var store: AppStore
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("native.didTour") private var didTour = false
    @State private var selectedTab: NativeTab = .feeds

    private var accentColor: Color {
        if appearance == "Dark" || (appearance == "System" && colorScheme == .dark) {
            return Color(red: 0.48, green: 0.74, blue: 1.0)
        }
        return Color(red: 0.0, green: 0.25, blue: 0.5)
    }

    private var visibleTabs: [NativeTab] {
        NativeTab.allCases.filter { tab in
            switch tab {
            case .saved: return store.showSavedTab
            case .offline: return store.showOfflineTab
            default: return true
            }
        }
    }

    var body: some View {
        ZStack {
            tabContent(.feeds) { FeedRootView() }
            if store.showSavedTab { tabContent(.saved) { SavedStoriesView() } }
            tabContent(.search) { SearchView() }
            if store.showOfflineTab { tabContent(.offline) { OfflineView() } }
            tabContent(.settings) { SettingsView() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            tabBar
        }
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .tint(accentColor)
        .sheet(isPresented: Binding(get: { !didTour }, set: { didTour = !$0 })) {
            WelcomeTour { didTour = true }
        }
        .preferredColorScheme(appearance == "Light" ? .light : appearance == "Dark" ? .dark : nil)
        .onChange(of: store.showSavedTab) { isVisible in
            if !isVisible, selectedTab == .saved { selectedTab = .feeds }
        }
        .onChange(of: store.showOfflineTab) { isVisible in
            if !isVisible, selectedTab == .offline { selectedTab = .feeds }
        }
    }

    private var tabBar: some View {
        HStack(spacing: 0) {
            ForEach(visibleTabs, id: \.self) { tab in
                Button {
                    if selectedTab == tab {
                        if tab == .feeds { store.requestFeedScrollToTop() }
                    } else {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                        selectedTab = tab
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 21, weight: .regular))
                        Text(tab.title)
                            .font(.caption)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundColor(selectedTab == tab ? accentColor : .primary)
                .accessibilityLabel(tab.title)
                .accessibilityIdentifier("tab-\(tab.rawValue)")
                .accessibilityAddTraits(selectedTab == tab ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .background(Color(uiColor: .systemBackground).ignoresSafeArea(edges: .bottom))
        .overlay(alignment: .top) { Divider() }
    }

    @ViewBuilder
    private func tabContent<Content: View>(_ tab: NativeTab, @ViewBuilder content: () -> Content) -> some View {
        content()
            .opacity(selectedTab == tab ? 1 : 0)
            .allowsHitTesting(selectedTab == tab)
            .accessibilityHidden(selectedTab != tab)
            .zIndex(selectedTab == tab ? 1 : 0)
    }
}

private struct WelcomeTour: View {
    let finish: () -> Void
    @State private var page = 0
    @AppStorage("native.unreadOnly") private var unread = false
    private let steps = [
        ("newspaper.fill", "Make the feed yours", "Swipe right to save a story. Swipe left to hide it or change its read status. The feed menu lets you bring hidden stories back."),
        ("bubble.left.and.bubble.right.fill", "Pick up the conversation", "Tap the comment count to open a discussion. Use the arrows to skip between threads. On your next online visit, tap the new count to jump to fresh top-level comments."),
        ("sparkles", "Ask about a story", "Tap the sparkles in Reader for a summary, questions or tags. In discussions, explore the tone of a sample of comments. Try saying “Siri, ask Hacker Client about this story” with the story open."),
        ("bookmark.fill", "Build a reading list", "Find bookmarks by title, author, domain or tag in Saved. Use Offline to download stories before a trip. On a wide iPad, keep the feed beside the story.")
    ]

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text("Hacker Client").font(.headline)
                Spacer()
                Button("Skip", action: finish)
            }
            ProgressView(value: Double(page + 1), total: Double(steps.count))
                .accessibilityLabel("Step \(page + 1) of \(steps.count)")
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Image(systemName: steps[page].0)
                        .font(.system(size: 46)).foregroundStyle(.orange)
                        .frame(width: 96, height: 96)
                        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 25))
                        .accessibilityHidden(true)
                    Text(steps[page].1).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text(steps[page].2).font(.title3).lineSpacing(4)
                    if page == 0 { Toggle("Show unread stories only", isOn: $unread) }
                    if page == 2 {
                        Text(ReadingAssistant.available ? "Apple Intelligence is ready. Responses are generated on this device." : ReadingAssistant.unavailable)
                            .font(.callout).foregroundColor(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical)
            }.id(page)
            HStack {
                if page > 0 { Button("Back") { page -= 1 }.frame(minHeight: 44) }
                Button {
                    if page == steps.count - 1 { finish() } else { page += 1 }
                } label: {
                    Text(page == steps.count - 1 ? "Start reading" : "Continue")
                        .frame(maxWidth: .infinity, minHeight: 38)
                }.buttonStyle(.borderedProminent)
            }
        }.padding(24).frame(maxWidth: 560)
    }
}
