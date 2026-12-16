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
