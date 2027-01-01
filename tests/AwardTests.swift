// Tests for a game's own achievements: reading Steam's list, and telling from a save or a log that one was reached.
// Part of LogicTests.

import Foundation

extension LogicTests {
    static func awards() {
        let files = FileManager.default
        let root = files.temporaryDirectory.appendingPathComponent("awards-" + UUID().uuidString)
        defer { try? files.removeItem(at: root) }
        func write(_ path: String, _ text: String) {
            let url = root.appendingPathComponent(path)
            try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }

        // Steam's answer, the way it came on January 1, 2027
        let steam = """
        {"response":{"achievements":[
        {"internal_name":"COMPLETE_PROLOGUE","localized_name":"Left in the Dust","localized_desc":"Complete the prologue.","icon":"e07b.jpg","icon_gray":"4da9.jpg","hidden":false,"player_percent_unlocked":"70.8","internal_key":256,"groupid":0,"archived":false,"progress_type":0},
        {"internal_name":"BUSINESSMAN","localized_name":"Businessman","localized_desc":"Attain a net worth of $100,000.","icon":"de68.jpg","hidden":false,"player_percent_unlocked":"54.1"},
        {"internal_name":"FINISHING_THE_JOB","localized_name":"Finishing the Job","localized_desc":"Defeat them.","icon":"028a.jpg","hidden":true,"player_percent_unlocked":"11.2"},
        {"internal_name":"NEW_ONE","localized_name":"Something New","localized_desc":"Added in an update.","icon":"","hidden":false}]}}
        """
        let read = Awards.read(Data(steam.utf8), app: 3164500, name: "Schedule I", now: 5)
        expect(read?.awards.count == 4 && read?.source == .steam && read?.awards[0].icon == "https://cdn.cloudflare.steamstatic.com/steamcommunity/public/images/apps/3164500/e07b.jpg", "Steam's list: \(String(describing: read))")
        expect(read?.awards[1].share == 54.1 && read?.awards[2].secret == true && read?.awards[3].icon == nil, "its details")
        expect(Awards.read(Data("{\"response\":{}}".utf8), app: 1, name: "x")?.source == AwardSet.Source.none, "a game without any")
        expect(Awards.read(Data("<html>".utf8), app: 1, name: "x") == nil, "an answer that isn't one")

        // Schedule I
        guard let known = Awards.known("Schedule I"), let read else { expect(false, "Schedule I isn't known"); return }
        expect(known.awards.count == 13 && known.listed.count == 9 && Awards.known("Hades II") == nil, "known: \(known.awards.count), \(known.listed.count) listed")
        var set = Awards.merge(known, read)
        expect(set.awards.count == 14 && set.listed.count == 9 && set.awards[0].icon != nil && set.awards[0].clues?.count == 2, "merged: \(set.awards.count), \(set.listed.count) listed")
        expect(Awards.merge(nil, read) == read, "nothing to merge with")
        let slot = "Documents/Saves/TempPlayer/SaveGame_1/"
        write(slot + "Metadata.json", #"{"DataType":"MetaData","PlayTutorial":true}"#)
        write(slot + "Money.json", #"{"OnlineBalance":0,"Networth":0}"#)
        write(slot + "TutorialProgress/Money.json", #"{"Networth":5000000}"#)
        write(slot + "TutorialProgress/Quests.json", #"{"Quests":[{"DataType":"QuestData","Title":"Welcome to Hyland Point","State":2}]}"#)
        write("Documents/Session.log", "Log Pulled achievement stats. Unlocked achievement count: 0\nLog Loading save game\n")
        var look = Awards.look(set, game: "g", in: root, learn: true)
        set = look.set
        expect(!look.checks.values.contains { $0.met } && set.begun.count == 1 && set.listed.count == 9, "a new save, still in its tutorial: \(look.checks)")
        // The prologue is done, and there's money
        write(slot + "Metadata.json", #"{"DataType":"MetaData","PlayTutorial":false}"#)
        write(slot + "Money.json", #"{"OnlineBalance":900,"Networth":123456.5}"#)
        write(slot + "NPCs.json", #"{"NPCs":[{"ID":"kyle_cooley","Recruited":false},{"ID":"benji_coleman","Recruited":true}]}"#)
        write(slot + "Quests.json", #"{"Quests":[{"Title":"Welcome to Hyland Point","State":2},{"Title":"Finishing the Job","State":1}]}"#)
        write(slot + "Variables.json", #"{"Variables":[{"Name":"TrashRecycled","Value":"120"}]}"#)
        look = Awards.look(set, game: "g", in: root, learn: false)
        let met = look.checks.filter { $0.value.met }.keys.sorted()
        expect(met == ["BUSINESSMAN", "COMPLETE_PROLOGUE", "DEALER_RECRUITED", "RV_DESTROYED"].map { Awards.id("g", $0) }, "reached: \(met)")
        expect(look.checks[Awards.id("g", "BIGWIG")]?.value == 123456.5, "how far along: \(String(describing: look.checks[Awards.id("g", "BIGWIG")]))")
        expect(look.checks[Awards.id("g", "UPSTANDING_CITIZEN")]?.value == 120, "pieces of trash: \(String(describing: look.checks[Awards.id("g", "UPSTANDING_CITIZEN")]))")
        // Finished before the launcher was looking: what's left of it in the save shows that it was played
        expect(Awards.look(known, game: "g", in: root, learn: false).checks[Awards.id("g", "COMPLETE_PROLOGUE")]?.met == true, "a prologue finished earlier")
        // A save that skipped the prologue doesn't count as finishing it
        try? files.removeItem(at: root.appendingPathComponent(slot + "TutorialProgress"))
        var fresh = Awards.look(known, game: "g", in: root, learn: false)
        expect(fresh.checks[Awards.id("g", "COMPLETE_PROLOGUE")] == nil, "the prologue without having seen it start")
        // The game's log says one was reached, so from then on it can tell them all
        write("Documents/Session.log", "Log Pulled achievement stats. Unlocked achievement count: 0\nLog Achievement unlocked: LONG_ARM_OF_THE_LAW\nLog Failed to unlock achievement: MASTER_CHEF\n")
        fresh = Awards.look(fresh.set, game: "g", in: root, learn: false)
        expect(fresh.set.got == ["LONG_ARM_OF_THE_LAW"] && fresh.set.listed.count == 13 && fresh.checks[Awards.id("g", "LONG_ARM_OF_THE_LAW")]?.met == true, "from the log: \(fresh.set.got)")
        // In the launcher's own list
        let list = Awards.achievements(set, game: "g")
        var log = PlayLog()
        let new = log.unlockNew(list, library: ["g"], saves: look.checks)
        expect(list.count == 9 && new.map(\.id).sorted() == met, "unlocked: \(new.map(\.title))")
        expect(log.unlockNew(list, library: ["g"], saves: look.checks).isEmpty, "the same ones unlocked twice")
        let big = list.first { $0.id == Awards.id("g", "BIGWIG") }
        expect(big.map { log.progress($0, library: ["g"], saves: look.checks) } == AchievementProgress(value: 123456.5, goal: 1_000_000), "progress to a million")
        expect(list.last?.note == "A secret until you get it" && Awards.achievements(set, game: "g", has: { _ in true }).last?.note == "Defeat the Benzies family", "a secret one: \(String(describing: list.last?.note))")

        // Lines that mention an achievement without it being reached
        let names = known.awards
        for line in ["Achievement count: 3", "Checking achievement BUSINESSMAN", "Could not unlock achievement Businessman", "Loaded achievement MAGNATE", "Businessman unlocked the door", "achievement Businessman completed: False"] {
            expect(Awards.heard(line, names).isEmpty, "“\(line)” counted: \(Awards.heard(line, names))")
        }
        for line in ["[Steam] Achievement BUSINESSMAN unlocked!", "Unlocking achievement: Businessman", "SetAchievement(BUSINESSMAN)", "Achievement granted \"businessman\""] {
            expect(Awards.heard(line, names) == ["BUSINESSMAN"], "“\(line)” didn't count: \(Awards.heard(line, names))")
        }

        // Another game, matched by itself
        func award(_ id: String, _ title: String, _ note: String) -> GameAward { GameAward(id: id, title: title, note: note) }
        let other = [award("ACH_COINS", "Collector", "Collect 1,000 coins."), award("ACH_BOSS", "Giant Slayer", "Defeat the giant."), award("ACH_RUN", "Quick", "Collect 50 coins in one run."),
                     award("ACH_LVL", "Seasoned", "Reach level 25."), award("ACH_STAR", "Stargazer", "Find a star.")]
        try? files.removeItem(at: root)
        write("Documents/slot2.sav.json", #"{"totalCoins":420,"player":{"level":7,"name":"A"},"flags":{"ACH_BOSS":false,"door":true}}"#)
        write("Documents/settings.json", #"{"level":99,"coins":5000}"#)
        var own = Awards.look(AwardSet(source: .steam, name: "Other", awards: other), game: "o", in: root, learn: true)
        expect(own.set.listed.map(\.id) == ["ACH_COINS", "ACH_BOSS", "ACH_LVL"], "matched: \(own.set.listed.map(\.id))")
        expect(own.set.awards[0].clues?[0].file == "slot*.sav.json" && own.checks[Awards.id("o", "ACH_COINS")]?.value == 420 && !own.checks.values.contains { $0.met }, "its values: \(own.checks)")
        write("Documents/slot3.sav.json", #"{"totalCoins":1000,"player":{"level":25},"flags":{"ACH_BOSS":true}}"#)
        own = Awards.look(own.set, game: "o", in: root, learn: true)
        expect(own.checks.values.filter(\.met).count == 3, "another slot reached them: \(own.checks)")

        // A game nobody lists gets goals from its save, past where it is now
        try? files.removeItem(at: root)
        write("Documents/save1.json", #"{"coins":42,"stars":3,"volume":70,"x":12.5}"#)
        let goals = Awards.look(AwardSet(source: .none, name: "Kart"), game: "k", in: root, learn: true)
        expect(goals.set.source == .save && goals.set.listed.count == 8 && goals.set.listed.allSatisfy { !($0.title.contains("Volume")) }, "goals: \(goals.set.listed.map(\.title))")
        expect(!goals.checks.isEmpty && !goals.checks.values.contains { $0.met }, "none is reached yet: \(goals.checks)")
        expect(Awards.ladder(42) == [50, 100, 500, 1000] && Awards.ladder(0) == [5, 10, 50, 100] && Awards.ladder(1000) == [2500, 5000, 25000, 50000], "round numbers: \(Awards.ladder(42)) \(Awards.ladder(0)) \(Awards.ladder(1000))")
        expect(Awards.look(AwardSet(source: .none, name: "Empty"), game: "e", in: root.appendingPathComponent("nothing"), learn: true).set.listed.isEmpty, "a game without a save")

        // The one number in what an achievement asks for
        func number(_ note: String) -> Double? { Awards.goal(of: award("x", "x", note))?.number }
        expect(number("Attain a net worth of $1,000,000.") == 1_000_000 && number("Earn 5k gold") == 5_000 && number("Earn 2.5 million dollars") == 2_500_000, "numbers")
        expect(number("Win 10 races in a row") == nil && number("Finish 3 races in 2 cups") == nil && number("Beat the game") == nil && number("Win 1 race") == nil, "not that simple")

        // It's kept as a file, and older ones without the newer parts still open
        let data = try? JSONEncoder().encode(["g": set])
        expect(data.flatMap { try? JSONDecoder().decode([String: AwardSet].self, from: $0) } == ["g": set], "stored and read back")
    }
}
