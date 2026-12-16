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
    @ObservedObject private var feedRequest = FeedRequest.shared
    @Environment(\.verticalSizeClass) private var verticalSize
    @State private var selectedTab: NativeTab = .feeds

    private var accentColor: Color {
        if appearance == "Dark" || (appearance == "System" && colorScheme == .dark) {
            return ClientStyle.apricot
        }
        return ClientStyle.ember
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
            tabContent(.feeds) { FeedRootView(canPresent: selectedTab == .feeds && didTour) }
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
        .onChange(of: feedRequest.draft?.id) { id in
            if id != nil { selectedTab = .feeds }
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
                        ClientStyle.tap()
                        selectedTab = tab
                    }
                } label: {
                    let layout = verticalSize == .compact ? AnyLayout(HStackLayout(spacing: 6)) : AnyLayout(VStackLayout(spacing: 4))
                    layout {
                        Image(systemName: tab.symbol)
                            .font(.system(size: 21, weight: .regular))
                        Text(tab.title)
                            .font(.caption)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity, minHeight: verticalSize == .compact ? 44 : 48)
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
        .frame(maxWidth: 760)
        .frame(maxWidth: .infinity)
        .padding(.top, verticalSize == .compact ? 0 : 6)
        .padding(.bottom, verticalSize == .compact ? 0 : 4)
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
    private struct Step {
        let artwork: String
        let title: String
        let detail: String
    }

    private let steps = [
        Step(artwork: "TourOffline", title: "Read without a signal",
             detail: "Before you head out, open Offline and tap Download snapshot. When the download finishes, you can read saved articles and comments even in airplane mode."),
        Step(artwork: "TourCloud", title: "Keep your favourites",
             detail: "Swipe right on a story to bookmark it. Find it again in Saved by searching for a title, author or tag."),
        Step(artwork: "TourChip", title: "Ask on your device",
             detail: "Open the Feeds menu and choose Create personal feed. Describe what you like and what to skip. Tap the sparkles in Reader to summarise stories or ask questions."),
        Step(artwork: "TourCommunity", title: "Join the conversation",
             detail: "Sign in to Hacker News in Settings to upvote stories and comments. Tap a story’s comment count to join the discussion, then tap Reply under a comment to answer it directly.")
    ]

    var body: some View {
        VStack(spacing: 16) {
            HStack {
                Text("Hacker Client").font(.headline)
                Spacer()
                if page < steps.count - 1 { Button("Skip", action: finish).frame(minHeight: 44) }
            }
            ProgressView(value: Double(page + 1), total: Double(steps.count))
                .accessibilityLabel("Step \(page + 1) of \(steps.count)")
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Image(steps[page].artwork)
                        .renderingMode(.original)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: 420)
                        .frame(maxWidth: .infinity)
                        .accessibilityHidden(true)
                    Text(steps[page].title).font(.largeTitle.bold()).accessibilityAddTraits(.isHeader)
                    Text(steps[page].detail).font(.title3).lineSpacing(4)
                    if page == 1 {
                        Toggle("Show unread stories only", isOn: $unread)
                        Label("Bookmarks stay on this device. Upvotes go to your Hacker News account. iCloud sync isn’t available yet.", systemImage: "icloud.slash")
                            .font(.callout)
                    } else if page == 2 {
                        Text(ReadingAssistant.available ? "Try saying “Siri, create a feed in Hacker Client.” Apple Intelligence suggests topics on this device." : ReadingAssistant.unavailable)
                            .font(.callout).foregroundColor(.secondary)
                    } else {
                        Label("Use the arrows to skip between threads. Look for New when you come back.", systemImage: "arrow.up.arrow.down")
                            .font(.callout)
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
