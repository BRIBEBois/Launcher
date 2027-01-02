// Tests for the playtime, achievement and save-reading logic. They need no phone or simulator:
//   swiftc -swift-version 5 -parse-as-library native/Shared/Signal.swift native/Sources/PlayLog.swift \
//     native/Sources/Achievements.swift native/Sources/SaveReader.swift native/Sources/Hosted.swift native/Sources/SaveArchive.swift \
//     tests/LogicTests.swift tests/SaveTests.swift -o logic && ./logic

import Foundation

@main
struct LogicTests {
    static var passed = 0
    static var failures: [String] = []

    static func expect(_ ok: Bool, _ what: @autoclosure () -> String, line: Int = #line) {
        if ok { passed += 1 } else { failures.append("line \(line): \(what())") }
    }

    static func main() {
        timing()
        hosted()
        saveBackups()
        saveImports()
        awards()
        bigGames()
        gameFolders()
        trophies()
        totals()
        storage()
        changesByHand()
        achievements()
        saves()
        words()
        print("\(passed) passed, \(failures.count) failed")
        for f in failures { print("  FAIL \(f)") }
        exit(failures.isEmpty ? 0 : 1)
    }

    // MARK: Helpers

    static let t0: Double = 1_798_000_000

    static func opened(_ game: String = "hades", at: Double = t0, awake: Double = 50_000) -> PlayLog {
        var log = PlayLog()
        log.opened = OpenedGame(game: game, at: at, awake: awake)
        return log
    }

    static func on(_ at: Double, front: Bool = false, by: String = "app") -> FocusSignal {
        FocusSignal(at: t0 + at, awake: 50_000 + at, on: true, front: front, by: by)
    }

    static func off(_ at: Double, by: String = "app") -> FocusSignal {
        FocusSignal(at: t0 + at, awake: 50_000 + at, on: false, by: by)
    }

    static func back(_ at: Double, awake: Double? = nil) -> PlayLog.Moment {
        PlayLog.Moment(now: t0 + at, awake: 50_000 + (awake ?? at), back: true)
    }

    // MARK: Timing

