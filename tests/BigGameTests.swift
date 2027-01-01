// Tests for which games get the whole app, and for what's said when one ends by itself. Part of LogicTests.

import Foundation

extension LogicTests {
    static func bigGames() {
        let gb = 1_073_741_824.0
        func stopped(used: Double, left: Double, grew: Double = 0, crashed: Bool = false, reason: String = "") -> StoppedGame {
            var game = StoppedGame(key: "k", shown: true, reason: reason, used: used * gb, left: left * gb, crashed: crashed)
            game.grew = grew * gb
            return game
        }

        // By name, whatever the file calls itself
        expect(["Mario Kart World", "MARIO KART™ WORLD", "Mario-Kart World 1.8", "mario  kart world (inside)"].allSatisfy(WholeApps.isKnown), "Mario Kart World")
        expect(!["Schedule I", "Mario Kart 8 Deluxe", "Super Mario Kart Worldwide", "Kart World", ""].contains(where: WholeApps.isKnown), "games that aren't it")

        // What ran out, and what only ended
        expect(stopped(used: 6.3, left: 0.2).ranOut, "almost nothing left")
        expect(stopped(used: 5.4, left: 1.1, grew: 0.7).ranOut, "still loading, and the next second would have taken the rest")
        expect(!stopped(used: 5.4, left: 1.1, grew: 0.1).ranOut && !stopped(used: 3.9, left: 2.6, grew: 2).ranOut, "more to spare")
        expect(!stopped(used: 6.3, left: 0.2, crashed: true).ranOut && !stopped(used: 6.3, left: 0.2, reason: "No.").ranOut, "a crash, or a reason of its own")
        expect(!stopped(used: 0.01, left: 0.1).ranOut && !StoppedGame(key: "k", shown: true, reason: "").ranOut, "nothing used yet, or nothing known")

        // Known games get it from the start, others once they've run out, and what the player picked stays
        var apps = WholeApps()
        expect(apps.why("m", "Mario Kart World", more: true) == .known && apps.why("m", "Mario Kart World", more: false) == nil, "known")
        expect(apps.why("k", "Schedule I", more: true) == nil, "beside the launcher")
        expect(!apps.learn(stopped(used: 3, left: 3), more: true) && !apps.learn(stopped(used: 6.3, left: 0.1), more: false) && apps == WholeApps(), "nothing learned")
        expect(apps.learn(stopped(used: 6.3, left: 0.1), more: true) && apps.why("k", "Schedule I", more: true) == .ranOut, "learned")
        apps.picked["k"] = false
        apps.picked["m"] = false
        expect(apps.why("k", "Schedule I", more: true) == nil && apps.why("m", "Mario Kart World", more: true) == nil, "turned off by hand")
        expect(!apps.learn(stopped(used: 6.3, left: 0.1), more: true), "and it stays off")
        apps.picked["k"] = true
        expect(apps.why("k", "Schedule I", more: false) == .picked, "turned on by hand")
        apps.forget("k")
        expect(apps.why("k", "Schedule I", more: true) == nil && apps.picked == ["m": false], "forgotten with the game")

        // One iPhone with 12 GB gives 8191 MB and 6655 MB
        expect(WholeApps.gives(whole: 8191 * 1_048_576, beside: 6655 * 1_048_576) && WholeApps.gives(whole: 8191 * 1_048_576, beside: nil), "more")
        expect(!WholeApps.gives(whole: 6144 * 1_048_576, beside: 6143 * 1_048_576), "the same on another iPhone")

        // What it says
        var game = stopped(used: 6.3, left: 0.2)
        expect(game.words("Kart").contains("Try “Give it the whole app”"), "a way out: \(game.words("Kart"))")
        game.moved = true
        expect(game.words("Kart") == "Kart ran out of memory, so from now on it gets the whole app. Press Play to go on from your last save.", "moved: \(game.words("Kart"))")
        expect(stopped(used: 0.01, left: 6).words("Kart").hasSuffix("memory wasn't the reason."), "not memory")
        expect(stopped(used: 2, left: 4, crashed: true).words("Kart").contains("It crashed."), "a crash")
    }
}
