// Tests for save backups: making one, checking it, and putting saves back. Part of LogicTests.

import Foundation

extension LogicTests {
    static func put(_ root: URL, _ path: String, _ text: String) {
        let url = root.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: url)
    }

    static func big(_ root: URL, _ path: String, _ bytes: Int) {
        let url = root.appendingPathComponent(path)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        if let f = try? FileHandle(forWritingTo: url) { try? f.truncate(atOffset: UInt64(bytes)); try? f.close() }
    }

    static func text(_ root: URL, _ path: String) -> String? {
        (try? Data(contentsOf: root.appendingPathComponent(path))).map { String(decoding: $0, as: UTF8.self) }
    }

    static func fails(_ work: () throws -> Void) -> String? {
        do { try work(); return nil } catch { return (error as? SaveTrouble)?.text ?? "\(error)" }
    }

    static func saveBackups() {
        let files = FileManager.default
        let place = files.temporaryDirectory.appendingPathComponent("saves-" + UUID().uuidString)
        defer { try? files.removeItem(at: place) }
        let hades = place.appendingPathComponent("Data/one"), zelda = place.appendingPathComponent("Data/two")
        put(hades, "Documents/Saves/Profile1.sav", "chamber 12")
        put(hades, "Documents/Saves/Émile ✓.sav", "a name with accents")
        put(hades, "Documents/Saves/empty.sav", "")
        put(hades, "Library/Preferences/com.example.hades.plist", "settings")
        put(hades, "Library/Caches/shaders.bin", "junk")
        put(hades, "tmp/x", "junk")
        put(hades, "LCContainerInfo.plist", "the engine's")
        put(hades, "Documents/music/theme.txt", "a small folder with a game-data name")
        big(hades, "Documents/patch.pak", 70_000_000)
        put(zelda, "Documents/save/slot0.sav", String(repeating: "heart ", count: 300_000))
        big(zelda, "Documents/romfs/a.bin", 30_000_000)
        try? files.createSymbolicLink(at: zelda.appendingPathComponent("Documents/link"), withDestinationURL: hades)

        // What a backup takes, and what it says it left out
        let plan = (try? SaveArchive.plan(hades)) ?? .init()
        expect(Set(plan.files) == ["Documents/Saves/Profile1.sav", "Documents/Saves/Émile ✓.sav", "Documents/Saves/empty.sav",
                                   "Library/Preferences/com.example.hades.plist", "Documents/music/theme.txt"], "the wrong files count as saves: \(plan.files)")
        expect(plan.leftOut == [.init(path: "Documents/patch.pak", bytes: 70_000_000)], "a big file left out isn't listed: \(plan.leftOut)")
        expect((try? SaveArchive.plan(zelda))?.leftOut == [.init(path: "Documents/romfs", bytes: 30_000_000)], "the game's own data wasn't left out")
        expect((try? SaveArchive.plan(zelda))?.files == ["Documents/save/slot0.sav"], "a link was followed")

        // Making one
        let zip = place.appendingPathComponent("backup.zip")
        let sources = [SaveSource(bundle: "com.example.hades", title: "Hades II", root: hades),
                       SaveSource(bundle: "com.example.zelda", title: "Zelda: Ocarina / Time", root: zelda),
                       SaveSource(bundle: "com.example.other", title: "hades ii", root: place.appendingPathComponent("Data/three"))]
        put(sources[2].root, "Documents/a", "1")
        var made: SaveManifest? = nil
        expect(fails { made = try SaveArchive.write(sources, launcher: Data("{\"games\":[]}".utf8), to: zip, now: t0) } == nil, "couldn't make a backup")
        guard let made, made.games.count == 3 else { return expect(false, "the backup has the wrong games") }
        expect(made.games.map(\.files) == [5, 1, 1] && made.games[1].bytes == 1_800_000, "the counts are off: \(made.games.map(\.files))")
        expect(Set(made.games.map { $0.folder.lowercased() }).count == 3 && !made.games[1].folder.dropFirst(6).contains("/"), "two games share a folder: \(made.games.map(\.folder))")
        expect((try? SaveArchive.check(zip)) == made && (try? SaveArchive.contents(zip)) == made, "it doesn't read back the same")
        expect((try? SaveArchive.launcher(zip)) == Data("{\"games\":[]}".utf8), "the launcher's own backup isn't in it")
        expect((try? files.contentsOfDirectory(atPath: place.path))?.contains { $0.hasSuffix(".part") } == false, "a half-written file was left behind")
        // Any other app can open it
        if let keep = ProcessInfo.processInfo.environment["KEEP_ZIP"] { try? files.removeItem(atPath: keep); try? files.copyItem(atPath: zip.path, toPath: keep) }

        // Putting saves back: exact, with the old ones kept, and the game's big files left alone
        put(hades, "Documents/Saves/Profile1.sav", "chamber 1")
        put(hades, "Documents/Saves/Profile2.sav", "started later")
        let before = place.appendingPathComponent("before.zip")
        expect(fails { try SaveArchive.restore(made.games[0], from: zip, into: hades, before: before) } == nil, "couldn't put saves back")
        expect(text(hades, "Documents/Saves/Profile1.sav") == "chamber 12" && text(hades, "Documents/Saves/Émile ✓.sav") == "a name with accents", "the saves aren't the ones from the backup")
        expect(text(hades, "Documents/Saves/Profile2.sav") == nil, "a save from after the backup is still mixed in")
        expect(text(hades, "LCContainerInfo.plist") == "the engine's" && files.fileExists(atPath: hades.appendingPathComponent("Documents/patch.pak").path), "restoring touched the game's own files")
        expect((try? SaveArchive.contents(before))?.games.first?.files == 6, "the replaced saves weren't kept")
        let fresh = place.appendingPathComponent("Data/new")
        expect(fails { try SaveArchive.restore(made.games[1], from: zip, into: fresh, before: before) } == nil && text(fresh, "Documents/save/slot0.sav")?.count == 1_800_000, "couldn't restore into a game that was just added")
        expect(fails { try SaveArchive.restore(SaveArchive.contents(before).games[0], from: before, into: hades, before: nil) } == nil && text(hades, "Documents/Saves/Profile2.sav") == "started later", "couldn't undo a restore")
        expect((try? files.contentsOfDirectory(atPath: place.appendingPathComponent("Data").path))?.contains { $0.hasPrefix(".") } == false, "leftovers beside the games")

        // Damage is noticed, and nothing is replaced then
        put(hades, "Documents/Saves/Profile1.sav", "now")
        var raw = (try? Data(contentsOf: zip)) ?? Data()
        if let spot = raw.range(of: Data("chamber 12".utf8)) { raw[spot.lowerBound] = 0x43 }
        let hurt = place.appendingPathComponent("hurt.zip")
        try? raw.write(to: hurt)
        expect(fails { _ = try SaveArchive.check(hurt) }?.contains("damaged") == true, "a changed byte wasn't noticed")
        expect(fails { try SaveArchive.restore(made.games[0], from: hurt, into: hades, before: nil) } != nil && text(hades, "Documents/Saves/Profile1.sav") == "now", "a damaged backup replaced a save")
        try? raw.prefix(raw.count / 2).write(to: hurt)
        expect(fails { _ = try SaveArchive.check(hurt) } != nil, "half a backup passed")
        try? Data("not a zip".utf8).write(to: hurt)
        expect(fails { _ = try SaveArchive.check(hurt) } != nil, "a text file passed")

        // A backup made to write outside the game's folder is refused
        for name in ["../../evil", "a/../../evil", "/evil", "tmp/x", "LCContainerInfo.plist"] {
            let bad = place.appendingPathComponent("bad.zip")
            try? files.removeItem(at: bad)
            let item = SaveManifest.Item(bundle: "b", title: "B", folder: "saves/B", files: 1, bytes: 1)
            _ = fails {
                let w = try ZipWriter(bad)
                try w.add("saves/B/" + name, Data("x".utf8))
                try w.add(SaveArchive.manifestName, JSONEncoder().encode(SaveManifest(made: 0, games: [item])))
                try w.finish()
            }
            expect(fails { try SaveArchive.restore(item, from: bad, into: hades, before: nil) } != nil, "took \(name)")
        }
        expect(!files.fileExists(atPath: place.appendingPathComponent("evil").path) && !files.fileExists(atPath: place.appendingPathComponent("Data/evil").path), "a file landed outside the folder")

        // The daily copies: seven stay, and nothing that isn't one of them is ever cleared
        let days = (1...9).map { SaveKeeper.name(Date(timeIntervalSince1970: t0 + Double($0) * 86_400)) }
        let others = ["Launcher 2 saves.zip", "Launcher 2 saves 2026-12-28 14.30.zip", "My Launcher 2 saves 2020-01-01.zip", "photo.jpg"]
        expect(Set(SaveKeeper.old(days.shuffled() + others)) == Set(days.prefix(2)), "the wrong copies are cleared: \(SaveKeeper.old(days + others))")
        expect(SaveKeeper.old(others).isEmpty && SaveKeeper.old(Array(days.prefix(7))).isEmpty, "cleared a copy too soon")

        // Names
        expect(SaveArchive.safeName("Zelda: Ocarina / Time", or: "x") == "Zelda Ocarina Time" && SaveArchive.safeName("///", or: "com.a") == "com.a", "folder names")
        expect(SaveArchive.fileName(Date(timeIntervalSince1970: 0), calendar: utc()) == "Launcher 2 saves 1969-12-31 19.00.zip", "the file's name")
        var sum = Checksum()
        sum.add(Data("123456789".utf8))
        expect(sum.value == 0xCBF4_3926, "the checksum isn't the usual one")
    }
}
