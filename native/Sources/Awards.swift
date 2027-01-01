import Foundation

// MARK: - A game's own achievements
// Which achievements a game has, and how the launcher can tell that one was reached: the game's log says so, or its save
// shows it. One that can't be told is never listed, and a doubtful match counts as none, because an achievement that
// unlocks by mistake is worse than one that isn't there. Plain logic, so it can be tested without a phone.

/// Something in a save that shows an achievement was reached.
struct AwardClue: Codable, Equatable {
    var file: String                    // the end of its path, like Money.json or SaveGame_*/Metadata.json. | between several
    var key: String                     // like Networth, or */Recruited for any value with that name
    var test: SaveTarget.Test = .atLeast
    var number: Double = 0
    var text: String = ""
    var skip: String? = nil             // a folder that doesn't count, like a tutorial's
    var beside: String? = nil           // a folder next to the file that shows the clue before this one was true once

    func met(by value: SaveValue) -> Bool { SaveTarget(file: "", key: "", test: test, number: number, text: text).met(by: value) }

    func covers(_ path: String) -> Bool {
        if let skip, path.split(separator: "/").contains(where: { $0 == skip }) { return false }
        return file.split(separator: "|").contains { Glob.tail(String($0), of: path) }
    }
}

/// Names with * for anything within one part.
enum Glob {
    static func part(_ pattern: Substring, _ text: Substring) -> Bool {
        let p = Array(pattern.lowercased()), t = Array(text.lowercased())
        var i = 0, j = 0, star = -1, mark = 0
        while j < t.count {
            if i < p.count, p[i] == "*" { star = i; mark = j; i += 1 }
            else if i < p.count, p[i] == t[j] { i += 1; j += 1 }
            else if star >= 0 { i = star + 1; mark += 1; j = mark }
            else { return false }
        }
        while i < p.count, p[i] == "*" { i += 1 }
        return i == p.count
    }

    /// Whether the last parts of a path fit.
    static func tail(_ pattern: String, of path: String) -> Bool {
        let p = pattern.split(separator: "/"), t = path.split(separator: "/")
        return !p.isEmpty && p.count <= t.count && zip(p, t.suffix(p.count)).allSatisfy { part($0, $1) }
    }

    /// Whether a value's whole key fits. A * in front stands for any number of parts.
    static func key(_ pattern: String, _ key: String) -> Bool {
        if pattern.hasPrefix("*/") { return tail(String(pattern.dropFirst(2)), of: key) }
        return pattern.contains("*") ? pattern.split(separator: "/").count == key.split(separator: "/").count && tail(pattern, of: key) : pattern == key
    }
}

/// An achievement a game has of its own.
struct GameAward: Codable, Equatable, Identifiable {
    var id: String                      // the game's own name for it, like COMPLETE_PROLOGUE
    var title: String
    var note: String
    var icon: String? = nil             // a picture of it, online
    var share: Double? = nil            // how many players have it, in percent
    var secret: Bool? = nil             // the game doesn't say what it's for until you have it
    var made: Bool? = nil               // a goal from the save, not one of the game's own
    var clues: [AwardClue]? = nil       // each has to be true in turn, in the same file. nil when the save doesn't show it
}

/// What's known about one game's achievements.
struct AwardSet: Codable, Equatable {
    enum Source: String, Codable { case steam, save, none }
    var source: Source
    var name: String                    // what the game is called there
    var app: Int? = nil                 // its number on Steam
    var awards: [GameAward] = []
    var speaks = false                  // the game's log or save names its achievements, so every one can be told
    var got: [String] = []              // the ones the game itself has said were reached
    var begun: [String] = []            // the first of two clues was seen: the achievement and the file
    var looked: Double = 0              // when it was last looked up, seconds since 1970
    var byHand: Bool? = nil             // its save was looked at by hand, so nothing is guessed from numbers

    /// The ones the launcher can tell.
    var listed: [GameAward] { awards.filter { speaks || $0.clues != nil || got.contains($0.id) } }
}

enum Awards {
    static func id(_ game: String, _ award: String) -> String { "own:" + game + ":" + award }

    /// Lower case, letters and numbers only: "Left in the Dust" and LEFT_IN_THE_DUST are the same.
    static func plain(_ text: String) -> String {
        String(String.UnicodeScalarView(text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased().unicodeScalars
            .filter { CharacterSet.alphanumerics.contains($0) }))
    }

