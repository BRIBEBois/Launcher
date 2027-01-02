import SwiftUI
import UIKit

@MainActor
final class AppStore: ObservableObject {
    @Published var games: [Game] = [] { didSet { scheduleSave() } }
    @Published var settings = Prefs() { didSet { scheduleSave() } }
    @Published var selection: String? = nil {
        didSet {
            guard oldValue != selection, !loading else { return }
            closing = nil
            if settings.haptics { tick.selectionChanged() }
            scheduleSave()
        }
    }
    @Published var editing: Game? = nil
    @Published var launching: Game? = nil
    @Published var closing: String? = nil    // the game it's asking about, in place of Play and Close
    @Published var shutting: String? = nil   // the game that's closing right now
    @Published var toast: String? = nil
    @Published var busy: String? = nil
    @Published var artWorking: Set<String> = []      // games whose art is being looked for
    @Published var artNotes: [String: String] = [:]  // the latest art message for each game
    @Published var artProgress: String? = nil       // finding art for every game
    @Published var artMatches: [String: [ArtFinder.Match]] = [:]   // games that share a name, to pick from

    // Playtime and achievements (see Tracking.swift)
    @Published var play = PlayLog() { didSet { schedulePlaySave() } }
    @Published var page: PlayPage? = nil                 // the playtime page, when it's open
    @Published var unlockedNow: [Achievement] = []       // just unlocked, showing at the top
    @Published var askAbout: PlaySession? = nil          // a long estimate to check with you
    @Published var awards: [String: AwardSet] = [:] { didSet { if awards != oldValue { saveAwards() } } }   // each game's own achievements, by game
    var awardsBusy: Set<String> = []       // games whose achievements are being looked up
    var awardsRead: [String: Double] = [:] // when each game's folder was last gone through for them
    var awardWatch: Task<Void, Never>?     // looks for new ones while a game is in front
    @Published var saveChecks: [String: SaveCheck] = [:]  // what watched save values say, by achievement
    var host: GameHost? = nil                            // keeps and runs games inside; none in the installed-games version
    @Published var stillOpen: Set<String> = []           // games inside that are open now, by their folder's name
    var savesDue = false                                 // a game inside was played, and its saves aren't copied yet
    var tracking = false
    var settling: Task<Void, Never>? = nil
    var awayAt = Date().timeIntervalSince1970            // when the launcher last wasn't in front
    var backAt = Date().timeIntervalSince1970            // when it last came back
    var backAwake = ProcessInfo.processInfo.systemUptime
    var beforeOpening: OpenedGame? = nil
    private var playSaveTask: Task<Void, Never>?
    private var unlockTask: Task<Void, Never>?

    var artChoices: [String: [CardShape: [URL]]] = [:]   // pictures found online, for "Try another"
    var artIndex: [String: Int] = [:]

    private let tick = UISelectionFeedbackGenerator()
    private var loading = false
    private var saveTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var launchedAt = Date.distantPast

    init() {
        load()
        wearNewLook()
    }

    /// The PS5 style goes on by itself once, the first time a build that has it opens: the look, and the row of tiles.
    /// After that, whatever is picked stays.
    private func wearNewLook() {
        func once(_ key: String, _ work: () -> Void) {
            guard !UserDefaults.standard.bool(forKey: key) else { return }
            UserDefaults.standard.set(true, forKey: key)
            work()
        }
        once("Launcher2WorePS5Style") { apply(Look.named("ps5")) }
        once("Launcher2WorePS5Home") {
            apply(Look.named("ps5"))
            settings.carousel = CarouselStyle.tiles.rawValue
        }
    }

    var look: Look { Look.named(settings.look) }
    var carousel: CarouselStyle { settings.carousel.flatMap { CarouselStyle(rawValue: $0) } ?? .flat }
    var outline: CardOutline { settings.outline.flatMap { CardOutline(rawValue: $0) } ?? .rounded }
    var loopFan: Bool { settings.loop ?? true }
    @Published var screen: CGSize = .zero   // the home screen's size
    var lastScreen: [Bool: CGSize] = [:]    // the home screen's size upright (false) and sideways (true)
    var carouselPosition: CGFloat = 0   // where the carousel is (which game is in the middle), for the tests

