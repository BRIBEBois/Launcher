import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Games stored inside Launcher 2
// The launcher only knows this much about the engine that keeps and runs them, so its screens and tests work without it.

/// A game stored inside.
struct HostedGame: Identifiable, Equatable {
    var key: String          // its folder name, which Game.hosted holds
    var bundle: String       // its app ID
    var title: String
    var version: String
    var running: Bool = false
    var id: String { key }
}

/// A game that ended without being closed.
struct StoppedGame {
    var key: String
    var shown: Bool             // it had been on screen
    var reason: String          // what iPhone or the engine said, if anything
    var used: Double? = nil     // memory it had taken, in bytes
    var left: Double? = nil     // what iPhone would still have given it
    var crashed = false         // the engine noted where it went wrong

    func words(_ title: String) -> String {
        if !reason.isEmpty { return "\(title) didn't start. \(reason)" }
        let what = shown ? "\(title) stopped by itself." : "\(title) stopped while it was starting."
        if crashed, (left ?? .infinity) > 400_000_000 {
            return what + " It crashed. Settings › Games stored inside › How the last game started shows where."
        }
        guard let used, let left else { return what }
        let gigabytes = String(format: "%.1f GB", used / 1_073_741_824)
        return left < 400_000_000 ? what + " It had used \(gigabytes) and was almost out of memory. Try “Give it the whole app” on its page under Games stored inside."
                                  : what + " It had used \(gigabytes) and had more to spare, so memory wasn't the reason."
    }
}

/// Something to set up before games can run inside.
struct HostNeed: Identifiable, Equatable {
    var id: String
    var title: String
    var detail: String
}

@MainActor
protocol GameHost: AnyObject {
    /// Every game stored inside, by name.
    var stored: [HostedGame] { get }
    /// What has to be set up first.
    func needs() -> [HostNeed]
    /// Reads what's stored. Called once, when the launcher starts.
    func load() async
    /// Stores an IPA. A game that's already inside is updated and keeps its saves. With `key` the IPA takes that game's
    /// place, and `same` is asked first when it has another app ID. `before` hears which game is about to be replaced and
    /// by which version, and nothing changes if it throws.
    func add(_ ipa: URL, over key: String?, same: @escaping @MainActor (HostedGame) async -> Bool,
             before: @escaping @MainActor (HostedGame, String) async throws -> Void,
             progress: @escaping @MainActor (Double) -> Void) async throws -> HostedGame
    /// Opens a game.
    func open(_ key: String, progress: @escaping @MainActor (String) -> Void) async throws
    /// Closes a game that's open, whether it's in front or put away.
    func close(_ key: String) async throws
    /// Where recorded gameplay is kept.
    var recordings: URL? { get }
    /// Whether a game is in front of the launcher now.
    var showing: Bool { get }
    /// The folder a game keeps its data in. It's made if the game hasn't run yet.
    func saves(for key: String) throws -> URL
    /// Takes a game out, with or without its saves.
    func remove(_ key: String, saves: Bool) throws
    /// Whether a game takes over the whole app while it runs, instead of running beside the launcher.
    func wholeApp(_ key: String) -> Bool
    func setWholeApp(_ key: String, _ on: Bool)
    /// The engine's own pages: the certificate and memory.
    func setupPages() -> AnyView
}

extension AppStore {
    // MARK: Opening

    func openInside(_ game: Game, _ key: String) {
        guard let host else {
            show("\(game.title) is stored inside the one-app version of Launcher 2, so it can't open from here.", seconds: 8)
            return
        }
        guard launching == nil, shutting == nil else { return }
        let id = game.id
        let title = game.title
        // Its time comes from the engine, so nothing is noted as opened here
        settling?.cancel()
        settling = nil
        noteLaunch(game)
        Task { [weak self] in
            // Starting a game keeps the launcher busy for a moment, so its tile gets to the middle first
            try? await Task.sleep(nanoseconds: 430_000_000)
            do {
                try await host.open(key) { self?.busy = $0 }
                self?.busy = nil
                self?.lookWhatsOpen()
                if let self, let i = self.games.firstIndex(where: { $0.id == id }) {
                    self.games[i].played = Date().timeIntervalSince1970 * 1000
                }
                // Never leave the launch screen up if the game's window doesn't come
                try? await Task.sleep(nanoseconds: 12_000_000_000)
                guard let self, self.launching?.id == id, !host.showing, UIApplication.shared.applicationState == .active else { return }
                withAnimation(.easeOut(duration: 0.2)) { self.launching = nil }
                self.show("\(title) started but never showed anything. Try “Give it the whole app” on its page under Games stored inside.", seconds: 10)
            } catch {
                guard let self else { return }
                self.busy = nil
                withAnimation(.easeOut(duration: 0.2)) { self.launching = nil }
                self.show("\(title) didn't open. \(error.localizedDescription)", seconds: 10)
            }
        }
    }