    /// The launcher's own kind of achievement, for the lists and for unlocking.
    static func achievements(_ set: AwardSet, game: String, has: (String) -> Bool = { _ in false }) -> [Achievement] {
        set.listed.map { award in
            let goal = award.clues?.count == 1 && award.clues?[0].test == .atLeast ? award.clues![0].number : 1
            let share = award.share ?? 30
            let mine = id(game, award.id)
            let secret = award.secret == true && !has(mine) || award.note.isEmpty
            return Achievement(id: mine, title: award.title, icon: symbol(award), tier: share >= 40 ? .bronze : share >= 12 ? .silver : .gold,
                               game: game, rule: AchievementRule(kind: .own, amount: max(goal, 1)), note: secret ? "A secret until you get it" : award.note, picture: award.icon)
        }
    }

    private static func symbol(_ award: GameAward) -> String {
        let words = (award.title + " " + award.note).lowercased()
        let pairs = [("$", "dollarsign.circle.fill"), ("worth", "dollarsign.circle.fill"), ("money", "dollarsign.circle.fill"), ("coin", "dollarsign.circle.fill"),
                     ("arrest", "shield.fill"), ("trash", "leaf.fill"), ("level", "star.fill"), ("win", "crown.fill"), ("defeat", "bolt.fill"),
                     ("complete", "flag.checkered"), ("finish", "flag.checkered"), ("collect", "sparkles"), ("recruit", "person.2.fill"), ("buy", "cart.fill"), ("purchase", "cart.fill")]
        return pairs.first { words.contains($0.0) }?.1 ?? "trophy.fill"
    }

    // MARK: What the save shows

    /// Looks at a game's saves for everything in the set. Notes what was seen on the way, for achievements with two clues.
    static func check(_ set: inout AwardSet, in folder: URL) -> [String: SaveCheck] {
        let wanted = set.awards.filter { $0.clues != nil && !set.got.contains($0.id) }
        guard !wanted.isEmpty else { return [:] }
        let patterns = wanted.flatMap { $0.clues ?? [] }
        var out: [String: SaveCheck] = [:]
        let files = SaveReader.candidates(in: folder)
        for file in files where file.size <= SaveReader.biggest {
            let mine = wanted.filter { ($0.clues ?? []).contains { $0.covers(file.path) } }
            guard !mine.isEmpty, patterns.contains(where: { $0.covers(file.path) }), let data = try? Data(contentsOf: file.url),
                  let values = SaveReader.values(in: data, name: file.path, most: 60_000) else { continue }
            func best(_ clue: AwardClue) -> SaveCheck? {
                guard clue.covers(file.path) else { return nil }
                var found: SaveCheck? = nil
                for value in values where Glob.key(clue.key, value.key) {
                    let check = SaveCheck(value: value.number, text: value.text, met: clue.met(by: value))
                    if check.met { return check }
                    if found == nil || (check.value ?? -.infinity) > (found?.value ?? -.infinity) { found = check }
                }
                return found
            }
            for award in mine {
                guard let clues = award.clues, let last = clues.last else { continue }
                if clues.count == 2 {
                    let mark = award.id + "|" + file.path
                    if best(clues[0])?.met == true {
                        if !set.begun.contains(mark) { set.begun.append(mark) }
                        continue
                    }
                    let near = clues[1].beside.map { file.path.split(separator: "/").dropLast().joined(separator: "/") + "/" + $0 + "/" }
                    guard set.begun.contains(mark) || near.map({ n in files.contains { $0.path.hasPrefix(n) } }) == true else { continue }
                }
                guard let check = best(last) else { continue }
                if let old = out[award.id], old.met || !check.met && (old.value ?? 0) >= (check.value ?? 0) { continue }
                out[award.id] = check
            }
        }
        return out
    }

    // MARK: What the game says

    private static let good = ["unlock", "earn", "award", "complet", "granted", "achieved", "reached", "setachievement", "got ", "received"]
    private static let bad = ["fail", "error", "cannot", "can't", "could not", "couldn't", "unable", "not ", "n't ", "false", "count", "invalid", "missing", "skip", "checking", "would "]

