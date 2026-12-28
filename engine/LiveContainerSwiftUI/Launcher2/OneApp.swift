// Launcher 2 as one app: its own screens, with the engine that runs games inside it underneath.

import SwiftUI

@main
struct OneApp: SwiftUI.App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup(id: "Main") {
            HomeView()
                .environmentObject(store)
                .environmentObject(DataManager.shared.model)
                .preferredColorScheme(store.look.dark ? .dark : .light)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                .onAppear { Pad.shared.start(store) }
                .task { store.startTracking() }
                .task { await store.refreshFraming() }
                .task { await LiveContainerSwiftUIApp.loadLibrary() }
                .onOpenURL { url in
                    if url.isFileURL { Task { await open(url) } }
                }
        }
    }

    /// A backup shared to Launcher 2. iPhone hands over the file where it is, so only our own copy is tidied up.
    private func open(_ url: URL) async {
        let mine = url.standardizedFileURL.path.hasPrefix(URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.path)
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        await store.importBackup(from: url, removeAfter: mine)
    }
}
