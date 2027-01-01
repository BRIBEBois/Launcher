import Foundation

// MARK: - Save backups
// Copies the saves of games stored inside Launcher 2 into one ordinary .zip, so they outlive the app and can be opened
// anywhere, even without the launcher. Every file is checked after writing and again before anything is put back.
// It's all plain Foundation, so it can be tested without a phone.

/// A game whose saves can be backed up: its name, and the folder it keeps its data in.
struct SaveSource: Equatable {
    var bundle: String     // the game's app ID, which is how its saves find their way back
    var title: String
    var root: URL
}

struct SaveManifest: Codable, Equatable {
    static let current = 1
    var format = SaveManifest.current
    var app = "Launcher 2"
    var made: Double                    // seconds since 1970
    var games: [Item] = []

    struct Item: Codable, Equatable, Identifiable {
        var bundle: String
        var title: String
        var folder: String              // where its files are in the zip
        var files: Int
        var bytes: Int
        var leftOut: [LeftOut] = []     // big game files, which aren't saves and come with the game again
        var id: String { bundle }
    }

    struct LeftOut: Codable, Equatable {
        var path: String
        var bytes: Int
    }
}

struct SaveTrouble: LocalizedError, Equatable {
    var text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

enum SaveArchive {
    static let biggestFile = 64_000_000     // a single file larger than this is game data, not a save
    static let biggestFolder = 20_000_000   // the same for a folder with a name like romfs or shaders
    static let manifestName = "manifest.json"
    static let launcherName = "launcher-backup.json"

    /// Never part of a save: caches, temporary files, and the engine's own note about the folder.
    static let never: Set<String> = ["tmp", "systemdata", "library/caches", "library/splashboard", "lccontainerinfo.plist"]

    struct Plan: Equatable {
        var files: [String] = []        // paths inside the game's folder
        var bytes = 0
        var leftOut: [SaveManifest.LeftOut] = []
    }

    /// Which files in a game's folder a backup takes. Anything big that's left out is listed, so nothing goes missing quietly.
    static func plan(_ root: URL) throws -> Plan {
        var plan = Plan()
        func walk(_ path: String) throws {
            let folder = path.isEmpty ? root : root.appendingPathComponent(path)
            for name in try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() {
                let inside = path.isEmpty ? name : path + "/" + name
                if never.contains(inside.lowercased()) || name == ".DS_Store" { continue }
                let info = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent(inside).path)
                let size = (info[.size] as? NSNumber)?.intValue ?? 0
                switch info[.type] as? FileAttributeType {
                case .typeDirectory?:
                    if SaveReader.notFolders.contains(name.lowercased()) {
                        let all = measure(root.appendingPathComponent(inside))
                        if all > biggestFolder { plan.leftOut.append(.init(path: inside, bytes: all)); continue }
                    }
                    try walk(inside)
                case .typeRegular?:
                    if size > biggestFile { plan.leftOut.append(.init(path: inside, bytes: size)); continue }
                    plan.files.append(inside)
                    plan.bytes += size
                default:
                    continue   // links point at files that are somewhere else
                }
            }
        }
        try walk("")
        return plan
    }

