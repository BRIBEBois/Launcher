import Foundation

// MARK: - Games that need all the memory there is
// iPhone lets a game beside the launcher use less memory than a game that has the whole app. Small games do better beside
// the launcher, so only the ones that need the room get the whole app: a few that are known to, and any that has run out.

/// A game that ended without being closed.
struct StoppedGame {
    var key: String
    var shown: Bool             // it had been on screen
    var reason: String          // what iPhone or the engine said, if anything
    var used: Double? = nil     // memory it had taken, in bytes
    var left: Double? = nil     // what iPhone would still have given it
    var grew: Double? = nil     // how much more it took in its last second
    var crashed = false         // the engine noted where it went wrong
    var moved = false           // it gets the whole app from now on

    /// iPhone gives no reason when it ends a game for its memory, so this goes by what was left. A game that was still
    /// loading can take the last of it before the next look.
    var ranOut: Bool {
        guard !crashed, reason.isEmpty, let used, used > 1_000_000_000, let left else { return false }
        return left < max(400_000_000, min(2 * (grew ?? 0), 1_500_000_000))
    }

    func words(_ title: String) -> String {
        if !reason.isEmpty { return "\(title) didn't start. \(reason)" }
        if moved { return "\(title) ran out of memory, so from now on it gets the whole app. Press Play to go on from your last save." }
        let what = shown ? "\(title) stopped by itself." : "\(title) stopped while it was starting."
        if crashed, (left ?? .infinity) > 400_000_000 {
            return what + " It crashed. Settings › System › Running Games › How the Last Game Started shows where."
        }
        guard let used, let left else { return what }
        let gigabytes = String(format: "%.1f GB", used / 1_073_741_824)
        return ranOut ? what + " It had used \(gigabytes) and was almost out of memory. Try “Give it the whole app” on its page under Settings › Storage."
                      : what + " It had used \(gigabytes) and had more to spare, so memory wasn't the reason."
    }
}

/// Who gets the whole app. What the player picked always comes first.
struct WholeApps: Codable, Equatable {
    enum Why: String, Codable { case picked, known, ranOut }

    var picked: [String: Bool] = [:]   // set by hand, on or off
    var ranOut: Set<String> = []       // learned here, on this iPhone

    /// Games seen to take about 8 GB on a 12 GB iPhone, by name. Anything else is found out by playing it.
    static let known = ["mario kart world"]

    static func isKnown(_ title: String) -> Bool {
        let plain = String(title.lowercased().unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " })
            .split(separator: " ").joined(separator: " ")
        return known.contains { (" " + plain + " ").contains(" " + $0 + " ") }
    }

    /// Why a game gets the whole app, or nil when it runs beside the launcher. `more` is false on an iPhone where the
    /// whole app would give it nothing extra.
    func why(_ key: String, _ title: String, more: Bool) -> Why? {
        if let on = picked[key] { return on ? .picked : nil }
        guard more else { return nil }
        if ranOut.contains(key) { return .ranOut }
        return Self.isKnown(title) ? .known : nil
    }

    /// Notes that a game ran out. False when that changes nothing: the player picked, or there's no more to give.
    mutating func learn(_ stopped: StoppedGame, more: Bool) -> Bool {
        guard stopped.ranOut, more, picked[stopped.key] == nil else { return false }
        ranOut.insert(stopped.key)
        return true
    }

    mutating func forget(_ key: String) {
        picked[key] = nil
        ranOut.remove(key)
    }

    /// Whether the whole app gives a game more room than a place beside the launcher, both in bytes. Until a game has run
    /// beside the launcher that one isn't known, and then the whole app counts as more.
    static func gives(whole: Double, beside: Double?) -> Bool {
        guard let beside, beside > 0 else { return true }
        return whole > beside + 300_000_000
    }
}
