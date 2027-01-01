// Joins Launcher 2's screens to the engine: storing a game inside, opening it, and finding its saves.

import SwiftUI
import UIKit

@MainActor
final class EngineHost: GameHost {
    static let shared = EngineHost()
    /// The engine posts this when a game's window closes or is put away.
    static let closed = Notification.Name("LiveBoardResumeController")
    /// The engine posts this when a game takes the screen.
    static let shown = Notification.Name("LiveBoardPauseController")
    /// The engine posts this when a game ends without being closed.
    static let stopped = Notification.Name("Launcher2GameStopped")

    private let model = DataManager.shared.model
    private var adding = false
    private weak var store: AppStore?

    /// Connects the launcher once its window is up.
    func start(_ store: AppStore) async {
        guard store.host == nil else { return }
        FilePicker.inPlace = L2FixFilePicker()   // before anything can be picked
        sweep()
        GameFolders.tidy(docs: LCPath.docPath)   // before anything looks at a game's folder
        await load()
        GameFolders.neat(docs: LCPath.docPath)
        store.objectWillChange.send()
        store.host = self
        self.store = store
        openNext(store)
        Task { await store.setUpAwards() }   // games that were added before the launcher could find their achievements
        if store.savesDue { await store.keepSaves() }   // the last game had taken over the whole app
        // Why the last game couldn't start, when it had taken over the whole app
        if let error = UserDefaults.standard.string(forKey: "error") {
            UserDefaults.standard.removeObject(forKey: "error")
            store.show("The last game didn't start. " + String(error.prefix(300)), seconds: 12)
        }
#if targetEnvironment(simulator)
        ReopenTest.startIfAsked(store)
#endif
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
                   version: app.version,
                   running: app.uiSelectedContainer.map { MultitaskManager.isUsing(container: $0.folderName) } ?? false)
    }

    var stored: [HostedGame] {
        apps.map(describe).sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var showing: Bool { MultitaskDockManager.shared.immersiveGuestActive }

    var recordings: URL? { L2RecordingsFolder() }
    /// The recorder posts this when a recording ends, with what became of it.
    static let recorded = Notification.Name("Launcher2Recorded")

    // MARK: What has to be set up

    private var hasCertificate: Bool { LCUtils.certificateData() != nil && LCSharedUtils.certificatePassword() != nil }

    func needs() -> [HostNeed] {
#if targetEnvironment(simulator)
        return []   // a test iPhone runs games without a certificate
#else
        var list: [HostNeed] = []
        // iOS only lets an app signed for development run code from its own storage, so this goes for every game
        if !LCUtils.strataCanDebug() {
            list.append(HostNeed(id: "debug", title: "Launcher 2 needs a development certificate",
                                 detail: "Games can't run inside an app signed with a distribution certificate. FlareStore's Standard and Premium plans have the development kind. A new certificate can mean deleting Launcher 2 first, so back up your saves before you switch."))
        }
        if LCUtils.liveProcessBundleIdentifier() == nil {
            list.append(HostNeed(id: "extensions", title: "Launcher 2 was signed without its extensions",
                                 detail: "Sign it again with extensions kept. Games can't run beside the launcher without them."))
        }
        if LCSharedUtils.appGroupPath() == nil {
            list.append(HostNeed(id: "group", title: "No shared folder",
                                 detail: "The certificate didn't allow an app group, so the game switcher won't work."))
        }
        if !hasCertificate {
            list.append(HostNeed(id: "certificate", title: "Add your signing certificate",
                                 detail: "Games stored inside have to be signed with the same certificate as Launcher 2. Add its .p12 file under Certificate below. It stays on this iPhone."))
        }
        return list
#endif
    }

    func setupPages() -> AnyView { AnyView(EnginePages()) }

    /// What to say about a game that ended by itself.
    func lastWords(_ note: Notification) -> StoppedGame? {
        guard let info = note.userInfo, let key = info["key"] as? String, !key.isEmpty else { return nil }
        var game = StoppedGame(key: key, shown: info["shown"] as? Bool ?? false, reason: info["reason"] as? String ?? "")
        if let last, last.key == key, Date().timeIntervalSince(last.at) > 30 { ran.insert(key) }
        // The game writes down its memory every few seconds, so the last note shows whether it had run out
        if let sample = (LCUtils.strataMemoryStatus() as? [String: Any])?["guestSample"] as? [String: Any],
           (sample["pid"] as? NSNumber)?.intValue == (info["pid"] as? NSNumber)?.intValue,
           let used = (sample["footprintBytes"] as? NSNumber)?.doubleValue, let left = (sample["availableBytes"] as? NSNumber)?.doubleValue {
            game.used = used
            game.left = left
            game.grew = (sample["grewBytes"] as? NSNumber)?.doubleValue
        }
        // Without a reason, how far it got is the next best thing. Running out of memory has words of its own.
        let steps = L2TrailSteps().split(separator: "\n").map { line in
            line.dropFirst(2).first == ":" ? String(line.dropFirst(12)) : String(line)   // a crash has no time in front
        }
        let crash = steps.last { $0.hasPrefix("Crashed") || $0.hasPrefix("The game gave up") }
        game.crashed = crash != nil
        if game.reason.isEmpty, !game.shown, !game.ranOut {
            if let last = crash ?? steps.last(where: { !$0.hasPrefix("Launcher:") && !$0.hasPrefix("Memory:") }) {
                game.reason = "It got as far as “\(last.prefix(120))”. Settings › Games stored inside › How the last game started has the rest."
            }
        }
        // One that ran out gets the whole app from now on
        var all = wholes
        if all.learn(game, more: wholeGivesMore(than: game)) {
            wholes = all
            game.moved = true
        }
        return game
    }

    // MARK: Storing a game

    func add(_ ipa: URL, over wanted: String?, same: @escaping @MainActor (HostedGame) async -> Bool,
             before: @escaping @MainActor (HostedGame, String) async throws -> Void,
             progress: @escaping @MainActor (Double) -> Void) async throws -> HostedGame {
        guard !adding else { throw SaveTrouble("Another game is still being copied in.") }
        adding = true
        // A big game takes a while, and iPhone would pause the copying if the screen locked
        let awake = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            adding = false
            UIApplication.shared.isIdleTimerDisabled = awake
        }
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
        let twin = apps.first { $0.bundleIdentifier == bundle }
        let target = try wanted.map { try app($0) }
        if let target, target.bundleIdentifier != bundle {
            if let twin { throw SaveTrouble("That file is \(twin.displayName), which has its own page to update it from.") }
            let new = HostedGame(key: "", bundle: bundle, title: found.displayName() ?? name, version: found.version() ?? "?")
            guard await same(new) else { throw CancellationError() }
        }
        let old = target ?? twin
        let oldBundle = old?.bundleIdentifier
        if let old {
            if describe(old).running { throw SaveTrouble("Close \(old.displayName) first.") }
            try await before(describe(old), found.version() ?? old.version)
            if describe(old).running { throw SaveTrouble("Close \(old.displayName) first.") }
        }
        let key = old?.appInfo.relativeBundlePath ?? freeKey(bundle)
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
            progress(0.9)
            let (signed, trouble): (Bool, String?) = await withCheckedContinuation { done in
                info.patchExecAndSignIfNeed(completionHandler: { done.resume(returning: ($0, $1)) }, progressHandler: { _ in }, forceSign: false)
            }
            guard signed else { throw SaveTrouble((trouble ?? "It couldn't be signed.").loc) }
            if let old { LCAppModel.copy(fromApp: old, toAppInfo: info) } else { info.spoofSDKVersion = true }
            info.isJITNeeded = false
            info.installationDate = Date()

            let app = LCAppModel(appInfo: info, delegate: self)
            if let old { model.apps.removeAll { $0 == old }; model.hiddenApps.removeAll { $0 == old } }
            model.apps.append(app)
            app.ensureContainer()
            if let oldBundle, oldBundle != bundle { carryOver(app, from: oldBundle, to: bundle) }
            GameFolders.neat(docs: LCPath.docPath)
            progress(1)
            return describe(app)
        } catch {
            try? files.removeItem(at: place)
            if files.fileExists(atPath: aside.path) { try? files.moveItem(at: aside, to: place) }
            throw error
        }
    }

    /// A folder name nothing uses. A game that changed its app ID in an update still has the old one in its folder's name.
    private func freeKey(_ bundle: String) -> String {
        let plain = bundle.sanitizeNonACSII()
        let taken = Set(apps.compactMap { $0.appInfo.relativeBundlePath })
        return taken.contains(plain + ".app") ? plain + "-" + UUID().uuidString.prefix(6) + ".app" : plain + ".app"
    }

    /// Room taken by a game that was still being copied in when the app closed.
    private func sweep() {
        let docs = LCPath.docPath
        for name in (try? FileManager.default.contentsOfDirectory(atPath: docs.path)) ?? [] where name.hasPrefix(".adding-") {
            let half = docs.appendingPathComponent(name)
            Task.detached(priority: .utility) { try? FileManager.default.removeItem(at: half) }
        }
    }

    /// A version with another app ID looks for its settings under that name, so they're copied there.
    private func carryOver(_ app: LCAppModel, from old: String, to new: String) {
        for folder in app.uiContainers {
            let settings = folder.containerURL.appendingPathComponent("Library/Preferences")
            let mine = settings.appendingPathComponent(new + ".plist")
            if !FileManager.default.fileExists(atPath: mine.path) {
                try? FileManager.default.copyItem(at: settings.appendingPathComponent(old + ".plist"), to: mine)
            }
            folder.makeLCContainerInfoPlist(appIdentifier: new, keychainGroupId: max(0, folder.keychainGroupId))
        }
    }

    func saves(for key: String) throws -> URL {
        let app = try app(key)
        app.ensureContainer()
        guard let folder = app.uiSelectedContainer?.containerURL else { throw SaveTrouble("Its data folder is missing.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        GameFolders.neat(docs: LCPath.docPath)   // a game makes more folders once it runs
        return folder
    }

    func remove(_ key: String, saves: Bool) throws {
        let app = try app(key)
        guard !describe(app).running else { throw SaveTrouble("Close it first.") }
        try FileManager.default.removeItem(at: LCPath.bundlePath.appendingPathComponent(key))
        if saves { for folder in app.uiContainers { try? FileManager.default.removeItem(at: folder.containerURL) } }
        model.apps.removeAll { $0 == app }
        model.hiddenApps.removeAll { $0 == app }
        wholes.forget(key)
    }

    // MARK: Opening

    private static let wholeKey = "Launcher2WholeApp"     // what was picked by hand, as builds before this one kept it
    private static let ranOutKey = "Launcher2RanOut"

    private var wholes: WholeApps {
        get {
            let kept = UserDefaults.standard
            return WholeApps(picked: kept.dictionary(forKey: Self.wholeKey) as? [String: Bool] ?? [:],
                             ranOut: Set(kept.stringArray(forKey: Self.ranOutKey) ?? []))
        }
        set {
            UserDefaults.standard.set(newValue.picked, forKey: Self.wholeKey)
            UserDefaults.standard.set(newValue.ranOut.sorted(), forKey: Self.ranOutKey)
        }
    }

    /// Whether the whole app would give a game more memory than beside the launcher, going by what iPhone says each may use.
    private func wholeGivesMore(than stopped: StoppedGame? = nil) -> Bool {
        let status = LCUtils.strataMemoryStatus() as? [String: Any] ?? [:]
        func number(_ value: Any?) -> Double { (value as? NSNumber)?.doubleValue ?? 0 }
        let whole = (number(status["usedMB"]) + number(status["availableMB"])) * 1_048_576
        guard whole > 0 else { return false }
        var beside = Self.besideLimit(status)
        if let used = stopped?.used, let left = stopped?.left { beside = used + left }
        return WholeApps.gives(whole: whole, beside: beside)
    }

    /// How much a game beside the launcher may use, in bytes, as the last one there was told. A game with the whole app
    /// leaves the same kind of note, so this keeps the number.
    static func besideLimit(_ status: [String: Any]) -> Double? {
        let kept = UserDefaults.standard, key = "Launcher2BesideLimit"
        if let sample = status["guestSample"] as? [String: Any], sample["executionMode"] as? String == "guestExtension",
           let used = (sample["footprintBytes"] as? NSNumber)?.doubleValue, let left = (sample["availableBytes"] as? NSNumber)?.doubleValue, left > 0 {
            kept.set(used + left, forKey: key)
        }
        let limit = kept.double(forKey: key)
        return limit > 0 ? limit : nil
    }

    func wholeApp(_ key: String) -> WholeApps.Why? {
        wholes.why(key, stored.first { $0.key == key }?.title ?? "", more: wholeGivesMore())
    }

    func setWholeApp(_ key: String, _ on: Bool) { wholes.picked[key] = on }

    /// The game that was opened last, when, and whether that was its second try.
    private var last: (key: String, at: Date, again: Bool)?
    private var trying = false
    /// Off in the reopening test, which has to see a start fail.
    var helps = true
    /// The games that have run, and ended or been closed, since the launcher itself started. One that only failed to
    /// start isn't among them: starting the launcher over wouldn't help it.
    private var ran: Set<String> = []
    private var forThis: String?   // the game that the launcher started itself again for

    /// A game that ends by itself while it's only just starting gets one more try, without bothering anyone with it.
    func tryAgain(_ key: String, _ store: AppStore) -> Bool {
        guard helps, let last, last.key == key, !last.again, Date().timeIntervalSince(last.at) < 8, wholeApp(key) == nil,
              UIApplication.shared.applicationState == .active, let game = store.games.first(where: { $0.hosted == key }) else { return false }
        Task {
            // Nothing of the first try may be left
            for _ in 0..<30 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if let folder = (try? app(key))?.uiSelectedContainer?.folderName, !MultitaskManager.isUsing(container: folder) { break }
            }
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard store.launching == nil, !showing else { return }
            trying = true
            store.openInside(game, key)
        }
        return true
    }

    private static let nextKey = "Launcher2OpenNext"
    private static let overKey = "Launcher2StartedOver"
    private static let freshKey = "Launcher2FreshStarts"   // the build in which playing again only worked after starting over

    private var build: String { Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "?" }
    /// The launcher can start over only while no other game is open beside it, because that would end it.
    private func alone(with key: String) -> Bool { !stored.contains { $0.running && $0.key != key } }

    /// Right after the launcher starts, a game always opens. So when one that has run before won't, and its second try
    /// ended too, the launcher starts itself again and goes straight into the game.
    func startOver(_ key: String, _ store: AppStore) -> Bool {
        if forThis == key, let last, Date().timeIntervalSince(last.at) < 8 { UserDefaults.standard.removeObject(forKey: Self.freshKey) }   // it didn't help
        guard helps, let last, last.key == key, last.again, ran.contains(key), Date().timeIntervalSince(last.at) < 8, wholeApp(key) == nil,
              UIApplication.shared.applicationState == .active, alone(with: key), restart(into: key, store) else { return false }
        UserDefaults.standard.set(build, forKey: Self.freshKey)
        return true
    }

    /// Never twice in a row, whatever goes wrong: a launcher that keeps starting over can't be used.
    @discardableResult
    func restart(into key: String, _ store: AppStore?) -> Bool {
        let kept = UserDefaults.standard, now = Date().timeIntervalSince1970
        guard abs(now - kept.double(forKey: Self.overKey)) > 20 else { return false }
        kept.set(now, forKey: Self.overKey)
        L2TrailAdd("Launcher: starting over to open it again")
        store?.saveNow()
        kept.set(["key": key, "at": now], forKey: Self.nextKey)
        for name in ["selected", "selectedContainer", "launchAppUrlScheme"] { kept.removeObject(forKey: name) }
        kept.synchronize()
        L2Curtain.close { LCSharedUtils.launchToGuestApp(withClassicMode: 0) }
        return true
    }

    /// The game this start of the launcher was for, if it was for one.
    private func openNext(_ store: AppStore) {
        guard let next = UserDefaults.standard.dictionary(forKey: Self.nextKey) else { return }
        UserDefaults.standard.removeObject(forKey: Self.nextKey)
        guard let key = next["key"] as? String, let at = next["at"] as? Double, abs(Date().timeIntervalSince1970 - at) < 30,
              let game = store.games.first(where: { $0.hosted == key }) else { return }
        store.selection = game.id
        forThis = key
        trying = true   // it gets this one try, and then the launcher says what went wrong
        store.openInside(game, key)
    }

    func open(_ key: String, progress: @escaping @MainActor (String) -> Void) async throws {
        let app = try app(key)
        // Already open beside the launcher: this brings it back to the front
        if let folder = app.uiSelectedContainer?.folderName, MultitaskManager.isUsing(container: folder),
           MultitaskDockManager.shared.bringMultitaskViewToFront(uuid: folder) { return }
        if let first = needs().first(where: { $0.id != "group" }) { throw SaveTrouble(first.title + ". Open Settings › Games stored inside.") }
        let whole = wholeApp(key) != nil
        if let last, last.key == key, Date().timeIntervalSince(last.at) > 30 { ran.insert(key) }   // closed from its own menu, say
        last = (key, Date(), trying)
        trying = false
        // Where playing again has only ever worked after starting over, that's done right away
        if ran.contains(key), !whole, UserDefaults.standard.string(forKey: Self.freshKey) == build, alone(with: key), restart(into: key, store) {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
        }
        try await app.runApp(multitask: whole ? false : nil, forceJIT: false)
    }

    func close(_ key: String) async throws {
        guard let folder = try app(key).uiSelectedContainer?.folderName else { return }
        guard MultitaskManager.isUsing(container: folder) else { return }
        ran.insert(key)
        MultitaskDockManager.shared.closeAppFromControls(uuid: folder)
        // It's asked to end first, and made to after three seconds
        for _ in 0..<60 {
            try? await Task.sleep(nanoseconds: 100_000_000)
            if !MultitaskManager.isUsing(container: folder) { return }
        }
        throw SaveTrouble("Swipe Launcher 2 away and open it again, which closes every game.")
    }
}

