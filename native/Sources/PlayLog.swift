import Foundation

// MARK: - Playtime
// Plain logic with no screens or phone features in it, so it can be tested anywhere.

/// One stretch of time in a game.
struct PlaySession: Codable, Identifiable, Equatable {
    var id = UUID().uuidString
    var game: String          // the game's id, or empty when it isn't known which game it was
    var start: Double         // seconds since 1970
    var end: Double
    var exact: Bool           // timed by the Focus signal; otherwise worked out when the launcher came back

    var length: Double { max(0, end - start) }
}

/// The game last opened from the launcher.
struct OpenedGame: Codable, Equatable {
    var game: String
    var at: Double
    var awake: Double         // how long the phone had been awake since it started
    var counted = false       // whether its time has been added up
}

/// Time in a game, with breaks of a few minutes counted as one go.
struct Sitting: Equatable {
    var start: Double
    var end: Double
    var length: Double        // time actually played, without the breaks
}

struct Unlock: Codable, Equatable {
    var at: Double
    var seen = false
}

/// Everything about playtime and achievements that's saved.
struct PlayLog: Codable, Equatable {
    var sessions: [PlaySession] = []
    var earlier: [String: Double] = [:]     // seconds played before the launcher kept time, typed in, by game
    var names: [String: String] = [:]       // game titles, so time stays named after a game is deleted
    var opened: OpenedGame? = nil
    var running: FocusSignal? = nil         // the signal that a game opened, while it's still open
    var signals: [FocusSignal] = []         // heard but not added up yet
    var lastSignal: FocusSignal? = nil      // the newest one ever heard
    var heard: [String] = []                // the last signals' ids, so one is never added up twice
    var signalCount = 0
    var onCount = 0                         // how many of them said a game opened
    var lastOff: FocusSignal? = nil         // the newest one for leaving a game
    var blind = false                       // the extension couldn't take back the app's pop-ups last time
    var custom: [Achievement] = []
    var unlocked: [String: Unlock] = [:]
    var ticked: [String] = []               // achievements ticked off by hand

    init() {}