    private static func measure(_ folder: URL) -> Int {
        var total = 0
        let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
        while let url = walker?.nextObject() as? URL {
            if let info = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]), info.isRegularFile == true { total += info.fileSize ?? 0 }
        }
        return total
    }

    // MARK: Making a backup

    /// Writes the backup, then reads every file in it back before calling it done.
    @discardableResult
    static func write(_ games: [SaveSource], launcher: Data? = nil, to target: URL, now: Double = Date().timeIntervalSince1970) throws -> SaveManifest {
        let draft = target.deletingLastPathComponent().appendingPathComponent("." + UUID().uuidString + ".part")
        defer { try? FileManager.default.removeItem(at: draft) }
        var manifest = SaveManifest(made: now)
        let zip = try ZipWriter(draft, date: Date(timeIntervalSince1970: now))
        var used = Set<String>()
        for game in games {
            let plan = try plan(game.root)
            let folder = "saves/" + unique(safeName(game.title, or: game.bundle), &used)
            var item = SaveManifest.Item(bundle: game.bundle, title: game.title, folder: folder, files: 0, bytes: 0, leftOut: plan.leftOut)
            for path in plan.files {
                item.bytes += try zip.add(folder + "/" + path, from: game.root.appendingPathComponent(path))
                item.files += 1
            }
            manifest.games.append(item)
        }
        if let launcher { try zip.add(launcherName, launcher) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try zip.add(manifestName, encoder.encode(manifest))
        try zip.finish()
        let read = try check(draft)
        guard read == manifest else { throw SaveTrouble("The backup didn't read back the same, so it wasn't kept.") }
        if FileManager.default.fileExists(atPath: target.path) { _ = try FileManager.default.replaceItemAt(target, withItemAt: draft) }
        else { try FileManager.default.moveItem(at: draft, to: target) }
        return manifest
    }

    /// Reads the whole backup and compares it with its own list.
    @discardableResult
    static func check(_ url: URL) throws -> SaveManifest {
        let zip = try ZipReader(url)
        let manifest = try manifest(zip)
        for entry in zip.entries { try zip.read(entry) { _ in } }
        for game in manifest.games {
            let mine = zip.entries.filter { $0.name.hasPrefix(game.folder + "/") }
            guard mine.count == game.files, mine.reduce(0, { $0 + $1.size }) == game.bytes else {
                throw SaveTrouble("The saves of \(game.title) in this backup aren't complete.")
            }
        }
        return manifest
    }

    /// What's in a backup, without reading all of it.
    static func contents(_ url: URL) throws -> SaveManifest { try manifest(ZipReader(url)) }

    /// The launcher's own backup from inside it: the games, covers, playtime and achievements.
    static func launcher(_ url: URL) throws -> Data? {
        let zip = try ZipReader(url)
        return try zip.entries.first { $0.name == launcherName }.map { try zip.data($0) }
    }

    private static func manifest(_ zip: ZipReader) throws -> SaveManifest {
        guard let entry = zip.entries.first(where: { $0.name == manifestName }) else { throw SaveTrouble("This isn't a save backup from Launcher 2.") }
        guard let manifest = try? JSONDecoder().decode(SaveManifest.self, from: zip.data(entry)) else { throw SaveTrouble("This backup's list can't be read.") }
        guard manifest.format <= SaveManifest.current else { throw SaveTrouble("This backup was made by a newer Launcher 2. Update the app first.") }
        return manifest
    }

    // MARK: Putting saves back

    /// Puts one game's saves back the way they were in the backup. The saves it replaces go to `before` first, as a
    /// backup of their own. If anything fails, the game's folder is left as it was.
    static func restore(_ game: SaveManifest.Item, from url: URL, into root: URL, before: URL?) throws {
        let files = FileManager.default
        try files.createDirectory(at: root, withIntermediateDirectories: true)
        let zip = try ZipReader(url)
        let mine = zip.entries.filter { $0.name.hasPrefix(game.folder + "/") }
        guard mine.count == game.files else { throw SaveTrouble("The saves of \(game.title) in this backup aren't complete.") }

        // Unpack and check everything beside the game's folder first
        let beside = root.deletingLastPathComponent()
        let stage = beside.appendingPathComponent(".restore-" + UUID().uuidString)
        let old = beside.appendingPathComponent(".replaced-" + UUID().uuidString)
        defer { try? files.removeItem(at: stage) }
        try files.createDirectory(at: stage, withIntermediateDirectories: true)
        var paths: [String] = []
        var seen = Set<String>()
        for entry in mine {
            let path = String(entry.name.dropFirst(game.folder.count + 1))
            guard isSafe(path), !never.contains(where: { path.lowercased() == $0 || path.lowercased().hasPrefix($0 + "/") }) else {
                throw SaveTrouble("This backup has a file that doesn't belong in a save.")
            }
            guard seen.insert(path.precomposedStringWithCanonicalMapping.lowercased()).inserted else { throw SaveTrouble("This backup has the same file twice.") }
            let target = stage.appendingPathComponent(path)
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard files.createFile(atPath: target.path, contents: nil) else { throw SaveTrouble("There isn't room to put these saves back.") }
            let out = try FileHandle(forWritingTo: target)
            defer { try? out.close() }
            try zip.read(entry) { try out.write(contentsOf: $0) }
            paths.append(path)
        }

        let now = try plan(root)
        if let before, !now.files.isEmpty {
            try write([SaveSource(bundle: game.bundle, title: game.title, root: root)], to: before)
        }
        do { try swap(root, out: now.files, in: paths, from: stage, aside: old) }
        catch { throw SaveTrouble("The saves couldn't be put back, so the ones you had are still there. \(error.localizedDescription)") }
    }

    /// Takes files out of a game's folder and puts others in. If anything fails, the folder is left as it was.
    static func swap(_ root: URL, out gone: [String], in paths: [String], from stage: URL, aside old: URL) throws {
        let files = FileManager.default
        var movedOut: [String] = [], movedIn: [String] = []
        func move(_ path: String, _ from: URL, _ to: URL) throws {
            let target = to.appendingPathComponent(path)
            try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.moveItem(at: from.appendingPathComponent(path), to: target)
        }
        do {
            for path in gone { try move(path, root, old); movedOut.append(path) }
            for path in paths { try move(path, stage, root); movedIn.append(path) }
        } catch {
            for path in movedIn { try? files.removeItem(at: root.appendingPathComponent(path)) }
            for path in movedOut { try? move(path, old, root) }
            throw error
        }
        try? files.removeItem(at: old)
    }

    // MARK: Names

    static func isSafe(_ path: String) -> Bool {
        !path.isEmpty && !path.contains("\\") && !path.contains("\0") &&
            path.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
    }

    static func safeName(_ title: String, or other: String) -> String {
        let kept = String(title.map { $0.isLetter || $0.isNumber || " -_&'!".contains($0) ? $0 : " " })
        let name = kept.split(separator: " ").joined(separator: " ")
        return String((name.isEmpty ? other.replacingOccurrences(of: "/", with: "-") : name).prefix(60))
    }

    private static func unique(_ name: String, _ used: inout Set<String>) -> String {
        var pick = name, n = 2
        while !used.insert(pick.lowercased()).inserted { pick = "\(name) \(n)"; n += 1 }
        return pick
    }

    /// Launcher 2 saves 2026-12-28 14.30.zip
    static func fileName(_ date: Date = Date(), calendar: Calendar = .current) -> String {
        let p = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "Launcher 2 saves %04d-%02d-%02d %02d.%02d.zip", p.year ?? 0, p.month ?? 0, p.day ?? 0, p.hour ?? 0, p.minute ?? 0)
    }
}