    /// Which achievements the lines of a game's log say were reached.
    static func heard(_ text: String, _ awards: [GameAward]) -> Set<String> {
        var out = Set<String>()
        let names = awards.map { (id: $0.id, words: [plain($0.id), plain($0.title)].filter { $0.count >= 4 }) }
        for line in text.split(whereSeparator: \.isNewline) where line.count < 600 {
            let low = line.lowercased()
            guard low.contains("achiev") || low.contains("trophy") else { continue }
            let squashed = plain(low)
            // The longest name that fits, so "Collector" isn't taken for "Coin Collector"
            guard let hit = names.compactMap({ n in n.words.filter(squashed.contains).map(\.count).max().map { (n.id, $0) } }).max(by: { $0.1 < $1.1 }),
                  let award = awards.first(where: { $0.id == hit.0 }) else { continue }
            // Its own name doesn't count as a word about it
            var about = low
            for name in [award.id.lowercased(), award.title.lowercased()] { about = about.replacingOccurrences(of: name, with: "") }
            if good.contains(where: about.contains), !bad.contains(where: about.contains) { out.insert(award.id) }
        }
        return out
    }

    /// Reads the logs a game keeps in its folder, if they changed since last time.
    static func listen(_ awards: [GameAward], in folder: URL, since: Double = 0) -> Set<String> {
        var out = Set<String>()
        for file in SaveReader.candidates(in: folder, seconds: 1.5) where file.changed >= since && file.size < 8_000_000 {
            let name = file.path.lowercased()
            guard name.hasSuffix(".log") || name.hasSuffix("log.txt") || name.hasSuffix(".jsonl") && name.contains("achiev"),
                  let data = try? Data(contentsOf: file.url) else { continue }
            out.formUnion(heard(String(decoding: data, as: UTF8.self), awards))
        }
        return out
    }

    // MARK: Finding the clues by itself

    /// Fills in the clues that a game's saves make clear. Returns whether anything was added.
    @discardableResult
    static func match(_ set: inout AwardSet, with scan: SaveScan) -> Bool {
        let before = set
        let files = scan.files.filter { file in !["setting", "config", "option", "pref"].contains { file.path.lowercased().contains($0) } }
        // A list the game keeps of its own, with the achievements' names in it
        for file in files {
            for value in file.values {
                let path = plain(file.path + "/" + value.key)
                let keeps = path.contains("achiev") || path.contains("trophy") || path.contains("trophies") || path.contains("unlocked")
                let parts = Swift.Set(value.key.split(separator: "/").map { plain(String($0)) })
                for i in set.awards.indices where set.awards[i].clues == nil {
                    let award = set.awards[i], short = plain(award.id), long = plain(award.title)
                    let named = short.count >= 5 && parts.contains(short) || keeps && long.count >= 4 && parts.contains(long)
                    if named, ["true", "false"].contains(value.text) {
                        set.awards[i].clues = [AwardClue(file: pattern(file.path), key: value.key, test: .equals, text: "true")]
                    } else if keeps, value.number == nil, !value.text.isEmpty, [short, long].contains(plain(value.text)) {
                        set.speaks = true
                        if !set.got.contains(award.id) { set.got.append(award.id) }
                    }
                }
            }
        }
        // A number to reach, like "Attain a net worth of $100,000"
        for i in set.awards.indices where set.awards[i].clues == nil && set.byHand != true {
            guard let goal = goal(of: set.awards[i]) else { continue }
            var fits: [(AwardClue, Int)] = []
            for file in files {
                for value in file.values where value.number != nil && !["true", "false"].contains(value.text) {
                    guard let words = meaning(value.key, goal.words) else { continue }
                    let clue = AwardClue(file: pattern(file.path), key: value.key, number: goal.number)
                    if !fits.contains(where: { $0.0 == clue }) { fits.append((clue, words)) }
                }
            }
            // Two different values that both fit leave it open which one is meant
            let most = fits.map(\.1).max() ?? 0
            let best = fits.filter { $0.1 == most }
            if most > 0, Swift.Set(best.map(\.0.key)).count == 1 { set.awards[i].clues = [best[0].0] }
        }
        return set != before
    }

    /// The same file in every slot: saves/slot1.json is slot*.json.
    private static func pattern(_ path: String) -> String {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        return name.replacingOccurrences(of: "[0-9]+", with: "*", options: .regularExpression)
    }

    private static let conditions = ["in one", "in a single", "single", "without", "within", "under", "in a row", "less than", "fewer", "second", "minute", "hour", "before",
                                     "while", "using", "only", "difficulty", "hard", "at once", "same time", "no more", "exactly", "consecutive", "combo", "streak", "percent", "each", "every", "co-op", "online"]
    private static let sums: [String: Double] = ["k": 1_000, "thousand": 1_000, "m": 1_000_000, "million": 1_000_000, "billion": 1_000_000_000]

