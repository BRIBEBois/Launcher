import Foundation

// MARK: - Achievements
// Plain logic, like the playtime, so it can be tested anywhere.

enum Tier: String, Codable, CaseIterable, Identifiable {
    case bronze, silver, gold
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
}

/// A value in a game's save files that an achievement watches.
struct SaveTarget: Codable, Equatable {
    enum Test: String, Codable, CaseIterable, Identifiable {
        case atLeast, atMost, equals, changes
        var id: String { rawValue }
    }

    var file: String              // inside the game's folder, like Saves/SaveGame_1/Money.json
    var key: String               // like OnlineBalance, or Quests/First delivery/State
    var test: Test = .atLeast
    var number: Double = 0
    var text: String = ""         // what it should say, when it's words
    var was: String = ""          // what it said when the achievement was made, for "changes"

    /// The value's own name, without what it's inside.
    var name: String { PlayText.spaced(key.split(separator: "/").last.map(String.init) ?? key) }

    func met(by value: SaveValue) -> Bool {
        switch test {
        case .atLeast: return value.number.map { $0 >= number } ?? false
        case .atMost: return value.number.map { $0 <= number } ?? false
        case .equals:
            if let n = value.number, text.isEmpty { return abs(n - number) < 0.000001 }
            return value.text.compare(text, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        case .changes: return value.text != was
        }
    }
}

/// What a watched value says now.
struct SaveCheck: Equatable {
    var value: Double?
    var text: String
    var met: Bool
}

struct AchievementRule: Codable, Equatable {
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case hours       // total hours
        case session     // hours in one go
        case opens       // times played
        case days        // different days
        case streak      // days in a row
        case games       // different games
        case shelf       // every game in the library
        case night       // between midnight and 5 AM
        case early       // between 5 and 8 AM
        case save        // a value in the save files
        case manual      // ticked off by hand
        case own         // the game's own, found in its save or its log
        var id: String { rawValue }
    }

    var kind: Kind = .hours
    var amount: Double = 1
    var save: SaveTarget? = nil
}

struct Achievement: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var title: String = ""
    var icon: String = "trophy.fill"
    var tier: Tier = .silver
    var game: String? = nil          // nil counts every game together
    var rule = AchievementRule()
    var note: String? = nil          // the player's own description
    var custom = false
    var picture: String? = nil       // the game's own picture for it, online

    /// What to do to unlock it, in words.
    func detail(_ gameTitle: String?) -> String {
        if let note = note?.trimmingCharacters(in: .whitespacesAndNewlines), !note.isEmpty { return note }
        let n = rule.amount
        let count = PlayText.number(n)
        let title = gameTitle ?? "this game"
        let one = game != nil
        switch rule.kind {
        case .hours:
            let time = "\(count) hour\(n == 1 ? "" : "s")"
            return one ? "Play \(title) for \(time)" : "Play for \(time) in total"
        case .session:
            let time = "\(count) hour\(n == 1 ? "" : "s")"
            return one ? "Play \(title) for \(time) in one go" : "Play one game for \(time) in one go"
        case .opens:
            if n == 1 { return one ? "Play \(title)" : "Play any game" }
            return one ? "Play \(title) \(count) times" : "Play \(count) times"
        case .days:
            return "Play \(one ? title + " " : "")on \(count) different day\(n == 1 ? "" : "s")"
        case .streak:
            return "Play \(one ? title + " " : "")\(count) days in a row"
        case .games: return "Play \(count) different games"
        case .shelf: return "Play every game in your library"
        case .night: return "Play between midnight and 5 AM"
        case .early: return "Play between 5 and 8 AM"
        case .save:
            guard let s = rule.save else { return "Reach a goal in \(title)" }
            switch s.test {
            case .atLeast: return "Get \(s.name) to \(PlayText.number(s.number)) in \(title)"
            case .atMost: return "Get \(s.name) down to \(PlayText.number(s.number)) in \(title)"
            case .equals: return "Get \(s.name) to \(s.text.isEmpty ? PlayText.number(s.number) : s.text) in \(title)"
            case .changes: return "Change \(s.name) in \(title)"
            }
        case .manual: return one ? "Tick this off yourself in \(title)" : "Tick this off yourself"
        case .own: return one ? "Found in \(title)" : "Found in a game"
        }
    }
}

struct AchievementProgress: Equatable {
    var value: Double
    var goal: Double
    var done: Bool { value >= goal - 0.000001 }
    var fraction: Double { goal > 0 ? min(max(value / goal, 0), 1) : (done ? 1 : 0) }
}

extension Achievement {
    /// The ones every library comes with: some for playing in general, and a set for each game.
    static func builtIn(_ library: [(id: String, title: String)]) -> [Achievement] {
        func all(_ id: String, _ title: String, _ icon: String, _ tier: Tier, _ kind: AchievementRule.Kind,
                 _ amount: Double = 1) -> Achievement {
            Achievement(id: "all:" + id, title: title, icon: icon, tier: tier,
                        rule: AchievementRule(kind: kind, amount: amount))
        }
        var list = [
            all("first", "First Game", "gamecontroller.fill", .bronze, .opens),
            all("hours:1", "Warmed Up", "flame.fill", .bronze, .hours, 1),
            all("hours:10", "Settled In", "sofa.fill", .bronze, .hours, 10),
            all("hours:50", "Dedicated", "star.fill", .silver, .hours, 50),
            all("hours:100", "Hundred Hours", "hourglass", .gold, .hours, 100),
            all("session:3", "Marathon", "figure.run", .silver, .session, 3),
            all("streak:3", "Three in a Row", "calendar", .bronze, .streak, 3),
            all("streak:7", "Full Week", "calendar.badge.checkmark", .silver, .streak, 7),
            all("streak:30", "Full Month", "30.circle.fill", .gold, .streak, 30),
            all("games:3", "Variety", "square.grid.2x2.fill", .bronze, .games, 3)
        ]
        if library.count > 3 { list.append(all("shelf", "Full Shelf", "books.vertical.fill", .silver, .shelf)) }
        list.append(all("night", "Night Owl", "moon.stars.fill", .bronze, .night))
        list.append(all("early", "Early Start", "sunrise.fill", .bronze, .early))
        for game in library { list += forGame(game.id) }
        return list
    }