    /// Anything missing or unreadable falls back to empty, so one bad part never loses the rest.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ fallback: T) -> T {
            ((try? c.decodeIfPresent(T.self, forKey: key)) ?? nil) ?? fallback
        }
        sessions = read(.sessions, [])
        earlier = read(.earlier, [:])
        names = read(.names, [:])
        opened = (try? c.decodeIfPresent(OpenedGame.self, forKey: .opened)) ?? nil
        running = (try? c.decodeIfPresent(FocusSignal.self, forKey: .running)) ?? nil
        signals = read(.signals, [])
        lastSignal = (try? c.decodeIfPresent(FocusSignal.self, forKey: .lastSignal)) ?? nil
        heard = read(.heard, [])
        signalCount = read(.signalCount, 0)
        onCount = read(.onCount, 0)
        lastOff = (try? c.decodeIfPresent(FocusSignal.self, forKey: .lastOff)) ?? nil
        blind = read(.blind, false)
        custom = read(.custom, [])
        unlocked = read(.unlocked, [:])
        ticked = read(.ticked, [])
    }

    // MARK: Adding up time

    /// What's known when time gets added up.
    struct Moment {
        var now: Double
        var awake: Double
        var back: Bool                                               // the launcher is in front, so no game is
        var changed: (Double, Double) -> String? = { _, _ in nil }   // the one game whose files changed in that stretch
        var newest: (String) -> Double? = { _ in nil }               // when a game's files last changed
    }

    static let shortest: Double = 15          // shorter than this was a misfire, not playing
    static let shortestEstimate: Double = 60
    static let gap: Double = 300              // a break shorter than this is still the same sitting

    /// A new signal, from the app or its extension.
    mutating func hear(_ list: [FocusSignal]) {
        var known = Set(heard)
        let new = list.filter { known.insert($0.id).inserted }
        guard !new.isEmpty else { return }
        signals += new
        heard = Array((heard + new.map(\.id)).suffix(80))
        signalCount += new.count
        onCount += new.filter(\.on).count
        if let newest = new.max(by: { $0.at < $1.at }), newest.at >= (lastSignal?.at ?? 0) { lastSignal = newest }
        for off in new.filter({ !$0.on }).sorted(by: { $0.at < $1.at }) where off.at >= (lastOff?.at ?? 0) {
            lastOff = off
            if off.by == "extension" { blind = !off.tidied }
        }
    }

    /// Whether the Focus has been heard turning both on and off, so timing is exact.
    var focusWorks: Bool { onCount > 0 && lastOff != nil }

    /// Whether the filter was added but its switch was left off, so games opening are never heard.
    var switchLeftOff: Bool { onCount == 0 && signalCount > 1 }

    /// Whether a game's latest time is only a guess although exact timing works, so it's probably missing from the Focus.
    func missingFromFocus(_ game: String) -> Bool {
        guard focusWorks, let last = sessions.last(where: { $0.game == game }), !last.exact else { return false }
        return last.start > (sessions.first { $0.exact }?.start ?? .infinity)
    }

    /// Whether pop-ups set to appear while playing are sure to be taken back when the game closes.
    var canCancelPops: Bool { focusWorks && !blind }

    /// Whether word that the game closed is probably still on its way.
    var expectsSignal: Bool {
        if stillOn { return true }
        guard signalCount > 0, let o = opened, !o.counted else { return false }
        return !signals.contains { $0.at >= o.at - 1 }
    }

    // MARK: Fixing it up by hand

    /// Says which game a stretch was, or removes it when it wasn't one.
    mutating func assign(_ session: String, to game: String?) {
        guard let i = sessions.firstIndex(where: { $0.id == session }) else { return }
        if let game { sessions[i].game = game } else { sessions.remove(at: i) }
    }

    /// Changes how long a stretch was. nil removes it.
    mutating func setLength(_ session: String, minutes: Double?) {
        guard let i = sessions.firstIndex(where: { $0.id == session }) else { return }
        if let minutes, minutes > 0 { sessions[i].end = sessions[i].start + minutes * 60 } else { sessions.remove(at: i) }
    }

    /// Adds another copy's times and achievements to this one, without counting anything twice.
    mutating func merge(_ other: PlayLog) {
        let known = Set(sessions.map(\.id))
        sessions = (sessions + other.sessions.filter { !known.contains($0.id) }).sorted { $0.start < $1.start }
        earlier.merge(other.earlier) { max($0, $1) }
        names.merge(other.names) { mine, _ in mine }
        let mine = Set(custom.map(\.id))
        custom += other.custom.filter { !mine.contains($0.id) }
        unlocked.merge(other.unlocked) { $0.at <= $1.at ? $0 : $1 }
        ticked += other.ticked.filter { !ticked.contains($0) }
    }

    /// The games whose folders are worth looking at before adding up: just the one opened from here when that's
    /// all there is to go on, or all of them when a signal came that doesn't match it.
    func filesNeeded(_ linked: [String]) -> [String] {
        let ons = (running.map { [$0] } ?? []) + Self.tidy(signals).filter(\.on)
        let strays = ons.contains { s in
            guard let o = opened else { return true }
            return s.at < o.at - 3 || s.at > o.at + 20
        }
        if strays { return linked }
        if let o = opened, !o.counted, linked.contains(o.game) { return [o.game] }
        return []
    }

    /// Whether the phone says a game is still open, going by the signals so far.
    var stillOn: Bool {
        if let last = Self.tidy(signals).last { return last.on }
        return running != nil
    }

    /// Turns the signals, or failing those the time you were away, into sessions. Returns the new ones.
    @discardableResult
    mutating func settle(_ m: Moment) -> [PlaySession] {
        var made: [PlaySession] = []
        var start = running
        for s in Self.tidy(signals) {
            if s.on {
                // Two in a row means the one in between, when you left, went missing
                if let r = start { finish(r, at: s.at, awake: s.awake, sure: false, m, &made) }
                start = fromGame(s) ? s : nil
            } else if let r = start {
                finish(r, at: s.at, awake: s.awake, sure: true, m, &made)
                start = nil
            } else if let o = opened, !o.counted, s.at - o.at >= Self.shortest, s.at - o.at < 24 * 3600 {
                // The first signal went missing, but the game was opened from here
                add(o.game, from: o.at, to: s.at, exact: true, &made)
                opened?.counted = true
            } else if let i = sessions.indices.last, !sessions[i].exact, abs(sessions[i].end - s.at) < 15,
                      s.at > sessions[i].start {
                // You were back here before the signal was, so the time was an estimate. Now it's certain.
                sessions[i].end = min(sessions[i].end, s.at)
                sessions[i].exact = true
            }
        }
        signals = []
        if m.back {
            if let r = start {
                finish(r, at: m.now, awake: m.awake, sure: false, m, &made)
                start = nil
            }
            if let o = opened, !o.counted {
                let length = estimate(o, m)
                if length >= Self.shortestEstimate { add(o.game, from: o.at, to: o.at + length, exact: false, &made) }
                opened?.counted = true
            }
        }
        running = start
        sessions += made
        if !made.isEmpty { sessions.sort { $0.start < $1.start } }
        return made
    }

    /// Without a signal: from when the game opened until now, leaving out time the phone was asleep,
    /// and not long past the last time the game's own files changed.
    private func estimate(_ o: OpenedGame, _ m: Moment) -> Double {
        guess(o.game, from: o.at, awake: o.awake, until: m.now, awake: m.awake, m)
    }

    private func guess(_ game: String, from start: Double, awake before: Double, until end: Double, awake after: Double,
                       _ m: Moment) -> Double {
        var length = max(0, end - start)
        if after >= before {
            length = min(length, after - before)
        } else {
            length = min(length, 2 * 3600)   // the phone was restarted, so how long it was awake isn't known
        }
        if let change = m.newest(game), change > start, change < start + length {
            length = min(length, change - start + 900)
        }
        return length
    }

    /// Ends a stretch that began with a signal.
    private mutating func finish(_ on: FocusSignal, at end: Double, awake: Double, sure: Bool, _ m: Moment,
                                 _ made: inout [PlaySession]) {
        let game = which(from: on.at, to: end, m, made)
        let stop = sure ? end : on.at + guess(game, from: on.at, awake: on.awake, until: end, awake: awake, m)
        add(game, from: on.at, to: stop, exact: sure, &made)
        if game == opened?.game { opened?.counted = true }
    }

    private func add(_ game: String, from start: Double, to end: Double, exact: Bool, _ made: inout [PlaySession]) {
        // Only one game can be played at a time, so time that's already counted isn't counted again
        var start = start
        for s in sessions.suffix(30) + made where s.start <= start && s.end > start { start = s.end }
        guard end - start >= Self.shortest else { return }
        // The game host's own times win where it saw the same stretch
        let hosted = sessions.filter { $0.hosted && $0.start < end && $0.end > start }
        guard hosted.isEmpty else {
            made += Hosted.rest(of: start, to: end, without: hosted).map { PlaySession(game: game, start: $0.0, end: $0.1, exact: exact) }
            return
        }
        made.append(PlaySession(game: game, start: start, end: end, exact: exact))
    }

    /// Whether a signal is about a game, not the Focus being switched on by hand while the launcher is open.
    private func fromGame(_ s: FocusSignal) -> Bool {
        guard s.front else { return true }
        guard let o = opened else { return false }
        return s.at >= o.at - 3 && s.at <= o.at + 20
    }

    /// Works out which game a stretch was: the one just opened from here, the one whose files changed,
    /// or the one you were in a few minutes ago. Empty when none of those fit, so the launcher can ask.
    private func which(from start: Double, to end: Double, _ m: Moment, _ made: [PlaySession]) -> String {
        if let o = opened, start >= o.at - 3, start <= o.at + 20 || (!o.counted && start - o.at < 3600) { return o.game }
        if let g = m.changed(start, end) { return g }
        if let last = (made.last { !$0.game.isEmpty }) ?? (sessions.last { !$0.game.isEmpty }),
           start >= last.end - 5, start - last.end < 1200 {
            return last.game
        }
        return ""
    }

    /// In order, without the same signal twice when both the app and its extension heard it.
    static func tidy(_ signals: [FocusSignal]) -> [FocusSignal] {
        var out: [FocusSignal] = []
        for s in signals.sorted(by: { $0.at < $1.at }) {
            if let last = out.last, last.on == s.on, s.at - last.at < 3 { continue }
            out.append(s)
        }
        return out
    }

    // MARK: Totals

    /// Seconds in one game, or in every game when it's nil, with the hours typed in for before.
    func total(_ game: String?) -> Double {
        if let game {
            return sessions.reduce(0) { $1.game == game ? $0 + $1.length : $0 } + (earlier[game] ?? 0)
        }
        return sessions.reduce(0) { $0 + $1.length } + earlier.values.reduce(0, +)
    }

    /// Sessions joined up into goes, in order. nil means every game together.
    func sittings(_ game: String?) -> [Sitting] {
        var out: [Sitting] = []
        for s in sessions where game == nil || s.game == game {
            if let last = out.last, s.start - last.end < Self.gap {
                out[out.count - 1].end = max(last.end, s.end)
                out[out.count - 1].length += s.length
            } else {
                out.append(Sitting(start: s.start, end: s.end, length: s.length))
            }
        }
        return out
    }

    /// Seconds played on each day, splitting time that runs past midnight.
    func byDay(_ game: String? = nil, calendar: Calendar = .current) -> [Date: Double] {
        var out: [Date: Double] = [:]
        for s in sessions where game == nil || s.game == game {
            var from = s.start
            while from < s.end {
                let day = calendar.startOfDay(for: Date(timeIntervalSince1970: from))
                let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86400)
                let to = min(s.end, next.timeIntervalSince1970)
                guard to > from else { break }
                out[day, default: 0] += to - from
                from = to
            }
        }
        return out
    }

    func today(_ now: Date = Date(), calendar: Calendar = .current) -> Double {
        byDay(calendar: calendar)[calendar.startOfDay(for: now)] ?? 0
    }

    struct Day: Identifiable, Equatable {
        var date: Date
        var seconds: Double
        var id: Date { date }
    }

    /// The last few days up to today, including the ones with no time.
    func lastDays(_ count: Int, game: String? = nil, now: Date = Date(), calendar: Calendar = .current) -> [Day] {
        let days = byDay(game, calendar: calendar)
        let today = calendar.startOfDay(for: now)
        return (0..<count).reversed().map { back in
            let date = calendar.date(byAdding: .day, value: -back, to: today) ?? today
            return Day(date: date, seconds: days[calendar.startOfDay(for: date)] ?? 0)
        }
    }

    /// The days with at least a minute of play.
    func days(_ game: String? = nil, calendar: Calendar = .current) -> [Date] {
        byDay(game, calendar: calendar).filter { $0.value >= 60 }.keys.sorted()
    }

    /// The most days in a row with some play, ever and up to now.
    func streak(_ game: String? = nil, now: Date = Date(), calendar: Calendar = .current) -> (best: Int, current: Int) {
        let list = days(game, calendar: calendar)
        guard var last = list.first else { return (0, 0) }
        var run = 1, best = 1
        for day in list.dropFirst() {
            let gap = calendar.dateComponents([.day], from: last, to: day).day ?? 0
            run = gap == 1 ? run + 1 : 1
            best = max(best, run)
            last = day
        }
        let since = calendar.dateComponents([.day], from: last, to: calendar.startOfDay(for: now)).day ?? 99
        return (best, since <= 1 ? run : 0)
    }

    /// The games with any time, most played first.
    func ranking() -> [(game: String, seconds: Double)] {
        var out = earlier.filter { $0.value > 0 }
        for s in sessions where !s.game.isEmpty { out[s.game, default: 0] += s.length }
        return out.map { (game: $0.key, seconds: $0.value) }.sorted {
            $0.seconds == $1.seconds ? $0.game < $1.game : $0.seconds > $1.seconds
        }
    }

    /// Stretches where it isn't known which game it was, newest first.
    var unknown: [PlaySession] { sessions.filter { $0.game.isEmpty }.reversed() }

    /// Time played between two hours of the day, like midnight to 5, on the best day.
    func most(from first: Int, to last: Int, calendar: Calendar = .current) -> Double {
        var best: [Date: Double] = [:]
        for s in sessions {
            var day = calendar.startOfDay(for: Date(timeIntervalSince1970: s.start))
            while day.timeIntervalSince1970 < s.end {
                if let a = calendar.date(bySettingHour: first, minute: 0, second: 0, of: day),
                   let b = calendar.date(bySettingHour: last, minute: 0, second: 0, of: day) {
                    let overlap = min(s.end, b.timeIntervalSince1970) - max(s.start, a.timeIntervalSince1970)
                    if overlap > 0 { best[day, default: 0] += overlap }
                }
                guard let next = calendar.date(byAdding: .day, value: 1, to: day), next > day else { break }
                day = next
            }
        }
        return best.values.max() ?? 0
    }
}