/// The daily copies in the folder that was picked: what they're called, and which ones have had their time.
enum SaveKeeper {
    static let most = 7
    static let start = "Launcher 2 saves "

    static func name(_ date: Date) -> String {
        let p = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        return start + String(format: "%04d-%02d-%02d.zip", p.year ?? 0, p.month ?? 0, p.day ?? 0)
    }

    /// The older copies to clear away: only files named exactly like the ones made here.
    static func old(_ names: [String]) -> [String] {
        let ours = names.filter { $0.range(of: "^Launcher 2 saves [0-9]{4}-[0-9]{2}-[0-9]{2}\\.zip$", options: .regularExpression) != nil }
        return Array(ours.sorted(by: >).dropFirst(most))
    }
}

// MARK: - The zip format
// Backups are written without compression. Zips from elsewhere, like the ones Files makes, can be read too.

struct Checksum {
    private static let table: [UInt32] = (0..<256).map { i in
        (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
    }
    private var state: UInt32 = 0xFFFF_FFFF
    var value: UInt32 { state ^ 0xFFFF_FFFF }

    mutating func add(_ data: Data) {
        var c = state
        Self.table.withUnsafeBufferPointer { table in
            data.withUnsafeBytes { for byte in $0 { c = table[Int((c ^ UInt32(byte)) & 0xFF)] ^ (c >> 8) } }
        }
        state = c
    }
}

private extension Data {
    mutating func put16(_ v: Int) { append(UInt8(v & 0xFF)); append(UInt8(v >> 8 & 0xFF)) }
    mutating func put32(_ v: Int) { put16(v & 0xFFFF); put16(v >> 16 & 0xFFFF) }
    func get16(_ at: Int) -> Int { Int(self[startIndex + at]) | Int(self[startIndex + at + 1]) << 8 }
    func get32(_ at: Int) -> Int { get16(at) | get16(at + 2) << 16 }
}

final class ZipWriter {
    private let file: FileHandle
    private var list = Data()
    private var count = 0
    private var at = 0
    private let time: Int, day: Int
    private static let most = 0xFFFF_0000   // beyond this, zips need a different format

