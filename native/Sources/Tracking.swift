import SwiftUI
import UIKit
import UserNotifications

// MARK: - Keeping time
// When a game opens and closes, adding up the time, and unlocking achievements. The sums are in PlayLog.

extension AppStore {
    /// Every achievement: the ones games have of their own, the built-in ones for this library, then yours.
    var achievements: [Achievement] {
        let own = games.flatMap { game in awards[game.id].map { Awards.achievements($0, game: game.id, has: { play.unlocked[$0] != nil }) } ?? [] }
        return own + Achievement.builtIn(games.map { (id: $0.id, title: $0.title) }) + play.custom
    }

    func title(of id: String?) -> String? {
        guard let id, !id.isEmpty else { return nil }
        return games.first { $0.id == id }?.title ?? play.names[id]
    }

    func progress(_ a: Achievement) -> AchievementProgress {
        play.progress(a, library: games.map(\.id), saves: saveChecks)
    }

    /// The time under a game's name, like "12 h 40 min played · 45 min last time". nil before there is any.
    func timeLine(_ id: String) -> String? {
        let total = play.total(id)
        guard total >= 60 else { return nil }
        var text = PlayText.length(total) + " played"
        if let last = play.sittings(id).last, last.length >= 60, last.length < total - 1 {
            text += " · " + PlayText.length(last.length) + " last time"
        }
        return text
    }

    // MARK: Opening and coming back

    /// Called once when the app starts.
    func startTracking() {
        guard !tracking else { return }
        tracking = true
        FocusMailbox.sayHello()
        FocusMailbox.isFront = { UIApplication.shared.applicationState == .active }
        FocusMailbox.handler = { [weak self] in await self?.heard() }
        if UIApplication.shared.applicationState != .background { comeBack() }
    }

    /// The launcher went out of sight, usually because a game opened.
    func goAway() {
        awayAt = Date().timeIntervalSince1970
        saveNow()
        savePlayNow()
    }

    /// The launcher is in front again: add up what was played while it wasn't.
    func comeBack() {
        guard tracking else { return }
        backAt = Date().timeIntervalSince1970
        backAwake = ProcessInfo.processInfo.systemUptime
        settling?.cancel()
        settling = Task { [weak self] in
            await self?.addUp()
            if !Task.isCancelled { self?.settling = nil }
        }
    }

    /// A game is about to open from here.
    func noteOpened(_ game: Game) {
        settling?.cancel()
        settling = nil
        // Straight into another game: add up the last one first
        if let last = play.opened, last.at <= awayAt, !last.counted || play.running != nil || !play.signals.isEmpty {
            play.settle(PlayLog.Moment(now: backAt, awake: backAwake, back: true))
        }
        beforeOpening = play.opened
        play.opened = OpenedGame(game: game.id, at: Date().timeIntervalSince1970, awake: ProcessInfo.processInfo.systemUptime)
        play.names[game.id] = game.title
        savePlayNow()
    }

    func openingFailed() {
        play.opened = beforeOpening
        savePlayNow()
    }

    private func hearNew() async {
        let new = await FocusMailbox.collect()
        if !new.isEmpty { play.hear(new) }
    }

    private func addUp() async {
        await hearNew()
        // Word that the game closed can land a moment after the launcher is back
        var tries = 0
        while tries < 8, play.expectsSignal, !Task.isCancelled {
            tries += 1
            try? await Task.sleep(nanoseconds: 350_000_000)
            await hearNew()
        }
        guard !Task.isCancelled else { return }
        let hosted = addHosted()
        await settle(now: backAt, awake: backAwake, back: true)
        if !hosted.isEmpty {
            savesDue = true
            await finishPlay(hosted)
            await keepSaves()   // does nothing until the engine is there, which then does it
        }
    }

