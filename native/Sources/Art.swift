import SwiftUI

// MARK: - Finding art online

/// Finds English cover art made for each card shape: Steam's own art for Steam games (no account needed),
/// and SteamGridDB's community art for everything else (needs a free API key).
enum ArtFinder {
    typealias Choices = [CardShape: [URL]]

    /// A game on SteamGridDB that art can come from.
    struct Match: Identifiable, Hashable {
        let id: Int
        let name: String
        let year: Int?
        var label: String { year.map { "\(name) (\($0))" } ?? name }
    }

    /// What a search found: art for each shape, and the games it could be when it wasn't clear which one.
    struct Found {
        var choices: Choices = [:]
        var matches: [Match] = []
        var unsure = false
    }

    /// source: a SteamGridDB game picked by hand. Then the art comes from that exact game only.
    static func find(for title: String, gridKey: String?, source: Int?) async -> Found {
        var out = Found()
        let key = (gridKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let source, !key.isEmpty {
            out.choices = (await gridArt(gameID: source, key: key)).filter { !$0.value.isEmpty }
            return out
        }
        if let steam = await steamArt(title) {
            for (shape, urls) in steam { out.choices[shape, default: []] += urls }
        }
        if !key.isEmpty {
            let games = await searchGames(for: title, key: key)
            if let pick = confidentMatch(title, in: games) {
                for (shape, urls) in await gridArt(gameID: pick.id, key: key) { out.choices[shape, default: []] += urls }
            } else if !games.isEmpty {
                out.matches = games      // several games share this name (an original and a remake): ask which
                out.unsure = true
            }
        }
        out.choices = out.choices.filter { !$0.value.isEmpty }
        return out
    }

    /// The game that's clearly this one: the only one with exactly this name, or the only close name.
    static func confidentMatch(_ title: String, in games: [Match]) -> Match? {
        let want = simplify(title)
        let exact = games.filter { simplify($0.name) == want }
        if exact.count == 1 { return exact[0] }
        if exact.count > 1 { return nil }
        let close = games.filter { game in
            let have = simplify(game.name)
            let short = have.count < want.count ? have : want
            let long = have.count < want.count ? want : have
            return !short.isEmpty && long.hasPrefix(short) && Double(short.count) >= Double(long.count) * 0.75
        }
        return close.count == 1 ? close[0] : nil
    }

    /// Games on SteamGridDB with names like this one, with their release years.
    static func searchGames(for title: String, key: String) async -> [Match] {
        let term = title.replacingOccurrences(of: "/", with: " ")
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title
        guard let url = URL(string: "https://www.steamgriddb.com/api/v2/search/autocomplete/" + term),
              let found: GridSearch = await fetch(url, key: key) else { return [] }
        let calendar = Calendar(identifier: .gregorian)
        return (found.data ?? []).map { entry in
            let year = entry.release_date.map { calendar.component(.year, from: Date(timeIntervalSince1970: $0)) }
            return Match(id: entry.id, name: entry.name, year: year)
        }
    }

    /// Picks a version from the games found: a year ("1998"), "original" or "remake", or words in the name ("3D").
    static func pick(version: String, from games: [Match], title: String) -> Match? {
        let want = simplify(title)
        let related = games.filter { simplify($0.name).contains(want) || want.contains(simplify($0.name)) }
        let pool = related.isEmpty ? games : related
        let words = simplify(version)
        let digits = version.filter { $0.isNumber }
        if digits.count == 4, let year = Int(digits), let hit = pool.first(where: { $0.year == year }) { return hit }
        let dated = pool.filter { $0.year != nil }.sorted { ($0.year ?? 0) < ($1.year ?? 0) }
        if ["remake", "new", "newest", "latest", "switch2", "remaster", "remastered"].contains(where: { words.contains($0) }) {
            return dated.last ?? pool.first
        }
        if ["original", "old", "oldest", "first", "classic", "n64"].contains(where: { words.contains($0) }) {
            return dated.first ?? pool.first
        }
        return pool.first { simplify($0.name).contains(words) }
    }

    // MARK: Steam

    /// The names of the pictures Steam has for a game.
    static func steamAssets(_ title: String) async -> SteamItems.Assets? {
        guard var search = URLComponents(string: "https://store.steampowered.com/api/storesearch/") else { return nil }
        search.queryItems = [URLQueryItem(name: "term", value: title),
                             URLQueryItem(name: "l", value: "english"),
                             URLQueryItem(name: "cc", value: "US")]
        guard let searchURL = search.url,
              let found: SteamSearch = await fetch(searchURL),
              let app = bestMatch(title, in: found.items ?? [], name: { $0.name }) else { return nil }

        let request = "{\"ids\":[{\"appid\":\(app.id)}],\"context\":{\"language\":\"english\",\"country_code\":\"US\"},\"data_request\":{\"include_assets\":true}}"
        guard var items = URLComponents(string: "https://api.steampowered.com/IStoreBrowseService/GetItems/v1/") else { return nil }
        items.queryItems = [URLQueryItem(name: "input_json", value: request)]
        guard let itemsURL = items.url,
              let info: SteamItems = await fetch(itemsURL) else { return nil }
        return info.response.store_items?.first?.assets
    }

    /// Wide key art without a title on it, best first: from the game picked by hand, from Steam, then from SteamGridDB.
    static func scenes(for title: String, gridKey: String?, source: Int?) async -> [URL] {
        let key = (gridKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if let source, !key.isEmpty { return await gridScenes(gameID: source, key: key) }
        if let assets = await steamAssets(title) {
            let found = assets.first([assets.library_hero_2x, assets.library_hero])
            if !found.isEmpty { return found }
        }
        guard !key.isEmpty, let match = confidentMatch(title, in: await searchGames(for: title, key: key)) else { return [] }
        return await gridScenes(gameID: match.id, key: key)
    }

    static func steamArt(_ title: String) async -> Choices? {
        guard let assets = await steamAssets(title) else { return nil }
        func first(_ names: String?...) -> [URL] { assets.first(names) }
        return [
            .cinema: first(assets.header_2x, assets.header, assets.main_capsule_2x),
            .banner: first(assets.header_2x, assets.header, assets.main_capsule_2x),
            .wide: first(assets.main_capsule_2x, assets.main_capsule, assets.header_2x, assets.header),
            .square: first(assets.hero_capsule_2x, assets.hero_capsule, assets.library_capsule_2x),
            .bubble: first(assets.hero_capsule_2x, assets.hero_capsule, assets.library_capsule_2x),
            .box: first(assets.library_capsule_2x, assets.library_capsule),
            .tall: first(assets.library_capsule_2x, assets.library_capsule),
            .slim: first(assets.library_capsule_2x, assets.library_capsule)
        ]
    }

    struct SteamSearch: Decodable {
        struct Item: Decodable {
            let id: Int
            let name: String
        }
        let items: [Item]?
    }

    struct SteamItems: Decodable {
        struct Response: Decodable { let store_items: [Item]? }
        struct Item: Decodable { let assets: Assets? }
        struct Assets: Decodable {
            let asset_url_format: String?
            let main_capsule: String?, main_capsule_2x: String?
            let header: String?, header_2x: String?
            let hero_capsule: String?, hero_capsule_2x: String?
            let library_capsule: String?, library_capsule_2x: String?
            let library_hero: String?, library_hero_2x: String?

            /// The first of these Steam has, from best to fallback.
            func first(_ names: [String?]) -> [URL] {
                guard let format = asset_url_format, let name = names.compactMap({ $0 }).first else { return [] }
                let path = format.replacingOccurrences(of: "${FILENAME}", with: name)
                return URL(string: "https://shared.cloudflare.steamstatic.com/store_item_assets/" + path).map { [$0] } ?? []
            }
        }
        let response: Response
    }

    // MARK: SteamGridDB

    /// Art for each card shape from one SteamGridDB game.
    static func gridArt(gameID: Int, key: String) async -> Choices {
        func grids(_ dimensions: String) async -> [URL] {
            guard let url = URL(string: "https://www.steamgriddb.com/api/v2/grids/game/\(gameID)?dimensions=\(dimensions)&types=static&nsfw=false&humor=false"),
                  let result: GridPictures = await fetch(url, key: key) else { return [] }
            // English art only: SteamGridDB marks each picture with the language of its text
            let english = (result.data ?? []).filter { ($0.language ?? "en").lowercased().hasPrefix("en") }
            let sorted = english.sorted { ($0.score ?? 0) > ($1.score ?? 0) }
            return sorted.prefix(8).compactMap { URL(string: $0.url) }
        }
        let tall = await grids("600x900")
        let box = await grids("342x482,660x930")
        let square = await grids("512x512,1024x1024")
        let wide = await grids("920x430,460x215")
        return [.cinema: wide, .banner: wide, .wide: wide, .square: square, .bubble: square,
                .box: box.isEmpty ? tall : box, .tall: tall, .slim: tall]
    }

    /// Wide key art from one SteamGridDB game.
    static func gridScenes(gameID: Int, key: String) async -> [URL] {
        guard let url = URL(string: "https://www.steamgriddb.com/api/v2/heroes/game/\(gameID)?types=static&nsfw=false&humor=false"),
              let result: GridPictures = await fetch(url, key: key) else { return [] }
        let english = (result.data ?? []).filter { ($0.language ?? "en").lowercased().hasPrefix("en") }
        return english.sorted { ($0.score ?? 0) > ($1.score ?? 0) }.prefix(3).compactMap { URL(string: $0.url) }
    }

    struct GridSearch: Decodable {
        struct Entry: Decodable {
            let id: Int
            let name: String
            let release_date: Double?
        }
        let data: [Entry]?
    }

    struct GridPictures: Decodable {
        struct Picture: Decodable {
            let url: String
            let score: Int?
            let language: String?
        }
        let data: [Picture]?
    }

    // MARK: Helpers

    static func fetch<T: Decodable>(_ url: URL, key: String? = nil) async -> T? {
        var request = URLRequest(url: url, timeoutInterval: 20)
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        guard let result = try? await URLSession.shared.data(for: request),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(T.self, from: result.0)
    }

    /// Lower case, no accents or punctuation, and roman numerals as digits: "Schedule I" → "schedule1".
    static func simplify(_ s: String) -> String {
        let romans = ["i": "1", "ii": "2", "iii": "3", "iv": "4", "v": "5",
                      "vi": "6", "vii": "7", "viii": "8", "ix": "9", "x": "10"]
        let words = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .lowercased()
            .replacingOccurrences(of: "&", with: " and ")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
        return words.map { romans[$0] ?? $0 }.joined()
    }

    /// The search result that's really the same game, not just a similar name.
    static func bestMatch<T>(_ title: String, in items: [T], name: (T) -> String) -> T? {
        let want = simplify(title)
        guard !want.isEmpty else { return nil }
        if let exact = items.first(where: { simplify(name($0)) == want }) { return exact }
        return items.first { item in
            let have = simplify(name(item))
            let short = have.count < want.count ? have : want
            let long = have.count < want.count ? want : have
            return !short.isEmpty && long.hasPrefix(short) && Double(short.count) >= Double(long.count) * 0.75
        }
    }

    /// Downloads one picture and stores it at full size, with its framing worked out.
    static func download(_ url: URL) async -> ArtImage? {
        guard let result = try? await URLSession.shared.data(from: url),
              (result.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        let data = result.0
        return await Task.detached(priority: .userInitiated) { () -> ArtImage? in
            guard let stored = ImageKit.prepare(data) else { return nil }
            let name = UUID().uuidString + ".img"
            guard (try? stored.write(to: Paths.cover(name), options: .atomic)) != nil else { return nil }
            return ArtImage(file: name, crop: SmartCrop.analyze(stored))
        }.value
    }
}

// MARK: - Using art in the launcher

extension AppStore {
    /// Finds art for every card shape for one game, and returns which shapes got some.
    func fetchArt(for id: String) async -> [CardShape] {
        guard let game = games.first(where: { $0.id == id }) else { return [] }
        let result = await ArtFinder.find(for: game.title, gridKey: settings.gridKey, source: game.artSource)
        artMatches[id] = result.unsure ? result.matches : nil
        let choices = result.choices
        artChoices[id] = choices
        var found: [CardShape] = []
        var fetched: [URL: ArtImage] = [:]   // shapes that use the same picture share one copy
        for shape in CardShape.allCases {
            for (index, url) in (choices[shape] ?? []).prefix(3).enumerated() {
                let got: ArtImage?
                if let copy = fetched[url] { got = copy } else { got = await ArtFinder.download(url) }
                if let art = got {
                    fetched[url] = art
                    setArt(art, for: id, shape: shape)
                    artIndex[id + "|" + shape.rawValue] = index
                    found.append(shape)
                    break
                }
            }
        }
        if look.backdrop == .scene { await findScene(for: id) }
        return found
    }

    /// Key art for the looks that fill the screen with the game. It's found quietly, once the look that needs it is on.
    /// A game nothing was found for is tried again after three days, or at once by Find art online.
    func findScenes() async {
        for game in games where game.scene == nil && !game.title.isEmpty {
            guard look.backdrop == .scene, !Task.isCancelled else { return }
            let tried = UserDefaults.standard.dictionary(forKey: Self.sceneTries) as? [String: Double] ?? [:]
            if Date().timeIntervalSince1970 - (tried[game.id] ?? 0) < 3 * 86_400 { continue }
            await findScene(for: game.id)
        }
    }

    static let sceneTries = "Launcher2SceneTried"

    private func findScene(for id: String) async {
        guard let game = games.first(where: { $0.id == id }) else { return }
        let found = await ArtFinder.scenes(for: game.title, gridKey: settings.gridKey, source: game.artSource)
        guard !Task.isCancelled else { return }
        var tried = UserDefaults.standard.dictionary(forKey: Self.sceneTries) as? [String: Double] ?? [:]
        tried[id] = Date().timeIntervalSince1970
        UserDefaults.standard.set(tried, forKey: Self.sceneTries)
        for url in found {
            guard var art = await ArtFinder.download(url) else { continue }
            let file = Paths.cover(art.file)
            let columns = await Task.detached(priority: .utility) { (try? Data(contentsOf: file)).flatMap { SmartCrop.columns($0) } }.value
            art.crop = art.crop ?? CropInfo()
            art.crop?.columns = columns
            guard let i = games.firstIndex(where: { $0.id == id }) else { return }
            games[i].art = (games[i].art ?? [:]).merging([Game.sceneKey: art]) { _, new in new }
            return
        }
    }

    /// Finds art for one game and says how it went.
    func findArt(for id: String) async -> String {
        guard let title = games.first(where: { $0.id == id })?.title else { return "That game isn't in the launcher." }
        artWorking.insert(id)
        let found = await fetchArt(for: id)
        artWorking.remove(id)
        var note: String
        if found.isEmpty {
            note = hasGridKey
                ? "Couldn't find art for \(title) online."
                : "Couldn't find \(title) on Steam. Add a free SteamGridDB key under Settings › Games to search every game."
        } else {
            note = "Found art for \(title): " + found.map { $0.label.lowercased() }.joined(separator: ", ") + "."
        }
        if let options = artMatches[id], !options.isEmpty {
            let list = options.prefix(5).map { $0.label }.joined(separator: "; ")
            note = (found.isEmpty ? "" : note + " ") + "Several games online could be \(title): \(list). "
                + "Pick the right one in its options, under Cover and Art › Art Is For."
        }
        artNotes[id] = note
        show(note, seconds: 6)
        return note
    }

    func findArtForEveryGame() async -> String {
        let list = games
        var got: [String] = [], missed: [String] = [], unsure: [String] = []
        for (n, game) in list.enumerated() {
            artProgress = "Finding art… \(n + 1) of \(list.count)"
            artWorking.insert(game.id)
            let found = await fetchArt(for: game.id)
            artWorking.remove(game.id)
            if artMatches[game.id] != nil { unsure.append(game.title) }
            else if found.isEmpty { missed.append(game.title) } else { got.append(game.title) }
        }
        artProgress = nil
        var note = got.isEmpty ? "Couldn't find art for any game." : "Found art for \(got.count) of \(list.count) games."
        if !missed.isEmpty {
            note += " Nothing for " + missed.joined(separator: ", ") + "."
            if !hasGridKey { note += " A free SteamGridDB key in Settings covers games that aren't on Steam." }
        }
        if !unsure.isEmpty {
            note += " Several games online share a name with " + unsure.joined(separator: ", ")
                + ", so pick the right one in each game's options, under Cover and Art › Art Is For."
        }
        artProgress = note
        return note
    }

    /// For the assistant: a game by name, or "all", and which version when several games share a name.
    func findArt(matching name: String, version: String? = nil) async -> String {
        let want = ArtFinder.simplify(name)
        if want.isEmpty { return "Which game?" }
        if ["all", "allgames", "everygame", "everything", "allmygames"].contains(want) {
            return await findArtForEveryGame()
        }
        guard let game = game(named: name) else { return "There's no game called \(name) in the launcher." }
        let version = (version ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !version.isEmpty else { return await findArt(for: game.id) }
        let key = (settings.gridKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return "Picking a version needs a free SteamGridDB key in Settings." }
        var games = await ArtFinder.searchGames(for: game.title + " " + version, key: key)
        for g in await ArtFinder.searchGames(for: game.title, key: key) where !games.contains(where: { $0.id == g.id }) {
            games.append(g)
        }
        guard let pick = ArtFinder.pick(version: version, from: games, title: game.title) else {
            let list = games.prefix(6).map { $0.label }.joined(separator: "; ")
            return "Couldn't tell which version \(version) means. The games online are: \(list)."
        }
        return await useArtSource(pick, for: game.id)
    }

    /// Takes art only from this exact game from now on, and finds it.
    @discardableResult
    func useArtSource(_ match: ArtFinder.Match, for id: String) async -> String {
        guard let i = games.firstIndex(where: { $0.id == id }) else { return "That game isn't in the launcher." }
        games[i].artSource = match.id
        games[i].artSourceName = match.label
        artChoices[id] = nil
        artMatches[id] = nil
        let note = await findArt(for: id)
        return "Art now comes from \(match.label). " + note
    }

    /// Back to finding art by the game's name.
    func clearArtSource(for id: String) {
        guard let i = games.firstIndex(where: { $0.id == id }) else { return }
        games[i].artSource = nil
        games[i].artSourceName = nil
        artChoices[id] = nil
    }

    /// A game by the name you'd call it: "schedule 1" finds Schedule I, "donkey kong" finds Donkey Kong Bananza.
    func game(named name: String) -> Game? {
        let want = ArtFinder.simplify(name)
        guard !want.isEmpty else { return nil }
        return games.first { ArtFinder.simplify($0.title) == want }
            ?? games.first { ArtFinder.simplify($0.title).contains(want) || want.contains(ArtFinder.simplify($0.title)) }
    }

    /// Swaps one shape's art for the next picture found online.
    func nextArt(for id: String, shape: CardShape) async {
        guard let game = games.first(where: { $0.id == id }) else { return }
        artWorking.insert(id)
        defer { artWorking.remove(id) }
        if artChoices[id] == nil {
            artChoices[id] = await ArtFinder.find(for: game.title, gridKey: settings.gridKey, source: game.artSource).choices
        }
        let list = artChoices[id]?[shape] ?? []
        let key = id + "|" + shape.rawValue
        guard list.count > (game.art?[shape.rawValue] == nil ? 0 : 1) else {
            let note = list.isEmpty
                ? "No \(shape.label.lowercased()) art found for \(game.title)."
                : "That's the only \(shape.label.lowercased()) art found for \(game.title)." + (hasGridKey ? "" : " A SteamGridDB key adds more choices.")
            artNotes[id] = note
            show(note, seconds: 6)
            return
        }
        var index = game.art?[shape.rawValue] == nil ? -1 : (artIndex[key] ?? 0)
        for _ in 0..<list.count {
            index = (index + 1) % list.count
            if let art = await ArtFinder.download(list[index]) {
                artIndex[key] = index
                setArt(art, for: id, shape: shape)
                artNotes[id] = nil
                return
            }
        }
        artNotes[id] = "Couldn't download another picture."
        show("Couldn't download another picture.")
    }

    func setArt(_ art: ArtImage?, for id: String, shape: CardShape) {
        guard let i = games.firstIndex(where: { $0.id == id }) else { return }
        var map = games[i].art ?? [:]
        map[shape.rawValue] = art
        games[i].art = map.isEmpty ? nil : map
        games[i].framing?[shape.rawValue] = nil   // a new picture starts with smart crop
    }

    func clearArt(for id: String) {
        guard let i = games.firstIndex(where: { $0.id == id }) else { return }
        games[i].art = nil
        games[i].framing = nil
        artNotes[id] = nil
    }

    var hasGridKey: Bool {
        !(settings.gridKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