    static func timing() {
        // The usual: open, play, leave, come back later
        var log = opened()
        log.hear([on(1.5), off(1801.5)])
        var made = log.settle(back(9000))
        expect(made.count == 1 && made[0].game == "hades" && made[0].exact && abs(made[0].length - 1800) < 0.01,
               "a normal game wasn't timed exactly: \(made)")
        expect(log.opened?.counted == true && log.signals.isEmpty && log.running == nil, "leftovers after a normal game")
        expect(log.settle(back(9100)).isEmpty, "coming back twice counted the time twice")
        expect(log.signalCount == 2 && log.lastSignal?.on == false, "the signals weren't noted")

        // No Focus set up: from opening until coming back
        log = opened()
        made = log.settle(back(2400))
        expect(made.count == 1 && !made[0].exact && abs(made[0].length - 2400) < 0.01, "the estimate is wrong: \(made)")
        expect(log.settle(back(2500)).isEmpty, "the estimate was counted twice")

        // Played half an hour, then the phone slept for hours
        log = opened()
        made = log.settle(back(3 * 3600, awake: 1800))
        expect(made.count == 1 && abs(made[0].length - 1800) < 0.01, "sleep time was counted: \(made)")

        // The phone was restarted
        log = opened()
        made = log.settle(PlayLog.Moment(now: t0 + 10 * 3600, awake: 300, back: true))
        expect(made.count == 1 && made[0].length <= 2 * 3600, "a restart counted \(made.first?.length ?? 0)")

        // The game's files stopped changing after 20 minutes
        log = opened()
        var m = back(3 * 3600)
        m.newest = { $0 == "hades" ? t0 + 1200 : nil }
        made = log.settle(m)
        expect(made.count == 1 && abs(made[0].length - 2100) < 0.01, "the game's files weren't taken into account: \(made)")

        // Out to messages and straight back in, twice
        log = opened()
        log.hear([on(1), off(600), on(660), off(1200), on(1400), off(2000)])
        made = log.settle(back(2100))
        expect(made.count == 3 && made.allSatisfy { $0.game == "hades" && $0.exact }, "switching in and out went wrong: \(made)")
        let goes = log.sittings("hades")
        expect(goes.count == 1 && abs(goes[0].length - (599 + 540 + 600)) < 0.01, "the breaks weren't joined up: \(goes)")

        // Opened from the Home Screen: unknown, unless its files give it away
        log = PlayLog()
        log.hear([on(0), off(900)])
        expect(log.filesNeeded(["a", "b"]) == ["a", "b"], "every folder should be looked at for a stray signal")
        made = log.settle(back(1000))
        expect(made.count == 1 && made[0].game.isEmpty && log.unknown.count == 1, "a game opened elsewhere wasn't left open to ask about: \(made)")
        log = PlayLog()
        log.hear([on(0), off(900)])
        m = back(1000)
        m.changed = { _, _ in "zelda" }
        made = log.settle(m)
        expect(made.first?.game == "zelda", "the changed files didn't say which game it was: \(made)")

        // The signal for leaving never came: no longer than the phone was awake
        log = opened()
        log.hear([on(1)])
        made = log.settle(back(4 * 3600, awake: 2401))
        expect(made.count == 1 && !made[0].exact && abs(made[0].length - 2400) < 0.01, "a missing off signal went wrong: \(made)")
        expect(log.running == nil, "it still thinks the game is open")

        // The signal for opening never came
        log = opened()
        log.hear([off(1200)])
        made = log.settle(back(5000))
        expect(made.count == 1 && made[0].exact && abs(made[0].length - 1200) < 0.01, "a missing on signal went wrong: \(made)")

        // Heard by both the app and its extension
        log = opened()
        log.hear([on(1), on(1.4, by: "extension"), off(601, by: "extension"), off(602)])
        made = log.settle(back(700))
        expect(made.count == 1 && abs(made[0].length - 600) < 0.01, "hearing it twice went wrong: \(made)")

        // The Focus switched on by hand while the launcher is open isn't a game
        log = PlayLog()
        log.hear([on(0, front: true), off(3000)])
        made = log.settle(back(3001))
        expect(made.isEmpty, "a Focus switched on by hand counted as playing: \(made)")
        // But just after opening a game it is
        log = opened()
        log.hear([on(0.4, front: true), off(300)])
        made = log.settle(back(301))
        expect(made.count == 1, "a game opened from here was ignored: \(made)")

        // Back in the launcher just before the signal: an estimate that then becomes exact
        log = opened()
        log.hear([on(1)])
        made = log.settle(back(1000))
        expect(made.count == 1 && !made[0].exact, "expected an estimate: \(made)")
        log.hear([off(998)])
        made = log.settle(back(1004))
        expect(made.isEmpty && log.sessions.count == 1 && log.sessions[0].exact && abs(log.sessions[0].end - (t0 + 998)) < 0.01,
               "a late signal didn't settle it: \(log.sessions)")

        // A late signal from the last game mustn't use up the next game's time
        log = opened("zelda", at: t0 + 10, awake: 50_010)
        log.hear([off(14)])
        _ = log.settle(PlayLog.Moment(now: t0 + 14, awake: 50_014, back: false))
        expect(log.opened?.counted == false, "a stray signal used up the next game's time")
        made = log.settle(back(1210))
        expect(made.count == 1 && made[0].game == "zelda" && abs(made[0].length - 1200) < 0.01, "the next game wasn't counted: \(made)")

        // Opened by mistake and closed straight away
        log = opened()
        log.hear([on(1), off(6)])
        made = log.settle(back(7))
        expect(made.isEmpty && log.settle(back(8)).isEmpty, "a few seconds counted as playing: \(made)")
        log = opened()
        expect(log.settle(back(20)).isEmpty && log.opened?.counted == true, "twenty seconds away counted as playing")

        // The launcher is closed by iPhone while you play, and hears the rest later
        log = opened()
        log.hear([on(1)])
        made = log.settle(PlayLog.Moment(now: t0 + 1, awake: 50_001, back: false))
        expect(made.isEmpty && log.running != nil && log.stillOn, "the running game was forgotten")
        let data = try! JSONEncoder().encode(log)
        log = try! JSONDecoder().decode(PlayLog.self, from: data)
        log.hear([off(5000, by: "extension")])
        expect(!log.stillOn, "it doesn't know the game closed")
        made = log.settle(back(9000))
        expect(made.count == 1 && made[0].exact && abs(made[0].length - 4999) < 0.01, "picking up again went wrong: \(made)")

        // Two different games one after the other
        log = opened()
        log.hear([on(1), off(1001)])
        _ = log.settle(back(1002))
        log.opened = OpenedGame(game: "mario", at: t0 + 1010, awake: 51_010)
        log.hear([on(1011), off(2011)])
        made = log.settle(back(2012))
        expect(made.count == 1 && made[0].game == "mario" && log.total("mario") == 1000 && log.total("hades") == 1000,
               "two games got mixed up: \(log.sessions)")

        // Going back into the first game from the app switcher, after a while
        log.hear([on(3000), off(4000)])
        made = log.settle(back(4001))
        expect(made.first?.game == "mario", "going back in went to \(made.first?.game ?? "nothing")")

        // Another game opened from the Home Screen an hour later isn't assumed to be the same one
        log.hear([on(8000), off(9000)])
        made = log.settle(back(9001))
        expect(made.count == 1 && made[0].game.isEmpty, "a game opened much later was put down as \(made.first?.game ?? "nothing")")

        // The same signals read twice, and signals that overlap time already counted
        log = opened()
        let pair = [on(1), off(1001)]
        log.hear(pair)
        _ = log.settle(back(1002))
        log.hear(pair)
        made = log.settle(back(1003))
        expect(made.isEmpty && log.total("hades") == 1000 && log.signalCount == 2, "the same signals counted twice: \(log.sessions)")
        log.hear([on(500), off(1600)])
        made = log.settle(back(1700))
        expect(made.count == 1 && made[0].length == 599 && log.total(nil) == 1599, "overlapping time counted twice: \(log.sessions)")

        // Files are only looked at when they're needed
        log = opened()
        expect(log.filesNeeded(["hades", "b"]) == ["hades"] && log.filesNeeded(["b"]).isEmpty, "looked in the wrong folders")
        log.hear([on(1), off(100)])
        _ = log.settle(back(200))
        expect(log.filesNeeded(["hades", "b"]).isEmpty, "looked in folders with nothing to work out")

        // Slow to confirm iPhone's question about opening the game
        log = opened()
        log.hear([on(45), off(1045)])
        made = log.settle(back(1100))
        expect(made.count == 1 && made[0].game == "hades" && log.opened?.counted == true, "a slow start wasn't counted: \(made)")
        expect(log.settle(back(1200)).isEmpty, "a slow start was counted twice")
    }

