// Launcher 2: a native iPhone version of the game launcher.

import SwiftUI

#if !ONE_APP   // the one app starts from engine/LiveContainerSwiftUI/Launcher2/OneApp.swift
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
                .task { store.startTracking() }
                .task { await store.refreshFraming() }
                .onOpenURL { url in
                    // A backup file shared to Launcher 2 from Files or the share sheet
                    if url.isFileURL { Task { await store.importBackup(from: url, removeAfter: true) } }
                }
        }
    }
}
#endif