    /// A game inside was closed or put away, and the launcher is showing again.
    func backFromInside() {
        awardWatch?.cancel()
        withAnimation(.easeOut(duration: 0.3)) { launching = nil }
        lookWhatsOpen()
        comeBack()   // adds the time up, then copies the saves
    }

    /// The game has the screen. The launcher goes back to its usual self behind it, ready for when it's back.
    func wentInside() {
        if let id = launching?.id { watchAwards(id) }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            if let self, self.host?.showing == true { self.launching = nil }
        }
    }

    /// Games put away behind the launcher get a Close button beside Play.
    func lookWhatsOpen() {
        let now = Set(host?.stored.filter(\.running).map(\.key) ?? [])
        if now != stillOpen { withAnimation(.easeOut(duration: 0.2)) { stillOpen = now } }
    }

    func isOpen(_ game: Game) -> Bool { game.hosted.map(stillOpen.contains) ?? false }

    /// Asks first, because a game that's closed loses what wasn't saved. Left alone, the question goes away.
    func askToClose(_ game: Game) {
        guard shutting == nil else { return }
        closing = game.id
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if self?.closing == game.id { self?.closing = nil }
        }
    }

    /// Shuts a game down for good. Playing it again starts it from the beginning.
    func closeInside(_ game: Game) {
        guard let host, let key = game.hosted, busy == nil, shutting == nil else { return }
        let title = game.title
        shutting = game.id
        closing = nil
        Task { [weak self] in
            var trouble: Error? = nil
            do { try await host.close(key) } catch { trouble = error }
            guard let self else { return }
            self.lookWhatsOpen()
            self.shutting = nil
            if let trouble { self.show("\(title) didn't close. \(trouble.localizedDescription)", seconds: 8) }
        }
    }

    /// A game inside ended by itself: the launch screen goes, and this says what's known about why.
    func stoppedInside(_ stopped: StoppedGame) {
        withAnimation(.easeOut(duration: 0.2)) { launching = nil }
        lookWhatsOpen()
        let title = games.first { $0.hosted == stopped.key }?.title ?? host?.stored.first { $0.key == stopped.key }?.title ?? "The game"
        show(stopped.words(title), seconds: 12)
    }

    // MARK: Adding

    /// Stores an IPA inside and gives it a card. An update keeps the card and the saves.
    func addInside(_ ipa: URL) async { await takeIn(ipa, over: nil) }

    /// Puts another version of a game in its place. Its saves, card and playtime stay.
    func updateInside(_ game: HostedGame, with ipa: URL) async { await takeIn(ipa, over: game) }

    private func takeIn(_ ipa: URL, over old: HostedGame?) async {
        guard let host else { return }
        busy = "Copying the game in…"
        await keepSaves()   // an update shouldn't be able to cost a save
        let scoped = ipa.startAccessingSecurityScopedResource()
        defer {
            if scoped { ipa.stopAccessingSecurityScopedResource() }
            // The picker's own copy would only take up space. Anything else is the player's file and stays.
            let spare = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
            if ipa.resolvingSymlinksInPath().path.hasPrefix(spare + "/") { try? FileManager.default.removeItem(at: ipa) }
        }
        do {
            var replaced: HostedGame? = nil
            let new = try await host.add(ipa, over: old?.key) { found in
                await Ask.yes("Is this the same game?", "The file is “\(found.title)” \(found.version), and it has a different app ID than \(old?.title ?? "this game"). If it's another game, add it from the Games stored inside page.", yes: "It's the same game")
            } before: { [weak self] game, version in
                if version.first?.isNumber == true, game.version.first?.isNumber == true,
                   version.compare(game.version, options: .numeric) == .orderedAscending {
                    guard await Ask.yes("That's an older version", "You have \(game.title) \(game.version), and the file is \(version). An older version may not open newer saves.", yes: "Use the older one")
                    else { throw CancellationError() }
                }
                try await self?.keepBeforeUpdate(game)
                replaced = game
            } progress: { [weak self] in
                self?.busy = "Copying the game in… \(Int($0 * 100))%"
            }
            busy = nil
            card(for: new)
            saveNow()
            let added = games.first { $0.hosted == new.key }?.id
            Task { if let added { await setUpAwards([added]) } }   // its achievements, without anyone having to look for them
            if let replaced {
                show(replaced.version == new.version ? "\(new.title) was put in again. Its saves are still there."
                                                     : "\(new.title) went from \(replaced.version) to \(new.version). Its saves are still there.", seconds: 8)
            } else {
                show("\(new.title) is stored inside Launcher 2. Keep the installed copy until you've played this one for a while.", seconds: 9)
            }
        } catch is CancellationError {
            busy = nil
        } catch {
            busy = nil
            show(old == nil ? "Couldn't add that game. \(error.localizedDescription)"
                            : "\(old?.title ?? "The game") wasn't updated. \(error.localizedDescription)", seconds: 10)
        }
    }

    /// The card for a game inside, made if there isn't one. A card with the same name that opens the installed copy stays
    /// as it is, so there's always a way back.
    func card(for new: HostedGame) {
        if let i = games.firstIndex(where: { $0.hosted == new.key }) {
            selection = games[i].id
        } else {
            var game = Game(title: new.title)
            game.hosted = new.key
            if let twin = games.first(where: { $0.hosted == nil && $0.title.lowercased() == new.title.lowercased() }) {
                game.title = twin.title + " (inside)"
                game.hue = twin.hue
            }
            games.append(game)
            selection = game.id
        }
        watchSaves(new.key)
    }

    /// Lets save-file achievements read the game's folder without picking it.
    private func watchSaves(_ key: String) {
        guard let i = games.firstIndex(where: { $0.hosted == key }), let folder = try? host?.saves(for: key) else { return }
        games[i].folder = GameFolder.remember(folder)
        games[i].folderName = "Stored inside"
    }

    // MARK: Saves

    /// Where the saves a game had before its last update, or before others were added, are kept.
    func beforeUpdate(_ key: String) -> URL { Paths.replaced.appendingPathComponent("before update " + key + ".zip") }

    private func keepBeforeUpdate(_ game: HostedGame) async throws {
        guard let host else { return }
        busy = "Backing up its saves…"
        let source = SaveSource(bundle: game.bundle, title: game.title, root: try host.saves(for: game.key))
        let target = beforeUpdate(game.key)
        try FileManager.default.createDirectory(at: Paths.replaced, withIntermediateDirectories: true)
        do {
            _ = try await Task.detached(priority: .userInitiated) { try SaveArchive.write([source], to: target) }.value
        } catch {
            throw SaveTrouble("Its saves couldn't be backed up first, so nothing was changed. \(error.localizedDescription)")
        }
    }

    /// Puts back the saves a game had before its last update, or before others were added.
    func undoSaves(_ game: HostedGame) async {
        let url = beforeUpdate(game.key)
        guard let item = await Task.detached(operation: { try? SaveArchive.check(url).games.first }).value else {
            show("The earlier saves can't be read.", seconds: 8)
            return
        }
        await restoreSaves(item, from: url, into: game.key)
    }

    /// Brings in saves from somewhere else: a zip of the save folder of a copy that's installed or on a computer, a single
    /// save, or one of Launcher 2's own backups. The saves the game has now are kept first.
    func addSaves(_ url: URL, to game: HostedGame) async {
        defer { try? FileManager.default.removeItem(at: url) }   // the picker's own copy
        guard let host else { return }
        guard !game.running else {
            show("Close \(game.title) first, so it doesn't write over the saves.", seconds: 7)
            return
        }
        busy = "Reading the saves…"
        let source: SaveSource
        do { source = SaveSource(bundle: game.bundle, title: game.title, root: try host.saves(for: game.key)) }
        catch { busy = nil; show(error.localizedDescription, seconds: 8); return }
        let before = beforeUpdate(game.key)
        // One of our own backups knows by itself what goes where
        if let backup = await Task.detached(priority: .userInitiated, operation: { try? SaveArchive.check(url) }).value {
            busy = nil
            guard let item = backup.games.first(where: { $0.bundle == game.bundle && $0.files > 0 }) else {
                show("That backup has no saves of \(game.title).", seconds: 7)
                return
            }
            guard await Ask.yes("Replace \(game.title)'s saves?", "They become the ones from this backup. The saves it has now are kept, so you can put them back.", yes: "Replace") else { return }
            await restoreSaves(item, from: url, into: game.key, before: before)
            return
        }
        let looked = await Task.detached(priority: .userInitiated) { Result { try SaveImport.look(url, into: source.root) } }.value
        busy = nil
        switch looked {
        case .failure(let error): show(error.localizedDescription, seconds: 11)
        case .success(let plan):
            let what = SaveImport.words(plan)
            guard await Ask.yes("Add \(what) to \(game.title)?", plan.replaced.isEmpty ? "Nothing it has now is replaced." : "This takes the place of the save it has now, which is kept so you can put it back.", yes: "Add") else { return }
            busy = "Adding the saves…"
            let done = await Task.detached(priority: .userInitiated) { Result { try SaveImport.add(url, plan, into: source.root, game: source, before: before) } }.value
            busy = nil
            switch done {
            case .failure(let error): show(error.localizedDescription, seconds: 11)
            case .success:
                show("\(game.title) has \(what) now. Open it to carry on from there.", seconds: 8)
                if let id = games.first(where: { $0.hosted == game.key })?.id {
                    await checkSaves([id], played: true)
                    await celebrate()
                }
            }
        }
    }

    private var saveSources: [SaveSource] {
        guard let host else { return [] }
        return host.stored.compactMap { game in
            (try? host.saves(for: game.key)).map { SaveSource(bundle: game.bundle, title: game.title, root: $0) }
        }
    }

    /// Makes a backup of every save inside, together with the launcher's own backup. nil when it couldn't.
    func exportSaves() async -> URL? {
        let sources = saveSources
        let launcher = await exportBackup()
        busy = "Copying your saves…"
        defer { busy = nil }
        let target = FileManager.default.temporaryDirectory.appendingPathComponent(SaveArchive.fileName())
        let result = await Task.detached(priority: .userInitiated) { () -> Result<SaveManifest, Error> in
            Result { try SaveArchive.write(sources, launcher: launcher.flatMap { try? Data(contentsOf: $0) }, to: target) }
        }.value
        switch result {
        case .success: return target
        case .failure(let error):
            show("Couldn't back up your saves. \(error.localizedDescription)", seconds: 10)
            return nil
        }
    }

    /// Asks for a folder. Without the right signature iPhone's picker would only sit there, so this says so instead.
    func pickFolder(done: @escaping (URL) -> Void) {
        guard FilePicker.inPlace else {
            show("iPhone doesn't let this copy of Launcher 2 open folders, because of how it was signed.", seconds: 8)
            return
        }
        FilePicker.shared.pickFolder(done: done)
    }

    /// A backup of every save, straight to the share sheet, where Save to Files keeps it outside the app.
    func shareSaves() async {
        guard let made = await exportSaves() else { return }
        FilePicker.shared.share(made) { [weak self] kept in
            try? FileManager.default.removeItem(at: made)
            guard kept, let self else { return }
            self.savesDue = false
            self.settings.savesKept = Date().timeIntervalSince1970
            self.saveNow()
        }
    }

    /// Remembers the folder save copies go to. One inside Launcher 2 would be deleted with the app, so that's refused.
    func setSaveFolder(_ url: URL) {
        let mine = URL(fileURLWithPath: NSHomeDirectory()).standardizedFileURL.resolvingSymlinksInPath().path
        guard !url.standardizedFileURL.resolvingSymlinksInPath().path.hasPrefix(mine) else {
            show("That folder is inside Launcher 2, so it would go if the app did. Pick one in iCloud Drive or somewhere else.", seconds: 9)
            return
        }
        guard let bookmark = GameFolder.remember(url) else {
            show("Couldn't open that folder. Try picking it again.")
            return
        }
        settings.saveFolder = bookmark
        settings.saveFolderName = url.lastPathComponent
        saveNow()
        Task { await keepSaves(tell: true) }
    }

    /// Puts a fresh copy of every save in the chosen folder: one file a day, and the newest seven stay.
    func keepSaves(tell: Bool = false) async {
        guard host != nil else { return }
        guard let bookmark = settings.saveFolder else {
            // Nowhere to put them, so a word after playing, at most once a day
            let last = max(settings.savesKept ?? 0, UserDefaults.standard.double(forKey: "SavesReminded"))
            guard savesDue, Date().timeIntervalSince1970 - last > 86_400 else { return }
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "SavesReminded")
            show("Your saves are only inside Launcher 2. Back them up under Settings › Games stored inside.", seconds: 8)
            return
        }
        let sources = saveSources
        let launcher = BackupIO.write(games: games, settings: settings, accent: accent.hexString,
                                      current: games.firstIndex { $0.id == selection } ?? 0, play: play)
        let done = await Task.detached(priority: .utility) { () -> Bool in
            let made = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".zip")
            defer { try? FileManager.default.removeItem(at: made) }
            guard (try? SaveArchive.write(sources, launcher: launcher.flatMap { try? Data(contentsOf: $0) }, to: made)) != nil else { return false }
            return GameFolder.open(bookmark) { SaveKeeper.keep(made, in: $0) } ?? false
        }.value
        if done {
            savesDue = false
            settings.savesKept = Date().timeIntervalSince1970
            if tell { show("Copies of your saves go to “\(settings.saveFolderName ?? "that folder")” after every game.", seconds: 6) }
        } else {
            show("The copy of your saves couldn't be written to “\(settings.saveFolderName ?? "the folder")”. Check it under Settings › Games stored inside.", seconds: 9)
        }
    }

    /// Puts one game's saves back from a backup. The ones it replaces are kept first.
    func restoreSaves(_ item: SaveManifest.Item, from url: URL, into key: String? = nil, before place: URL? = nil) async {
        guard let host, let game = host.stored.first(where: { key == nil ? $0.bundle == item.bundle : $0.key == key }) else {
            show("Add \(item.title) first, then put its saves back.", seconds: 7)
            return
        }
        guard !game.running else {
            show("Close \(game.title) first, so it doesn't write over the saves.", seconds: 7)
            return
        }
        busy = "Putting the saves back…"
        let key = game.key
        do {
            let root = try host.saves(for: key)
            try FileManager.default.createDirectory(at: Paths.replaced, withIntermediateDirectories: true)
            let before = place ?? Paths.replaced.appendingPathComponent(item.bundle + ".zip")
            try await Task.detached(priority: .userInitiated) { try SaveArchive.restore(item, from: url, into: root, before: before) }.value
            busy = nil
            show("\(game.title) has its saves from the backup. The ones from before are kept too.", seconds: 7)
        } catch {
            busy = nil
            show(error.localizedDescription, seconds: 10)
        }
    }
}

extension SaveKeeper {
    /// Files a finished backup in the folder and checks it there.
    static func keep(_ made: URL, in folder: URL, now: Date = Date()) -> Bool {
        let target = folder.appendingPathComponent(name(now))
        var trouble: NSError? = nil
        var done = false
        NSFileCoordinator().coordinate(writingItemAt: target, options: .forReplacing, error: &trouble) { place in
            let draft = place.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString + ".part")
            do {
                try FileManager.default.copyItem(at: made, to: draft)
                if FileManager.default.fileExists(atPath: place.path) { _ = try FileManager.default.replaceItemAt(place, withItemAt: draft) }
                else { try FileManager.default.moveItem(at: draft, to: place) }
                done = (try? SaveArchive.check(place)) != nil
            } catch { try? FileManager.default.removeItem(at: draft) }
        }
        guard done, trouble == nil else { return false }
        for name in old((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(name))
        }
        return true
    }
}