    init(_ url: URL, date: Date = Date()) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: nil) else { throw SaveTrouble("The backup couldn't be written there.") }
        file = try FileHandle(forWritingTo: url)
        let p = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        time = (p.hour ?? 0) << 11 | (p.minute ?? 0) << 5 | (p.second ?? 0) / 2
        day = max(0, (p.year ?? 1980) - 1980) << 9 | (p.month ?? 1) << 5 | (p.day ?? 1)
    }

    deinit { try? file.close() }

    private func fields(_ crc: UInt32, _ size: Int, _ name: Data) -> Data {
        var d = Data()
        d.put16(20); d.put16(0x0800); d.put16(0)       // version, names in UTF-8, stored as is
        d.put16(time); d.put16(day)
        d.put32(Int(crc)); d.put32(size); d.put32(size)
        d.put16(name.count); d.put16(0)
        return d
    }

    private func entry(_ name: String, _ body: (_ write: (Data) throws -> Void) throws -> Void) throws -> Int {
        let bytes = Data(name.utf8)
        guard bytes.count < 0xFFFF, count < 0xFFFE else { throw SaveTrouble("There are too many save files for one backup. Back up one game at a time.") }
        let start = at
        var head = Data([0x50, 0x4B, 3, 4])
        head.append(fields(0, 0, bytes)); head.append(bytes)
        try file.write(contentsOf: head)
        var sum = Checksum(), size = 0
        try body { data in
            try file.write(contentsOf: data)
            sum.add(data); size += data.count
        }
        let end = start + head.count + size
        guard end < Self.most else { throw SaveTrouble("These saves are too big for one backup. Back up one game at a time.") }
        // The size and checksum are known now, so go back and fill them in
        var facts = Data()
        facts.put32(Int(sum.value)); facts.put32(size); facts.put32(size)
        try file.seek(toOffset: UInt64(start + 14))
        try file.write(contentsOf: facts)
        try file.seek(toOffset: UInt64(end))
        at = end
        list.append(contentsOf: [0x50, 0x4B, 1, 2]); list.put16(20)
        list.append(fields(sum.value, size, bytes))
        list.put16(0); list.put16(0); list.put16(0); list.put32(0); list.put32(start)
        list.append(bytes)
        count += 1
        return size
    }

    @discardableResult
    func add(_ name: String, _ data: Data) throws -> Int { try entry(name) { try $0(data) } }

    @discardableResult
    func add(_ name: String, from url: URL) throws -> Int {
        let source = try FileHandle(forReadingFrom: url)
        defer { try? source.close() }
        return try entry(name) { write in
            while let piece = try source.read(upToCount: 1 << 20), !piece.isEmpty { try write(piece) }
        }
    }

    func finish() throws {
        var end = Data([0x50, 0x4B, 5, 6])
        end.put16(0); end.put16(0); end.put16(count); end.put16(count); end.put32(list.count); end.put32(at); end.put16(0)
        try file.write(contentsOf: list + end)
        try file.synchronize()
        try file.close()
    }
}

final class ZipReader {
    struct Entry: Equatable {
        var name: String
        var size: Int
        var crc: UInt32
        fileprivate var at: Int
        fileprivate var packed: Int     // how much room it takes in the zip
        fileprivate var squeezed: Bool
    }

    private let file: FileHandle
    private(set) var entries: [Entry] = []