    /// Adds what the engine timed for games stored inside, and says which games it was.
    private func addHosted() -> Set<String> {
        let found = HostedInbox.read(Paths.hosted, now: Date().timeIntervalSince1970)
        let inside = Dictionary(games.compactMap { g in g.hosted.map { (g.id, $0) } }, uniquingKeysWith: { a, _ in a })
        let made = play.addHosted(found.map(\.stretch), inside: inside)
        if !found.isEmpty {
            savePlayNow()
            HostedInbox.clear(found.map(\.file))
        }
        return Set(made.map(\.game))
    }

    /// A signal came while the app is around, usually with a game in front.
    private func heard() async {
        await hearNew()
        let now = Date().timeIntervalSince1970
        let awake = ProcessInfo.processInfo.systemUptime
        if UIApplication.shared.applicationState == .active {
            // Late word about the game you just left. One about a game that's opening waits until you're back.
            if settling == nil, play.lastSignal?.on == false { await settle(now: now, awake: awake, back: true) }
            return
        }
        await settle(now: now, awake: awake, back: false)
        // Only when it's clear which game it is: the one just opened from here, or the one you were just in
        if let on = play.running, let o = play.opened {
            let last = play.sessions.last
            if on.at - o.at < 20 || (last?.game == o.game && on.at - (last?.end ?? 0) < 600) { await schedulePops(for: o.game) }
        }
    }

    private func settle(now: Double, awake: Double, back: Bool) async {
        // Files are only looked at when the signals don't settle which game it was, or for how long
        let linked = games.filter { $0.folder != nil }
        let need = play.filesNeeded(linked.map(\.id))
        var newest: [String: Double] = [:]
        if !need.isEmpty {
            newest = await GameFolder.newest(linked.filter { need.contains($0.id) }.map { ($0.id, $0.folder ?? Data()) })
            if Task.isCancelled { return }
        }
        // Not really back from a game that has only just been tapped
        let returned = back && (play.opened.map { $0.at <= awayAt } ?? true)
        let made = play.settle(PlayLog.Moment(
            now: now, awake: awake, back: returned,
            changed: { from, to in
                let hits = newest.filter { $0.value >= from - 5 && $0.value <= to + 90 }
                return hits.count == 1 ? hits.first?.key : nil
            },
            newest: { newest[$0] }))
        for s in made {
            if let title = games.first(where: { $0.id == s.game })?.title { play.names[s.game] = title }
        }
        savePlayNow()
        if returned, let last = made.last, !last.exact, last.length > 5400, newest[last.game] == nil {
            askAbout = last   // a long guess, so check before anything unlocks
            return
        }
        if returned || !made.isEmpty { await finishPlay(Set(made.map(\.game))) }
    }

    /// After playing: look at the saves, unlock what was reached and clear any pop-ups still waiting.
    func finishPlay(_ ids: Set<String>) async {
        if !ids.isEmpty { await checkSaves(ids, played: true) }
        await celebrate()
        await FocusMailbox.cancelPops()
        if !ids.isEmpty { await setUpAwards(ids) }   // in case there was no internet when it was added
    }

    /// How long the game in askAbout was really played, in minutes. nil when it wasn't.
    func answer(_ minutes: Double?) {
        guard let asked = askAbout else { return }
        askAbout = nil
        play.setLength(asked.id, minutes: minutes)
        savePlayNow()
        Task { await finishPlay([asked.game]) }
    }

    // MARK: Changes by hand

    /// Says which game a stretch of time was, or removes it.
    func assign(_ session: String, to game: String?) {
        play.assign(session, to: game)
        guard let game else { return }
        if let title = title(of: game) { play.names[game] = title }
        Task { await celebrate() }
    }

    func setEarlier(_ id: String, hours: Double?) {
        let seconds = max(0, min(hours ?? 0, 100_000)) * 3600
        guard (play.earlier[id] ?? 0) != seconds else { return }
        play.earlier[id] = seconds > 0 ? seconds : nil
        if let title = title(of: id) { play.names[id] = title }
        Task { await celebrate() }
    }

    func tick(_ a: Achievement, _ on: Bool) {
        if on {
            if !play.ticked.contains(a.id) { play.ticked.append(a.id) }
            play.unlocked[a.id] = Unlock(at: Date().timeIntervalSince1970)
            if settings.haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        } else {
            play.ticked.removeAll { $0 == a.id }
            play.unlocked[a.id] = nil
        }
    }

