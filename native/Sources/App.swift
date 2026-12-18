// Launcher 2: a native iPhone version of the game launcher.

import SwiftUI

@main
struct LauncherApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environmentObject(store)
                .preferredColorScheme(store.look.dark ? .dark : .light)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                .onAppear { Pad.shared.start(store) }
        }
    }
}