    init(_ url: URL) throws {
        file = try FileHandle(forReadingFrom: url)
        let length = Int(try file.seekToEnd())
        let tail = min(length, 66_000)
        try file.seek(toOffset: UInt64(length - tail))
        let end = try exactly(tail)
        guard tail >= 22, let mark = end.range(of: Data([0x50, 0x4B, 5, 6]), options: .backwards)?.lowerBound, end.endIndex - mark >= 22 else {
            throw SaveTrouble("This isn't a backup, or it didn't finish copying.")
        }
        let facts = Data(end[mark...])
        let count = facts.get16(10), size = facts.get32(12), start = facts.get32(16)
        guard start + size <= length else { throw SaveTrouble("This backup is cut short.") }
        try file.seek(toOffset: UInt64(start))
        let list = try exactly(size)
        var p = 0
        for _ in 0..<count {
            guard p + 46 <= size, list.get32(p) == 0x0201_4B50 else { throw SaveTrouble("This backup is damaged.") }
            let name = list.get16(p + 28), extra = list.get16(p + 30), note = list.get16(p + 32)
            guard p + 46 + name <= size else { throw SaveTrouble("This backup is damaged.") }
            let text = String(decoding: list[(p + 46)..<(p + 46 + name)], as: UTF8.self)
            if !text.hasSuffix("/") {
                let way = list.get16(p + 10), packed = list.get32(p + 20), full = list.get32(p + 24)
                guard list.get16(p + 8) & 1 == 0 else { throw SaveTrouble("This zip is locked with a password.") }
                guard way == 0 && packed == full || way == 8, full < 0xFFFF_FFFF, list.get32(p + 42) < 0xFFFF_FFFF else {
                    throw SaveTrouble("This zip is packed in a way Launcher 2 can't open. In Files, hold the folder and tap Compress.")
                }
                entries.append(Entry(name: text, size: full, crc: UInt32(list.get32(p + 16)), at: list.get32(p + 42), packed: packed, squeezed: way == 8))
            }
            p += 46 + name + extra + note
        }
    }

    deinit { try? file.close() }

    private func exactly(_ count: Int) throws -> Data {
        var out = Data()
        while out.count < count {
            guard let piece = try file.read(upToCount: count - out.count), !piece.isEmpty else { throw SaveTrouble("This backup is cut short.") }
            out.append(piece)
        }
        return out
    }

    /// Hands over an entry piece by piece, and fails when it isn't what was written.
    func read(_ entry: Entry, _ take: (Data) throws -> Void) throws {
        try file.seek(toOffset: UInt64(entry.at))
        let head = try exactly(30)
        guard head.get32(0) == 0x0403_4B50 else { throw SaveTrouble("This backup is damaged.") }
        try file.seek(toOffset: UInt64(entry.at + 30 + head.get16(26) + head.get16(28)))
        var left = entry.size, sum = Checksum()
        if entry.squeezed {
            guard entry.size < 1 << 29, entry.packed < 1 << 29 else { throw SaveTrouble("“\(entry.name)” is too big to be a save.") }
            guard let whole = Inflate.data(try exactly(entry.packed), size: entry.size) else { throw SaveTrouble("“\(entry.name)” in this backup is damaged.") }
            sum.add(whole)
            guard sum.value == entry.crc else { throw SaveTrouble("“\(entry.name)” in this backup is damaged.") }
            return try take(whole)
        }
        while left > 0 {
            let piece = try exactly(min(left, 1 << 20))
            sum.add(piece)
            try take(piece)
            left -= piece.count
        }
        guard sum.value == entry.crc else { throw SaveTrouble("“\(entry.name)” in this backup is damaged.") }
    }

    func data(_ entry: Entry) throws -> Data {
        guard entry.size < 1 << 30 else { throw SaveTrouble("This backup is damaged.") }
        var out = Data()
        try read(entry) { out.append($0) }
        return out
    }
}

/// Unpacks what other apps' zips are squeezed with (DEFLATE). It's checked against the zip's own checksum afterwards.
enum Inflate {
    private struct Codes {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int] = []