    /// The one number an achievement asks for, and the words around it. nil when there's more to it than that.
    static func goal(of award: GameAward) -> (number: Double, words: Swift.Set<String>)? {
        let text = award.note.lowercased()
        let spaced = " " + text   // at the start of a word, so "reach" isn't "each"
        guard !text.isEmpty, !conditions.contains(where: { spaced.contains(" " + $0) }), !text.contains("%") else { return nil }
        let pattern = try! NSRegularExpression(pattern: "([0-9][0-9,]*(?:\\.[0-9]+)?)\\s*(k|m|thousand|million|billion)?\\b")
        let hits = pattern.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard hits.count == 1, let hit = hits.first, let digits = Range(hit.range(at: 1), in: text),
              var number = Double(text[digits].replacingOccurrences(of: ",", with: "")) else { return nil }
        if let unit = Range(hit.range(at: 2), in: text) { number *= sums[String(text[unit])] ?? 1 }
        guard number >= 2 else { return nil }
        let words = text.components(separatedBy: CharacterSet.letters.inverted).filter { $0.count >= 2 }
        var all = Swift.Set(words.map(stem))
        for (a, b) in zip(words, words.dropFirst()) { all.insert(stem(a + b)) }   // "net worth" is Networth in the save
        return (number, all)
    }

    static func stem(_ word: String) -> String {
        for end in ["ies", "ing", "ed", "es", "s"] where word.count > end.count + 2 && word.hasSuffix(end) {
            return String(word.dropLast(end.count)) + (end == "ies" ? "y" : "")
        }
        return word
    }

    private static let filler: Swift.Set<String> = ["total", "count", "number", "amount", "num", "current", "lifetime", "all", "overall", "player", "stat", "stats", "value", "data",
                                                    "save", "saves", "profile", "progress", "game", "global", "state", "info", "main", "general", "statistics", "slot", "m", "the", "of"]

    private static func words(_ name: String) -> [String] {
        PlayText.spaced(name).lowercased().components(separatedBy: CharacterSet.letters.inverted).filter { !$0.isEmpty && !filler.contains($0) }
    }

    /// How many words of a value's name are in the goal. nil unless every one of them is, and what it's inside says nothing else.
    private static func meaning(_ key: String, _ goal: Swift.Set<String>) -> Int? {
        let parts = key.split(separator: "/").map(String.init)
        guard let last = parts.last, parts.count <= 4 else { return nil }
        let mine = words(last)
        guard !mine.isEmpty, mine.joined().count >= 3, mine.allSatisfy({ goal.contains(stem($0)) }) || goal.contains(stem(mine.joined())) else { return nil }
        for part in parts.dropLast() where !words(part).allSatisfy({ goal.contains(stem($0)) }) { return nil }
        return mine.count
    }

    // MARK: Goals from the save, for games without a list

    private static let worth: [(word: String, name: String, icon: String)] = [
        ("money", "Money", "$"), ("cash", "Cash", "$"), ("gold", "Gold", "$"), ("coin", "Coins", "$"), ("networth", "Net worth", "$"), ("balance", "Balance", "$"),
        ("level", "Level", ""), ("rank", "Rank", ""), ("highscore", "High score", ""), ("score", "Score", ""), ("star", "Stars", ""), ("gem", "Gems", ""),
        ("win", "Wins", ""), ("victory", "Victories", ""), ("kill", "Kills", ""), ("ring", "Rings", ""), ("medal", "Medals", ""), ("day", "Days", "")
    ]

    /// A few things worth reaching, from the numbers in a save. Only ones with a plain name, and each starts past where you are.
    static func goals(from scan: SaveScan) -> [GameAward] {
        var out: [GameAward] = [], used = Swift.Set<String>()
        for file in scan.files where !["setting", "config", "option", "pref"].contains(where: { file.path.lowercased().contains($0) }) {
            for value in file.values {
                guard let now = value.number, now >= 0, now < 1e12, !["true", "false"].contains(value.text) else { continue }
                let parts = value.key.split(separator: "/").map(String.init)
                guard let last = parts.last, parts.count <= 3, parts.dropLast().allSatisfy({ words($0).isEmpty }) else { continue }
                let plainName = stem(words(last).joined())
                guard let kind = worth.first(where: { $0.word == plainName }), used.insert(kind.word).inserted else { continue }
                for (step, number) in ladder(now).enumerated() {
                    out.append(GameAward(id: "\(kind.word)-\(Int(number))", title: kind.name + " " + PlayText.number(number),
                                         note: "Get \(kind.name.lowercased()) to \(kind.icon)\(PlayText.number(number))", share: [50, 30, 20, 5][step], made: true,
                                         clues: [AwardClue(file: pattern(file.path), key: value.key, number: number)]))
                }
                if used.count >= 5 { return out }
            }
        }
        return out
    }

