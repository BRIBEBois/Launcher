// Tests for bringing in saves from somewhere else. Part of LogicTests.

import Foundation

extension LogicTests {
    static func saveImports() {
        let slot = ["Money.json", "Game.json", "Metadata.json", "Time.json", "Products.json", "Cartel.json", "Trash.json", "Properties/RV.json", "NPCs/Kyle Cooley/NPC.json"]
        let full = slot + ["Quests.json", "Rank.json", "Variables.json", "NPCs.json", "Players/Player_0/Player.json", "Players/Player_0/Inventory.json"]
        let base = "Documents/Saves/TempPlayer/"
        // What Schedule I's folder holds on the phone: a new game, still in its tutorial
        let there = slot.map { base + "SaveGame_1/" + $0 } + full.map { base + "SaveGame_1/TutorialProgress/" + $0 }
            + [base + "WriteTest.txt", "Documents/Session.log", "Library/Preferences/com.example.plist"]
        func plan(_ coming: [String], _ have: [String]? = nil) -> SaveImport.Plan? { SaveImport.plan(coming, into: have ?? there) }
        func to(_ p: SaveImport.Plan?, _ from: String) -> String? { p?.moves.first { $0.from == from }?.to }

        // One slot, zipped by Files
        var p = plan(full.map { "SaveGame_1/" + $0 } + ["__MACOSX/SaveGame_1/._Money.json", "SaveGame_1/.DS_Store"])
        expect(to(p, "SaveGame_1/Money.json") == base + "SaveGame_1/Money.json" && p?.moves.count == full.count, "one slot: \(String(describing: p?.moves.prefix(3)))")
        expect(p?.replaced.contains(base + "SaveGame_1/TutorialProgress/Quests.json") == true && p?.replaced.contains(base + "SaveGame_1/NPCs/Kyle Cooley/NPC.json") == true,
               "the old slot isn't replaced whole: \(String(describing: p?.replaced))")
        expect(p?.replaced.contains(base + "WriteTest.txt") == false && p?.replaced.contains("Documents/Session.log") == false, "something else was replaced")
        expect(p.map(SaveImport.words) == "“SaveGame_1”", "it's called \(String(describing: p.map(SaveImport.words)))")
        // Another slot goes beside the one that's there
        p = plan(full.map { "SaveGame_2/" + $0 })
        expect(to(p, "SaveGame_2/Quests.json") == base + "SaveGame_2/Quests.json" && p?.replaced.isEmpty == true, "a second slot: \(String(describing: p))")
        // A computer's whole folder, where the player's number stands in for TempPlayer
        p = plan(full.map { "Saves/76561190000000001/SaveGame_1/" + $0 } + full.map { "Saves/76561190000000001/SaveGame_3/" + $0 } + ["Saves/76561190000000001/WriteTest.txt"])
        expect(to(p, "Saves/76561190000000001/SaveGame_1/Rank.json") == base + "SaveGame_1/Rank.json" && to(p, "Saves/76561190000000001/SaveGame_3/Rank.json") == base + "SaveGame_3/Rank.json",
               "a computer's saves: \(String(describing: p?.moves.prefix(2)))")
        expect(p.map(SaveImport.words) == "“SaveGame_1” and “SaveGame_3”", "they're called \(String(describing: p.map(SaveImport.words)))")
        p = plan(full.map { "76561190000000001/SaveGame_1/" + $0 })
        expect(to(p, "76561190000000001/SaveGame_1/Rank.json") == base + "SaveGame_1/Rank.json", "the player's folder alone")
        // The installed copy's folder, the way Files shows it, and its files without a folder round them
        p = plan(full.map { "Schedule I/Saves/TempPlayer/SaveGame_1/" + $0 } + ["Schedule I/Session.log", "Schedule I/Saves/TempPlayer/WriteTest.txt"])
        expect(to(p, "Schedule I/Saves/TempPlayer/SaveGame_1/Rank.json") == base + "SaveGame_1/Rank.json" && to(p, "Schedule I/Session.log") == "Documents/Session.log", "the installed copy's folder: \(String(describing: p?.moves.prefix(3)))")
        p = plan(full)
        expect(to(p, "Money.json") == base + "SaveGame_1/Money.json", "loose files: \(String(describing: p?.moves.prefix(3)))")
        // A backup of a whole container
        p = plan(full.map { "Schedule I/Documents/Saves/TempPlayer/SaveGame_1/" + $0 } + ["Schedule I/Library/Caches/x", "Schedule I/Library/Preferences/com.example.plist", "Schedule I/tmp/y"])
        expect(to(p, "Schedule I/Documents/Saves/TempPlayer/SaveGame_1/Rank.json") == base + "SaveGame_1/Rank.json" && p?.moves.count == full.count + 1, "a whole container: \(String(describing: p?.moves.count))")
        // Another game's saves, pictures, and nothing to go by
        expect(plan(["Holiday/IMG_1.jpg", "Holiday/IMG_2.jpg"]) == nil && plan(["profile.sav"]) == nil && plan([]) == nil && plan(["../x", "/etc/passwd"]) == nil, "anything goes in")
        expect(plan(full.map { "SaveGame_1/" + $0 }, ["Library/Preferences/com.example.plist"]) == nil, "a game that never saved took saves")
        // Games that keep loose files
        let hades = ["Documents/Saves/Profile1.sav", "Documents/Saves/Profile1.v.sav", "Documents/Saves/settings.ini"]
        p = plan(["Profile2.sav"], hades)
        expect(to(p, "Profile2.sav") == "Documents/Saves/Profile2.sav" && p?.replaced.isEmpty == true, "one file: \(String(describing: p))")
        p = plan(["Hades II/Profile1.sav", "Hades II/Profile1.v.sav"], hades)
        expect(p == nil || to(p, "Hades II/Profile1.sav") == "Documents/Saves/Profile1.sav", "a renamed folder: \(String(describing: p))")
        p = plan(["Saves/Profile1.sav", "Saves/Profile1.v.sav"], hades)
        expect(to(p, "Saves/Profile1.sav") == "Documents/Saves/Profile1.sav" && p?.replaced == ["Documents/Saves/Profile1.sav", "Documents/Saves/Profile1.v.sav"], "loose saves replace more than themselves: \(String(describing: p))")

        // For real, with a zip made by something else. Its files are squeezed.
        let files = FileManager.default
        let place = files.temporaryDirectory.appendingPathComponent("import-" + UUID().uuidString)
        defer { try? files.removeItem(at: place) }
        let root = place.appendingPathComponent("Data/one"), zip = place.appendingPathComponent("old.zip"), before = place.appendingPathComponent("kept/before.zip")
        for path in there { put(root, path, "new " + path) }
        try? files.createDirectory(at: place, withIntermediateDirectories: true)
        try? Data(base64Encoded: squeezed)!.write(to: zip)
        let game = SaveSource(bundle: "com.example.s", title: "Schedule I", root: root)
        do {
            let found = try SaveImport.look(zip, into: root)
            try SaveImport.add(zip, found, into: root, game: game, before: before)
            expect(text(root, base + "SaveGame_1/Money.json") == #"{"Networth":250000.0}"#, "the money that came in: \(text(root, base + "SaveGame_1/Money.json") ?? "nothing")")
            expect(text(root, base + "SaveGame_1/Quests.json")?.count == 20_000 && text(root, base + "SaveGame_1/Rank.json") == "{}", "a long file, or a tiny one")
            expect(text(root, base + "SaveGame_1/TutorialProgress/Quests.json") == nil && text(root, base + "WriteTest.txt") != nil, "what stayed and what went")
            let kept = try SaveArchive.check(before)
            try SaveArchive.restore(kept.games[0], from: before, into: root, before: nil)
            expect(text(root, base + "SaveGame_1/Money.json") == "new " + base + "SaveGame_1/Money.json" && text(root, base + "SaveGame_1/TutorialProgress/Quests.json") != nil, "the earlier saves didn't come back")
            let left = (try? files.contentsOfDirectory(atPath: root.deletingLastPathComponent().path)) ?? []
            expect(left == ["one"], "something was left behind: \(left)")
        } catch { expect(false, "bringing saves in: \(error)") }
        // A damaged one changes nothing
        var bad = Data(base64Encoded: squeezed)!
        bad[bad.startIndex + 90] ^= 0xFF
        try? bad.write(to: zip)
        let trouble = fails { try SaveImport.add(zip, try SaveImport.look(zip, into: root), into: root, game: game, before: before) }
        expect(trouble != nil && text(root, base + "SaveGame_1/Money.json") == "new " + base + "SaveGame_1/Money.json", "a damaged zip went in")
        // A single file
        let one = place.appendingPathComponent("Money.json")
        try? Data("{}".utf8).write(to: one)
        put(root, "Documents/solo/Only.sav", "old")
        try? Data("mine".utf8).write(to: place.appendingPathComponent("Only.sav"))
        let solo = fails {
            let url = place.appendingPathComponent("Only.sav")
            try SaveImport.add(url, try SaveImport.look(url, into: root), into: root, game: game, before: before)
        }
        expect(solo == nil && text(root, "Documents/solo/Only.sav") == "mine", "one file: \(solo ?? "")")
    }

    /// A small save, zipped the usual way.
    private static let squeezed = """
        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
        """.filter { !$0.isWhitespace }
}