    // MARK: Trophies

    static func trophies() {
        // Levels: 60 points each up to 99, 90 up to 199, then 450 and more
        expect(TrophyLevel.at(0) == TrophyLevel(level: 1, into: 0, span: 60), "no points: \(TrophyLevel.at(0))")
        expect(TrophyLevel.at(59).level == 1 && TrophyLevel.at(60).level == 2, "60 points should be level 2")
        expect(TrophyLevel.at(99 * 60).level == 100 && TrophyLevel.at(99 * 60 + 89).level == 100 && TrophyLevel.at(99 * 60 + 90).level == 101, "levels from 100 take 90 points")
        let two = 99 * 60 + 100 * 90
        expect(TrophyLevel.at(two).level == 200 && TrophyLevel.at(two + 449).level == 200 && TrophyLevel.at(two + 450).level == 201, "levels from 200 take 450 points")
        expect(Trophies.span(300) == 900 && Trophies.span(999) == 3600, "the later levels: \(Trophies.span(300)), \(Trophies.span(999))")
        expect(TrophyLevel.at(50_000_000).level == 999 && TrophyLevel.at(50_000_000).part == 1, "the last level is 999")
        expect(TrophyLevel.at(-5).level == 1, "less than nothing is level 1")

        // A game's list: its six goals for time played, and one made by hand
        var mine = Achievement(id: "mine", title: "Mine", tier: .gold, game: "a", custom: true)
        let all = Achievement.forGame("a") + [mine]
        func list(_ ids: [String], at: Double = 10) -> TrophySet {
            TrophySet(id: "a", title: "A", items: all, unlocked: Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, Unlock(at: at + Double($0))) }))
        }
        let own = Achievement.forGame("a").map(\.id)
        let none = list([])
        expect(none.tally.all == 8 && none.tally.earned == 0 && none.tally.percent == 0 && none.hasPlatinum && none.platinum == nil, "nothing earned: \(none.tally)")
        let first = list([own[0]])
        expect(first.tally.bronze == 1 && first.tally.points == 15 && first.tally.percent == 4, "one bronze out of 360: \(first.tally)")
        let most = list(Array(own.dropLast()) + ["mine"])
        expect(most.platinum == nil && most.tally.percent < 100, "a platinum with one still to do: \(most.tally)")
        let game = list(own)
        expect(game.platinum == 15 && game.tally.platinum == 1 && game.tally.percent < 100, "the platinum comes with the game's own list, when the last was earned: \(String(describing: game.platinum)), \(game.tally)")
        let every = list(own + ["mine"])
        expect(every.tally.percent == 100 && every.tally.earned == 8 && every.tally.worth == 15 + 15 + 30 + 30 + 90 + 90 + 90 + 300, "everything: \(every.tally)")
        mine.game = nil
        let launcher = TrophySet(id: Trophies.launcher, title: "All", items: [mine], unlocked: ["mine": Unlock(at: 1)])
        expect(!launcher.hasPlatinum && launcher.tally.all == 1 && launcher.tally.percent == 100, "the list for playing in general has no platinum")
        expect((first.tally + every.tally).earned == 9 && (first.tally + every.tally).all == 16, "adding lists up")
        expect(TrophyTally().percent == 0 && TrophyTally().part == 0, "an empty list is 0 percent")
    }

    // MARK: Games stored inside

    static func stretch(_ from: Double, _ to: Double, _ bundle: String = "com.example.hades.app", id: String = "s1", done: Bool = true) -> HostedStretch {
        HostedStretch(id: id, key: "local:" + bundle, name: "Hades II", start: t0 + from, end: t0 + to, done: done)
    }

    static func hosted() {
        let inside = ["hades": "com.example.hades.app"]
        // No Focus: the engine's time replaces the estimate
        var log = opened()
        var made = log.addHosted([stretch(3, 1803)], inside: inside)
        expect(made.count == 1 && made[0].game == "hades" && made[0].exact && abs(made[0].length - 1800) < 0.01, "a hosted game wasn't timed: \(made)")
        expect(log.settle(back(2400)).isEmpty && abs(log.total("hades") - 1800) < 0.01, "the estimate was added on top: \(log.total("hades"))")
        expect(log.addHosted([stretch(3, 1803)], inside: inside).isEmpty, "the same file counted twice")

        // The Focus saw it too, in either order
        log = opened()
        log.addHosted([stretch(3, 1803)], inside: inside)
        log.hear([on(1.5), off(1806)])
        log.settle(back(1900))
        expect(abs(log.total(nil) - 1800) < 0.01, "Focus and host both counted: \(log.total(nil))")
        log = opened()
        log.hear([on(1.5), off(1806)])
        log.settle(back(1900))
        log.addHosted([stretch(3, 1803)], inside: inside)
        expect(abs(log.total(nil) - 1800) < 0.01 && log.sessions.count == 1, "the late host file was added on top: \(log.sessions)")

        // Straight from a direct game into a hosted one under one Focus: both keep their own time
        log = opened("zelda")
        log.hear([on(1), off(5400)])
        log.addHosted([stretch(3600, 5400)], inside: inside)
        log.settle(back(5500))
        expect(abs(log.total("zelda") - 3599) < 0.01 && abs(log.total("hades") - 1800) < 0.01, "two games in one Focus: \(log.total("zelda")), \(log.total("hades"))")

        // Minimised for a while and brought back: two stretches, one go
        log = opened()
        log.addHosted([stretch(0, 600, id: "a"), stretch(700, 1300, id: "b")], inside: inside)
        expect(log.sessions.count == 2 && log.sittings("hades").count == 1 && abs(log.total("hades") - 1200) < 0.01, "minimising went wrong")

        // Played before it had a card, then added
        log = PlayLog()
        log.addHosted([stretch(0, 900)], inside: [:])
        expect(log.ranking().first?.game == "host:com.example.hades.app" && log.names["host:com.example.hades.app"] == "Hades II", "a game the launcher doesn't know was lost")
        log.addHosted([], inside: inside)
        expect(abs(log.total("hades") - 900) < 0.01, "its time didn't move over")

        // Misfires and nonsense clocks don't count
        log = PlayLog()
        expect(log.addHosted([stretch(0, 5), stretch(50, 10, id: "x"), stretch(0, 90 * 3600, id: "y")], inside: inside).isEmpty, "a misfire counted")

        // It reaches achievements like any other time
        log = opened()
        log.addHosted([stretch(0, 3700)], inside: inside)
        let new = log.unlockNew(Achievement.builtIn([(id: "hades", title: "Hades II")]), library: ["hades"], now: t0 + 3700)
        expect(new.contains { $0.id == "game:hades:hours:1" } && new.contains { $0.id == "all:hours:1" }, "an hour in the host unlocked nothing: \(new.map(\.id))")

        // The files: finished ones are read, one still being written is left alone, an abandoned one is picked up
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = t0 + 1000
        for s in [stretch(0, 500, id: "done"), stretch(600, 995, id: "open", done: false), stretch(100, 400, id: "killed", done: false)] {
            try? JSONEncoder().encode(s).write(to: folder.appendingPathComponent(s.id + ".json"))
        }
        try? Data("{".utf8).write(to: folder.appendingPathComponent("broken.json"))
        let found = HostedInbox.read(folder, now: now)
        expect(Set(found.map(\.stretch.id)) == ["done", "killed"], "read the wrong files: \(found.map(\.stretch.id))")
        HostedInbox.clear(found.map(\.file))
        let left = Set((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
        expect(left == ["open.json", "broken.json"], "cleared the wrong files: \(left)")
        // What the engine really writes, when a sample is given
        if let sample = ProcessInfo.processInfo.environment["HOST_SAMPLE"] {
            let real = HostedInbox.read(URL(fileURLWithPath: sample), now: Date().timeIntervalSince1970 + 60)
            expect(real.count == 2 && real.allSatisfy { $0.stretch.bundle == "com.example.hades.app" }, "couldn't read the engine's own files: \(real)")
        }
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Totals

    static func utc() -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }

    static func at(_ c: Calendar, _ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int = 0) -> Double {
        c.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!.timeIntervalSince1970
    }

    static func play(_ log: inout PlayLog, _ game: String, _ start: Double, _ minutes: Double, exact: Bool = true) {
        log.sessions.append(PlaySession(game: game, start: start, end: start + minutes * 60, exact: exact))
        log.sessions.sort { $0.start < $1.start }
    }

    static func totals() {
        let c = utc()
        var log = PlayLog()
        play(&log, "a", at(c, 2026, 12, 24, 23, 30), 60)      // over midnight
        play(&log, "b", at(c, 2026, 12, 26, 14), 30)
        play(&log, "a", at(c, 2026, 12, 27, 14), 45)
        log.earlier["a"] = 10 * 3600
        expect(log.total("a") == 10 * 3600 + 105 * 60, "total for one game \(log.total("a"))")
        expect(log.total(nil) == 10 * 3600 + 135 * 60, "total for every game \(log.total(nil))")
        let days = log.byDay(calendar: c)
        expect(days.count == 4 && days[Date(timeIntervalSince1970: at(c, 2026, 12, 24, 0))] == 1800
               && days[Date(timeIntervalSince1970: at(c, 2026, 12, 25, 0))] == 1800, "days split at midnight wrong: \(days)")
        let now = Date(timeIntervalSince1970: at(c, 2026, 12, 28, 9))
        let s = log.streak(now: now, calendar: c)
        expect(s.best == 4 && s.current == 4, "streak \(s)")
        let later = log.streak(now: Date(timeIntervalSince1970: at(c, 2026, 12, 30, 9)), calendar: c)
        expect(later.best == 4 && later.current == 0, "an ended streak \(later)")
        let week = log.lastDays(7, now: now, calendar: c)
        expect(week.count == 7 && week.last?.seconds == 0 && week[5].seconds == 45 * 60 && week[2].seconds == 1800,
               "the last week \(week.map(\.seconds))")
        expect(log.today(Date(timeIntervalSince1970: at(c, 2026, 12, 27, 20)), calendar: c) == 45 * 60, "today")
        expect(log.ranking().map(\.game) == ["a", "b"], "ranking \(log.ranking())")
        expect(log.streak(calendar: c).best == 4 && PlayLog().streak(calendar: c) == (0, 0), "empty streak")
        // Clocks going back an hour doesn't break a streak
        var dst = PlayLog()
        for d in 31...31 { play(&dst, "a", at(c, 2026, 10, d, 12), 10) }
        for d in 1...3 { play(&dst, "a", at(c, 2026, 11, d, 12), 10) }
        expect(dst.streak(now: now, calendar: c).best == 4, "the clocks changing broke a streak: \(dst.streak(now: now, calendar: c))")
        // Night and early play
        var night = PlayLog()
        play(&night, "a", at(c, 2026, 12, 26, 23, 50), 25)
        expect(night.most(from: 0, to: 5, calendar: c) == 15 * 60, "night time \(night.most(from: 0, to: 5, calendar: c))")
        expect(night.most(from: 5, to: 8, calendar: c) == 0, "early time")
        play(&night, "a", at(c, 2026, 12, 27, 7, 30), 60)
        expect(night.most(from: 5, to: 8, calendar: c) == 30 * 60, "early time \(night.most(from: 5, to: 8, calendar: c))")
    }

    static func storage() {
        var log = opened()
        play(&log, "a", t0, 30)
        log.earlier = ["a": 3600]
        log.names = ["a": "Hades II"]
        log.custom = [Achievement(title: "Rich", game: "a", rule: AchievementRule(kind: .save, save: SaveTarget(file: "Money.json", key: "OnlineBalance", number: 5)), custom: true)]
        log.unlocked = ["x": Unlock(at: 5, seen: true)]
        log.ticked = ["y"]
        log.hear([on(1)])
        let data = try! JSONEncoder().encode(log)
        expect((try? JSONDecoder().decode(PlayLog.self, from: data)) == log, "saving and loading changed something")
        // Older or damaged files keep everything that can be read
        let old = try? JSONDecoder().decode(PlayLog.self, from: Data(#"{"sessions":[{"id":"1","game":"a","start":10,"end":70,"exact":true}]}"#.utf8))
        expect(old?.sessions.count == 1 && old?.custom.isEmpty == true, "an older file didn't load: \(String(describing: old))")
        let broken = try? JSONDecoder().decode(PlayLog.self, from: Data(#"{"sessions":[{"id":"1","game":"a","start":10,"end":70,"exact":true}],"custom":[{"title":5}],"earlier":"oops","unlocked":{"x":{"at":5,"seen":false}}}"#.utf8))
        expect(broken?.sessions.count == 1 && broken?.unlocked.count == 1 && broken?.earlier.isEmpty == true, "one bad part lost the rest: \(String(describing: broken))")
        expect((try? JSONDecoder().decode(PlayLog.self, from: Data("{}".utf8))) == PlayLog(), "an empty file didn't load")
    }

    static func changesByHand() {
        // Correcting, naming and removing
        var log = PlayLog()
        log.hear([on(0), off(900)])
        let s = log.settle(back(1000))[0]
        log.assign(s.id, to: "zelda")
        expect(log.total("zelda") == 900 && log.unknown.isEmpty, "naming a stretch")
        log.setLength(s.id, minutes: 40)
        expect(log.total("zelda") == 2400, "changing a length")
        log.setLength(s.id, minutes: nil)
        expect(log.sessions.isEmpty, "removing by length")
        log.sessions = [s]
        log.assign(s.id, to: nil)
        expect(log.sessions.isEmpty, "removing a stretch")
        // Adding a backup's times
        var a = PlayLog(), b = PlayLog()
        play(&a, "x", t0, 10)
        b = a
        play(&b, "y", t0 - 5000, 20)
        a.earlier = ["x": 3600]
        b.earlier = ["x": 7200, "y": 60]
        a.unlocked = ["one": Unlock(at: 10)]
        b.unlocked = ["one": Unlock(at: 5), "two": Unlock(at: 7)]
        b.custom = [Achievement(id: "c", title: "C")]
        b.ticked = ["c"]
        a.merge(b)
        a.merge(b)
        expect(a.sessions.count == 2 && a.sessions[0].game == "y" && a.earlier == ["x": 7200, "y": 60], "merging times: \(a.sessions) \(a.earlier)")
        expect(a.unlocked["one"]?.at == 5 && a.unlocked.count == 2 && a.custom.count == 1 && a.ticked == ["c"], "merging achievements")
        // Whether pop-ups are safe to set
        var pops = PlayLog()
        expect(!pops.canCancelPops, "pop-ups allowed before Focus is known to work")
        pops.hear([off(3), off(5)])
        expect(!pops.canCancelPops && pops.switchLeftOff && !pops.focusWorks, "the filter's switch being off went unnoticed")
        pops.hear([on(6), off(7)])
        expect(pops.canCancelPops && !pops.switchLeftOff && pops.focusWorks, "pop-ups not allowed after the app heard a game close")
        play(&pops, "a", t0, 10)
        play(&pops, "b", t0 + 900, 10, exact: false)
        expect(pops.missingFromFocus("b") && !pops.missingFromFocus("a") && !pops.missingFromFocus("c"), "a game missing from the Focus")
        pops.hear([off(50, by: "extension")])
        expect(!pops.canCancelPops, "pop-ups allowed though the extension can't take them back")
        var tidied = off(90, by: "extension")
        tidied.tidied = true
        pops.hear([tidied])
        expect(pops.canCancelPops, "pop-ups not allowed though the extension took them back")
        // Whether to wait a moment for a signal
        var waiting = opened()
        expect(!waiting.expectsSignal, "waits for a signal without Focus set up")
        waiting.hear([on(1)])
        expect(waiting.expectsSignal, "doesn't wait for the game to close")
        waiting.hear([off(100)])
        expect(!waiting.expectsSignal, "still waits after hearing it")
        _ = waiting.settle(back(101))
        waiting.opened = OpenedGame(game: "b", at: t0 + 200, awake: 50_200)
        expect(waiting.expectsSignal, "doesn't wait when Focus is known to work")
    }

    // MARK: Achievements

    static func achievements() {
        let c = utc()
        let library = [(id: "a", title: "Hades II"), (id: "b", title: "Mario Kart World"), (id: "c", title: "Schedule I"), (id: "d", title: "Zelda")]
        let ids = library.map(\.id)
        let list = Achievement.builtIn(library)
        expect(Set(list.map(\.id)).count == list.count, "two built-in achievements share an id")
        expect(list.count == 13 + 4 * 6, "there are \(list.count) built-in achievements")
        expect(!Achievement.builtIn(Array(library.prefix(3))).contains { $0.id == "all:shelf" }, "Full Shelf shows for a tiny library")
        for a in list {
            let text = a.detail(library.first { $0.id == a.game }?.title)
            expect(!text.isEmpty && !a.title.isEmpty && !a.icon.isEmpty && !text.contains("1 hours") && !text.contains("1 times"), "\(a.id): \(text)")
        }
        var log = PlayLog()
        expect(log.unlockNew(list, library: ids, calendar: c).isEmpty, "something unlocked before playing")
        play(&log, "a", at(c, 2026, 12, 27, 14), 59)
        var new = log.unlockNew(list, library: ids, now: 5, calendar: c).map(\.id)
        expect(new == ["all:first"], "after 59 minutes: \(new)")
        play(&log, "a", at(c, 2026, 12, 27, 14, 59), 1)
        new = log.unlockNew(list, library: ids, now: 6, calendar: c).map(\.id)
        expect(Set(new) == ["all:hours:1", "game:a:hours:1"], "after an hour: \(new)")
        expect(log.unlockNew(list, library: ids, calendar: c).isEmpty, "unlocked twice")
        expect(log.unlocked["all:first"]?.at == 5 && log.unlocked["game:a:hours:1"]?.at == 6, "unlock times")
        // Two games back to back aren't one game for three hours
        var marathon = PlayLog()
        play(&marathon, "a", at(c, 2026, 12, 27, 12), 100)
        play(&marathon, "b", at(c, 2026, 12, 27, 13, 41), 100)
        let three = list.first { $0.id == "all:session:3" }!
        expect(!marathon.progress(three, library: ids, calendar: c).done, "two games counted as one go")
        play(&marathon, "b", at(c, 2026, 12, 27, 15, 23), 81)
        expect(marathon.progress(three, library: ids, calendar: c).done, "three hours in one go didn't count \(marathon.progress(three, library: ids, calendar: c))")
        // Different games
        var many = PlayLog()
        for (i, id) in ids.enumerated() { play(&many, id, at(c, 2026, 12, 20 + i, 12), 6) }
        let got = Set(many.unlockNew(list, library: ids, calendar: c).map(\.id))
        expect(got.isSuperset(of: ["all:games:3", "all:shelf", "all:streak:3", "all:first"]) && !got.contains("all:streak:7"), "different games: \(got)")
        // Hours typed in count
        var typed = PlayLog()
        typed.earlier["b"] = 30 * 3600
        let old = Set(typed.unlockNew(list, library: ids, calendar: c).map(\.id))
        expect(old.contains("game:b:hours:25") && !old.contains("game:b:hours:50") && !old.contains("all:first"), "typed-in hours: \(old)")
        // Coming up while playing
        var soon = PlayLog()
        play(&soon, "a", at(c, 2026, 12, 27, 14), 50)
        let next = soon.upcoming(list, game: "a", now: at(c, 2026, 12, 27, 14, 51))
        expect(next.first?.1 == 600 && Set(next.prefix(2).map(\.0.id)) == ["all:hours:1", "game:a:hours:1"], "coming up: \(next.map { ($0.0.id, $0.1) })")
        expect(next.contains { $0.0.id == "all:session:3" && $0.1 == 130 * 60 }, "the marathon isn't coming up right")
        expect(!next.contains { $0.0.game == "b" }, "another game's achievement is coming up")
        // Your own
        let mine = Achievement(id: "m", title: "Beat it", game: "a", rule: AchievementRule(kind: .manual), custom: true)
        expect(!log.progress(mine, library: ids).done, "unticked counts")
        log.ticked = ["m"]
        expect(log.progress(mine, library: ids).done, "ticked doesn't count")
        let rich = Achievement(id: "r", title: "Rich", game: "c", rule: AchievementRule(kind: .save, save: SaveTarget(file: "Money.json", key: "OnlineBalance", number: 100_000)), custom: true)
        expect(rich.detail("Schedule I") == "Get Online Balance to 100,000 in Schedule I", rich.detail("Schedule I"))
        expect(!log.progress(rich, library: ids).done, "no save read counts")
        let half = log.progress(rich, library: ids, saves: ["r": SaveCheck(value: 50_000, text: "50,000", met: false)])
        expect(abs(half.fraction - 0.5) < 0.001 && !half.done, "half way \(half)")
        expect(log.progress(rich, library: ids, saves: ["r": SaveCheck(value: 120_000, text: "", met: true)]).done, "met doesn't count")
        expect(!log.progress(rich, library: ids, saves: ["r": SaveCheck(value: 100_000, text: "", met: false)]).done, "an unmet check counts")
        for kind in AchievementRule.Kind.allCases {
            for game in [nil, "a"] {
                for amount in [1.0, 3] {
                    var a = Achievement(title: "T", game: game, rule: AchievementRule(kind: kind, amount: amount))
                    let words = a.detail(game == nil ? nil : "Hades II")
                    expect(!words.isEmpty && !words.contains("  "), "\(kind) reads '\(words)'")
                    a.note = "  My own words "
                    expect(a.detail(nil) == "My own words", "the player's words aren't used")
                }
            }
        }
    }

    // MARK: Save files

    static func saves() {
        let money = #"{"DataType":"MoneyData","DataVersion":0,"GameVersion":"0.3.3f14","OnlineBalance":4250.5,"Networth":12000.0,"LifetimeEarnings":98765.4321,"Flag":true}"#
        var values = SaveReader.values(in: Data(money.utf8), name: "Money.json") ?? []
        func find(_ key: String) -> SaveValue? { values.first { $0.key == key } }
        expect(find("OnlineBalance")?.number == 4250.5 && find("OnlineBalance")?.text == "4,250.5", "money \(String(describing: find("OnlineBalance")))")
        expect(find("Flag")?.text == "true" && find("Flag")?.number == 1, "a switch reads as \(String(describing: find("Flag")))")
        expect(find("GameVersion")?.number == nil && find("LifetimeEarnings")?.text == "98,765.43", "words and long numbers")
        // Lists with names, and JSON kept inside text
        let quests = #"{"Quests":[{"Title":"First delivery","State":2,"Steps":[{"Done":true},{"Done":false}]},{"Title":"Expand/Grow","State":1}],"Contents":"{\"Rank\":3,\"Tier\":2}","Empty":[],"Nothing":null}"#
        values = SaveReader.values(in: Data(quests.utf8), name: "Quests.json") ?? []
        expect(find("Quests/First delivery/State")?.number == 2, "a named quest wasn't found: \(values.map(\.key))")
        expect(find("Quests/First delivery/Steps/2/Done")?.text == "false" && find("Quests/Expand-Grow/State")?.number == 1, "deeper values: \(values.map(\.key))")
        expect(find("Contents/Rank")?.number == 3, "JSON inside text wasn't read: \(values.map(\.key))")
        expect(find("Quests/First delivery/State")?.name == "State" && find("Quests/First delivery/State")?.inside == "Quests › First delivery", "names")
        // Property lists
        let plist = try! PropertyListSerialization.data(fromPropertyList: ["Level": 7, "Hero": ["Name": "Link", "Hearts": 12.5]] as [String: Any], format: .xml, options: 0)
        values = SaveReader.values(in: plist, name: "save.plist") ?? []
        expect(find("Level")?.number == 7 && find("Hero/Hearts")?.number == 12.5 && find("Hero/Name")?.text == "Link", "an XML property list: \(values)")
        let binary = try! PropertyListSerialization.data(fromPropertyList: ["Level": 8] as [String: Any], format: .binary, options: 0)
        values = SaveReader.values(in: binary, name: "save.dat") ?? []
        expect(find("Level")?.number == 8, "a binary property list: \(values)")
        // Settings files, and things that aren't
        values = SaveReader.values(in: Data("; my save\n[Player]\nlevel = 12\nname=\"Zagreus\"\n[Stats]\ndeaths: 40\n".utf8), name: "save.ini") ?? []
        expect(find("Player/level")?.number == 12 && find("Player/name")?.text == "Zagreus" && find("Stats/deaths")?.number == 40, "a settings file: \(values)")
        expect(SaveReader.values(in: Data("[12:01] Loading shaders\nReady\nThe quick brown fox\njumps over\nthe lazy dog\n".utf8), name: "log.txt") == nil, "a log was read as settings")
        expect(SaveReader.values(in: Data([0x00, 0x01, 0xFF, 0xFE, 0x80, 0x81]), name: "save.sav") == nil, "scrambled bytes were read")
        expect(SaveReader.values(in: Data("{broken".utf8), name: "x.json") == nil && SaveReader.values(in: Data(), name: "x") == nil, "broken JSON was read")
        values = SaveReader.values(in: Data([0xEF, 0xBB, 0xBF]) + Data(#" [1, 2.5, "x"]"#.utf8), name: "x.json") ?? []
        expect(values.map(\.key) == ["1", "2", "3"] && values[1].number == 2.5, "a plain list: \(values)")
        let huge = "{" + (0..<9000).map { "\"k\($0)\":\($0)" }.joined(separator: ",") + "}"
        expect(SaveReader.values(in: Data(huge.utf8), name: "x.json")?.count == SaveReader.most, "a huge file isn't cut off")

        // A whole game folder, with lots of game data to skip
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("saves-\(UUID().uuidString)")
        func write(_ path: String, _ text: String, age: Double = 0) {
            let url = root.appendingPathComponent(path)
            try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! Data(text.utf8).write(to: url)
            try? fm.setAttributes([.modificationDate: Date().addingTimeInterval(-age)], ofItemAtPath: url.path)
        }
        write("Saves/123/SaveGame_1/Money.json", money, age: 50)
        write("Saves/123/SaveGame_1/Rank.json", #"{"Rank":3}"#, age: 60)
        write("Saves/123/SaveGame_2/Money.json", money.replacingOccurrences(of: "4250.5", with: "150000"), age: 5000)
        write("Saves/123/slot.sav", "\u{1}\u{2}scrambled", age: 90)
        write("romfs/data/level.json", #"{"Level":1}"#)
        write("Textures/a.png", "x")
        write("game.nsp", "x")
        for i in 0..<400 { write("romfs/files/f\(i).txt", "a=1") }
        let scan = SaveReader.scan(root)
        expect(scan.files.map(\.path) == ["Saves/123/SaveGame_1/Money.json", "Saves/123/SaveGame_1/Rank.json", "Saves/123/SaveGame_2/Money.json"],
               "the saves found: \(scan.files.map(\.path))")
        expect(scan.unreadable == 1, "\(scan.unreadable) unreadable saves")
        expect(abs((SaveReader.newest(in: root) ?? 0) - Date().timeIntervalSince1970 + 50) < 5, "the newest change")
        var target = SaveTarget(file: "Saves/123/SaveGame_1/Money.json", key: "OnlineBalance", number: 4000)
        expect(SaveReader.check(target, in: root) == SaveCheck(value: 4250.5, text: "4,250.5", met: true), "checking a value")
        target.number = 100_000
        expect(SaveReader.check(target, in: root)?.met == true, "another save slot that's further along doesn't count")
        target.number = 200_000
        expect(SaveReader.check(target, in: root)?.met == false && SaveReader.check(target, in: root)?.value == 150_000, "the furthest slot: \(String(describing: SaveReader.check(target, in: root)))")
        target.test = .changes
        target.was = "4,250.5"
        target.file = "Saves/123/SaveGame_1/Money.json"
        expect(SaveReader.check(SaveTarget(file: "nope.json", key: "x"), in: root) == nil, "a missing file was checked")
        // What changed since last time
        let before = SaveReader.snapshot(scan)
        expect(SaveReader.changes(from: before, to: scan).isEmpty, "nothing changed, but something did")
        write("Saves/123/SaveGame_1/Money.json", money.replacingOccurrences(of: "4250.5", with: "9000").replacingOccurrences(of: "true", with: "false"))
        let changes = SaveReader.changes(from: before, to: SaveReader.scan(root))
        expect(changes.map(\.key) == ["OnlineBalance", "Flag"] && changes[0].before == "4,250.5" && changes[0].after == "9,000", "what changed: \(changes)")
        expect(SaveReader.changes(from: [:], to: scan).isEmpty, "everything counts as changed the first time")
        // Tests on values
        let v = SaveValue(key: "x", text: "Gold", number: nil)
        expect(SaveTarget(file: "", key: "x", test: .equals, text: "gold").met(by: v) && !SaveTarget(file: "", key: "x", test: .atLeast, number: 1).met(by: v), "words")
        expect(SaveTarget(file: "", key: "x", test: .changes, was: "Silver").met(by: v) && !SaveTarget(file: "", key: "x", test: .changes, was: "Gold").met(by: v), "changes")
        expect(SaveTarget(file: "", key: "x", test: .atMost, number: 5).met(by: SaveValue(key: "x", text: "4", number: 4)), "at most")
        try? fm.removeItem(at: root)
    }

    static func words() {
        let pairs: [(Double, String)] = [(0, "under a minute"), (59, "under a minute"), (60, "1 min"), (2700, "45 min"), (3600, "1 h"),
                                         (3 * 3600 + 300, "3 h 5 min"), (12 * 3600 + 40 * 60, "12 h 40 min"), (124 * 3600 + 600, "124 h"), (-5, "under a minute")]
        for (s, text) in pairs { expect(PlayText.length(s) == text, "\(s) reads \(PlayText.length(s))") }
        for (name, text) in [("OnlineBalance", "Online Balance"), ("XP", "XP"), ("m_maxHP", "Max HP"), ("player_level", "Player level"), ("HPMax", "HP Max"),
                             ("First delivery", "First delivery"), ("Level2Boss", "Level2 Boss"), ("deaths", "Deaths"), ("", ""), ("_", "_"), ("42", "42")] {
            expect(PlayText.spaced(name) == text, "'\(name)' becomes '\(PlayText.spaced(name))'")
        }
        let typed: [(String, Double?)] = [("12", 12), ("2.5", 2.5), ("2,5", 2.5), ("100,000", 100_000), ("1,234,567", 1_234_567), ("1,234.5", 1234.5),
                                          ("0,125", 0.125), (" 40 ", 40), ("", nil), ("abc", nil), ("-3", -3), ("12,50", 12.5)]
        for (t, n) in typed { expect(PlayText.typed(t) == n, "'\(t)' reads as \(String(describing: PlayText.typed(t)))") }
        let numbers: [(Double, String)] = [(0, "0"), (3, "3"), (2.5, "2.5"), (12500, "12,500"), (1234567.891, "1,234,567.89"), (-4200, "-4,200"), (0.001, "0"), (.infinity, "0"), (100, "100")]
        for (n, text) in numbers { expect(PlayText.number(n) == text, "\(n) reads \(PlayText.number(n))") }
    }
}