    /// Four round numbers past this one: 42 gives 50, 100, 500 and 1,000.
    static func ladder(_ now: Double) -> [Double] {
        var out: [Double] = [], size = 1.0
        while out.count < 2, size < 1e15 {
            for step in [1.0, 2.5, 5] where step * size > now && step * size >= 5 && (step != 2.5 || size >= 10) && out.count < 2 { out.append(step * size) }
            size *= 10
        }
        guard out.count == 2 else { return [] }
        return [out[0], out[1], out[0] * 10, out[1] * 10].sorted()
    }

    // MARK: Games that are already worked out

    /// Games whose saves have been looked at by hand, by name. The names and pictures still come from Steam when it answers.
    static func known(_ title: String) -> AwardSet? {
        guard ["schedulei", "schedule1"].contains(plain(title)) else { return nil }
        let tutorial = "TutorialProgress"
        func worth(_ number: Double) -> [AwardClue] { [AwardClue(file: "Money.json", key: "Networth", number: number, skip: tutorial)] }
        func quest(_ name: String) -> [AwardClue] { [AwardClue(file: "Quests.json", key: "Quests/\(name)/State", test: .equals, number: 2, skip: tutorial)] }
        // Saves/…/SaveGame_1. Its TutorialProgress folder holds a small save of its own, which never counts.
        return AwardSet(source: .steam, name: "Schedule I", app: 3164500, awards: [
            GameAward(id: "COMPLETE_PROLOGUE", title: "Left in the Dust", note: "Finish the prologue", share: 70.8, clues: [
                AwardClue(file: "SaveGame_*/Metadata.json", key: "PlayTutorial", test: .equals, text: "true"),
                AwardClue(file: "SaveGame_*/Metadata.json", key: "PlayTutorial", test: .equals, text: "false", beside: tutorial)]),
            GameAward(id: "RV_DESTROYED", title: "Welcome to Hyland Point", note: "Run into an unexpected setback", share: 95.8, clues: quest("Welcome to Hyland Point")),
            GameAward(id: "DEALER_RECRUITED", title: "Dodgy Dealing", note: "Recruit your first dealer", share: 88.1, clues: [
                AwardClue(file: "NPCs.json|NPC.json|DealerData.json", key: "*/Recruited", test: .equals, text: "true", skip: tutorial)]),
            GameAward(id: "MASTER_CHEF", title: "Master Chef", note: "Make a product worth at least $100", share: 57.6),
            GameAward(id: "BUSINESSMAN", title: "Businessman", note: "Reach a net worth of $100,000", share: 54.4, clues: worth(100_000)),
            GameAward(id: "BIGWIG", title: "Bigwig", note: "Reach a net worth of $1,000,000", share: 12.9, clues: worth(1_000_000)),
            GameAward(id: "MAGNATE", title: "Magnate", note: "Reach a net worth of $10,000,000", share: 5.7, clues: worth(10_000_000)),
            GameAward(id: "UPSTANDING_CITIZEN", title: "Upstanding Citizen", note: "Put 500 pieces of trash in the Cash for Trash machines", share: 13.7, clues: [
                AwardClue(file: "Variables.json", key: "Variables/TrashRecycled/Value", number: 500, skip: tutorial)]),
            GameAward(id: "ROLLING_IN_STYLE", title: "Rolling in Style", note: "Buy a golden skateboard", share: 51.8, clues: [
                AwardClue(file: "Inventory.json|Properties/*.json|Businesses/*.json|OwnedVehicles.json", key: "*/ID", test: .equals, text: "goldenskateboard", skip: tutorial)]),
            GameAward(id: "LONG_ARM_OF_THE_LAW", title: "The Long Arm of the Law", note: "Get arrested", share: 74.1),
            GameAward(id: "INDIAN_DEALER", title: "Indian Dealer", note: "Sell something to a customer, then pickpocket it back", share: 37.7),
            GameAward(id: "URBAN_ARTIST", title: "Urban Artist", note: "Spray 25 surfaces in one save", share: 6.5),
            GameAward(id: "FINISHING_THE_JOB", title: "Finishing the Job", note: "Defeat the Benzies family", share: 11.2, secret: true, clues: quest("Finishing the Job"))
        ], byHand: true)
    }

