import SwiftUI

// MARK: - Finding art online

/// Finds English cover art made for each card shape: Steam's own art for Steam games (no account needed),
/// and SteamGridDB's community art for everything else (needs a free API key).
enum ArtFinder {
    typealias Choices = [CardShape: [URL]]

    static func choices(for title: String, gridKey: String?) async -> Choices {
        var out: Choices = [:]
        if let steam = await steamArt(title) {
            for (shape, urls) in steam { out[shape, default: []] += urls }
        }
        let key = (gridKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty, let grid = await gridArt(title, key: key) {
            for (shape, urls) in grid { out[shape, default: []] += urls }
        }
        return out.filter { !$0.value.isEmpty }
    }

    // MARK: Steam

    static func steamArt(_ title: String) async -> Choices? {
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
              let info: SteamItems = await fetch(itemsURL),
              let assets = info.response.store_items?.first?.assets,
              let format = assets.asset_url_format else { return nil }

        // The first file Steam has, from best to fallback
        func first(_ names: String?...) -> [URL] {
            guard let name = names.compactMap({ $0 }).first else { return [] }
            let path = format.replacingOccurrences(of: "${FILENAME}", with: name)
            return URL(string: "https://shared.cloudflare.steamstatic.com/store_item_assets/" + path).map { [$0] } ?? []
        }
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
        }
        let response: Response
    }

    // MARK: SteamGridDB

    static func gridArt(_ title: String, key: String) async -> Choices? {
        let term = title.replacingOccurrences(of: "/", with: " ")
            .addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? title
        guard let searchURL = URL(string: "https://www.steamgriddb.com/api/v2/search/autocomplete/" + term),
              let found: GridSearch = await fetch(searchURL, key: key),
              let games = found.data, !games.isEmpty else { return nil }
        let game = bestMatch(title, in: games, name: { $0.name }) ?? games[0]

        func grids(_ dimensions: String) async -> [URL] {
            guard let url = URL(string: "https://www.steamgriddb.com/api/v2/grids/game/\(game.id)?dimensions=\(dimensions)&types=static&nsfw=false&humor=false"),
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

    struct GridSearch: Decodable {
        struct Entry: Decodable {
            let id: Int
            let name: String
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
        let choices = await ArtFinder.choices(for: game.title, gridKey: settings.gridKey)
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
        return found
    }

    /// Finds art for one game and says how it went.
    func findArt(for id: String) async -> String {
        guard let title = games.first(where: { $0.id == id })?.title else { return "That game isn't in the launcher." }
        artWorking.insert(id)
        let found = await fetchArt(for: id)
        artWorking.remove(id)
        let note: String
        if found.isEmpty {
            note = hasGridKey
                ? "Couldn't find art for \(title) online."
                : "Couldn't find \(title) on Steam. Add a free SteamGridDB key in Settings to search every game."
        } else {
            note = "Found art for \(title): " + found.map { $0.label.lowercased() }.joined(separator: ", ") + "."
        }
        artNotes[id] = note
        show(note, seconds: 6)
        return note
    }

    func findArtForEveryGame() async -> String {
        let list = games
        var got: [String] = [], missed: [String] = []
        for (n, game) in list.enumerated() {
            artProgress = "Finding art… \(n + 1) of \(list.count)"
            artWorking.insert(game.id)
            let found = await fetchArt(for: game.id)
            artWorking.remove(game.id)
            if found.isEmpty { missed.append(game.title) } else { got.append(game.title) }
        }
        artProgress = nil
        var note = got.isEmpty ? "Couldn't find art for any game." : "Found art for \(got.count) of \(list.count) games."
        if !missed.isEmpty {
            note += " Nothing for " + missed.joined(separator: ", ") + "."
            if !hasGridKey { note += " A free SteamGridDB key in Settings covers games that aren't on Steam." }
        }
        artProgress = note
        return note
    }

    /// For the assistant: a game by name, or "all".
    func findArt(matching name: String) async -> String {
        let want = ArtFinder.simplify(name)
        if want.isEmpty { return "Which game?" }
        if ["all", "allgames", "everygame", "everything", "allmygames"].contains(want) {
            return await findArtForEveryGame()
        }
        guard let game = game(named: name) else { return "There's no game called \(name) in the launcher." }
        return await findArt(for: game.id)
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
            artChoices[id] = await ArtFinder.choices(for: game.title, gridKey: settings.gridKey)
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
        games[i].framing?[shape.rawValue] = nil   // a new picture starts with the default framing
        games[i].view?[shape.rawValue] = nil
    }

    func clearArt(for id: String) {
        guard let i = games.firstIndex(where: { $0.id == id }) else { return }
        games[i].art = nil
        games[i].framing = nil
        games[i].view = nil
        artNotes[id] = nil
    }

    var hasGridKey: Bool {
        !(settings.gridKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}
