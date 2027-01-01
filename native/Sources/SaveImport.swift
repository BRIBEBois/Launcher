import Foundation

// MARK: - Saves from somewhere else
// Brings in the saves of a copy of a game that's already on the phone or a computer, from a zip of its save folder. Where
// they go is worked out from the saves the game has here, so nobody has to dig through folders. Plain Foundation, so it
// can be tested without a phone.

enum SaveImport {
    struct Move: Equatable {
        var from: String    // in the zip
        var to: String      // in the game's folder
    }

    struct Plan: Equatable {
        var moves: [Move]
        var replaced: [String] = []     // files in the game's folder that go, because newer ones take their place
        var names: [String] = []        // what came in, in a few words, like SaveGame_1
    }

    /// Left behind by computers and by Steam, and never part of a save.
    static func isJunk(_ path: String) -> Bool {
        let name = path.split(separator: "/").last.map(String.init) ?? ""
        return path.hasPrefix("__MACOSX/") || name.hasPrefix("._") || [".ds_store", "thumbs.db", "desktop.ini", "steam_autocloud.vdf"].contains(name.lowercased())
    }

    // MARK: Where they go

    /// The same for every slot: SaveGame_1 and SaveGame_2 are both savegame_#.
    private static func shape(_ name: some StringProtocol) -> String {
        name.lowercased().replacingOccurrences(of: "[0-9]+", with: "#", options: .regularExpression)
    }
    private static func shapes(_ path: String) -> String { path.split(separator: "/").map { shape($0) }.joined(separator: "/") }
    private static func parent(_ path: String) -> String { path.lastIndex(of: "/").map { String(path[..<$0]) } ?? "" }
    private static func name(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? "" }
    private static func join(_ a: String, _ b: String) -> String { a.isEmpty ? b : b.isEmpty ? a : a + "/" + b }
    private static func depth(_ path: String) -> Int { path.split(separator: "/").count }
    private static func inside(_ path: String, _ folder: String) -> String? {
        folder.isEmpty ? path : path.hasPrefix(folder + "/") ? String(path.dropFirst(folder.count + 1)) : nil
    }
    private static func folders(_ paths: [String]) -> Set<String> {
        var out: Set<String> = [""]
        for path in paths {
            var folder = parent(path)
            while !folder.isEmpty, out.insert(folder).inserted { folder = parent(folder) }
        }
        return out
    }

    /// Lines the files that came up with the ones the game has. nil when they don't look like its saves.
    static func plan(_ coming: [String], into there: [String]) -> Plan? {
        let coming = coming.filter { !isJunk($0) && SaveArchive.isSafe($0) }
        guard !coming.isEmpty else { return nil }
        let from = folders(coming)

        // The game's whole folder, or a part of it that starts at Documents
        if let whole = from.filter({ top in from.contains(join(top, "Documents")) }).min(by: { depth($0) < depth($1) }) {
            let moves = coming.compactMap { path in
                inside(path, whole).flatMap { $0.hasPrefix("Documents/") || $0.hasPrefix("Library/") ? Move(from: path, to: $0) : nil }
            }
            return finish(moves, top: "Documents", there: there)
        }

        let files = Set(there.map(shapes)), exact = Set(there)
        let to = folders(there).union(["Documents"]).filter { !$0.isEmpty }
        let known = Set(to.map(shapes))
        var direct: [String: Set<String>] = [:]   // the names of the files right inside each folder
        for path in there { direct[parent(path), default: []].insert(shape(name(path))) }

        struct Fit { var score = 0.0, hits = 0, same = 0, moves: [Move] = [], top = "", start = "" }
        var best: Fit? = nil
        for start in from where depth(start) <= 8 {
            let mine = coming.compactMap { path in inside(path, start).map { (path, $0) } }
            guard mine.count * 2 >= coming.count else { continue }
            let loose = Set(mine.filter { !$0.1.contains("/") }.map { shape($0.1) })
            for top in to {
                // A folder inside a save that looks like a smaller save, such as a tutorial's, isn't where it goes
                var above = parent(top), nested = false
                while !above.isEmpty { if (direct[above] ?? []).intersection(loose).count >= 3 { nested = true }; above = parent(above) }
                if nested { continue }
                let renamed = !start.isEmpty && shape(name(start)) != shape(name(top))
                var fit = Fit()
                fit.top = top; fit.start = start
                for (path, rest) in mine {
                    let place = join(top, rest)
                    let isLoose = !rest.contains("/")
                    fit.moves.append(Move(from: path, to: place))
                    if isLoose && renamed { continue }   // the same file names in another folder say nothing
                    if files.contains(shapes(place)) {
                        fit.score += 3; fit.hits += 1
                        if exact.contains(place) { fit.same += 1 }
                    } else if !isLoose, known.contains(shapes(parent(place))) { fit.score += 1 }
                    else if isLoose { fit.score += 0.2 }
                }
                let enough = fit.score / Double(mine.count) >= 0.5 && fit.score >= 1
                    || fit.hits > 0 && (mine.count <= 3 || mine.contains { $0.1.contains("/") && files.contains(shapes(join(top, $0.1))) })
                guard enough else { continue }
                guard let old = best else { best = fit; continue }
                let better = abs(fit.score - old.score) > 0.001 ? fit.score > old.score
                    : depth(fit.start) != depth(old.start) ? depth(fit.start) < depth(old.start)
                    : fit.same != old.same ? fit.same > old.same
                    : depth(fit.top) != depth(old.top) ? depth(fit.top) < depth(old.top) : fit.top < old.top
                if better { best = fit }
            }
        }
        return best.flatMap { finish($0.moves, top: $0.top, there: there) }
    }