// MARK: - What the engine asks while a game opens

extension EngineHost: LCAppModelDelegate {
    func ensureBundled32BitRuntime(for app: LCAppModel) async throws { throw SaveTrouble("It's a 32-bit app, which this version can't run.") }
    nonisolated func closeNavigationView() {}
    nonisolated func changeAppVisibility(app: LCAppModel) {}
    func showRunWhenMultitaskAlert() async -> Bool? { true }

    // Every game opens without JIT, so the engine never gets to these
    func jitLaunch(appName: String, classicMode: UInt) async {}
    func jitLaunch(withScript script: String, appName: String, classicMode: UInt) async {}
    func jitLaunch(withPID pid: Int, withScript script: String?, appName: String) async {}
}

// MARK: - The engine's own pages

/// Links for Settings › Games stored inside › How games run.
struct EnginePages: View {
    /// The game reads this when it starts (LiveContainer/StrataGuestControls.m).
    private static let homeOff = "Launcher2HomeButtonOff"
    @State private var home = !LCUtils.appGroupUserDefault.bool(forKey: homeOff)
    /// The same switch as Memory in a game's menu (LiveContainer/Tweaks/L2Memory.m).
    private static let memoryShown = "Launcher2MemoryShown"
    @State private var memory = LCUtils.appGroupUserDefault.bool(forKey: memoryShown)