    static func forGame(_ id: String) -> [Achievement] {
        let steps: [(Double, String, String, Tier)] = [
            (1, "Getting Started", "play.circle.fill", .bronze), (5, "Regular", "bolt.fill", .bronze),
            (10, "Devoted", "heart.fill", .silver), (25, "Veteran", "shield.fill", .silver),
            (50, "Master", "crown.fill", .gold), (100, "Legend", "trophy.fill", .gold)
        ]
        return steps.map { step in
            Achievement(id: "game:\(id):hours:\(Int(step.0))", title: step.1, icon: step.2, tier: step.3, game: id,
                        rule: AchievementRule(kind: .hours, amount: step.0))
        }
    }
}

extension PlayLog {
    /// How far along an achievement is. saves holds what the watched save values say now, by achievement.
    func progress(_ a: Achievement, library: [String], saves: [String: SaveCheck] = [:],
                  calendar: Calendar = .current) -> AchievementProgress {
        let goal = max(a.rule.amount, 0.0001)
        switch a.rule.kind {
        case .hours:
            return AchievementProgress(value: total(a.game) / 3600, goal: goal)
        case .session:
            // In one go means in one game, so without a game it's the longest go in any of them
            let games = a.game.map { [$0] } ?? Array(Set(sessions.map(\.game)))
            let longest = games.flatMap { sittings($0) }.map(\.length).max() ?? 0
            return AchievementProgress(value: longest / 3600, goal: goal)
        case .opens:
            return AchievementProgress(value: Double(sittings(a.game).count), goal: goal)
        case .days:
            return AchievementProgress(value: Double(days(a.game, calendar: calendar).count), goal: goal)
        case .streak:
            return AchievementProgress(value: Double(streak(a.game, calendar: calendar).best), goal: goal)
        case .games:
            return AchievementProgress(value: Double(playedGames().count), goal: goal)
        case .shelf:
            let played = playedGames()
            return AchievementProgress(value: Double(library.filter { played.contains($0) }.count),
                                       goal: Double(max(library.count, 1)))
        case .night:
            return AchievementProgress(value: min(most(from: 0, to: 5, calendar: calendar) / 600, 1), goal: 1)
        case .early:
            return AchievementProgress(value: min(most(from: 5, to: 8, calendar: calendar) / 600, 1), goal: 1)
        case .save:
            guard let check = saves[a.id], let target = a.rule.save else { return AchievementProgress(value: 0, goal: 1) }
            if target.test == .atLeast, target.number > 0, let value = check.value, !check.met {
                return AchievementProgress(value: max(0, min(value, target.number * 0.999)), goal: target.number)
            }
            return AchievementProgress(value: check.met ? 1 : 0, goal: 1)
        case .manual:
            return AchievementProgress(value: ticked.contains(a.id) ? 1 : 0, goal: 1)
        case .own:
            guard let check = saves[a.id] else { return AchievementProgress(value: 0, goal: goal) }
            return AchievementProgress(value: check.met ? goal : max(0, min(check.value ?? 0, goal * 0.999)), goal: goal)
        }
    }

    /// Games with at least five minutes of play.
    func playedGames() -> Set<String> {
        Set(ranking().filter { $0.seconds >= 300 }.map(\.game))
    }

    /// Marks achievements that have just been reached, and returns them.
    mutating func unlockNew(_ list: [Achievement], library: [String], saves: [String: SaveCheck] = [:],
                            now: Double = Date().timeIntervalSince1970, calendar: Calendar = .current) -> [Achievement] {
        var new: [Achievement] = []
        for a in list where unlocked[a.id] == nil {
            guard progress(a, library: library, saves: saves, calendar: calendar).done else { continue }
            unlocked[a.id] = Unlock(at: now)
            new.append(a)
        }
        return new
    }

    /// Time-based achievements that playing this game would unlock soon, and in how many seconds.
    func upcoming(_ list: [Achievement], game: String, now: Double, within: Double = 8 * 3600) -> [(Achievement, Double)] {
        var out: [(Achievement, Double)] = []
        for a in list where unlocked[a.id] == nil && (a.game == nil || a.game == game) {
            let left: Double
            switch a.rule.kind {
            case .hours:
                left = a.rule.amount * 3600 - total(a.game)
            case .session:
                var sofar = 0.0
                if let last = sittings(game).last, now - last.end < Self.gap { sofar = last.length }
                left = a.rule.amount * 3600 - sofar
            default:
                continue
            }
            if left > 5, left <= within { out.append((a, left)) }
        }
        return out.sorted { $0.1 < $1.1 }
    }
}
