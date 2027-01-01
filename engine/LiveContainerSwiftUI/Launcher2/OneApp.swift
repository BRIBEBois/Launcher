// Launcher 2 as one app: its own screens, with the engine that runs games inside it underneath.

import SwiftUI

@main
struct OneApp: SwiftUI.App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var store = AppStore()
    /// Right after a game that had the whole app, the launcher comes up out of black.
    @State private var dark = abs(Date().timeIntervalSince1970 - UserDefaults.standard.double(forKey: "Launcher2FromGame")) < 20

    var body: some Scene {
        WindowGroup(id: "Main") {
            HomeView()
                .environmentObject(store)
                .environmentObject(DataManager.shared.model)
                .preferredColorScheme(store.look.dark ? .dark : .light)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                .overlay { if dark { Color.black.ignoresSafeArea().allowsHitTesting(false).transition(.opacity) } }
                .task {
                    guard dark else { return }
                    UserDefaults.standard.removeObject(forKey: "Launcher2FromGame")
                    try? await Task.sleep(nanoseconds: 350_000_000)   // its tiles get their pictures first
                    withAnimation(.easeOut(duration: 0.4)) { dark = false }
                }
                .onAppear { Pad.shared.start(store) }
                .task { store.startTracking() }
                .task { await store.refreshFraming() }
                .task { await EngineHost.shared.start(store) }
                .onReceive(NotificationCenter.default.publisher(for: EngineHost.closed)) { _ in store.backFromInside() }
                .onReceive(NotificationCenter.default.publisher(for: EngineHost.shown)) { _ in store.wentInside() }
                .onReceive(NotificationCenter.default.publisher(for: EngineHost.stopped)) { note in
                    let host = EngineHost.shared
                    guard let game = host.lastWords(note) else { return }
                    // One that ended while it was starting gets another go before anyone hears about it
                    if !game.ranOut, host.tryAgain(game.key, store) || host.startOver(game.key, store) { return }
                    store.stoppedInside(game)
                }
                .onReceive(NotificationCenter.default.publisher(for: EngineHost.recorded)) { note in
                    // In a game, its menu says so instead
                    if !EngineHost.shared.showing, let said = note.userInfo?["note"] as? String { store.show(said, seconds: 5) }
                }
                .onOpenURL { url in
                    guard url.isFileURL else { return }
                    if ["ipa", "tipa"].contains(url.pathExtension.lowercased()) { Task { await store.addInside(url) } }
                    else { Task { await open(url) } }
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
