import Foundation

// MARK: - Playtime of games stored inside Launcher 2
// The engine writes down each stretch a game is in front. That's exact without a Focus and without changing the game.
// The adding up is plain logic, like PlayLog, so it can be tested anywhere.

/// One stretch in a hosted game, as the engine wrote it down.
struct HostedStretch: Codable, Equatable {
    var id: String
    var key: String          // the engine's name for the game, like local:com.example.game.app
    var name: String
    var start: Double
    var end: Double          // while the game is still open: the last time it was seen running
    var done: Bool

    /// The game's folder name, which is what Game.hosted holds.
    var bundle: String { key.split(separator: ":", maxSplits: 1).last.map(String.init) ?? key }
}

enum Hosted {
    static let mark = "host:"

    /// What a stretch leaves over once the hosted ones are taken out of it, without the scraps.
    static func rest(of start: Double, to end: Double, without hosted: [PlaySession]) -> [(Double, Double)] {
        var pieces = [(start, end)]
        for h in hosted {
            pieces = pieces.flatMap { p -> [(Double, Double)] in
                guard h.start < p.1, h.end > p.0 else { return [p] }
                return [(p.0, h.start), (h.end, p.1)].filter { $0.1 > $0.0 }
            }
        }
        return pieces.filter { $0.1 - $0.0 >= PlayLog.shortestEstimate }
    }
}

extension PlaySession {
    var hosted: Bool { id.hasPrefix(Hosted.mark) }
}

extension PlayLog {
    /// Adds what the engine timed. Its times win over the Focus and over estimates for the same stretch, so a game
    /// that both of them saw isn't counted twice. inside holds the folder name of each game stored inside, by the game's id.
    @discardableResult
    mutating func addHosted(_ list: [HostedStretch], inside: [String: String]) -> [PlaySession] {
        var games: [String: String] = [:]
        for (id, bundle) in inside.sorted(by: { $0.key < $1.key }) where games[bundle] == nil { games[bundle] = id }
        // Time from before a game was added to the launcher moves over to it
        for i in sessions.indices where sessions[i].hosted && sessions[i].game.hasPrefix(Hosted.mark) {
            if let id = games[String(sessions[i].game.dropFirst(Hosted.mark.count))] { sessions[i].game = id }
        }
        var known = Set(sessions.map(\.id))
        var made: [PlaySession] = []
        for h in list.sorted(by: { $0.start < $1.start }) where h.end - h.start >= Self.shortest && h.end - h.start < 48 * 3600 {
            let id = Hosted.mark + h.id
            guard known.insert(id).inserted else { continue }
            let game = games[h.bundle] ?? Hosted.mark + h.bundle
            if names[game] == nil { names[game] = h.name }
            made.append(PlaySession(id: id, game: game, start: h.start, end: h.end, exact: true))
            if let o = opened, !o.counted, o.game == game, h.end > o.at { opened?.counted = true }
        }
        guard !made.isEmpty else { return [] }
        sessions = sessions.flatMap { s -> [PlaySession] in
            guard !s.hosted, made.contains(where: { $0.start < s.end && $0.end > s.start }) else { return [s] }
            return Hosted.rest(of: s.start, to: s.end, without: made).enumerated().map { i, piece in
                PlaySession(id: i == 0 ? s.id : UUID().uuidString, game: s.game, start: piece.0, end: piece.1, exact: s.exact)
            }
        }
        sessions = (sessions + made).sorted { $0.start < $1.start }
        return made
    }
}

/// Picks up what the engine left in Launcher 2's own folder.
enum HostedInbox {
    /// A game that's still open is written down every ten seconds. Older than this, the app was closed under it.
    static let stale: Double = 45

    /// Every finished stretch, with its file. The files are removed with clear(_:) once the times are saved.
    static func read(_ folder: URL, now: Double) -> [(stretch: HostedStretch, file: URL)] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
            .compactMap { file -> (stretch: HostedStretch, file: URL)? in
                guard let data = try? Data(contentsOf: file),
                      let s = try? JSONDecoder().decode(HostedStretch.self, from: data),
                      s.done || now - s.end > stale else { return nil }
                return (s, file)
            }
    }

    static func clear(_ files: [URL]) {
        for file in files { try? FileManager.default.removeItem(at: file) }
    }
}
