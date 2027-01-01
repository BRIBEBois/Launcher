import Foundation

// MARK: - Save files
// Reads what games save, when it's in a format that can be read: JSON, property lists and simple settings files.

struct SaveValue: Equatable, Hashable {
    var key: String          // where it is, like Quests/First delivery/State
    var text: String
    var number: Double?

    /// The value's own name, without what it's inside.
    var name: String { PlayText.spaced(key.split(separator: "/").last.map(String.init) ?? key) }

    /// What it's inside, if anything.
    var inside: String {
        let parts = key.split(separator: "/")
        return parts.dropLast().map { PlayText.spaced(String($0)) }.joined(separator: " › ")
    }
}

struct SaveFile: Equatable, Identifiable {
    var path: String         // inside the game's folder
    var changed: Double      // when it last changed, seconds since 1970
    var values: [SaveValue]
    var id: String { path }
}

/// A value that's different from last time.
struct SaveChange: Codable, Equatable, Identifiable {
    var file: String
    var key: String
    var before: String?
    var after: String
    var id: String { file + "|" + key }
}

struct SaveScan: Equatable {
    var files: [SaveFile] = []
    var unreadable = 0       // files that look like saves but can't be read
}

enum SaveReader {
    static let most = 3000          // values from one file
    static let deepest = 9
    static let biggest = 6_000_000  // bytes

    /// Pictures, sound, code and game data, which are never saves.
    private static let notSaves: Set<String> = [
        "png", "jpg", "jpeg", "dds", "ktx", "ktx2", "astc", "tga", "bmp", "gif", "webp", "heic", "wav", "ogg", "mp3", "m4a",
        "aac", "flac", "bank", "wem", "opus", "mp4", "mov", "webm", "bk2", "usm", "ttf", "otf", "bin", "nca", "nsp", "xci",
        "romfs", "nro", "nso", "npdm", "pak", "bundle", "assets", "resource", "ress", "unity3d", "metallib", "metal", "spv",
        "hlsl", "glsl", "dylib", "so", "a", "o", "z64", "n64", "v64", "otr", "o2r", "iso", "gba", "nds", "bfres", "bntx", "zs",
        "szs", "sarc", "arc", "bars", "bfstm", "bwav", "byml", "msbt", "lz4", "br", "zip", "7z", "rar", "ipa", "pdf", "html", "js", "css"
    ]
    /// Folders full of game data rather than saves.
    static let notFolders: Set<String> = [
        "romfs", "exefs", "rom", "roms", "shader", "shaders", "shadercache", "shader_cache", "pipelinecache", "cache", "caches",
        "texture", "textures", "movie", "movies", "audio", "sound", "sounds", "music", "video", "videos", "model", "models",
        "il2cpp", "streamingassets", "assetbundles", "node_modules"
    ]

    struct Found {
        var url: URL
        var path: String
        var changed: Double
        var size: Int
    }

