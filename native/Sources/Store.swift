import SwiftUI
import UIKit

@MainActor
final class AppStore: ObservableObject {
    @Published var games: [Game] = [] { didSet { scheduleSave() } }
    @Published var settings = Prefs() { didSet { scheduleSave() } }
    @Published var selection: String? = nil {
        didSet {
            guard oldValue != selection, !loading else { return }
            if settings.haptics { tick.selectionChanged() }
            scheduleSave()
        }
    }
    @Published var editing: Game? = nil
    @Published var launching: Game? = nil
    @Published var toast: String? = nil
    @Published var busy: String? = nil

    private let tick = UISelectionFeedbackGenerator()
    private var loading = false
    private var saveTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var launchedAt = Date.distantPast

    init() { load() }

    var look: Look { Look.named(settings.look) }
    var accent: Color { settings.accent.map { Color(hex: $0) } ?? look.accent }
    var selectedGame: Game? { games.first { $0.id == selection } ?? games.first }

    // MARK: Saving

    private func load() {
        loading = true
        defer { loading = false }
        guard let data = try? Data(contentsOf: Paths.state),
              let saved = try? JSONDecoder().decode(SavedState.self, from: data) else { return }
        games = saved.games
        settings = saved.settings
        selection = saved.selection ?? saved.games.first?.id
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
        let i = games.firstIndex { $0.id == selection } ?? 0
        let j = max(0, min(games.count - 1, i + step))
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

    func launch(_ game: Game) {
        guard let url = game.url else {
            editing = game
            show("Add \(game.title)'s URL scheme first, like hades2://")
            return
        }
        let id = game.id
        let title = game.title
        launchedAt = Date()
        withAnimation(.easeOut(duration: 0.25)) { launching = game }
        Task { [weak self] in
            let opened = await UIApplication.shared.open(url, options: [:])
            guard let self else { return }
            if opened {
                if let i = self.games.firstIndex(where: { $0.id == id }) {
                    self.games[i].played = Date().timeIntervalSince1970 * 1000
                }
            } else {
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
        }
        if let i = games.firstIndex(where: { $0.id == g.id }) {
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
        deleteCoverFile(games[i].cover)
        games.remove(at: i)
        if selection == id { selection = games.first?.id }
    }

    private func deleteCoverFile(_ name: String?) {
        guard let name else { return }
        try? FileManager.default.removeItem(at: Paths.cover(name))
        ImageKit.forgetAll()
    }

    func apply(_ look: Look) {
        settings.look = look.id
        settings.shape = look.shape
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
        if let old, old != r.0 { deleteCoverFile(old) }
    }

    private func fetchCover(id: String, from url: URL) async {
        guard let response = try? await URLSession.shared.data(from: url) else { return }
        await setCover(id: id, data: response.0)
    }

    // MARK: Backups (same format as the old launcher, so either app can read them)

    func importBackup(from url: URL) async {
        let access = url.startAccessingSecurityScopedResource()
        let data = try? Data(contentsOf: url)
        if access { url.stopAccessingSecurityScopedResource() }
        guard let data else { show("Couldn't open that file"); return }
        busy = "Bringing in your games…"
        let parsed = await Task.detached(priority: .userInitiated) { BackupIO.read(data) }.value
        busy = nil
        guard let r = parsed else { show("That file isn't a launcher backup"); return }
        for g in games { deleteCoverFile(g.cover) }
        games = r.games
        if let a = r.accent { settings.accent = a }
        if let h = r.header, !h.isEmpty { settings.header = h }
        if let s = r.shape { settings.shape = s }
        selection = r.games.first?.id
        show("Brought in \(r.games.count) game\(r.games.count == 1 ? "" : "s")")
        for remote in r.remote {
            await fetchCover(id: remote.id, from: remote.url)
        }
    }

    func exportBackup() async -> URL? {
        let games = self.games
        let settings = self.settings
        let accent = self.accent.hexString
        let selected = games.firstIndex { $0.id == selection } ?? 0
        busy = "Making the backup…"
        let url = await Task.detached(priority: .userInitiated) {
            BackupIO.write(games: games, settings: settings, accent: accent, current: selected)
        }.value
        busy = nil
        if url == nil { show("Couldn't make the backup") }
        return url
    }
}

// MARK: - Backup files

struct RemoteCover {
    let id: String
    let url: URL
}

struct ImportResult {
    var games: [Game] = []
    var accent: String?
    var header: String?
    var shape: CardShape?
    var remote: [RemoteCover] = []
}

enum BackupIO {
    static func read(_ data: Data) -> ImportResult? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["games"] as? [[String: Any]] else { return nil }
        let images = root["images"] as? [String: String] ?? [:]
        let crops = root["crops"] as? [String: [String: Any]] ?? [:]
        let ui = root["ui"] as? [String: Any] ?? [:]
        var out = ImportResult()
        for item in list {
            var g = Game()
            if let id = item["id"] as? String, !id.isEmpty { g.id = id }
            else if let n = item["id"] as? NSNumber { g.id = n.stringValue }
            g.title = (item["title"] as? String) ?? "Untitled"
            var link = (item["link"] as? String) ?? ""
            if link.isEmpty, let run = item["run"] as? String, !run.isEmpty {
                link = run.contains(":") ? run : run + "://"
            }
            g.link = link
            if let h = item["hue"] as? NSNumber { g.hue = h.doubleValue }
            if let p = item["played"] as? NSNumber { g.played = p.doubleValue }

            let ref = (item["cover"] as? String) ?? ""
            var picture: Data? = nil
            if ref.hasPrefix("idb:"), let d = images[String(ref.dropFirst(4))] {
                picture = ImageKit.data(fromDataURL: d)
            } else if ref.hasPrefix("data:") {
                picture = ImageKit.data(fromDataURL: ref)
            } else if ref.hasPrefix("http"), let u = URL(string: ref) {
                out.remote.append(RemoteCover(id: g.id, url: u))
            }
            if let picture, let stored = ImageKit.prepare(picture) {
                let name = UUID().uuidString + ".img"
                if (try? stored.write(to: Paths.cover(name), options: .atomic)) != nil {
                    g.cover = name
                    var crop = SmartCrop.analyze(stored)
                    if let f = crops[ref]?["f"] as? [NSNumber], f.count == 2 {
                        crop.manual = CGPoint(x: f[0].doubleValue, y: f[1].doubleValue)
                    }
                    g.crop = crop
                }
            }
            out.games.append(g)
        }
        out.accent = ui["accent"] as? String
        out.header = ui["header"] as? String
        if let s = ui["shape"] as? String { out.shape = s == "circle" ? .square : CardShape(rawValue: s) }
        return out
    }

    static func write(games: [Game], settings: Prefs, accent: String, current: Int) -> URL? {
        var list: [[String: Any]] = []
        var images: [String: String] = [:]
        var crops: [String: Any] = [:]
        for g in games {
            var item: [String: Any] = ["id": g.id, "title": g.title, "link": g.link, "hue": g.hue, "played": g.played, "cover": ""]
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
        let root: [String: Any] = [
            "app": "game-launcher",
            "v": 7,
            "saved": ISO8601DateFormatter().string(from: Date()),
            "games": list,
            "cur": current,
            "ui": ["accent": accent, "header": settings.header, "shape": settings.shape.rawValue],
            "mine": [Any](),
            "images": images,
            "crops": crops
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: root) else { return nil }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("game-launcher-backup.json")
        do { try data.write(to: url, options: .atomic) } catch { return nil }
        return url
    }
}