    // Upright and sideways each have their own card shape, size and spacing. Sideways goes by the upright
    // one until it's picked.

    /// Whether the phone is sideways now.
    var wide: Bool { screen.width > screen.height }

    func shape(wide: Bool) -> CardShape {
        wide ? (settings.shapeSideways ?? settings.shape) : settings.shape
    }

    func sizeName(wide: Bool) -> String {
        (wide ? settings.cardSizeSideways : nil) ?? settings.cardSize ?? "standard"
    }

    func cardScale(wide: Bool) -> CGFloat {
        switch sizeName(wide: wide) {
        case "compact": return 0.84
        case "large": return 1.14
        default: return 1
        }
    }

    func spread(wide: Bool) -> CGFloat {
        CGFloat(min(max((wide ? settings.spreadSideways : nil) ?? settings.spread ?? 0.5, 0), 1))
    }

    /// The shape the cards have: the picked one, or square for the row of tiles.
    func cardShape(wide: Bool) -> CardShape { carousel == .tiles ? .square : shape(wide: wide) }

    /// The card shape, size and spacing for the way the phone is held now.
    var shownShape: CardShape { cardShape(wide: wide) }
    var cardScale: CGFloat { cardScale(wide: wide) }
    var spread: CGFloat { spread(wide: wide) }

    func setShape(_ shape: CardShape, wide: Bool) {
        if wide { settings.shapeSideways = shape } else { settings.shape = shape }
    }

    func setSize(_ size: String, wide: Bool) {
        if wide { settings.cardSizeSideways = size } else { settings.cardSize = size }
    }

    func setSpread(_ spread: Double?, wide: Bool) {
        if wide { settings.spreadSideways = spread } else { settings.spread = spread }
    }

    /// Whether sideways has any card settings of its own.
    var sidewaysOwnCards: Bool {
        settings.shapeSideways != nil || settings.cardSizeSideways != nil || settings.spreadSideways != nil
    }

    /// Sideways goes back to using the upright card shape, size and spacing.
    func matchUpright() {
        settings.shapeSideways = nil
        settings.cardSizeSideways = nil
        settings.spreadSideways = nil
    }

    /// Remembers the home screen's size, upright and sideways.
    func noteScreen(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        lastScreen[size.width > size.height] = size
        if screen != size { screen = size }
    }

    /// Everything the carousel needs to place the cards.
    func tuning(layout: HomeLayout, width: CGFloat) -> CarouselTuning {
        CarouselTuning(style: carousel, card: layout.card, width: width, wide: layout.wide,
                       spread: spread(wide: layout.wide), loop: loopFan, round: layout.shape == .bubble,
                       shape: layout.shape, solid: look.backdrop == .scene)
    }

    var accent: Color { settings.accent.map { Color(hex: $0) } ?? look.accent }
    var selectedGame: Game? { games.first { $0.id == selection } ?? games.first }

    // MARK: Saving

    private func load() {
        loading = true
        defer { loading = false }
        if let data = try? Data(contentsOf: Paths.play), let saved = try? JSONDecoder().decode(PlayLog.self, from: data) {
            play = saved
        }
        if let data = try? Data(contentsOf: Paths.awards), let saved = try? JSONDecoder().decode([String: AwardSet].self, from: data) { awards = saved }
        guard let data = try? Data(contentsOf: Paths.state),
              let saved = try? JSONDecoder().decode(SavedState.self, from: data) else { return }
        games = saved.games
        settings = saved.settings
        selection = saved.selection ?? saved.games.first?.id
        cleanUpFiles()
    }

