// Joins Launcher 2's screens to the engine: storing a game inside, opening it, and finding its saves.

import SwiftUI
import UIKit

@MainActor
final class EngineHost: GameHost {
    static let shared = EngineHost()
    /// The engine posts this when a game's window closes or is put away.
    static let closed = Notification.Name("LiveBoardResumeController")

    private let model = DataManager.shared.model
    private var adding = false
    private var jitFailure: String? = nil
    private var tell: (@MainActor (String) -> Void)? = nil

    /// Connects the launcher once its window is up.
    func start(_ store: AppStore) async {
        guard store.host == nil else { return }
        await load()
        store.objectWillChange.send()
        store.host = self
        if store.savesDue { await store.keepSaves() }   // the last game had taken over the whole app
        // Why the last game couldn't start, when it had taken over the whole app
        if let error = UserDefaults.standard.string(forKey: "error") {
            UserDefaults.standard.removeObject(forKey: "error")
            store.show("The last game didn't start. " + String(error.prefix(300)), seconds: 12)
        }
    }

    func load() async { await LiveContainerSwiftUIApp.loadLibrary() }

    private var apps: [LCAppModel] { model.apps + model.hiddenApps }

    private func app(_ key: String) throws -> LCAppModel {
        guard let app = apps.first(where: { $0.appInfo.relativeBundlePath == key }) else { throw SaveTrouble("It isn't stored inside any more. Add it again.") }
        app.delegate = self
        return app
    }

    private func describe(_ app: LCAppModel) -> HostedGame {
        HostedGame(key: app.appInfo.relativeBundlePath ?? app.bundleIdentifier, bundle: app.bundleIdentifier, title: app.displayName,
                   version: app.version, needsJIT: app.appInfo.isJITNeeded,
                   running: app.uiSelectedContainer.map { MultitaskManager.isUsing(container: $0.folderName) } ?? false)
    }

    var stored: [HostedGame] {
        apps.map(describe).sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var showing: Bool { MultitaskDockManager.shared.immersiveGuestActive }

    // MARK: What has to be set up

    private var hasCertificate: Bool { LCUtils.certificateData() != nil && LCSharedUtils.certificatePassword() != nil }

    func needs(jit: Bool) -> [HostNeed] {
        var list: [HostNeed] = []
        // iOS only lets an app signed for development run code from its own storage, so this goes for every game
        if !LCUtils.strataCanDebug() {
            list.append(HostNeed(id: "debug", title: "Launcher 2 needs a development certificate",
                                 detail: "Games can't run inside an app signed with a distribution certificate, with or without JIT. FlareStore's Standard and Premium plans have the development kind. A new certificate can mean deleting Launcher 2 first, so back up your saves before you switch."))
        }
        if LCUtils.liveProcessBundleIdentifier() == nil {
            list.append(HostNeed(id: "extensions", title: "Launcher 2 was signed without its extensions",
                                 detail: "Sign it again with extensions kept. Games can't run beside the launcher without them."))
        }
        if LCSharedUtils.appGroupPath() == nil {
            list.append(HostNeed(id: "group", title: "No shared folder",
                                 detail: "The certificate didn't allow an app group, so the game switcher and JIT won't work."))
        }
        if !hasCertificate {
            list.append(HostNeed(id: "certificate", title: "Add your signing certificate",
                                 detail: "Games stored inside have to be signed with the same certificate as Launcher 2. Import the .p12 file you use in FlareStore under Certificate below. It stays in this phone's keychain."))
        }
        if jit && !FileManager.default.fileExists(atPath: LiveBoardBuiltInJIT.pairingURL.path) {
            list.append(HostNeed(id: "pairing", title: "Set up JIT", detail: "Import the pairing file once under JIT below."))
        }
        return list
    }

    func setupPages() -> AnyView { AnyView(EnginePages()) }

    // MARK: Storing a game

    func add(_ ipa: URL, progress: @escaping @MainActor (Double) -> Void) async throws -> HostedGame {
        guard !adding else { throw SaveTrouble("Another game is still being copied in.") }
        adding = true
        defer { adding = false }
        let files = FileManager.default
        guard files.isReadableFile(atPath: ipa.path) else { throw SaveTrouble("That file can't be read. Download it in Files first.") }

        // Unpacked beside its final place, so moving it there is instant
        try files.createDirectory(at: LCPath.bundlePath, withIntermediateDirectories: true)
        let work = LCPath.docPath.appendingPathComponent(".adding-" + UUID().uuidString)
        try files.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: work) }
        let unpacking = Progress.discreteProgress(totalUnitCount: 100)
        let watch = unpacking.observe(\.fractionCompleted) { p, _ in
            let part = p.fractionCompleted
            Task { @MainActor in progress(part * 0.85) }
        }
        let result = await Task.detached(priority: .userInitiated) { extract(ipa.path, work.path, unpacking) }.value
        watch.invalidate()
        let payload = work.appendingPathComponent("Payload")
        guard result == 0, let name = (try? files.contentsOfDirectory(atPath: payload.path))?.first(where: { $0.hasSuffix(".app") }) else {
            throw SaveTrouble("It isn't an IPA, or there wasn't enough space to unpack it.")
        }
        let unpacked = payload.appendingPathComponent(name)
        guard let found = LCAppInfo(bundlePath: unpacked.path), let bundle = found.bundleIdentifier(), !bundle.isEmpty else {
            throw SaveTrouble("The app inside that file can't be read.")
        }