    /// Adds or changes one of your own achievements.
    func keep(_ a: Achievement) {
        var a = a
        a.custom = true
        a.title = a.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = play.custom.firstIndex(where: { $0.id == a.id }) {
            if play.custom[i].rule != a.rule || play.custom[i].game != a.game {
                play.unlocked[a.id] = nil   // a different goal has to be reached again
                saveChecks[a.id] = nil
            }
            play.custom[i] = a
        } else {
            play.custom.append(a)
        }
        Task {
            if a.rule.kind == .save, let game = a.game { await checkSaves([game], played: false) }
            await celebrate()
        }
    }

    func remove(_ a: Achievement) {
        play.custom.removeAll { $0.id == a.id }
        play.unlocked[a.id] = nil
        play.ticked.removeAll { $0 == a.id }
        saveChecks[a.id] = nil
    }

    // MARK: Unlocking

    func celebrate() async {
        let new = play.unlockNew(achievements, library: games.map(\.id), saves: saveChecks)
        guard !new.isEmpty else { return }
        savePlayNow()
        if UIApplication.shared.applicationState == .active {
            showUnlocked(new)
        } else if settings.pops == true {
            let center = UNUserNotificationCenter.current()
            let shown = Set(await center.deliveredNotifications().map(\.request.identifier))
            let fresh = new.filter { !shown.contains(FocusMailbox.popPrefix + $0.id) }
            guard let first = fresh.first else { return }
            let content = pop(for: first)
            if fresh.count > 1 {
                content.title = "\(fresh.count) achievements unlocked"
                content.body = fresh.map(\.title).joined(separator: ", ")
            }
            try? await center.add(UNNotificationRequest(identifier: "unlocked-" + first.id, content: content, trigger: nil))
        }
    }

    private func pop(for a: Achievement) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = "Achievement unlocked"
        content.body = a.title + "\n" + a.detail(title(of: a.game))
        content.sound = .default
        return content
    }

    /// Sets the hour milestones to pop up at the right moment while you play. Only once Focus is known to work,
    /// since that's what takes them back when you stop early.
    func schedulePops(for game: String) async {
        guard settings.pops == true else { return }
        let center = UNUserNotificationCenter.current()
        guard await center.notificationSettings().authorizationStatus == .authorized else { return }
        // Lets the extension find out whether it can see the app's notifications. It never appears.
        let mark = UNMutableNotificationContent()
        mark.title = "Launcher 2"
        try? await center.add(UNNotificationRequest(identifier: FocusMailbox.marker, content: mark,
                                                    trigger: UNTimeIntervalNotificationTrigger(timeInterval: 315_360_000, repeats: false)))
        guard play.canCancelPops else { return }
        for (a, seconds) in play.upcoming(achievements, game: game, now: Date().timeIntervalSince1970).prefix(6) {
            try? await center.add(UNNotificationRequest(identifier: FocusMailbox.popPrefix + a.id, content: pop(for: a),
                                                        trigger: UNTimeIntervalNotificationTrigger(timeInterval: max(1, seconds), repeats: false)))
        }
    }

    /// Turns achievement pop-ups on or off, asking iPhone for permission the first time.
    func setPops(_ on: Bool) async {
        guard on else {
            settings.pops = false
            await FocusMailbox.cancelPops()
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [FocusMailbox.marker])
            return
        }
        let allowed = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        settings.pops = allowed
        if !allowed { show("Turn on notifications for Launcher 2 in the Settings app first.", seconds: 7) }
    }

    // MARK: Game folders

    /// Lets the launcher read a game's folder from now on.
    func linkFolder(_ url: URL, to id: String) {
        guard let i = games.firstIndex(where: { $0.id == id }) else { return }
        guard let bookmark = GameFolder.remember(url) else {
            show("Couldn't open that folder. Try picking it again.")
            return
        }
        games[i].folder = bookmark
        games[i].folderName = url.lastPathComponent
        saveNow()
        Task {
            await checkSaves([id], played: true)
            await setUpAwards([id])
        }
    }

    func unlinkFolder(_ id: String) {
        guard let i = games.firstIndex(where: { $0.id == id }) else { return }
        games[i].folder = nil
        games[i].folderName = nil
        GameFolder.forget(id)
    }

    /// Looks at the values your achievements watch. After playing it also notes what changed, for making new ones.
    func checkSaves(_ ids: Set<String>? = nil, played: Bool) async {
        await checkAwards(ids, learn: played)
        let watched = play.custom.filter { $0.rule.kind == .save }
        var jobs: [GameFolder.Job] = []
        for game in games {
            guard let folder = game.folder, ids?.contains(game.id) ?? true else { continue }
            let targets = watched.filter { $0.game == game.id }.compactMap { a in a.rule.save.map { (id: a.id, target: $0) } }
            if targets.isEmpty && !played { continue }
            jobs.append(GameFolder.Job(game: game.id, folder: folder, targets: targets, record: played))
        }
        guard !jobs.isEmpty else { return }
        let list = jobs
        let found = await Task.detached(priority: .userInitiated) { GameFolder.run(list) }.value
        for (id, check) in found { saveChecks[id] = check }
    }
}