    private func scheduleSave() {
        guard !loading else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        let state = SavedState(games: games, settings: settings, selection: selection)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: Paths.state, options: .atomic)
        }
    }

    private func schedulePlaySave() {
        guard !loading else { return }
        playSaveTask?.cancel()
        playSaveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            self?.savePlayNow()
        }
    }

    func savePlayNow() {
        playSaveTask?.cancel()
        if let data = try? JSONEncoder().encode(play) { try? data.write(to: Paths.play, options: .atomic) }
    }

    private func saveAwards() {
        guard !loading, let data = try? JSONEncoder().encode(awards) else { return }
        try? data.write(to: Paths.awards, options: .atomic)
    }

    /// Shows achievements at the top of the screen for a few seconds, over the game when one is in front.
    func showUnlocked(_ list: [Achievement]) {
        guard !list.isEmpty else { return }
        if host?.showing == true { OverGame.show(list, self) }
        if settings.haptics { UINotificationFeedbackGenerator().notificationOccurred(.success) }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { unlockedNow = list }
        unlockTask?.cancel()
        unlockTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.25)) { self?.unlockedNow = [] }
        }
    }

    // MARK: Messages

    func show(_ text: String, seconds: Double = 5) {
        withAnimation(.easeOut(duration: 0.2)) { toast = text }
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.2)) { self?.toast = nil }
        }
    }

    // MARK: Moving around

    func move(_ step: Int) {
        guard !games.isEmpty else { return }
        let n = games.count
        let i = games.firstIndex { $0.id == selection } ?? 0
        let j = Carousel3D.loops(carousel, count: n, loop: loopFan) ? ((i + step) % n + n) % n : max(0, min(n - 1, i + step))
        withAnimation(.snappy) { selection = games[j].id }
    }

    func jump(toFirst: Bool) {
        guard let g = toFirst ? games.first : games.last else { return }
        withAnimation(.snappy) { selection = g.id }
    }

    // MARK: Playing

    func playSelected() {
        if let g = selectedGame { launch(g) }
    }

    /// Shows the launch screen.
    func noteLaunch(_ game: Game) {
        launchedAt = Date()
        toastTask?.cancel()
        withAnimation(.spring(duration: 0.38, bounce: 0.1)) {
            launching = game
            closing = nil
            toast = nil   // whatever was said about the last game
        }
    }

    func launch(_ game: Game) {
        if let key = game.hosted { return openInside(game, key) }
        guard let url = game.url else {
            editing = game
            show("Add \(game.title)'s URL scheme first, like hades2://")
            return
        }
        let id = game.id
        let title = game.title
        launchedAt = Date()
        noteOpened(game)
        withAnimation(.spring(duration: 0.38, bounce: 0.1)) { launching = game }
        Task { [weak self] in
            let opened = await UIApplication.shared.open(url, options: [:])
            guard let self else { return }
            if opened {
                if let i = self.games.firstIndex(where: { $0.id == id }) {
                    self.games[i].played = Date().timeIntervalSince1970 * 1000
                }
                await self.schedulePops(for: id)
            } else {
                self.openingFailed()
                withAnimation(.easeOut(duration: 0.2)) { self.launching = nil }
                self.show("\(title) didn't open. If iPhone asked “Open in \(title)?”, tap Open. It only asks once per game.", seconds: 8)
            }
        }
        // Never leave the launch screen up if nothing happened
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            guard let self, self.launching?.id == id, UIApplication.shared.applicationState == .active else { return }
            withAnimation(.easeOut(duration: 0.2)) { self.launching = nil }
        }
    }

    /// Called when you come back to the launcher, for example from a game.
    func cameBack() {
        if launching != nil && Date().timeIntervalSince(launchedAt) > 0.8 {
            withAnimation(.easeOut(duration: 0.3)) { launching = nil }
        }
    }

    func test(_ link: String) {
        guard let url = URL(string: normalized(link)) else { return }
        Task { [weak self] in
            let opened = await UIApplication.shared.open(url, options: [:])
            if !opened { self?.show("Nothing opened. Check the URL scheme, or tap Open if iPhone asked.") }
        }
    }

    // MARK: Editing games

    func normalized(_ link: String) -> String {
        let t = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t.contains(":") { return t }
        return t + "://"
    }

    func commit(_ game: Game, coverData: Data?, removeCover: Bool) {
        var g = game
        g.title = g.title.trimmingCharacters(in: .whitespacesAndNewlines)
        g.link = normalized(g.link)
        if removeCover {
            deleteCoverFile(g.cover)
            g.cover = nil
            g.crop = nil
            let art = g.art
            g.framing = g.framing?.filter { art?[$0.key] != nil }   // framing made for the photo no longer fits
        }
        if let i = games.firstIndex(where: { $0.id == g.id }) {
            g.art = games[i].art   // art found online is managed separately, so keep the newest
            g.folder = games[i].folder   // and so is the game's folder
            g.folderName = games[i].folderName
            g.hosted = games[i].hosted
            games[i] = g
        } else {
            games.append(g)
            selection = g.id
        }
        if let data = coverData {
            let id = g.id
            Task { await self.setCover(id: id, data: data) }
        }
    }

    func delete(_ id: String) {
        guard let i = games.firstIndex(where: { $0.id == id }) else { return }
        games.remove(at: i)
        if selection == id { selection = games.first?.id }
        cleanUpFiles()
    }

    /// Keeps one side of a game's picture in view in one card shape. nil goes back to smart crop.
    func setFraming(_ point: CGPoint?, for id: String, shape: CardShape) {
        guard let i = games.firstIndex(where: { $0.id == id }) else { return }
        var map = games[i].framing ?? [:]
        map[shape.rawValue] = point
        games[i].framing = map.isEmpty ? nil : map
    }

    /// Pictures analysed by an older version get looked at again, so titles and logos stay in view.
    func refreshFraming() async {
        for game in games {
            if let cover = game.cover, (game.crop?.version ?? 0) < SmartCrop.version,
               var crop = await SmartCrop.analyzeFile(cover),
               let i = games.firstIndex(where: { $0.id == game.id }), games[i].cover == cover {
                crop.manual = games[i].crop?.manual
                games[i].crop = crop
            }
            for (shape, art) in game.art ?? [:] where (art.crop?.version ?? 0) < SmartCrop.version {
                if var crop = await SmartCrop.analyzeFile(art.file),
                   let i = games.firstIndex(where: { $0.id == game.id }), games[i].art?[shape]?.file == art.file {
                    crop.manual = art.crop?.manual
                    games[i].art?[shape]?.crop = crop
                }
            }
        }
    }

    /// Removes stored pictures that no game uses any more (leaving very new ones, which may be on their way in).
    func cleanUpFiles() {
        let used = Set(games.flatMap { $0.files })
        let names = (try? FileManager.default.contentsOfDirectory(atPath: Paths.covers.path)) ?? []
        var removed = false
        for name in names where !used.contains(name) {
            let url = Paths.cover(name)
            let made = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            if let made, Date().timeIntervalSince(made) < 120 { continue }
            try? FileManager.default.removeItem(at: url)
            removed = true
        }
        if removed { ImageKit.forgetAll() }
    }

    private func deleteCoverFile(_ name: String?) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: Paths.cover(name))
        ImageKit.forgetAll()
    }

    /// Switches to a look's colours. The cards stay exactly as they are.
    func apply(_ look: Look) {
        settings.look = look.id
        settings.accent = nil
    }

    /// Stores a new cover at full resolution and works out its framing.
    func setCover(id: String, data: Data) async {
        busy = "Adding the cover…"
        let result = await Task.detached(priority: .userInitiated) { () -> (String, CropInfo)? in
            guard let stored = ImageKit.prepare(data) else { return nil }
            let name = UUID().uuidString + ".img"
            do { try stored.write(to: Paths.cover(name), options: .atomic) } catch { return nil }
            return (name, SmartCrop.analyze(stored))
        }.value
        busy = nil
        guard let r = result, let i = games.firstIndex(where: { $0.id == id }) else {
            show("Couldn't use that picture")
            return
        }
        let old = games[i].cover
        games[i].cover = r.0
        games[i].crop = r.1
        let art = games[i].art
        games[i].framing = games[i].framing?.filter { art?[$0.key] != nil }   // framing made for the old photo
        if let old, old != r.0 { deleteCoverFile(old) }
    }

    private func fetchCover(id: String, from url: URL) async {
        guard let response = try? await URLSession.shared.data(from: url) else { return }
        await setCover(id: id, data: response.0)
    }

    // MARK: Backups (same format as the old launcher, so either app can read them)

    /// removeAfter: the file is the app's own copy (from the picker or the share sheet), so tidy it up.
    func importBackup(from url: URL, removeAfter: Bool = false) async {
        busy = "Opening the backup…"
        let loaded = await Task.detached(priority: .userInitiated) { BackupIO.load(url) }.value
        if removeAfter { try? FileManager.default.removeItem(at: url) }
        let data: Data
        switch loaded {
        case .success(let d):
            data = d
        case .failure(let error):
            busy = nil
            show("Couldn't open that file. \(error.localizedDescription)", seconds: 10)
            return
        }
        let parsed = await Task.detached(priority: .userInitiated) { BackupIO.parse(data) }.value
        guard let backup = parsed else {
            busy = nil
            show("“\(url.lastPathComponent)” isn't a launcher backup. Make a new backup in the old launcher and pick that file.", seconds: 10)
            return
        }
        guard !backup.entries.isEmpty else {
            busy = nil
            show("That backup has no games in it.", seconds: 8)
            return
        }
        var imported: [Game] = []
        for (i, entry) in backup.entries.enumerated() {
            busy = "Bringing in your games… \(i + 1) of \(backup.entries.count)"
            imported.append(await Task.detached(priority: .userInitiated) { BackupIO.store(entry) }.value)
        }
        busy = nil
        games = imported
        cleanUpFiles()
        if let a = backup.accent { settings.accent = a }
        if let h = backup.header, !h.isEmpty { settings.header = h }
        if let s = backup.shape { settings.shape = s }
        if let times = backup.play { play.merge(times) }
        selection = imported.first?.id
        show("Brought in \(imported.count) game\(imported.count == 1 ? "" : "s")")
        for entry in backup.entries {
            if let remote = entry.remote { await fetchCover(id: entry.game.id, from: remote) }
        }
    }

    func exportBackup() async -> URL? {
        let games = self.games
        let settings = self.settings
        let accent = self.accent.hexString
        let selected = games.firstIndex { $0.id == selection } ?? 0
        let play = self.play
        busy = "Making the backup…"
        let url = await Task.detached(priority: .userInitiated) {
            BackupIO.write(games: games, settings: settings, accent: accent, current: selected, play: play)
        }.value
        busy = nil
        if url == nil { show("Couldn't make the backup") }
        return url
    }
}