    private static func finish(_ moves: [Move], top: String, there: [String]) -> Plan? {
        let moves = moves.filter { move in
            let low = move.to.lowercased()
            return !SaveArchive.never.contains { low == $0 || low.hasPrefix($0 + "/") }
        }
        guard !moves.isEmpty else { return nil }
        let new = Set(moves.map(\.to)), held = Set(there)
        // A numbered slot is replaced whole, because what's left of the old one could spoil the new one. Anything else only
        // has the files that came written over.
        let slots = Set(moves.map { parent($0.to) }).compactMap { folder -> String? in
            var at = folder, found: String? = nil
            while depth(at) > 1 {
                if name(at).contains(where: \.isNumber), there.contains(where: { parent($0) == at }), new.contains(where: { parent($0) == at }) { found = at }
                at = parent(at)
            }
            return found
        }
        var gone = held.intersection(new)
        for slot in Set(slots) { for path in there where path.hasPrefix(slot + "/") { gone.insert(path) } }
        var names: [String] = []
        for move in moves {
            guard let rest = inside(move.to, top) else { continue }
            var parts = rest.split(separator: "/").map(String.init)
            // Past folders that only hold the next one, like Saves/1234567
            while parts.count > 2, !parts[0].contains(where: \.isNumber) || parts[0].allSatisfy(\.isNumber) { parts.removeFirst() }
            let word = parts.count > 1 ? parts[0] : parts.first ?? ""
            if !word.isEmpty, !names.contains(word) { names.append(word) }
        }
        let slotNames = names.filter { $0.contains(where: \.isNumber) && !$0.contains(".") }
        return Plan(moves: moves, replaced: gone.sorted(), names: slotNames.isEmpty ? names : slotNames.sorted())
    }

    /// What came in, in a few words: “SaveGame_1”, or “12 files”.
    static func words(_ plan: Plan) -> String {
        if plan.names.count == 1 { return "“\(plan.names[0])”" }
        if (2...3).contains(plan.names.count) { return plan.names.dropLast().map { "“\($0)”" }.joined(separator: ", ") + " and “\(plan.names.last!)”" }
        return "\(plan.moves.count) files"
    }

    // MARK: Doing it

    /// Looks at a picked file: a zip, or a single save file. Nothing changes yet.
    static func look(_ url: URL, name: String? = nil, into root: URL) throws -> Plan {
        let there = try SaveArchive.plan(root).files
        let coming = isZip(url) ? try ZipReader(url).entries.map(\.name) : [name ?? url.lastPathComponent]
        guard let plan = plan(coming, into: there) else {
            throw SaveTrouble(there.contains { $0.hasPrefix("Documents/") }
                              ? "Those files don't look like this game's saves. In Files, hold the game's save folder, tap Compress and pick that zip."
                              : "Open the game here once and let it save first. Then the launcher can tell where the saves go.")
        }
        return plan
    }

    static func isZip(_ url: URL) -> Bool {
        guard let file = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? file.close() }
        return (try? file.read(upToCount: 2)) == Data([0x50, 0x4B])
    }

    /// Puts the files in place. What the game had goes to `before` first, as a backup of its own, and a failure leaves
    /// everything as it was.
    static func add(_ url: URL, _ plan: Plan, into root: URL, game: SaveSource, before: URL) throws {
        let files = FileManager.default
        let beside = root.deletingLastPathComponent()
        let stage = beside.appendingPathComponent(".adding-saves-" + UUID().uuidString)
        defer { try? files.removeItem(at: stage) }
        func place(_ path: String) throws -> URL {
            let target = stage.appendingPathComponent(path)
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            return target
        }
        if isZip(url) {
            let zip = try ZipReader(url)
            let entries = Dictionary(zip.entries.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
            for move in plan.moves {
                guard let entry = entries[move.from], SaveArchive.isSafe(move.to) else { throw SaveTrouble("That zip changed while it was being read.") }
                let target = try place(move.to)
                guard files.createFile(atPath: target.path, contents: nil) else { throw SaveTrouble("There isn't room for these saves.") }
                let out = try FileHandle(forWritingTo: target)
                defer { try? out.close() }
                try zip.read(entry) { try out.write(contentsOf: $0) }
            }
        } else if let move = plan.moves.first {
            try files.copyItem(at: url, to: place(move.to))
        }
        try files.createDirectory(at: before.deletingLastPathComponent(), withIntermediateDirectories: true)
        try SaveArchive.write([game], to: before)
        do { try SaveArchive.swap(root, out: plan.replaced, in: plan.moves.map(\.to), from: stage, aside: beside.appendingPathComponent(".replaced-" + UUID().uuidString)) }
        catch { throw SaveTrouble("The saves couldn't be added, so the ones you had are still there. \(error.localizedDescription)") }
    }
}