// MARK: - Game folders in Files

/// Reads the folders your games show in Files, after you've picked them once.
enum GameFolder {
    struct Job {
        var game: String
        var folder: Data
        var targets: [(id: String, target: SaveTarget)]
        var record: Bool
    }

    /// Keeps access to a folder that was just picked.
    static func remember(_ url: URL) -> Data? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        return try? url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// Opens a folder picked earlier, for as long as the work takes. nil when it's gone, for example after reinstalling the game.
    static func open<T>(_ bookmark: Data, _ work: (URL) -> T) -> T? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: bookmark, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else { return nil }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard (try? FileManager.default.contentsOfDirectory(atPath: url.path)) != nil else { return nil }
        return work(url)
    }

    static func newest(_ folders: [(String, Data)]) async -> [String: Double] {
        await Task.detached(priority: .userInitiated) {
            var out: [String: Double] = [:]
            for (id, bookmark) in folders {
                if let at = open(bookmark, { SaveReader.newest(in: $0) }) ?? nil { out[id] = at }
            }
            return out
        }.value
    }

    static func run(_ jobs: [Job]) -> [String: SaveCheck] {
        var out: [String: SaveCheck] = [:]
        for job in jobs {
            _ = open(job.folder) { url in
                for t in job.targets {
                    if let check = SaveReader.check(t.target, in: url) { out[t.id] = check }
                }
                if job.record { record(job.game, SaveReader.scan(url)) }
            }
        }
        return out
    }

    // MARK: What changed last time

    private static func file(_ game: String, _ kind: String) -> URL {
        try? FileManager.default.createDirectory(at: Paths.saves, withIntermediateDirectories: true)
        let name = String(game.filter { $0.isLetter || $0.isNumber || $0 == "-" }.prefix(80))
        return Paths.saves.appendingPathComponent("\(name)-\(kind).json")
    }

    private static func record(_ game: String, _ scan: SaveScan) {
        let old = (try? Data(contentsOf: file(game, "values"))).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        let changed = SaveReader.changes(from: old, to: scan)
        if !changed.isEmpty, let data = try? JSONEncoder().encode(changed) { try? data.write(to: file(game, "changes"), options: .atomic) }
        if let data = try? JSONEncoder().encode(SaveReader.snapshot(scan)) { try? data.write(to: file(game, "values"), options: .atomic) }
    }

    /// The values that changed the last time a game was played.
    static func changes(_ game: String) -> [SaveChange] {
        (try? Data(contentsOf: file(game, "changes"))).flatMap { try? JSONDecoder().decode([SaveChange].self, from: $0) } ?? []
    }

    static func forget(_ game: String) {
        for kind in ["values", "changes"] { try? FileManager.default.removeItem(at: file(game, kind)) }
    }
}