// MARK: - Backup files

enum BackupIO {
    /// One game from a backup, before its photo is stored.
    struct Entry {
        var game: Game
        var picture: String? = nil    // a data: URL
        var remote: URL? = nil
        var manual: CGPoint? = nil
    }

    struct Parsed {
        var entries: [Entry] = []
        var accent: String? = nil
        var header: String? = nil
        var shape: CardShape? = nil
        var play: PlayLog? = nil
    }

    /// Reads a picked or shared file, letting iCloud download it first if it has to.
    static func load(_ url: URL) -> Result<Data, Error> {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
        var coordinationError: NSError? = nil
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            do { result = .success(try Data(contentsOf: readURL)) } catch { result = .failure(error) }
        }
        if case .failure = result, let coordinationError { return .failure(coordinationError) }
        return result
    }

    static func parse(_ raw: Data) -> Parsed? {
        var data = raw
        if data.starts(with: [0xEF, 0xBB, 0xBF]) { data = data.dropFirst(3) }   // a text editor's byte-order mark
        guard let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var root: [String: Any] = [:]
        if let dict = object as? [String: Any] { root = dict }
        else if let list = object as? [[String: Any]] { root = ["games": list] }
        guard let list = root["games"] as? [[String: Any]] else { return nil }
        let images = root["images"] as? [String: String] ?? [:]
        let crops = root["crops"] as? [String: [String: Any]] ?? [:]
        let ui = root["ui"] as? [String: Any] ?? [:]
        var out = Parsed()
        for item in list {
            var entry = Entry(game: Game())
            if let id = item["id"] as? String, !id.isEmpty { entry.game.id = id }
            else if let n = item["id"] as? NSNumber { entry.game.id = n.stringValue }
            entry.game.title = (item["title"] as? String) ?? "Untitled"
            var link = (item["link"] as? String) ?? ""
            if link.isEmpty, let run = item["run"] as? String, !run.isEmpty {
                link = run.contains(":") ? run : run + "://"
            }
            entry.game.link = link
            entry.game.hosted = item["hosted"] as? String
            if let h = item["hue"] as? NSNumber { entry.game.hue = h.doubleValue }
            if let p = item["played"] as? NSNumber { entry.game.played = p.doubleValue }

            let ref = (item["cover"] as? String) ?? ""
            if ref.hasPrefix("idb:") {
                entry.picture = images[String(ref.dropFirst(4))]
            } else if ref.hasPrefix("data:") {
                entry.picture = ref
            } else if ref.hasPrefix("http"), let u = URL(string: ref) {
                entry.remote = u
            }
            if let f = crops[ref]?["f"] as? [NSNumber], f.count == 2 {
                entry.manual = CGPoint(x: f[0].doubleValue, y: f[1].doubleValue)
            }
            out.entries.append(entry)
        }
        // Two games with the same id would confuse the carousel
        var seen = Set<String>()
        for i in out.entries.indices {
            if seen.contains(out.entries[i].game.id) { out.entries[i].game.id = UUID().uuidString }
            seen.insert(out.entries[i].game.id)
        }
        out.accent = ui["accent"] as? String
        out.header = ui["header"] as? String
        if let s = ui["shape"] as? String { out.shape = s == "circle" ? .square : CardShape(rawValue: s) }
        if let times = root["play"], let data = try? JSONSerialization.data(withJSONObject: times) {
            out.play = try? JSONDecoder().decode(PlayLog.self, from: data)
        }
        return out
    }

    /// Saves one game's photo at full resolution and works out its framing.
    static func store(_ entry: Entry) -> Game {
        var g = entry.game
        guard let ref = entry.picture, let raw = ImageKit.data(fromDataURL: ref),
              let stored = ImageKit.prepare(raw) else { return g }
        let name = UUID().uuidString + ".img"
        guard (try? stored.write(to: Paths.cover(name), options: .atomic)) != nil else { return g }
        g.cover = name
        var crop = SmartCrop.analyze(stored)
        crop.manual = entry.manual
        g.crop = crop
        return g
    }

    static func write(games: [Game], settings: Prefs, accent: String, current: Int, play: PlayLog = PlayLog()) -> URL? {
        var list: [[String: Any]] = []
        var images: [String: String] = [:]
        var crops: [String: Any] = [:]
        for g in games {
            var item: [String: Any] = ["id": g.id, "title": g.title, "link": g.link, "hue": g.hue, "played": g.played, "cover": ""]
            if let key = g.hosted { item["hosted"] = key }
            if let name = g.cover, let d = try? Data(contentsOf: Paths.cover(name)) {
                let key = "n" + String(name.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(24))
                images[key] = "data:\(ImageKit.mime(d));base64," + d.base64EncodedString()
                item["cover"] = "idb:" + key
                if let m = g.crop?.manual, let size = ImageKit.pixelSize(d), size.height > 0 {
                    let entry: [String: Any] = ["a": Double(size.width / size.height), "f": [Double(m.x), Double(m.y)]]
                    crops["idb:" + key] = entry
                }
            }
            list.append(item)
        }
        let times = (try? JSONEncoder().encode(play)).flatMap { try? JSONSerialization.jsonObject(with: $0) }
        let root: [String: Any] = [
            "app": "game-launcher",
            "v": 7,
            "saved": ISO8601DateFormatter().string(from: Date()),
            "games": list,
            "cur": current,
            "ui": ["accent": accent, "header": settings.header, "shape": settings.shape.classic.rawValue],
            "mine": [Any](),
            "images": images,
            "crops": crops,
            "play": times ?? [String: Any]()
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: root) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("game-launcher-backup.json")
        do { try data.write(to: url, options: .atomic) } catch { return nil }
        return url
    }
}
