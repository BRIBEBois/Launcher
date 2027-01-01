import Foundation

// MARK: - Where games keep their files
// Each game stored inside has one folder under its own name, so anyone who looks in Files knows whose it is. Plain
// Foundation, so it can be tested without a phone.

enum GameFolders {
    static let place = "Games"
    /// Where they were before, each under a code.
    static let before = "Data/Application"
    private static let card = "LCContainerInfo.plist"   // the engine's note in a game's folder, which says whose it is
    private static let came = "launcher2CameFrom"       // the name it had while it's on its way to its new one

    /// A game's name as a folder can have it. “Ratchet & Clank: Rift Apart” is “Ratchet & Clank - Rift Apart”.
    static func name(for title: String) -> String {
        var out = ""
        for letter in title.precomposedStringWithCanonicalMapping {
            switch letter {
            case ":": out += out.hasSuffix(" ") ? "- " : " -"
            case "/", "\\", "|": out += " "
            case "™", "®", "©", "\"", "*", "?", "<", ">", "%", "#": break
            case _ where letter.unicodeScalars.allSatisfy { CharacterSet.controlCharacters.contains($0) || CharacterSet.newlines.contains($0) }: out += " "
            default: out.append(letter)
            }
        }
        out = out.split(separator: " ").joined(separator: " ")
        while out.hasPrefix(".") || out.hasPrefix(" ") { out.removeFirst() }
        while out.utf8.count > 80 { out.removeLast() }
        while out.hasSuffix(".") || out.hasSuffix(" ") || out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "Game" : out
    }

