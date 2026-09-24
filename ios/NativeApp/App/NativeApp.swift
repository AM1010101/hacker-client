import SwiftUI

@main
struct HackerClientNativeApp: App {
    @StateObject private var store = AppStore()
    @StateObject private var account = AccountStore()
    @StateObject private var offline = OfflineSnapshotManager()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            NativeRootView()
                .environmentObject(store)
                .environmentObject(account)
                .environmentObject(offline)
                .task { await account.restoreSession() }
                .onChange(of: scenePhase) { phase in
                    if phase != .active { offline.pauseForBackground() }
                }
        }
    }
}