    /// The files in a game's folder that could be saves, newest first. Stops looking after a few seconds.
    static func candidates(in folder: URL, seconds: Double = 3, limit: Int = 30_000) -> [Found] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                          options: [.skipsPackageDescendants]) else { return [] }
        let stop = Date().addingTimeInterval(seconds)
        let base = folder.standardizedFileURL.resolvingSymlinksInPath().path
        var out: [Found] = []
        var seen = 0
        while let url = walker.nextObject() as? URL {
            seen += 1
            if seen > limit || (seen % 200 == 0 && Date() > stop) { break }
            guard let info = try? url.resourceValues(forKeys: Set(keys)) else { continue }
            // By its name, because the folders nobody has to see in Files are marked hidden and do have saves in them
            if url.lastPathComponent.hasPrefix(".") { walker.skipDescendants(); continue }
            if info.isDirectory == true {
                if notFolders.contains(url.lastPathComponent.lowercased()) { walker.skipDescendants() }
                continue
            }
            guard info.isRegularFile == true, let size = info.fileSize, size > 1 else { continue }
            if notSaves.contains(url.pathExtension.lowercased()) { continue }
            var path = url.standardizedFileURL.resolvingSymlinksInPath().path
            if path.hasPrefix(base) { path = String(path.dropFirst(base.count)) }
            while path.hasPrefix("/") { path.removeFirst() }
            out.append(Found(url: url, path: path, changed: info.contentModificationDate?.timeIntervalSince1970 ?? 0, size: size))
        }
        return out.sorted { $0.changed == $1.changed ? $0.path < $1.path : $0.changed > $1.changed }
    }

    /// When anything that could be a save, or a log the game keeps, last changed.
    static func newest(in folder: URL) -> Double? {
        candidates(in: folder, seconds: 1.5).first?.changed
    }

    /// Every readable save and its values, newest first.
    static func scan(_ folder: URL) -> SaveScan {
        var scan = SaveScan()
        for file in candidates(in: folder).prefix(200) {
            guard file.size <= biggest, let data = try? Data(contentsOf: file.url) else { continue }
            if let values = values(in: data, name: file.path), !values.isEmpty {
                scan.files.append(SaveFile(path: file.path, changed: file.changed, values: values))
            } else if file.path.lowercased().contains("sav") {
                scan.unreadable += 1
            }
        }
        return scan
    }

    /// What a watched value says now. With several save slots, the file with the same name that's furthest along counts.
    static func check(_ target: SaveTarget, in folder: URL) -> SaveCheck? {
        var best: SaveCheck? = nil
        func look(_ url: URL) {
            guard let data = try? Data(contentsOf: url), data.count <= biggest,
                  let value = values(in: data, name: url.lastPathComponent)?.first(where: { $0.key == target.key }) else { return }
            let check = SaveCheck(value: value.number, text: value.text, met: target.met(by: value))
            guard let old = best else { best = check; return }
            if check.met && !old.met { best = check; return }
            if check.met == old.met, let a = check.value, let b = old.value, target.test == .atMost ? a < b : a > b { best = check }
        }
        look(folder.appendingPathComponent(target.file))
        if best?.met == true { return best }
        let name = (target.file as NSString).lastPathComponent
        for file in candidates(in: folder, seconds: 1.5).filter({ $0.url.lastPathComponent == name && $0.path != target.file }).prefix(20) {
            look(file.url)
            if best?.met == true { break }
        }
        return best
    }

    // MARK: Reading one file

    static func values(in raw: Data, name: String, most: Int = SaveReader.most) -> [SaveValue]? {
        guard let data = unpacked(raw), !data.isEmpty else { return nil }
        let head = data.prefix(64)
        if head.starts(with: Array("bplist".utf8)) || String(decoding: head, as: UTF8.self).contains("<?xml") {
            if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
                return flat(plist, most: most)
            }
            return nil
        }
        // The first character that isn't a space says whether it's JSON
        var body = data
        if body.starts(with: [0xEF, 0xBB, 0xBF]) { body = body.dropFirst(3) }
        if let first = body.first(where: { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }), first == UInt8(ascii: "{") || first == UInt8(ascii: "[") {
            if let json = try? JSONSerialization.jsonObject(with: Data(body)) { return flat(json, most: most) }
            // An .ini file can start with a [section] too
            if first == UInt8(ascii: "{") { return nil }
        }
        return settings(body)
    }

    /// Undoes gzip or zlib, which some games squeeze their saves with.
    private static func unpacked(_ data: Data) -> Data? {
        #if canImport(Darwin)
        if data.starts(with: [0x1F, 0x8B, 0x08]), data.count > 18 {
            var skip = 10
            let flags = data[data.startIndex + 3]
            let bytes = [UInt8](data)
            if flags & 4 != 0, bytes.count > skip + 2 { skip += 2 + Int(bytes[skip]) + Int(bytes[skip + 1]) << 8 }
            if flags & 8 != 0 { while skip < bytes.count, bytes[skip] != 0 { skip += 1 }; skip += 1 }
            if flags & 16 != 0 { while skip < bytes.count, bytes[skip] != 0 { skip += 1 }; skip += 1 }
            guard skip < bytes.count - 8 else { return nil }
            return (try? (Data(bytes[skip..<(bytes.count - 8)]) as NSData).decompressed(using: .zlib)) as Data?
        }
        if data.count > 6, data.first == 0x78, [0x01, 0x5E, 0x9C, 0xDA].contains(data[data.startIndex + 1]) {
            return (try? (Data(data.dropFirst(2).dropLast(4)) as NSData).decompressed(using: .zlib)) as Data?
        }
        #endif
        return data
    }

    /// "name = value" files, with [sections].
    private static func settings(_ data: Data) -> [SaveValue]? {
        guard data.count < 1_000_000, let text = String(data: data, encoding: .utf8) else { return nil }
        var out: [SaveValue] = []
        var section = ""
        var lines = 0
        for line in text.split(whereSeparator: \.isNewline) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty || t.hasPrefix("#") || t.hasPrefix(";") || t.hasPrefix("//") { continue }
            lines += 1
            if t.hasPrefix("["), t.hasSuffix("]"), t.count > 2 {
                section = String(t.dropFirst().dropLast())
                continue
            }
            guard let cut = t.firstIndex(where: { $0 == "=" || $0 == ":" }) else { continue }
            let key = t[..<cut].trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"")))
            let value = t[t.index(after: cut)...].trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\",;")))
            guard !key.isEmpty, key.count < 80, value.count < 200 else { continue }
            out.append(SaveValue(key: section.isEmpty ? key : section + "/" + key, text: value, number: Double(value)))
            if out.count >= most { break }
        }
        // A log or a story has few lines like that, so only call it settings when most of them are
        return !out.isEmpty && out.count * 2 > lines ? unique(out) : nil
    }

    /// Every number, word and switch inside, with the path to each.
    static func flat(_ object: Any, most: Int = SaveReader.most) -> [SaveValue] {
        var out: [SaveValue] = []
        func add(_ value: Any, _ key: String, _ depth: Int) {
            guard out.count < most, depth <= deepest else { return }
            let path = { (name: String) in key.isEmpty ? name : key + "/" + name }
            if let dict = value as? [String: Any] {
                for name in dict.keys.sorted() { add(dict[name]!, path(name.replacingOccurrences(of: "/", with: "-")), depth + 1) }
            } else if let list = value as? [Any] {
                var used = Set<String>()
                for (i, item) in list.enumerated() {
                    var name = label(item) ?? String(i + 1)
                    if used.contains(name) { name += " (\(i + 1))" }
                    used.insert(name)
                    add(item, path(name), depth + 1)
                }
            } else if let v = simple(value, key) {
                // Some games keep more JSON inside a piece of text
                if v.number == nil, v.text.count > 1, let first = v.text.first, first == "{" || first == "[",
                   let inner = try? JSONSerialization.jsonObject(with: Data(v.text.utf8)) {
                    add(inner, key, depth + 1)
                } else if v.text.count <= 200 {
                    out.append(v)
                }
            }
        }
        add(object, "", 0)
        return out
    }

    /// A name for something in a list, so it's still found when the list changes order.
    private static func label(_ item: Any) -> String? {
        guard let dict = item as? [String: Any] else { return nil }
        for name in ["Name", "name", "Title", "title", "ID", "Id", "id", "Key", "key", "GUID", "Guid", "guid"] {
            if let text = dict[name] as? String, !text.isEmpty, text.count <= 60 {
                return text.replacingOccurrences(of: "/", with: "-")
            }
        }
        return nil
    }

    private static func simple(_ value: Any, _ key: String) -> SaveValue? {
        let key = key.isEmpty ? "Value" : key
        if let text = value as? String {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return SaveValue(key: key, text: t, number: t.isEmpty || t.count > 24 ? nil : Double(t))
        }
        #if canImport(Darwin)
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return SaveValue(key: key, text: n.boolValue ? "true" : "false", number: n.boolValue ? 1 : 0) }
            return SaveValue(key: key, text: PlayText.number(n.doubleValue), number: n.doubleValue)
        }
        #else
        if let b = value as? Bool { return SaveValue(key: key, text: b ? "true" : "false", number: b ? 1 : 0) }
        if let n = value as? NSNumber { return SaveValue(key: key, text: PlayText.number(n.doubleValue), number: n.doubleValue) }
        #endif
        if let d = value as? Date { return SaveValue(key: key, text: ISO8601DateFormatter().string(from: d), number: d.timeIntervalSince1970) }
        return nil
    }

    private static func unique(_ list: [SaveValue]) -> [SaveValue] {
        var seen = Set<String>()
        return list.filter { seen.insert($0.key).inserted }
    }

    // MARK: What changed

    /// A short record of every value, to compare with next time.
    static func snapshot(_ scan: SaveScan) -> [String: String] {
        var out: [String: String] = [:]
        for file in scan.files {
            for v in file.values where out.count < 20_000 { out[file.path + "|" + v.key] = v.text }
        }
        return out
    }

    /// The values that are new or different since the last record. Numbers that went up come first.
    static func changes(from before: [String: String], to scan: SaveScan) -> [SaveChange] {
        guard !before.isEmpty else { return [] }
        let files = Set(before.keys.compactMap { $0.split(separator: "|", maxSplits: 1).first.map(String.init) })
        var up: [SaveChange] = [], other: [SaveChange] = []
        for file in scan.files where files.contains(file.path) {
            for v in file.values {
                let old = before[file.path + "|" + v.key]
                guard old != v.text else { continue }
                let change = SaveChange(file: file.path, key: v.key, before: old, after: v.text)
                if let n = v.number, let o = old.flatMap({ Double($0.replacingOccurrences(of: ",", with: "")) }), n > o { up.append(change) }
                else { other.append(change) }
                if up.count + other.count >= 400 { return up + other }
            }
        }
        return up + other
    }
}