        init(_ lengths: ArraySlice<Int>) {
            symbols = [Int](repeating: 0, count: lengths.count)
            for l in lengths { counts[l] += 1 }
            counts[0] = 0
            var at = [Int](repeating: 0, count: 16)
            for i in 1..<16 { at[i] = at[i - 1] + counts[i - 1] }
            for (symbol, l) in lengths.enumerated() where l != 0 { symbols[at[l]] = symbol; at[l] += 1 }
        }
    }

    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let backBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145,
                                   8193, 12289, 16385, 24577]
    private static let backExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    private static let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
    private static let plain = (Codes(([Int](repeating: 8, count: 144) + [Int](repeating: 9, count: 112) + [Int](repeating: 7, count: 24)
                                       + [Int](repeating: 8, count: 8))[...]), Codes([Int](repeating: 5, count: 30)[...]))

    /// nil when it's damaged or isn't exactly this long.
    static func data(_ packed: Data, size: Int) -> Data? {
        let input = [UInt8](packed)
        var at = 0, held = 0, count = 0
        var out = [UInt8]()
        out.reserveCapacity(size)

        func bits(_ n: Int) -> Int? {
            while count < n {
                guard at < input.count else { return nil }
                held |= Int(input[at]) << count
                at += 1; count += 8
            }
            let value = held & ((1 << n) - 1)
            held >>= n; count -= n
            return value
        }
        func symbol(_ codes: Codes) -> Int? {
            var code = 0, first = 0, index = 0
            for length in 1..<16 {
                guard let bit = bits(1) else { return nil }
                code |= bit
                let here = codes.counts[length]
                if code - here < first { return codes.symbols[index + code - first] }
                index += here; first += here
                first <<= 1; code <<= 1
            }
            return nil
        }

        var last = false
        while !last {
            guard let end = bits(1), let kind = bits(2) else { return nil }
            last = end == 1
            if kind == 0 {
                held = 0; count = 0
                guard at + 4 <= input.count else { return nil }
                let length = Int(input[at]) | Int(input[at + 1]) << 8
                at += 4
                guard at + length <= input.count, out.count + length <= size else { return nil }
                out.append(contentsOf: input[at..<(at + length)])
                at += length
                continue
            }
            var codes = plain
            if kind == 2 {
                guard let a = bits(5), let b = bits(5), let c = bits(4), a + 257 <= 286, b + 1 <= 30 else { return nil }
                var lengths = [Int](repeating: 0, count: 19)
                for i in 0..<(c + 4) { guard let l = bits(3) else { return nil }; lengths[order[i]] = l }
                let list = Codes(lengths[...])
                lengths = []
                while lengths.count < a + 257 + b + 1 {
                    guard let s = symbol(list) else { return nil }
                    if s < 16 { lengths.append(s); continue }
                    guard let more = bits(s == 16 ? 2 : s == 17 ? 3 : 7) else { return nil }
                    if s == 16 {
                        guard let before = lengths.last else { return nil }
                        lengths += [Int](repeating: before, count: 3 + more)
                    } else { lengths += [Int](repeating: 0, count: (s == 17 ? 3 : 11) + more) }
                }
                guard lengths.count == a + 257 + b + 1 else { return nil }
                codes = (Codes(lengths[..<(a + 257)]), Codes(lengths[(a + 257)...]))
            } else if kind == 3 { return nil }
            while true {
                guard let s = symbol(codes.0) else { return nil }
                if s == 256 { break }
                if s < 256 {
                    guard out.count < size else { return nil }
                    out.append(UInt8(s))
                    continue
                }
                guard s - 257 < lengthBase.count, let more = bits(lengthExtra[s - 257]), let d = symbol(codes.1), d < backBase.count,
                      let far = bits(backExtra[d]) else { return nil }
                let length = lengthBase[s - 257] + more, back = backBase[d] + far
                guard back <= out.count, out.count + length <= size else { return nil }
                let from = out.count - back
                for i in 0..<length { out.append(out[from + i]) }
            }
        }
        return out.count == size ? Data(out) : nil
    }
}