    /// A name that no folder there has yet. iPhone sees “schedule i” and “Schedule I” as two names, but people don't.
    static func free(_ title: String, in folder: URL) -> String {
        let taken = Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).map { $0.lowercased() })
        let plain = name(for: title)
        var name = plain, number = 2
        while taken.contains(name.lowercased()) { name = "\(plain) \(number)"; number += 1 }
        return name
    }

    /// A game's folder by its name there. One that couldn't be moved yet is still where it was.
    static func folder(_ name: String, docs: URL) -> URL {
        let new = docs.appendingPathComponent(place).appendingPathComponent(name), old = docs.appendingPathComponent(before).appendingPathComponent(name)
        let files = FileManager.default
        return !files.fileExists(atPath: new.path) && files.fileExists(atPath: old.path) ? old : new
    }

    /// Moves the folders of earlier builds to where they belong, under their games' names. It happens before anything else
    /// looks at them, nothing is copied, and a move that's cut short is finished the next time.
    @discardableResult
    static func tidy(docs: URL) -> [String] {
        let files = FileManager.default
        let old = docs.appendingPathComponent(before), new = docs.appendingPathComponent(place), apps = docs.appendingPathComponent("Applications")
        guard (try? files.contentsOfDirectory(atPath: old.path))?.isEmpty == false || !halfway(new).isEmpty else { return [] }
        var done: [String] = []
        for app in ((try? files.contentsOfDirectory(atPath: apps.path)) ?? []).sorted() where app.hasSuffix(".app") {
            let note = apps.appendingPathComponent(app).appendingPathComponent("LCAppInfo.plist")
            guard var info = read(note), var folders = info["LCContainers"] as? [[String: Any]] else { continue }
            let about = read(apps.appendingPathComponent(app).appendingPathComponent("Info.plist")) ?? [:]
            let title = about["CFBundleDisplayName"] as? String ?? about["CFBundleName"] as? String ?? String(app.dropLast(4))
            var changed = false
            for i in folders.indices where folders[i]["bookmarkData"] == nil {
                guard let code = folders[i]["folderName"] as? String, !code.isEmpty, !files.fileExists(atPath: new.appendingPathComponent(code).path) else { continue }
                let from = old.appendingPathComponent(code)
                let name: String
                if let moved = halfway(new)[code] {
                    name = moved
                } else if files.fileExists(atPath: from.path) {
                    name = free(title, in: new)
                    do {
                        try files.createDirectory(at: new, withIntermediateDirectories: true)
                        var its = read(from.appendingPathComponent(card)) ?? [:]
                        its[came] = code
                        try write(its, to: from.appendingPathComponent(card))
                        try files.moveItem(at: from, to: new.appendingPathComponent(name))
                    } catch { continue }   // it stays where it was, and still works there
                } else { continue }
                folders[i]["folderName"] = name
                if folders[i]["name"] as? String == code { folders[i]["name"] = name }
                if info["LCDataUUID"] as? String == code { info["LCDataUUID"] = name }
                changed = true
                done.append(name)
            }
            guard changed else { continue }
            info["LCContainers"] = folders
            guard (try? write(info, to: note)) != nil else { continue }
            // Only once the game knows its folder's new name is the old one forgotten
            for name in done {
                let its = new.appendingPathComponent(name).appendingPathComponent(card)
                guard var kept = read(its), kept[came] != nil else { continue }
                if kept["name"] as? String == kept[came] as? String { kept["name"] = name }
                kept[came] = nil
                try? write(kept, to: its)
            }
        }
        return done
    }

    /// What only the launcher needs, at the top and inside each game's folder.
    private static let parts = ["Applications", "Data", "Tweaks", "Artwork", "Strata3", "StrataJIT"]
    private static let inside = ["Library", "SystemData", "tmp", card]

    /// Leaves only what people look for showing in Files: Games, a folder for each game, and the game's Documents in it.
    /// The rest stays where it is and works as before, and Files just doesn't list it. Anything else there was put there by
    /// someone, so it stays in sight.
    static func neat(docs: URL) {
        let games = docs.appendingPathComponent(place), files = FileManager.default
        for part in parts { hide(docs.appendingPathComponent(part)) }
        for name in (try? files.contentsOfDirectory(atPath: games.path)) ?? [] {
            let game = games.appendingPathComponent(name)
            guard files.fileExists(atPath: game.appendingPathComponent(card).path) else { continue }   // not one of ours
            for part in inside { hide(game.appendingPathComponent(part)) }
            try? files.createDirectory(at: game.appendingPathComponent("Documents"), withIntermediateDirectories: true)
        }
    }

    private static func hide(_ url: URL) {
        var place = url, marks = URLResourceValues()
        guard FileManager.default.fileExists(atPath: url.path), (try? url.resourceValues(forKeys: [.isHiddenKey]))?.isHidden != true else { return }
        marks.isHidden = true
        try? place.setResourceValues(marks)
    }

    /// Folders that were moved while their games didn't hear of it: the old code, and the name they have now.
    private static func halfway(_ new: URL) -> [String: String] {
        var out: [String: String] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: new.path)) ?? [] {
            if let code = read(new.appendingPathComponent(name).appendingPathComponent(card))?[came] as? String { out[code] = name }
        }
        return out
    }

    /// What to say about a game's folder, and about an app of the same game that may still be on the phone. `came` is when
    /// files from that app were added, `last` when the game was last opened here, and `played` how long it has run.
    static func note(_ title: String, came: Double?, last: Double, played: Double) -> String {
        let all = "Everything \(title) keeps is in this folder."
        let ran = played >= 60
        if let came {
            return ran && last > came
                ? "The files you added are in, and \(title) has run with them. If it's also on your iPhone as an app of its own, you can delete that one now, and its folder goes with it."
                : "The files you added are in. Play \(title) here once to see that it works, before you delete its separate app."
        }
        return ran
            ? all + " If it's also on your iPhone as an app of its own, check that your progress is here first. Then you can delete that one, and its folder goes with it."
            : all + " If it needs files of its own, put them in its Documents folder."
    }

    /// Opens that folder in the Files app.
    static func link(_ folder: URL) -> URL? {
        folder.path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed).flatMap { URL(string: "shareddocuments://" + $0) }
    }

    private static func read(_ url: URL) -> [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
    }
    private static func write(_ value: [String: Any], to url: URL) throws {
        try PropertyListSerialization.data(fromPropertyList: value, format: .binary, options: 0).write(to: url, options: .atomic)
    }
}
