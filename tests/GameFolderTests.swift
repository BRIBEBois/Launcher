// Tests for the folders games keep their files in. Part of LogicTests.

import Foundation

extension LogicTests {
    static func gameFolders() {
        expect(GameFolders.name(for: "Schedule I") == "Schedule I" && GameFolders.name(for: "Pokémon™ Legends: Z-A") == "Pokémon Legends - Z-A", "names")
        expect(GameFolders.name(for: "Ratchet & Clank:Rift / Apart") == "Ratchet & Clank -Rift Apart" && GameFolders.name(for: "..hidden ") == "hidden", "names with marks: \(GameFolders.name(for: "Ratchet & Clank:Rift / Apart"))")
        expect(GameFolders.name(for: "???") == "Game" && GameFolders.name(for: String(repeating: "é", count: 200)).utf8.count <= 80 && GameFolders.name(for: "a\nb\u{0}c") == "a b c", "odd names")

        // What's said about a separate app
        func note(_ came: Double?, _ last: Double, _ played: Double) -> String { GameFolders.note("Skylanders", came: came, last: last, played: played) }
        expect(note(nil, 0, 0).contains("Documents") && !note(nil, 0, 0).contains("delete"), "nothing to delete before it ran")
        expect(note(nil, 5, 600).contains("check that your progress is here first"), "ran, and nothing came over")
        expect(note(10, 5, 600).contains("before you delete") && note(10, 20, 3).contains("before you delete") && note(10, 20, 600).contains("delete that one now"), "after files came over")
        expect(GameFolders.link(URL(fileURLWithPath: "/var/Games/Schedule I"))?.absoluteString == "shareddocuments:///var/Games/Schedule%20I", "a link into Files")

        let files = FileManager.default
        let docs = files.temporaryDirectory.appendingPathComponent("folders-" + UUID().uuidString)
        defer { try? files.removeItem(at: docs) }
        func plist(_ path: String, _ value: [String: Any]) {
            let url = docs.appendingPathComponent(path)
            try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0).write(to: url)
        }
        func read(_ path: String) -> [String: Any] {
            (try? Data(contentsOf: docs.appendingPathComponent(path))).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any] ?? [:]
        }
        func there(_ path: String) -> Bool { files.fileExists(atPath: docs.appendingPathComponent(path).path) }
        func folder(_ app: String) -> [String] { (read("Applications/\(app)/LCAppInfo.plist")["LCContainers"] as? [[String: Any]] ?? []).compactMap { $0["folderName"] as? String } }
        func game(_ app: String, _ title: String, _ codes: [String]) {
            plist("Applications/\(app)/Info.plist", ["CFBundleDisplayName": title, "CFBundleIdentifier": "x.\(app)"])
            plist("Applications/\(app)/LCAppInfo.plist", ["LCDataUUID": codes[0], "kept": 7, "LCContainers": codes.map { ["folderName": $0, "name": $0] }])
            for code in codes {
                plist("Data/Application/\(code)/LCContainerInfo.plist", ["appIdentifier": "x.\(app)", "name": code, "keychainGroupId": 3])
                try? files.createDirectory(at: docs.appendingPathComponent("Data/Application/\(code)/Documents"), withIntermediateDirectories: true)
                try? Data(code.utf8).write(to: docs.appendingPathComponent("Data/Application/\(code)/Documents/save"))
            }
        }
        func save(_ name: String) -> String { (try? String(contentsOf: docs.appendingPathComponent("Games/\(name)/Documents/save"), encoding: .utf8)) ?? "" }

        expect(GameFolders.tidy(docs: docs).isEmpty, "nothing stored yet")
        game("a.app", "Schedule I", ["CODE-A"])
        game("b.app", "Schedule I", ["CODE-B", "CODE-C"])
        plist("Data/Application/CODE-X/LCContainerInfo.plist", ["appIdentifier": "x.gone"])   // the saves of a game that was taken out
        expect(GameFolders.folder("CODE-A", docs: docs).path.hasSuffix("Data/Application/CODE-A"), "before it moved")
        expect(GameFolders.tidy(docs: docs) == ["Schedule I", "Schedule I 2", "Schedule I 3"], "three folders")
        expect(save("Schedule I") == "CODE-A" && save("Schedule I 2") == "CODE-B" && save("Schedule I 3") == "CODE-C", "the saves came along")
        expect(folder("a.app") == ["Schedule I"] && folder("b.app") == ["Schedule I 2", "Schedule I 3"], "the games know")
        let info = read("Applications/a.app/LCAppInfo.plist"), its = read("Games/Schedule I/LCContainerInfo.plist")
        expect(info["LCDataUUID"] as? String == "Schedule I" && info["kept"] as? Int == 7, "the rest of a game's note stays")
        expect(its["appIdentifier"] as? String == "x.a.app" && its["keychainGroupId"] as? Int == 3 && its["name"] as? String == "Schedule I" && its.count == 3, "its folder's note")
        expect(there("Data/Application/CODE-X") && !there("Data/Application/CODE-A"), "only the saves of a game that's gone stay behind")
        expect(GameFolders.folder("Schedule I", docs: docs).path.hasSuffix("Games/Schedule I") && GameFolders.folder("New", docs: docs).path.hasSuffix("Games/New"), "after it moved")
        expect(GameFolders.tidy(docs: docs).isEmpty && folder("b.app") == ["Schedule I 2", "Schedule I 3"], "once is enough")
        expect(GameFolders.free("schedule i", in: docs.appendingPathComponent("Games")) == "schedule i 4", "a name people can tell apart")

        // Cut short right after the folder moved: the game still says the old code
        plist("Games/Zelda/LCContainerInfo.plist", ["appIdentifier": "x.z.app", "name": "CODE-Z", "launcher2CameFrom": "CODE-Z"])
        plist("Applications/z.app/Info.plist", ["CFBundleName": "Zelda"])
        plist("Applications/z.app/LCAppInfo.plist", ["LCDataUUID": "CODE-Z", "LCContainers": [["folderName": "CODE-Z", "name": "CODE-Z"]]])
        expect(GameFolders.tidy(docs: docs) == ["Zelda"] && folder("z.app") == ["Zelda"] && read("Games/Zelda/LCContainerInfo.plist")["launcher2CameFrom"] == nil, "a move that was cut short")
        // And with nothing else left to move
        try? files.removeItem(at: docs.appendingPathComponent("Data"))
        plist("Games/Mario/LCContainerInfo.plist", ["launcher2CameFrom": "CODE-M"])
        plist("Applications/m.app/LCAppInfo.plist", ["LCContainers": [["folderName": "CODE-M", "name": "Mine"]]])
        expect(GameFolders.tidy(docs: docs) == ["Mario"] && folder("m.app") == ["Mario"], "a move that was cut short, and the last one")

        // Every game's folder has a place for files of its own, and a folder someone made there is left alone
        try? files.createDirectory(at: docs.appendingPathComponent("Games/Mine"), withIntermediateDirectories: true)
        GameFolders.neat(docs: docs)
        expect(there("Games/Mario/Documents") && !there("Games/Mine/Documents") && there("Games/Mario/LCContainerInfo.plist"), "its Documents folder is there from the start")
    }
}