        // The same game again is an update: its data folder and settings carry over
        let old = apps.first { $0.bundleIdentifier == bundle }
        if let old, describe(old).running { throw SaveTrouble("Close \(old.displayName) first.") }
        let key = old?.appInfo.relativeBundlePath ?? bundle.sanitizeNonACSII() + ".app"
        let place = LCPath.bundlePath.appendingPathComponent(key)
        let aside = work.appendingPathComponent("before.app")
        if files.fileExists(atPath: place.path) { try files.moveItem(at: place, to: aside) }
        do {
            try files.moveItem(at: unpacked, to: place)
            var plain = place
            var values = URLResourceValues()
            values.isExcludedFromBackup = true   // the game itself can come from its IPA again; its saves stay in iPhone backups
            try? plain.setResourceValues(values)

            guard let info = LCAppInfo(bundlePath: place.path) else { throw SaveTrouble("The app inside that file can't be read.") }
            info.relativeBundlePath = key
            info.isShared = false
            let program = Bundle(url: place)?.object(forInfoDictionaryKey: "CFBundleExecutable") as? String
            let jit = await Task.detached(priority: .userInitiated) { StrataJITDetection.scan(place, executable: program) }.value
            progress(0.9)
            let (signed, trouble): (Bool, String?) = await withCheckedContinuation { done in
                info.patchExecAndSignIfNeed(completionHandler: { done.resume(returning: ($0, $1)) }, progressHandler: { _ in }, forceSign: false)
            }
            guard signed else { throw SaveTrouble((trouble ?? "It couldn't be signed.").loc) }
            if let old { LCAppModel.copy(fromApp: old, toAppInfo: info) } else { info.spoofSDKVersion = true }
            info.isJITNeeded = jit.needsJIT
            info.installationDate = Date()

            let app = LCAppModel(appInfo: info, delegate: self)
            if jit.universal { app.strataJITScriptMode = .universal }
            if let old { model.apps.removeAll { $0 == old }; model.hiddenApps.removeAll { $0 == old } }
            model.apps.append(app)
            app.ensureContainer()
            progress(1)
            return describe(app)
        } catch {
            try? files.removeItem(at: place)
            if files.fileExists(atPath: aside.path) { try? files.moveItem(at: aside, to: place) }
            throw error
        }
    }

    func saves(for key: String) throws -> URL {
        let app = try app(key)
        app.ensureContainer()
        guard let folder = app.uiSelectedContainer?.containerURL else { throw SaveTrouble("Its data folder is missing.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func remove(_ key: String, saves: Bool) throws {
        let app = try app(key)
        guard !describe(app).running else { throw SaveTrouble("Close it first.") }
        try FileManager.default.removeItem(at: LCPath.bundlePath.appendingPathComponent(key))
        if saves { for folder in app.uiContainers { try? FileManager.default.removeItem(at: folder.containerURL) } }
        model.apps.removeAll { $0 == app }
        model.hiddenApps.removeAll { $0 == app }
        setWholeApp(key, false)
    }

    // MARK: Opening

    private static let wholeKey = "Launcher2WholeApp"

    func wholeApp(_ key: String) -> Bool {
        (UserDefaults.standard.dictionary(forKey: Self.wholeKey) as? [String: Bool])?[key] ?? false
    }

    func setWholeApp(_ key: String, _ on: Bool) {
        var all = UserDefaults.standard.dictionary(forKey: Self.wholeKey) as? [String: Bool] ?? [:]
        all[key] = on ? true : nil
        UserDefaults.standard.set(all, forKey: Self.wholeKey)
    }

    func open(_ key: String, progress: @escaping @MainActor (String) -> Void) async throws {
        let app = try app(key)
        let jit = app.appInfo.isJITNeeded
        // Already open beside the launcher: this brings it back to the front
        if let folder = app.uiSelectedContainer?.folderName, MultitaskManager.isUsing(container: folder),
           MultitaskDockManager.shared.bringMultitaskViewToFront(uuid: folder) { return }
        if let first = needs(jit: jit).first(where: { $0.id != "group" || jit }) { throw SaveTrouble(first.title + ". Open Settings › Games stored inside.") }
        jitFailure = nil
        tell = progress
        defer { tell = nil }
        try await app.runApp(multitask: wholeApp(key) && !jit ? false : nil)
        if let jitFailure { throw SaveTrouble(jitFailure) }
    }
}

// MARK: - What the engine asks while a game opens

extension EngineHost: LCAppModelDelegate {
    func ensureBundled32BitRuntime(for app: LCAppModel) async throws { throw SaveTrouble("It's a 32-bit app, which this version can't run.") }
    nonisolated func closeNavigationView() {}
    nonisolated func changeAppVisibility(app: LCAppModel) {}
    func showRunWhenMultitaskAlert() async -> Bool? { true }

    // JIT only goes through the built-in helper, which needs the game in its own process
    func jitLaunch(appName: String, classicMode: UInt) async { jitFailure = "JIT has to be set to the built-in helper. Open Settings › Games stored inside › JIT." }
    func jitLaunch(withScript script: String, appName: String, classicMode: UInt) async { await jitLaunch(appName: appName, classicMode: classicMode) }

    func jitLaunch(withPID pid: Int, withScript script: String?, appName: String) async {
        let session = LiveBoardJITSession.shared
        tell?("Turning on JIT…")
        let failure: String? = await withCheckedContinuation { done in
            var answered = false
            func answer(_ text: String?) {
                guard !answered else { return }
                answered = true
                done.resume(returning: text)
            }
            let started = session.startLaunch(pid: Int32(pid), script: script, onGuestAttached: { answer(nil) }, progress: { [weak self] line in
                if !answered { self?.tell?("Turning on JIT…\n" + line) }
            }, completion: { worked in
                if !answered { answer(worked ? nil : session.message) }
                else if !worked, kill(Int32(pid), 0) == 0 { LCUtils.strataShowJITFailure(session.message, forPID: Int32(pid)) }
            })
            if !started { answer("JIT is still busy with another game.") }
        }
        if let failure {
            kill(Int32(pid), SIGKILL)
            jitFailure = failure
        } else {
            LCUtils.strataPresentFullscreenGuest(withPID: Int32(pid))
        }
    }
}

// MARK: - The engine's own pages

/// Links for Settings › Games stored inside › How games run.
struct EnginePages: View {
    @State private var jit = false

    var body: some View {
        NavigationLink {
            StrataIdentitySettings()
        } label: {
            Label("Certificate", systemImage: "signature")
        }
        NavigationLink {
            StrataMemorySettings()
        } label: {
            Label("Memory and permissions", systemImage: "memorychip")
        }
        Button { jit = true } label: { Label("JIT, only for games that need it", systemImage: "bolt") }
            .sheet(isPresented: $jit) { LiveBoardJITSetup() }
        NavigationLink {
            LCJITLessDiagnoseView()
        } label: {
            Label("Check the signing", systemImage: "checkmark.seal")
        }
        Text("Tap the screen with three fingers in a game to switch back or close it.")
            .font(.footnote)
            .foregroundStyle(Color.secondary)
    }
}