// MARK: - Words

enum PlayText {
    /// "45 min", "3 h 5 min", "124 h"
    static func length(_ seconds: Double) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded(.down))
        if minutes < 1 { return "under a minute" }
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        if h >= 100 || m == 0 { return "\(h) h" }
        return "\(h) h \(m) min"
    }

    /// Names from save files, made readable: "OnlineBalance" is "Online Balance", "m_maxHP" is "Max HP"
    static func spaced(_ name: String) -> String {
        var text = name.hasPrefix("m_") ? String(name.dropFirst(2)) : name
        text = text.replacingOccurrences(of: "_", with: " ")
        let letters = Array(text)
        var out = ""
        for (i, c) in letters.enumerated() {
            if i > 0, c.isUppercase {
                let before = letters[i - 1]
                let after = i + 1 < letters.count ? letters[i + 1] : " "
                if before.isLowercase || before.isNumber || (before.isUppercase && after.isLowercase) { out.append(" ") }
            }
            out.append(c)
        }
        let words = out.split(separator: " ").joined(separator: " ")
        guard let first = words.first else { return name }
        return first.uppercased() + words.dropFirst()
    }

    /// Reads a number someone typed: "12", "2.5", "2,5", "100,000"
    static func typed(_ text: String) -> Double? {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: " ", with: "")
        guard !t.isEmpty else { return nil }
        let groups = t.split(separator: ",", omittingEmptySubsequences: false)
        if groups.count > 2 || t.contains(".") || (groups.count == 2 && groups[1].count == 3 && groups[0] != "0") {
            t = t.replacingOccurrences(of: ",", with: "")
        } else {
            t = t.replacingOccurrences(of: ",", with: ".")
        }
        guard let n = Double(t), n.isFinite else { return nil }
        return n
    }

    /// A plain number: "3", "2.5", "12,500"
    static func number(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        let rounded = (value * 100).rounded() / 100
        var text: String
        if rounded == rounded.rounded(), abs(rounded) < 1e15 {
            text = String(Int64(rounded))
        } else {
            text = String(format: "%.2f", rounded)
            while text.hasSuffix("0") { text.removeLast() }
            if text.hasSuffix(".") { text.removeLast() }
        }
        // Commas between thousands
        let minus = text.hasPrefix("-")
        if minus { text.removeFirst() }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        var whole = ""
        for (i, c) in parts[0].reversed().enumerated() {
            if i > 0 && i % 3 == 0 { whole.append(",") }
            whole.append(c)
        }
        let out = String(whole.reversed()) + (parts.count > 1 ? "." + parts[1] : "")
        return (minus ? "-" : "") + out
    }
}