    // MARK: What Steam answers

    private struct Answer: Decodable {
        struct Response: Decodable { let achievements: [Entry]? }
        struct Entry: Decodable {
            let internal_name: String?, localized_name: String?, localized_desc: String?, icon: String?
            let hidden: Bool?, archived: Bool?
            let player_percent_unlocked: String?
        }
        let response: Response
    }

    /// Where Steam lists a game's achievements. It needs no account.
    static func steamList(_ app: Int) -> URL? { URL(string: "https://api.steampowered.com/IPlayerService/GetGameAchievements/v1/?appid=\(app)&language=english") }

    /// The list in Steam's answer. nil when it isn't one.
    static func read(_ data: Data, app: Int, name: String, now: Double = Date().timeIntervalSince1970) -> AwardSet? {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        let awards = (answer.response.achievements ?? []).compactMap { entry -> GameAward? in
            guard let id = entry.internal_name, !id.isEmpty, entry.archived != true,
                  let title = entry.localized_name?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { return nil }
            let picture = entry.icon.flatMap { $0.isEmpty ? nil : $0.hasPrefix("https://") ? $0 : "https://cdn.cloudflare.steamstatic.com/steamcommunity/public/images/apps/\(app)/\($0)" }
            return GameAward(id: id, title: title, note: entry.localized_desc?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "", icon: picture,
                             share: entry.player_percent_unlocked.flatMap(Double.init), secret: entry.hidden == true ? true : nil)
        }
        return AwardSet(source: awards.isEmpty ? .none : .steam, name: name, app: app, awards: awards, looked: now)
    }

    // MARK: All of it together

    struct Look {
        var set: AwardSet
        var checks: [String: SaveCheck] = [:]   // by the launcher's id for it
    }

    /// Everything a game's folder says right now. With `learn`, it also works out which values show which achievement, and
    /// sets goals from the save when there's nothing else to show.
    /// `since` leaves out logs that haven't changed from then on.
    static func look(_ old: AwardSet, game: String, in folder: URL, learn: Bool, since: Double = 0) -> Look {
        var set = old
        if learn, set.awards.isEmpty || set.awards.contains(where: { $0.clues == nil }) {
            let scan = SaveReader.scan(folder)
            match(&set, with: scan)
            if set.listed.isEmpty {
                let goals = goals(from: scan)
                if !goals.isEmpty { set.awards += goals; if set.source == .none { set.source = .save } }
            }
        }
        if !set.awards.isEmpty {
            let heard = listen(set.awards, in: folder, since: since)
            if !heard.isEmpty { set.speaks = true }
            for id in heard.sorted() where !set.got.contains(id) { set.got.append(id) }
        }
        var look = Look(set: set)
        for (id, check) in Self.check(&look.set, in: folder) { look.checks[Self.id(game, id)] = check }
        for id in set.got { look.checks[Self.id(game, id)] = SaveCheck(value: nil, text: "", met: true) }
        return look
    }

    /// Puts what Steam says beside what's already known, matched by title. Clues, and what was reached, stay.
    static func merge(_ old: AwardSet?, _ new: AwardSet) -> AwardSet {
        guard let old else { return new }
        var out = old
        out.source = .steam; out.name = new.name; out.app = new.app; out.looked = new.looked
        for award in new.awards {
            if let i = out.awards.firstIndex(where: { $0.id == award.id || plain($0.title) == plain(award.title) }) {
                let was = out.awards[i]
                out.awards[i].icon = award.icon ?? was.icon
                out.awards[i].share = award.share ?? was.share
                out.awards[i].secret = award.secret
                if was.id != award.id {
                    // The game's own name for it is the one its log uses, so what's stored under the other one moves over
                    out.awards[i].id = award.id
                    out.got = out.got.map { $0 == was.id ? award.id : $0 }
                    out.begun = out.begun.map { $0.hasPrefix(was.id + "|") ? award.id + $0.dropFirst(was.id.count) : $0 }
                }
            } else { out.awards.append(award) }
        }
        return out
    }
}