    var body: some View {
        NavigationLink {
            CertificatePage()
        } label: {
            Label("Certificate", systemImage: "signature")
        }
        NavigationLink {
            StrataMemorySettings()
        } label: {
            Label("Memory and permissions", systemImage: "memorychip")
        }
        NavigationLink {
            SigningPage()
        } label: {
            Label("Check the signing", systemImage: "checkmark.seal")
        }
        NavigationLink {
            LastStartPage()
        } label: {
            Label("How the last game started", systemImage: "list.bullet.rectangle")
        }
        Toggle(isOn: $home) { Label("Menu button in games", systemImage: "house.circle") }
            .onChange(of: home) { _, on in LCUtils.appGroupUserDefault.set(!on, forKey: Self.homeOff) }
        Text("The small house in a game opens a menu: back to the launcher, TV filters, recording and memory. You can drag it anywhere. A tap with three fingers shows every open game.")
            .font(.footnote)
            .foregroundStyle(Color.secondary)
        Toggle(isOn: $memory) { Label("Memory in games", systemImage: "gauge.with.dots.needle.50percent") }
            .onChange(of: memory) { _, on in LCUtils.appGroupUserDefault.set(on, forKey: Self.memoryShown) }
            .onAppear { memory = LCUtils.appGroupUserDefault.bool(forKey: Self.memoryShown) }   // it may have been switched in a game
        Text("Shows how much memory a game uses at the top of its screen, out of what iPhone allows it, and the most it has used since it started. Orange means it's getting full, and red that iPhone may soon close it.")
            .font(.footnote)
            .foregroundStyle(Color.secondary)
    }
}

/// How far the last game got when it opened beside the launcher, to read or pass on when one doesn't show up.
struct LastStartPage: View {
    @State private var text = L2TrailText()

    var body: some View {
        ScrollView {
            Text(text.isEmpty ? "No game has opened beside the launcher yet. Games with “Give it the whole app” on aren't noted here." : text)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle("How the last game started")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .primaryAction) { ShareLink(item: text).disabled(text.isEmpty) } }
        .onAppear { text = L2TrailText() }
    }
}
