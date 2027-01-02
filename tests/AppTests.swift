// Tests for Launcher 2. Built with the app's own sources (all but App.swift) and run in the iPhone simulator.
//  1. Logic: the carousel maths (looping, the seam where a loop joins, order, symmetry, spacing), moving with
//     a controller, the layout sizes for many screens, saved settings and the assistant's settings changes.
//  2. Layout: every carousel, card shape, card size and spacing, upright and sideways, checked for anything
//     running off the screen or overlapping, and every look.
//  3. Pictures: draws the screen and measures it, to check the fan has games on both sides of the first game
//     and spreads across the screen sideways.
//  4. Screenshots of the main screens, taken by the Mac, for a person to look over.

import AVFoundation
import SwiftUI
import UIKit

@main
struct AppTestsApp: App {
    @StateObject private var store = AppStore()
    @StateObject private var runner = TestRunner()

    init() { setvbuf(stdout, nil, _IOLBF, 0) }

    var body: some Scene {
        WindowGroup {
            TestRoot(runner: runner)
                .environmentObject(store)
                .preferredColorScheme(store.look.dark ? .dark : .light)
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
                .onPreferenceChange(ProbeKey.self) { found in
                    Task { @MainActor in runner.probes = found }
                }
                .task { await runner.run(store) }
        }
    }
}

struct TestRoot: View {
    @ObservedObject var runner: TestRunner

    var body: some View {
        switch runner.screen {
        case .home: HomeView()
        case .editor(let game): GameEditor(game: game, isNew: false)
        case .settings: SettingsView()
        case .preview: PreviewScreen()
        case .play(let page): PlayView(page: page).id(page.id)
        case .achievement(let item): AchievementEditor(item: item, isNew: true).id(item.id)
        case .browser(let game): NavigationStack { SaveBrowser(game: game) { _ in } }
        case .guide: NavigationStack { FocusGuide() }
        case .inside(let game): NavigationStack { HostedGamePage(picked: game) }
        case .time(let id): NavigationStack { GameTimePage(gameID: id) }
        case .credits: NavigationStack { CreditsPage() }
        case .area(let area): NavigationStack { area.page }.id(area.id)
        case .design: NavigationStack { DesignPage() }
        case .homeScreen(let part, let sideways): NavigationStack { HomeScreenPage(start: part, way: sideways) }.id("\(part)\(sideways)")
        case .order: NavigationStack { LibraryOrderPage() }
        case .trophy(let id): NavigationStack { TrophyPage(id: id) }
        case .session(let id): NavigationStack { SessionPage(sessionID: id) }
        case .ask: AgentView()
        }
    }
}

/// The carousel preview from Settings on its own, since the test can't scroll Settings down to it.
struct PreviewScreen: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        Form {
            Section {
                CarouselPreview()
                    .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
                Text("\(store.carousel.label), spacing \(Int((store.spread * 100).rounded()))%, loop \(store.loopFan ? "on" : "off")")
            } header: {
                Text("Carousel preview")
            }
        }
    }
}

@MainActor
final class TestRunner: ObservableObject {
    enum Screen: Equatable { case home, editor(Game), settings, preview, play(PlayPage), achievement(Achievement), browser(Game), guide, inside(HostedGame), time(String), credits,
                                 area(SettingsArea), design, homeScreen(String, Bool), order, trophy(String), session(String), ask }

    @Published var screen: Screen = .home
    var probes: [String: CGRect] = [:]

    private var passed = 0
    private var failures: [String] = []
    private var layoutChecked = 0
    private var layoutProblems: [String] = []
    private var measures: [[String: Any]] = []
    private var problemShots = 0
    private var wantShot: String? = nil
    private weak var store: AppStore? = nil
    private var device = "iPhone"
    private let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private let started = Date()

    private var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }.first { $0.isKeyWindow }
    }

    // MARK: Helpers

    private func log(_ message: String) {
        let text = String(format: "%6.1fs ", Date().timeIntervalSince(started)) + message
        print("[tests] " + text)
        let url = docs.appendingPathComponent("progress.log")
        let line = (text + "\n").data(using: .utf8) ?? Data()
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line)
            try? handle.close()
        } else {
            try? line.write(to: url)
        }
    }

    private func wait(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    private func expect(_ ok: Bool, _ what: @autoclosure () -> String) {
        if ok {
            passed += 1
        } else {
            let text = what()
            if failures.count < 400 { failures.append(text) }
            if failures.count <= 40 { log("FAIL " + text) }
        }
    }

    /// Asks the Mac to take a screenshot, and waits until it has.
    private func snap(_ name: String) async {
        await wait(0.9)
        let request = docs.appendingPathComponent("snap-request")
        try? "\(device)-\(name)".write(to: request, atomically: true, encoding: .utf8)
        for _ in 0..<250 {
            await wait(0.1)
            if !FileManager.default.fileExists(atPath: request.path) { return }
        }
        try? FileManager.default.removeItem(at: request)
        log("screenshot \(name) was not taken")
    }

    private func rotate(_ sideways: Bool) async {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: sideways ? .landscapeRight : .portrait)) { error in
            print("[tests] rotate failed: \(error.localizedDescription)")
        }
        await wait(2)
        for _ in 0..<40 where (window?.bounds.width ?? 0 > window?.bounds.height ?? 0) != sideways { await wait(0.25) }   // a busy Mac
        let bounds = window?.bounds ?? .zero
        log("rotated \(sideways ? "sideways" : "upright"): \(Int(bounds.width))x\(Int(bounds.height))")
        expect((bounds.width > bounds.height) == sideways, "\(device): the screen didn't turn \(sideways ? "sideways" : "upright")")
    }

    private func pick(_ store: AppStore, carousel: CarouselStyle) {
        store.settings.carousel = carousel == .flat ? nil : carousel.rawValue
    }

    /// The carousels with cards in the middle. The row of small tiles has checks of its own.
    private static let cardRows = CarouselStyle.allCases.filter { $0 != .tiles }

    // MARK: Test library

    private let titles = ["Mario Kart World", "Pokemon Pokopia", "Schedule I", "The Legend of Zelda: Ocarina of Time",
                          "Angry Birds Space", "Donkey Kong Bananza", "Hades II"]

    private func photo(_ title: String, hue: CGFloat) -> Data? {
        let size = CGSize(width: 1200, height: 800)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let colours = [UIColor(hue: hue, saturation: 0.6, brightness: 0.9, alpha: 1).cgColor,
                           UIColor(hue: hue + 0.08, saturation: 0.7, brightness: 0.55, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours as CFArray, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            UIColor(white: 1, alpha: 0.85).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 760, y: 300, width: 300, height: 300))
            let text = NSAttributedString(string: title.uppercased(), attributes: [
                .font: UIFont.systemFont(ofSize: 80, weight: .black),
                .foregroundColor: UIColor.white
            ])
            text.draw(in: CGRect(x: 60, y: 70, width: 700, height: 600))
        }
        return image.jpegData(compressionQuality: 0.85)
    }

    /// Pretend key art: a bright sky over hills, wide, with nothing written on it. Bright skies are the hardest to read on.
    private func keyArt(hue: CGFloat) -> Data? {
        let size = CGSize(width: 1920, height: 620)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let c = context.cgContext
            let sky = [UIColor(hue: hue, saturation: 0.35, brightness: 1, alpha: 1).cgColor,
                       UIColor(hue: hue + 0.1, saturation: 0.5, brightness: 0.95, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: sky as CFArray, locations: [0, 1]) {
                c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            UIColor(white: 1, alpha: 0.9).setFill()
            c.fillEllipse(in: CGRect(x: 1010, y: 70, width: 170, height: 170))
            for (i, base) in [CGFloat(330), 410, 500].enumerated() {
                UIColor(hue: hue + 0.05 * CGFloat(i), saturation: 0.6, brightness: 0.62 - 0.17 * CGFloat(i), alpha: 1).setFill()
                let hill = UIBezierPath()
                hill.move(to: CGPoint(x: 0, y: size.height))
                for x in stride(from: CGFloat(0), through: size.width, by: 20) {
                    hill.addLine(to: CGPoint(x: x, y: base + 70 * sin(x / (170 + 60 * CGFloat(i)) + CGFloat(i) * 2)))
                }
                hill.addLine(to: CGPoint(x: size.width, y: size.height))
                hill.fill()
            }
        }.jpegData(compressionQuality: 0.9)
    }

    /// Adds the test games with their pictures stored directly, so nothing waits on picture analysis.
    private func setUp(_ store: AppStore) {
        log("adding \(titles.count) test games")
        var list: [Game] = []
        for (i, title) in titles.enumerated() {
            var game = Game()
            game.title = title
            game.link = i == 1 ? "" : "game\(i)://"
            game.played = i == 2 ? Date().timeIntervalSince1970 * 1000 - 7 * 3_600_000 : 0
            game.hue = Double(i) * 360 / Double(titles.count)
            if let data = photo(title, hue: CGFloat(i) / CGFloat(titles.count)) {
                let name = UUID().uuidString + ".img"
                if (try? data.write(to: Paths.cover(name), options: .atomic)) != nil {
                    game.cover = name
                    game.crop = CropInfo(aspect: 1.5)
                }
            }
            // All but one have key art, as when Steam and SteamGridDB know nearly every game
            if i != 4, let data = keyArt(hue: CGFloat(i) / CGFloat(titles.count)) {
                let name = UUID().uuidString + ".img"
                if (try? data.write(to: Paths.cover(name), options: .atomic)) != nil {
                    game.art = [Game.sceneKey: ArtImage(file: name, crop: CropInfo(aspect: 1920.0 / 620))]
                }
            }
            list.append(game)
        }
        // The one without isn't looked for online while the layouts are checked
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: list.map { ($0.id, Date().timeIntervalSince1970) }), forKey: AppStore.sceneTries)
        store.games = list
        store.selection = list[2].id
        store.toast = nil
        store.busy = nil
        log("library ready: \(store.games.count) games, \(store.games.filter { $0.cover != nil }.count) with pictures")
    }

    // MARK: 1. Logic

    private func logicTests(_ store: AppStore) {
        let before = passed
        let failedBefore = failures.count
        carouselMathsTests()
        tileMathsTests()
        layoutSizeTests()
        moveTests(store)
        savedSettingsTests(store)
        assistantTests(store)
        orientationTests(store)
        lookTests(store)
        log("logic: \(passed - before) passed, \(failures.count - failedBefore) failed")
    }

    private func carouselMathsTests() {
        let card = CGSize(width: 180, height: 240)
        for style in [CarouselStyle.flat, .fan, .ring] {
            for wide in [false, true] {
                for spread in [CGFloat(0), 0.25, 0.5, 0.75, 1] {
                    for loop in [true, false] {
                        for round in [false, true] {
                            let t = CarouselTuning(style: style, card: round ? CGSize(width: 220, height: 220) : card,
                                                   width: wide ? 832 : 440, wide: wide, spread: spread, loop: loop, round: round)
                            for n in [1, 2, 3, 4, 5, 7, 12] {
                                carouselMaths(t, count: n)
                            }
                        }
                    }
                }
            }
        }

        // Spacing: further apart as the slider goes up
        for style in [CarouselStyle.fan, .ring, .flat] {
            for wide in [false, true] {
                var last: CGFloat = 0
                for spread in stride(from: CGFloat(0), through: 1, by: 0.1) {
                    let t = CarouselTuning(style: style, card: card, width: wide ? 832 : 440, wide: wide, spread: spread,
                                           loop: true, round: false)
                    let unit = Carousel3D.unit(t)
                    expect(unit > last, "\(style.rawValue) \(wide ? "sideways" : "upright"): spacing \(spread) isn't further apart than the step before (\(unit) vs \(last))")
                    last = unit
                }
            }
        }

        // Upright at normal spacing the fan is exactly the 1.11 one
        let upright = CarouselTuning(style: .fan, card: card, width: 440, wide: false, spread: 0.5, loop: true, round: false)
        let m = Carousel3D.fan(upright)
        expect(abs(m.gap - card.width * 0.6) < 0.01 && abs(m.step - card.width * 0.24) < 0.01 && m.angle == 58 && m.side == 0.8,
               "the upright fan at normal spacing changed from 1.11 (gap \(m.gap), step \(m.step), angle \(m.angle))")
        let ring = Carousel3D.ring(CarouselTuning(style: .ring, card: card, width: 440, wide: false, spread: 0.5, loop: true, round: false))
        expect(abs(ring.gap - card.width * 0.66) < 0.01 && ring.step == 40, "the upright ring at normal spacing changed from 1.11")
        let old = HomeLayout.make(size: CGSize(width: 440, height: 860), shape: .box, scale: 1, style: .fan, spread: 0.5)
        expect(old.card.width == 281 && old.card.height == 375, "the upright 3D card at normal spacing changed size from 1.11's 281x375 (\(old.card))")

        // Circle cards turn less
        let square = CarouselTuning(style: .fan, card: CGSize(width: 220, height: 220), width: 832, wide: true, spread: 0.5, loop: true, round: false)
        var circle = square
        circle.round = true
        expect(Carousel3D.fan(circle).angle < Carousel3D.fan(square).angle, "circle cards don't turn less than square ones")

        // Sideways the fan reaches out towards the edges
        for shape in [CardShape.box, .tall, .square, .bubble] {
            let layout = HomeLayout.make(size: CGSize(width: 832, height: 419), shape: shape, scale: 1, style: .fan, spread: 0.5)
            let t = CarouselTuning(style: .fan, card: layout.card, width: 832, wide: true, spread: 0.5, loop: true, round: shape == .bubble)
            let n = 7
            var reach: CGFloat = 0
            for i in 0..<n {
                let p = Carousel3D.place(index: i, position: 3, count: n, tuning: t)
                if p.opacity > 0.5 { reach = max(reach, abs(p.x) + layout.card.width * p.scale * 0.3) }
            }
            expect(reach >= 416 * 0.6, "sideways \(shape.rawValue) fan only reaches \(Int(reach)) of 416 points from the middle")
            expect(reach <= 416 * 1.25, "sideways \(shape.rawValue) fan reaches \(Int(reach)) points, well off the screen")
        }
    }

    private func carouselMaths(_ t: CarouselTuning, count n: Int) {
        let name = "\(t.style.rawValue) \(t.wide ? "sideways" : "upright") spacing \(t.spread) loop \(t.loop)\(t.round ? " circles" : "") \(n) games"
        let loops = Carousel3D.loops(t, count: n)
        let shouldLoop: Bool
        switch t.style {
        case .ring: shouldLoop = n >= 3
        case .fan: shouldLoop = t.loop && n >= 3
        case .flat, .tiles: shouldLoop = false
        }
        expect(loops == shouldLoop, "\(name): loops is \(loops)")
        expect(Carousel3D.unit(t) >= 24, "\(name): a swipe step is only \(Carousel3D.unit(t))")
        let quarters = max(1, n * 4 - 3)
        for step in 0..<quarters {
            let position = CGFloat(step) / 4
            var visible: [(r: CGFloat, p: Carousel3D.Placement)] = []
            for i in 0..<n {
                let r = Carousel3D.offset(index: i, position: position, count: n, tuning: t)
                let p = Carousel3D.place(index: i, position: position, count: n, tuning: t)
                let numbers = [Double(p.x), Double(p.y), Double(p.scale), p.angle, p.dim, p.opacity, p.depth]
                expect(numbers.allSatisfy { $0.isFinite }, "\(name): game \(i) at \(position) has a broken number \(numbers)")
                if loops {
                    expect(abs(r) <= CGFloat(n) / 2 + 0.001, "\(name): game \(i) at \(position) is \(r) away, more than halfway round")
                } else {
                    expect(abs(r - (CGFloat(i) - position)) < 0.001, "\(name): game \(i) at \(position) is \(r) away without looping")
                }
                expect(p.opacity >= 0 && p.opacity <= 1, "\(name): game \(i) opacity \(p.opacity)")
                expect(p.scale > 0.3 && p.scale <= 1.001, "\(name): game \(i) scale \(p.scale)")
                expect(abs(p.angle) < 90, "\(name): game \(i) is turned side-on (\(p.angle)°)")
                if p.opacity > 0.01 { visible.append((r: r, p: p)) }
            }
            if step % 4 == 0 {
                let mid = step / 4
                let p = Carousel3D.place(index: mid, position: position, count: n, tuning: t)
                expect(abs(p.x) < 0.001 && abs(p.angle) < 0.001 && abs(p.scale - 1) < 0.001 && p.opacity > 0.99,
                       "\(name): the middle game isn't straight on at \(position)")
                let top = visible.max { $0.p.depth < $1.p.depth }
                expect(top.map { abs($0.r) < 0.001 } ?? false, "\(name): the middle game isn't on top at \(position)")
                // Games on both sides of the first game when it loops; none to the left when it doesn't
                if mid == 0 {
                    let left = visible.filter { $0.r < -0.5 && $0.p.opacity > 0.5 }
                    if loops {
                        expect(!left.isEmpty, "\(name): nothing to the left of the first game")
                    } else {
                        expect(left.isEmpty, "\(name): something to the left of the first game without looping")
                    }
                }
            }
            let sorted = visible.sorted { $0.r < $1.r }
            if sorted.count > 1 {
                for k in 1..<sorted.count {
                    expect(sorted[k].p.x > sorted[k - 1].p.x - 0.001,
                           "\(name): at \(position) the games are out of order (\(sorted[k - 1].r) at \(Int(sorted[k - 1].p.x)), \(sorted[k].r) at \(Int(sorted[k].p.x)))")
                }
            }
        }

        // Mirror image either side of the middle
        if n == 12 && !loops {
            for k in 1...4 {
                let a = Carousel3D.place(index: 6 + k, position: 6, count: n, tuning: t)
                let b = Carousel3D.place(index: 6 - k, position: 6, count: n, tuning: t)
                expect(abs(a.x + b.x) < 0.01 && abs(a.angle + b.angle) < 0.01 && abs(a.scale - b.scale) < 0.001
                       && abs(a.opacity - b.opacity) < 0.001, "\(name): the sides aren't a mirror image \(k) out")
            }
        }

        // Where a loop joins up, a game may only jump across while it's invisible
        if loops {
            for i in 0..<n {
                var last: Carousel3D.Placement? = nil
                for step in 0...(n * 20) {
                    let position = CGFloat(step) / 20
                    let p = Carousel3D.place(index: i, position: position, count: n, tuning: t)
                    if let q = last, abs(p.x - q.x) > t.card.width * 1.5 {
                        expect(p.opacity < 0.05 && q.opacity < 0.05,
                               "\(name): game \(i) jumps across the screen while showing at \(position) (opacity \(q.opacity) → \(p.opacity))")
                    }
                    last = p
                }
            }
        }
    }

    private func layoutSizeTests() {
        let screens: [CGSize] = [CGSize(width: 440, height: 860), CGSize(width: 402, height: 800), CGSize(width: 390, height: 763),
                                 CGSize(width: 375, height: 647), CGSize(width: 320, height: 548),
                                 CGSize(width: 832, height: 419), CGSize(width: 788, height: 381), CGSize(width: 750, height: 369),
                                 CGSize(width: 667, height: 375), CGSize(width: 568, height: 320)]
        for screen in screens {
            for shape in CardShape.allCases {
                for scale in [CGFloat(0.84), 1, 1.14] {
                    for style in Self.cardRows {
                        for spread in [CGFloat(0), 0.5, 1] {
                            let l = HomeLayout.make(size: screen, shape: shape, scale: scale, style: style, spread: spread)
                            let name = "\(Int(screen.width))x\(Int(screen.height)) \(shape.rawValue) \(scale) \(style.rawValue) \(spread)"
                            let used = HomeLayout.topBar + l.carouselHeight + l.infoHeight
                            expect(used <= screen.height + 0.5, "\(name): needs \(Int(used)) points of \(Int(screen.height)) tall")
                            expect(l.card.width <= screen.width * 0.95, "\(name): the card is \(Int(l.card.width)) wide on a \(Int(screen.width)) screen")
                            expect(l.card.width >= 40 && l.card.height >= 40, "\(name): the card is tiny \(l.card)")
                            expect(abs(l.card.width / max(1, l.card.height) - shape.ratio) < 0.05 * shape.ratio,
                                   "\(name): the card isn't \(shape.label)-shaped (\(l.card))")
                            if scale > 1 {
                                let smaller = HomeLayout.make(size: screen, shape: shape, scale: 1, style: style, spread: spread)
                                let smallest = HomeLayout.make(size: screen, shape: shape, scale: 0.84, style: style, spread: spread)
                                expect(smallest.card.height < smaller.card.height && smaller.card.height < l.card.height,
                                       "\(name): compact, standard and large cards aren't all different sizes (\(Int(smallest.card.height)), \(Int(smaller.card.height)), \(Int(l.card.height)) tall)")
                            }
                        }
                    }
                }
            }
        }
    }

    private func moveTests(_ store: AppStore) {
        let saved = store.settings
        let ids = store.games.map(\.id)
        guard let first = ids.first, let last = ids.last, ids.count >= 3 else { return }
        func tryMove(_ style: CarouselStyle, loop: Bool, wraps: Bool) {
            pick(store, carousel: style)
            store.settings.loop = loop
            store.selection = last
            store.move(1)
            expect(store.selection == (wraps ? first : last),
                   "\(style.rawValue) loop \(loop): going right from the last game went to \(store.selectedGame?.title ?? "nothing")")
            store.selection = first
            store.move(-1)
            expect(store.selection == (wraps ? last : first),
                   "\(style.rawValue) loop \(loop): going left from the first game went to \(store.selectedGame?.title ?? "nothing")")
            store.selection = ids[1]
            store.move(1)
            expect(store.selection == ids[2], "\(style.rawValue) loop \(loop): going right from the second game didn't reach the third")
        }
        tryMove(.fan, loop: true, wraps: true)
        tryMove(.fan, loop: false, wraps: false)
        tryMove(.ring, loop: false, wraps: true)
        tryMove(.ring, loop: true, wraps: true)
        tryMove(.flat, loop: true, wraps: false)
        tryMove(.tiles, loop: true, wraps: false)
        store.settings = saved
        store.selection = ids[2]
    }

    private func savedSettingsTests(_ store: AppStore) {
        // Settings saved by 1.11, without spacing or looping, still load, and come out as normal spacing with looping on
        let json = """
        {"look":"console","shape":"box","header":"Games","smartCrop":true,"haptics":true,"carousel":"fan","cardSize":"standard"}
        """
        let decoded = try? JSONDecoder().decode(Prefs.self, from: Data(json.utf8))
        expect(decoded != nil, "settings saved by 1.11 don't load")
        expect(decoded?.spread == nil && decoded?.loop == nil, "settings saved by 1.11 load with spacing or looping set")
        if let decoded {
            let saved = store.settings
            store.settings = decoded
            expect(abs(store.spread - 0.5) < 0.001 && store.loopFan, "1.11 settings don't come out as normal spacing with looping on")
            store.settings = saved
        }
        // Out-of-range spacing is held to the slider's ends
        let saved = store.settings
        store.settings.spread = 3
        expect(store.spread == 1, "spacing above the top of the slider isn't held at the top")
        store.settings.spread = -2
        expect(store.spread == 0, "spacing below the bottom of the slider isn't held at the bottom")
        // Round trip
        var p = Prefs()
        p.spread = 0.8
        p.loop = false
        if let data = try? JSONEncoder().encode(p), let back = try? JSONDecoder().decode(Prefs.self, from: data) {
            expect(back == p, "spacing and looping don't survive saving")
        } else {
            expect(false, "settings with spacing and looping can't be saved")
        }
        // Saved to disk by the app
        store.settings.spread = 0.85
        store.settings.loop = false
        store.saveNow()
        if let data = try? Data(contentsOf: Paths.state), let state = try? JSONDecoder().decode(SavedState.self, from: data) {
            expect(state.settings.spread == 0.85 && state.settings.loop == false, "the saved file doesn't hold the spacing and looping")
        } else {
            expect(false, "the app's saved file can't be read back")
        }
        store.settings = saved
        store.saveNow()
    }

    private func assistantTests(_ store: AppStore) {
        let saved = store.settings
        let reply = store.agentChange(look: nil, shape: nil, size: nil, carousel: .fan, outline: nil, accent: nil, header: nil,
                                      smartCrop: nil, haptics: nil, spacing: SpacingChoice.far.value, loop: false)
        expect(store.carousel == .fan && store.settings.spread == 1 && store.settings.loop == false,
               "the assistant's change didn't set the fan, far spacing and looping off: \(reply)")
        expect(reply.contains("spacing") && reply.contains("looping off"), "the assistant's reply doesn't say what changed: \(reply)")
        _ = store.agentChange(look: nil, shape: nil, size: nil, carousel: nil, outline: nil, accent: nil, header: nil,
                              smartCrop: nil, haptics: nil, spacing: SpacingChoice.normal.value, loop: nil)
        expect(store.settings.spread == nil, "normal spacing from the assistant isn't stored as the default")
        let values = [SpacingChoice.tight, .close, .normal, .roomy, .far].map(\.value)
        expect(values == values.sorted() && values.first == 0 && values.last == 1, "the assistant's spacing steps aren't in order: \(values)")
        let nothing = store.agentChange(look: nil, shape: nil, size: nil, carousel: nil, outline: nil, accent: nil, header: nil,
                                        smartCrop: nil, haptics: nil)
        expect(nothing == "Nothing changed.", "an empty change from the assistant said: \(nothing)")
        store.settings = saved
    }

    /// Upright and sideways keep their own card shape, size and spacing; sideways follows upright until set.
    private func orientationTests(_ store: AppStore) {
        let saved = store.settings
        store.settings.shape = .box
        store.settings.cardSize = "large"
        store.settings.spread = 0.2
        store.matchUpright()
        expect(store.shape(wide: true) == .box && store.sizeName(wide: true) == "large" && abs(store.spread(wide: true) - 0.2) < 0.001,
               "sideways doesn't follow the upright cards before it has its own")
        expect(!store.sidewaysOwnCards, "sideways says it has its own cards before any were picked")
        store.setShape(.wide, wide: true)
        store.setSize("compact", wide: true)
        store.setSpread(0.9, wide: true)
        expect(store.shape(wide: true) == .wide && store.sizeName(wide: true) == "compact" && abs(store.spread(wide: true) - 0.9) < 0.001,
               "sideways cards didn't take their own shape, size and spacing")
        expect(store.shape(wide: false) == .box && store.sizeName(wide: false) == "large" && abs(store.spread(wide: false) - 0.2) < 0.001,
               "changing the sideways cards changed the upright ones")
        store.setShape(.slim, wide: false)
        store.setSpread(0.6, wide: false)
        expect(store.shape(wide: true) == .wide && abs(store.spread(wide: true) - 0.9) < 0.001,
               "changing the upright cards changed sideways ones that have their own settings")
        expect(store.sidewaysOwnCards, "sideways doesn't know it has its own cards")
        store.matchUpright()
        expect(store.shape(wide: true) == .slim && abs(store.spread(wide: true) - 0.6) < 0.001 && !store.sidewaysOwnCards,
               "'Use the upright cards sideways too' didn't go back to the upright cards")
        // The layout uses the cards for the way the phone is held
        store.setShape(.cinema, wide: true)
        let up = HomeLayout.make(size: CGSize(width: 440, height: 860), shape: store.shape(wide: false), scale: store.cardScale(wide: false))
        let side = HomeLayout.make(size: CGSize(width: 832, height: 419), shape: store.shape(wide: true), scale: store.cardScale(wide: true))
        expect(up.shape == .slim && side.shape == .cinema, "the layouts don't carry the shape for their way up")
        let t = store.tuning(layout: side, width: 832)
        expect(t.shape == .cinema && t.wide && !t.round, "the sideways carousel isn't set up with the sideways cards")
        // The assistant can change one way up or both
        store.matchUpright()
        _ = store.agentChange(look: nil, shape: .tall, size: "large", carousel: nil, outline: nil, accent: nil, header: nil,
                              smartCrop: nil, haptics: nil, spacing: 1, loop: nil, sideways: true)
        expect(store.shape(wide: true) == .tall && store.sizeName(wide: true) == "large" && store.spread(wide: true) == 1
               && store.shape(wide: false) == .slim, "the assistant's sideways-only change didn't stay sideways")
        _ = store.agentChange(look: nil, shape: .box, size: nil, carousel: nil, outline: nil, accent: nil, header: nil,
                              smartCrop: nil, haptics: nil, spacing: nil, loop: nil, sideways: false)
        expect(store.shape(wide: false) == .box && store.shape(wide: true) == .tall, "the assistant's upright-only change reached sideways")
        _ = store.agentChange(look: nil, shape: .square, size: "compact", carousel: nil, outline: nil, accent: nil, header: nil,
                              smartCrop: nil, haptics: nil, spacing: 0.3, loop: nil, sideways: nil)
        expect(store.shape(wide: false) == .square && store.shape(wide: true) == .square && store.sizeName(wide: true) == "compact"
               && store.sizeName(wide: false) == "compact" && abs(store.spread(wide: true) - 0.3) < 0.001
               && abs(store.spread(wide: false) - 0.3) < 0.001, "the assistant's change for both ways up didn't reach both")
        // Saved and loaded
        if let data = try? JSONEncoder().encode(store.settings), let back = try? JSONDecoder().decode(Prefs.self, from: data) {
            expect(back.shapeSideways == .square && back.cardSizeSideways == "compact" && back.spreadSideways == 0.3,
                   "the sideways cards don't survive saving")
        } else {
            expect(false, "settings with sideways cards can't be saved")
        }
        store.settings = saved
    }

    /// Looks change colours only: never the cards' shape, size, spacing or outline.
    private func lookTests(_ store: AppStore) {
        let saved = store.settings
        store.settings.shape = .tall
        store.settings.cardSize = "compact"
        store.settings.spread = 0.8
        store.settings.outline = CardOutline.hud.rawValue
        store.setShape(.cinema, wide: true)
        for look in Look.all {
            store.apply(look)
            expect(store.settings.look == look.id, "the \(look.id) look didn't switch")
            expect(store.shape(wide: false) == .tall && store.shape(wide: true) == .cinema && store.sizeName(wide: false) == "compact"
                   && store.settings.spread == 0.8 && store.outline == .hud,
                   "the \(look.id) look changed the cards (\(store.shape(wide: false).rawValue), \(store.sizeName(wide: false)), \(store.outline.rawValue))")
        }
        let _ = store.agentChange(look: "neon", shape: nil, size: nil, carousel: nil, outline: nil, accent: nil, header: nil,
                                  smartCrop: nil, haptics: nil)
        expect(store.shape(wide: false) == .tall, "the assistant changing the look changed the card shape")
        store.settings = saved
    }

    // MARK: 2. Layout

    private func check(_ label: String, expected: HomeLayout? = nil) {
        layoutChecked += 1
        guard let window else { return }
        let safe = window.bounds.inset(by: window.safeAreaInsets)
        let wide = window.bounds.width > window.bounds.height
        var issues: [String] = []
        func find(_ name: String) -> CGRect? {
            guard let r = probes[name], !r.isNull, r.width > 0, r.height > 0 else {
                issues.append("\(name) missing")
                return nil
            }
            return r
        }
        let top = find("topbar"), card = find("card"), title = find("title"), play = find("play"), options = find("options")
        let line = find("subtitle")
        let slack: CGFloat = 1.5
        if let line, let play, line.insetBy(dx: slack, dy: slack).intersects(play) { issues.append("the line under the title overlaps the play button") }
        for (name, rect) in [("top bar", top), ("card", card), ("title", title), ("line under the title", line), ("play button", play), ("options button", options)] {
            guard let r = rect else { continue }
            if r.minY < safe.minY - slack || r.maxY > safe.maxY + slack {
                issues.append("\(name) runs off the screen (y \(Int(r.minY))–\(Int(r.maxY)), screen \(Int(safe.minY))–\(Int(safe.maxY)))")
            }
            if r.minX < safe.minX - slack || r.maxX > safe.maxX + slack {
                issues.append("\(name) runs off the side (x \(Int(r.minX))–\(Int(r.maxX)), screen \(Int(safe.minX))–\(Int(safe.maxX)))")
            }
        }
        if let top, let card, card.minY < top.maxY - slack { issues.append("card overlaps the top bar") }
        if let card, let title, title.minY < card.maxY - slack { issues.append("title overlaps the card") }
        if let card, let play, play.minY < card.maxY - slack { issues.append("play button overlaps the card") }
        if let title, let play, title.insetBy(dx: slack, dy: slack).intersects(play) { issues.append("title overlaps the play button") }
        if let game = store?.selectedGame, store?.isOpen(game) == true, let close = find("close") {
            for (name, other) in [("play button", play), ("options button", options), ("title", title), ("line under the title", line)] {
                if let other, close.insetBy(dx: slack, dy: slack).intersects(other) { issues.append("the close button overlaps the \(name)") }
            }
            if close.minX < safe.minX - slack || close.maxX > safe.maxX + slack || close.minY < safe.minY - slack || close.maxY > safe.maxY + slack {
                issues.append("the close button runs off the screen")
            }
            if close.height < 40 { issues.append("the close button is only \(Int(close.height)) high") }
        }
        if let card, card.height < 70 || card.width < 40 { issues.append("card is tiny (\(Int(card.width))x\(Int(card.height)))") }
        if let card, abs(card.midX - safe.midX) > 3 { issues.append("the middle card is off centre (\(Int(card.midX)) vs \(Int(safe.midX)))") }
        if let card, let expected, abs(card.width - expected.card.width) > 2 || abs(card.height - expected.card.height) > 2 {
            issues.append("the card is \(Int(card.width))x\(Int(card.height)), not the \(Int(expected.card.width))x\(Int(expected.card.height)) \(expected.shape.rawValue) card set for this way up")
        }
        if wide, let title, let options {
            let middle = (title.minX + options.maxX) / 2
            if abs(middle - safe.midX) > 8 { issues.append("the details aren't centred under the card (\(Int(middle)) vs \(Int(safe.midX)))") }
        }
        // White words on a picture need a dark enough shade under them, whatever the picture is
        if store?.look.backdrop == .scene {
            func dark(_ rect: CGRect) -> Double { SceneShade.dark(at: rect.minY / window.bounds.height, wide: wide) }
            if let top, dark(CGRect(x: 0, y: top.maxY, width: 1, height: 1)) < 0.28 { issues.append("the art behind the top bar isn't dark enough (\(dark(top)))") }
            if let title, dark(title) < 0.55 { issues.append("the art behind the title isn't dark enough (\(dark(title)))") }
            if let line, dark(line) < 0.66 { issues.append("the art behind the line under the title isn't dark enough (\(dark(line)))") }
        }
        if !issues.isEmpty {
            let index = store?.games.firstIndex { $0.id == store?.selection } ?? -1
            let pos = store.map { String(format: "%.2f", Double($0.carouselPosition)) } ?? "?"
            issues.append("picked game \(index), carousel at \(pos)")
            if problemShots < 3 {
                problemShots += 1
                wantShot = "problem-\(problemShots)"
            }
            let text = label + ": " + issues.joined(separator: "; ")
            if layoutProblems.count < 300 { layoutProblems.append(text) }
            if layoutProblems.count <= 15 { log("LAYOUT " + text) }
        }
    }

    /// The size the home screen lays out in (inside the parts of the screen kept clear).
    private var homeSize: CGSize {
        guard let window else { return .zero }
        return window.bounds.inset(by: window.safeAreaInsets).size
    }

    private func layoutChecks(_ store: AppStore, way: String, long: Game, sideways: Bool) async {
        store.apply(Look.named("console"))
        store.settings.outline = nil
        // The other way up gets different cards, so using the wrong ones would show
        store.setShape(sideways ? .slim : .cinema, wide: !sideways)
        store.setSize("compact", wide: !sideways)
        store.setSpread(sideways ? 0 : 1, wide: !sideways)
        for style in Self.cardRows {
            pick(store, carousel: style)
            log("\(way): \(style.label), every shape, size and spacing")
            for shape in CardShape.allCases {
                for size in ["compact", "standard", "large"] {
                    for spread in [0.0, 0.5, 1.0] {
                        store.setShape(shape, wide: sideways)
                        store.setSize(size, wide: sideways)
                        store.setSpread(spread, wide: sideways)
                        store.selection = long.id
                        await wait(0.4)
                        let expected = HomeLayout.make(size: homeSize, shape: shape, scale: store.cardScale(wide: sideways),
                                                       style: style, spread: CGFloat(spread))
                        await checkAndShow("\(device) \(way) \(style.rawValue) \(shape.rawValue) \(size) spacing \(spread)",
                                           expected: expected)
                    }
                }
            }
        }
        store.matchUpright()
        store.settings.cardSize = "standard"
        store.settings.spread = nil
        log("\(way): every look and outline with the fan")
        pick(store, carousel: .fan)
        var sizes: [CardShape: CGSize] = [:]
        for look in Look.all {
            store.apply(look)
            pick(store, carousel: .fan)
            for shape in CardShape.allCases {
                store.settings.shape = shape
                store.selection = long.id
                await wait(0.35)
                check("\(device) \(way) fan \(look.id) \(shape.rawValue)")
                if let card = probes["card"] {
                    if let first = sizes[shape] {
                        expect(abs(first.width - card.width) < 1 && abs(first.height - card.height) < 1,
                               "\(device) \(way): the \(look.id) look changed the size of \(shape.rawValue) cards (\(Int(card.width))x\(Int(card.height)) vs \(Int(first.width))x\(Int(first.height)))")
                    } else {
                        sizes[shape] = card.size
                    }
                }
            }
        }
        store.apply(Look.named("console"))
        pick(store, carousel: .fan)
        for outline in CardOutline.allCases {
            store.settings.outline = outline == .rounded ? nil : outline.rawValue
            store.settings.shape = .box
            await wait(0.35)
            check("\(device) \(way) fan outline \(outline.rawValue)")
        }
        store.settings.outline = nil
        await insideTests(store, long: long, way: way)
    }

    /// What only the one-app version shows: Close beside Play on a game that's still open, and the recordings.
    private func insideTests(_ store: AppStore, long: Game, way: String) async {
        log("\(way): a game that's still open, and the recordings")
        guard let i = store.games.firstIndex(where: { $0.id == long.id }) else { return }
        let before = store.games[i].hosted
        let host = TestHost()
        store.host = host
        store.games[i].hosted = "test.app"
        host.isOpen = true
        store.lookWhatsOpen()
        store.selection = long.id
        await wait(0.8)   // the row slides to it first
        for look in Look.all {
            store.apply(look)
            pick(store, carousel: .flat)
            store.selection = long.id
            await wait(0.4)
            await checkAndShow("\(device) \(way) still open \(look.id)")
        }
        store.apply(Look.named("console"))
        await wait(0.4)
        expect(probes["close"] != nil, "\(device) \(way): an open game has no close button")
        if let films = probes["films"], let window {
            expect(films.width >= 40 && films.minX >= window.safeAreaInsets.left && films.maxX <= window.bounds.width - window.safeAreaInsets.right,
                   "\(device) \(way): the recordings button is off the screen")
        } else {
            expect(false, "\(device) \(way): the recordings button is missing")
        }
        await snap("inside-\(way)-open")
        await openingStrip(store, long, way: way)
        for look in Look.all {
            store.apply(look)
            store.askToClose(long)
            await wait(0.6)
            var late = 0.0   // a busy Mac can take longer to draw it the first time
            while late < 4, probes["closeYes"] == nil || probes["closeNo"] == nil || probes["play"] != nil { await wait(0.1); late += 0.1 }
            if late > 0 { log("\(way) \(look.id): Close's question took \(String(format: "%.1f", 0.6 + late)) s") }
            expect(late < 2, "\(device) \(way) \(look.id): Close's question took too long to come up")
            if let window, let yes = probes["closeYes"], let no = probes["closeNo"], let title = probes["title"], let card = probes["card"] {
                let safe = window.bounds.inset(by: window.safeAreaInsets)
                for (name, place) in [("Close game", yes), ("Keep open", no)] {
                    expect(safe.contains(place) && place.height >= 42, "\(device) \(way) \(look.id): \(name) is off the screen or too small: \(place)")
                    expect(!place.intersects(title) && !place.intersects(card), "\(device) \(way) \(look.id): \(name) covers something")
                }
                expect(!yes.intersects(no) && probes["play"] == nil, "\(device) \(way) \(look.id): the answers aren't clear of each other, or Play is still there")
            } else {
                expect(false, "\(device) \(way) \(look.id): Close doesn't ask first")
            }
            if look.id == "console" { await snap("inside-\(way)-closing") }
            store.closing = nil
            await wait(0.4)
            expect(probes["close"] != nil && probes["play"] != nil && probes["closeYes"] == nil, "\(device) \(way) \(look.id): Keep open didn't bring the buttons back")
        }
        store.apply(Look.named("console"))
        await wait(0.3)
        store.askToClose(long)
        await wait(0.4)
        store.closeInside(store.games[i])
        await wait(0.8)
        expect(probes["close"] == nil && store.busy == nil, "\(device) \(way): the close button stayed after the game closed")

        store.page = .recordings
        await wait(1)
        await snap("inside-\(way)-no-recordings")
        store.page = nil
        await wait(0.8)
        await host.film(game: "test.app", title: "An older name", began: Date(timeIntervalSinceNow: -7200), hue: 0.6)
        await host.film(game: "gone.app", title: "Schedule I", began: Date(timeIntervalSinceNow: -90_000), hue: 0.05)
        await host.film(game: "test.app", title: "An older name", began: Date(), hue: 0.33)
        let films = GameRecording.all(in: host.recordings)
        expect(films.count == 3 && films.allSatisfy { $0.size > 0 }, "the recordings weren't all found")
        let shelves = RecordingShelf.sort(films, names: ["test.app": long.title])
        expect(shelves.map(\.title) == [long.title, "Schedule I"] && shelves.first?.films.count == 2, "the recordings aren't sorted by game: \(shelves.map(\.title))")
        expect(RecordingRow.clock(65) == "1:05" && RecordingRow.clock(3725) == "1:02:05", "a recording's length reads \(RecordingRow.clock(65)) and \(RecordingRow.clock(3725))")
        // One from iPhone's own recorder, which films a phone held sideways as if it was upright
        await host.film(game: "test.app", title: "Sideways", began: Date(timeIntervalSinceNow: -99_000), hue: 0.8, up: "right")
        if let turned = GameRecording.all(in: host.recordings).last {
            let shape = try? await AVURLAsset(url: turned.url).loadTracks(withMediaType: .video).first?.load(.preferredTransform)
            expect(turned.title == "Sideways" && (try? FilmTurn.quarter(of: turned.url)) == 3 && shape.map { $0.b == -1 && $0.c == 1 } == true,
                   "a sideways recording wasn't turned: \(String(describing: shape))")
            try? FilmTurn.set(turned.url, quarter: 4)
            expect((try? FilmTurn.quarter(of: turned.url)) == 0, "a recording can't be turned back")
            try? turned.remove()
        }
        store.page = .recordings
        await wait(1.6)
        await snap("inside-\(way)-recordings")
        store.page = nil
        await wait(0.8)
        for film in films { try? film.remove() }
        expect(((try? FileManager.default.contentsOfDirectory(atPath: host.folder.path)) ?? ["?"]).isEmpty, "a deleted recording left something behind")
        await awardTests(store, host, long, way: way)
        store.games[i].hosted = before
        store.host = nil
        await wait(0.3)
    }

    /// A game's own achievements: found by themselves, listed, unlocked from its save, and shown over the game. And saves
    /// from another copy, brought in from a zip.
    private func awardTests(_ store: AppStore, _ host: TestHost, _ game: Game, way: String) async {
        log("\(way): a game's own achievements, and adding saves")
        let kept = store.play
        defer {
            store.play = kept
            store.awards = [:]
            store.saveChecks = [:]
            store.unlockedNow = []
            screen = .home
        }
        host.title = "Schedule I"
        let slot = host.data.appendingPathComponent("Documents/Saves/TempPlayer/SaveGame_1")
        func write(_ name: String, _ text: String) {
            let url = slot.appendingPathComponent(name)
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
        write("Metadata.json", #"{"PlayTutorial":true}"#)
        write("Money.json", #"{"OnlineBalance":0,"Networth":0}"#)
        write("TutorialProgress/Money.json", #"{"Networth":9000000}"#)
        store.awards = [:]
        store.saveChecks = [:]
        store.play = PlayLog()
        await store.setUpAwards([game.id])
        let set = store.awards[game.id]
        log("found \(set?.awards.count ?? 0) achievements for \(set?.name ?? "nothing"), \(set?.listed.count ?? 0) listed, looked up online: \((set?.looked ?? 0) > 0)")
        expect(set?.awards.count == 13 && set?.listed.count == 9, "\(way): the game's own achievements weren't set up: \(set?.awards.count ?? -1)")
        expect(store.play.unlocked.isEmpty, "\(way): a new save unlocked \(store.play.unlocked.keys)")
        expect(store.achievements.first?.game == game.id && store.achievements.first?.title == "Left in the Dust", "\(way): its own achievements don't come first")
        if (set?.looked ?? 0) > 0 {
            expect(set?.awards.allSatisfy { $0.icon != nil } == true, "\(way): an achievement has no picture")
            let picture = await AwardPictures.get(set?.awards.first?.icon)
            expect(picture != nil, "\(way): the picture at \(set?.awards.first?.icon ?? "?") didn't come")
        } else { log("NOTE Steam didn't answer, so only what's built in was tested") }
        // The prologue gets finished and money comes in while the game is in front
        host.isShowing = true
        store.watchAwards(game.id)
        await wait(1)
        write("Metadata.json", #"{"PlayTutorial":false}"#)
        write("Money.json", #"{"OnlineBalance":900,"Networth":250000}"#)
        await wait(7)
        expect(Swift.Set(store.unlockedNow.map(\.title)) == ["Left in the Dust", "Businessman"] || store.play.unlocked.count == 2, "\(way): unlocked while playing: \(store.play.unlocked.keys)")
        host.isShowing = false
        store.awardWatch?.cancel()
        store.unlockedNow = []
        // The banner over a game, which is a screen on top of the launcher
        let stage = UIViewController()
        stage.view.backgroundColor = UIColor(red: 0.16, green: 0.3, blue: 0.22, alpha: 1)
        stage.modalPresentationStyle = .overFullScreen   // a full one would take the launcher away, and this test with it
        window?.rootViewController?.present(stage, animated: false)
        await wait(0.6)
        OverGame.show(store.achievements.filter { $0.title == "Left in the Dust" }, store)
        await wait(1)
        await snap("inside-\(way)-over-a-game")
        stage.dismiss(animated: false)
        await wait(4.5)
        screen = .time(game.id)
        await wait(2)
        await snap("inside-\(way)-own-achievements")
        scroll(1)
        await wait(0.8)
        await snap("inside-\(way)-own-achievements-end")

        // Another copy's saves
        guard let hosted = host.stored.first else { return }
        screen = .inside(hosted)
        await wait(1.2)
        await snap("inside-\(way)-add-saves")
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("other-" + UUID().uuidString)
        let inside = other.appendingPathComponent("SaveGame_1")
        try? FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        for (name, text) in [("Metadata.json", #"{"PlayTutorial":false}"#), ("Money.json", #"{"OnlineBalance":12,"Networth":77}"#), ("Rank.json", #"{"Rank":4}"#)] {
            try? text.write(to: inside.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        // Zipped by iPhone itself, the way Files does it
        let zip = FileManager.default.temporaryDirectory.appendingPathComponent("SaveGame_1-" + UUID().uuidString + ".zip")
        var trouble: NSError? = nil
        NSFileCoordinator().coordinate(readingItemAt: inside, options: .forUploading, error: &trouble) { made in try? FileManager.default.copyItem(at: made, to: zip) }
        expect(trouble == nil && SaveImport.isZip(zip), "\(way): the test's zip wasn't made")
        let work = Task { await store.addSaves(zip, to: hosted) }
        await wait(1.5)
        await snap("inside-\(way)-add-saves-question")
        if let question = FilePicker.topController() as? UIAlertController {
            expect(question.title == "Add “SaveGame_1” to Schedule I?", "\(way): it asks “\(question.title ?? "")”")
            question.dismiss(animated: false)
            work.cancel()
        } else { expect(false, "\(way): adding saves didn't ask first") }
        do {
            let root = host.data, before = store.beforeUpdate("test.app")
            let plan = try SaveImport.look(zip, into: root)
            try SaveImport.add(zip, plan, into: root, game: SaveSource(bundle: "test.game", title: "Schedule I", root: root), before: before)
            let money = try String(contentsOf: slot.appendingPathComponent("Money.json"), encoding: .utf8)
            expect(money.contains("77") && FileManager.default.fileExists(atPath: slot.appendingPathComponent("Rank.json").path), "\(way): the other copy's save isn't there: \(money)")
            await store.undoSaves(hosted)
            let old = try String(contentsOf: slot.appendingPathComponent("Money.json"), encoding: .utf8)
            expect(old.contains("250000") && !FileManager.default.fileExists(atPath: slot.appendingPathComponent("Rank.json").path), "\(way): the earlier save didn't come back: \(old)")
            try? FileManager.default.removeItem(at: before)
        } catch { expect(false, "\(way): adding a zip from iPhone failed: \(error.localizedDescription)") }
        // A game that's known to need all the memory gets the whole app without anyone picking it, and says why
        host.title = "Mario Kart World"
        screen = .time(game.id)
        await wait(0.6)
        if let big = host.stored.first { screen = .inside(big) }
        await wait(1.2)
        expect(host.wholeApp("test.app") == .known && host.wholes.picked.isEmpty, "\(way): opening the page picked it by hand: \(host.wholes)")
        scroll(1)
        await wait(0.8)
        await snap("inside-\(way)-whole-app")
        try? FileManager.default.removeItem(at: host.data)
        host.title = "Test"
        store.toast = nil
    }

    /// The moment Play is pressed, as a strip of frames, so a tile that jumps or shows up twice can be seen.
    private func openingStrip(_ store: AppStore, _ game: Game, way: String, name: String = "inside") async {
        guard let window else { return }
        let size = CGSize(width: window.bounds.width / 3, height: window.bounds.height / 3)
        var frames: [UIImage] = []
        func take() {
            frames.append(UIGraphicsImageRenderer(size: size).image { _ in
                _ = window.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: false)
            })
        }
        take()
        withAnimation(.spring(duration: 0.38, bounce: 0.1)) { store.launching = game }
        for _ in 0..<7 { await wait(0.05); take() }
        await wait(0.5)
        take()
        if let tile = probes["card"] {
            expect(abs(tile.midY - window.bounds.midY) < 4 && abs(tile.midX - window.bounds.midX) < 4,
                   "\(device) \(way): the tile of a game that's opening isn't in the middle: \(tile)")
        }
        let strip = UIImageView(frame: window.bounds)
        strip.backgroundColor = .darkGray
        strip.contentMode = .scaleAspectFit
        strip.image = UIGraphicsImageRenderer(size: CGSize(width: size.width * 3 + 8, height: size.height * 3 + 8)).image { _ in
            for (n, frame) in frames.enumerated() {
                frame.draw(at: CGPoint(x: CGFloat(n % 3) * (size.width + 4), y: CGFloat(n / 3) * (size.height + 4)))
            }
        }
        window.addSubview(strip)
        await snap("\(name)-\(way)-opening")
        strip.removeFromSuperview()
        store.launching = nil
        await wait(0.6)
    }

    // MARK: 3. Pictures

    private func render() -> UIImage? {
        guard let window else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(bounds: window.bounds, format: format).image { _ in
            _ = window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
    }

    /// For each column across the band, whether anything brighter than the black background is there.
    private func filled(_ image: UIImage, band: CGRect) -> [Bool] {
        guard let cg = image.cgImage else { return [] }
        let w = cg.width, h = cg.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        guard let raw = ctx.data else { return [] }
        let px = raw.bindMemory(to: UInt8.self, capacity: w * h * 4)
        let k = CGFloat(w) / max(1, image.size.width)
        let x0 = max(0, Int(band.minX * k)), x1 = min(w, Int(band.maxX * k))
        let y0 = max(0, Int(band.minY * k)), y1 = min(h, Int(band.maxY * k))
        guard x1 > x0, y1 > y0 else { return [] }
        var out: [Bool] = []
        for x in x0..<x1 {
            var lit = 0
            for y in stride(from: y0, to: y1, by: 2) {
                let i = (y * w + x) * 4
                let lum = (Int(px[i]) * 299 + Int(px[i + 1]) * 587 + Int(px[i + 2]) * 114) / 1000
                if lum > 26 { lit += 1 }
            }
            out.append(lit > 2)
        }
        return out
    }

    private func share(_ columns: [Bool]) -> Double {
        columns.isEmpty ? -1 : Double(columns.filter { $0 }.count) / Double(columns.count)
    }

    /// Measures how much of the left side, and of the whole width, has cards on it.
    private func measure(_ label: String, store: AppStore) async -> (left: Double, across: Double) {
        await wait(1.3)
        guard let window, let card = probes["card"], let image = render() else {
            expect(false, "\(label): couldn't draw the screen to measure it")
            return (-1, -1)
        }
        let safe = window.bounds.inset(by: window.safeAreaInsets)
        let rows = CGRect(x: 0, y: card.midY - card.height * 0.25, width: 0, height: card.height * 0.5)
        let leftBand = CGRect(x: safe.minX, y: rows.minY, width: max(0, card.minX - 6 - safe.minX), height: rows.height)
        let wholeBand = CGRect(x: safe.minX, y: rows.minY, width: safe.width, height: rows.height)
        let left = share(filled(image, band: leftBand))
        let across = share(filled(image, band: wholeBand))
        let centre = share(filled(image, band: card.insetBy(dx: card.width * 0.3, dy: card.height * 0.3)))
        expect(centre > 0.9, "\(label): the drawing of the screen came out blank (middle card \(centre)), so it can't be measured")
        measures.append(["what": label, "left": (left * 100).rounded() / 100, "across": (across * 100).rounded() / 100])
        log(String(format: "measure %@: left side %.0f%% filled, whole width %.0f%%", label, left * 100, across * 100))
        return (left, across)
    }

    private func pictureTests(_ store: AppStore, way: String, sideways: Bool) async {
        let ids = store.games.map(\.id)
        store.matchUpright()
        store.apply(Look.named("oled"))   // a plain black background, so anything lit is a card
        store.settings.outline = nil
        store.settings.cardSize = "standard"
        store.settings.spread = nil
        for shape in [CardShape.box, .bubble] {
            store.settings.shape = shape
            pick(store, carousel: .fan)
            store.settings.loop = true
            store.selection = ids[0]
            let on = await measure("\(device) \(way) fan \(shape.rawValue) first game, loop on", store: store)
            expect(on.left > 0.4, "\(device) \(way) fan \(shape.rawValue): with looping on, the left of the first game is only \(Int(on.left * 100))% filled")
            store.settings.loop = false
            let off = await measure("\(device) \(way) fan \(shape.rawValue) first game, loop off", store: store)
            expect(off.left < 0.08, "\(device) \(way) fan \(shape.rawValue): with looping off the left of the first game should be empty, but it's \(Int(off.left * 100))% filled")
            store.settings.loop = true
        }
        store.settings.shape = .box
        pick(store, carousel: .ring)
        store.selection = ids[0]
        let ring = await measure("\(device) \(way) ring box first game", store: store)
        expect(ring.left > 0.3, "\(device) \(way) ring: the left of the first game is only \(Int(ring.left * 100))% filled")
        // How far the carousel spreads across the screen at each spacing
        for style in [CarouselStyle.fan, .ring] {
            pick(store, carousel: style)
            var acrossBySpacing: [Double] = []
            for spread in [0.0, 0.5, 1.0] {
                store.settings.spread = spread
                store.selection = ids[3]
                let m = await measure("\(device) \(way) \(style.rawValue) box middle game, spacing \(spread)", store: store)
                acrossBySpacing.append(m.across)
            }
            if sideways {
                expect(acrossBySpacing[1] > 0.7, "\(device) \(way) \(style.rawValue): at normal spacing the cards only cover \(Int(acrossBySpacing[1] * 100))% of the width")
            }
        }
        store.settings.spread = nil
        store.apply(Look.named("console"))
        pick(store, carousel: .fan)
    }

    // MARK: 4. Screenshots

    private func screenshots(_ store: AppStore, way: String, long: Game) async {
        let ids = store.games.map(\.id)
        store.matchUpright()
        store.apply(Look.named("console"))
        store.settings.outline = nil
        store.settings.cardSize = "standard"
        store.settings.loop = true
        pick(store, carousel: .fan)
        store.settings.shape = .box
        for spread in [0.0, 0.5, 1.0] {
            store.settings.spread = spread
            store.selection = ids[2]
            await snap("\(way)-fan-box-spacing-\(Int(spread * 100))")
        }
        store.settings.spread = nil
        store.settings.shape = .bubble
        store.selection = ids[0]
        await snap("\(way)-fan-bubble-first-game-loop-on")
        store.settings.loop = false
        await snap("\(way)-fan-bubble-first-game-loop-off")
        store.settings.loop = true
        for shape in [CardShape.wide, .tall, .cinema, .slim] {
            store.settings.shape = shape
            store.selection = ids[2]
            await snap("\(way)-fan-\(shape.rawValue)")
        }
        pick(store, carousel: .ring)
        store.settings.shape = .box
        for spread in [0.0, 0.5, 1.0] {
            store.settings.spread = spread
            store.selection = ids[2]
            await snap("\(way)-ring-box-spacing-\(Int(spread * 100))")
        }
        pick(store, carousel: .flat)
        store.settings.shape = .wide
        for spread in [0.0, 1.0] {
            store.settings.spread = spread
            store.selection = ids[2]
            await snap("\(way)-flat-wide-spacing-\(Int(spread * 100))")
        }
        store.settings.spread = nil
        pick(store, carousel: .fan)
        store.settings.shape = .box
        for look in Look.all {
            store.apply(look)
            pick(store, carousel: .fan)
            store.settings.shape = .box
            store.selection = long.id
            await snap("\(way)-look-\(look.id)")
        }
        // Upright box cards, close together; sideways large wide cards, far apart
        store.apply(Look.named("console"))
        pick(store, carousel: .fan)
        store.setShape(.box, wide: false)
        store.setSize("standard", wide: false)
        store.setSpread(0.25, wide: false)
        store.setShape(.wide, wide: true)
        store.setSize("large", wide: true)
        store.setSpread(0.9, wide: true)
        store.selection = ids[2]
        await snap("\(way)-own-cards-upright-box-sideways-wide")
        for size in ["compact", "standard", "large"] {
            store.setSize(size, wide: false)
            store.setSize(size, wide: true)
            store.setShape(.box, wide: true)
            store.setSpread(0.5, wide: false)
            store.setSpread(0.5, wide: true)
            await snap("\(way)-size-\(size)-box")
        }
        store.matchUpright()
        store.settings.cardSize = "standard"
        store.settings.spread = nil
        store.settings.shape = .box
        store.selection = ids[2]
        await wait(0.4)
        store.launching = store.selectedGame
        await wait(0.6)
        if let tile = probes["card"], let window {
            expect(abs(tile.midY - window.bounds.midY) < 4 && abs(tile.midX - window.bounds.midX) < 4,
                   "\(device) \(way): the tile of a game that's opening isn't in the middle: \(tile)")
        }
        await snap("\(way)-opening-a-game")
        store.launching = nil
        await wait(0.6)
        for spread in [0.0, 1.0] {
            store.settings.spread = spread
            screen = .preview
            await snap("\(way)-settings-preview-fan-spacing-\(Int(spread * 100))")
        }
        pick(store, carousel: .ring)
        screen = .preview
        await snap("\(way)-settings-preview-ring")
        pick(store, carousel: .fan)
        store.settings.spread = nil
        screen = .settings
        await snap("\(way)-settings")
        if let game = store.selectedGame {
            screen = .editor(game)
            await snap("\(way)-game-options")
        }
        screen = .home
        await wait(0.6)
    }

    /// The look that fills the screen with the game: every card shape and size, both ways up, and pictures of it.
    private func sceneTests(_ store: AppStore, way: String, sideways: Bool, long: Game) async {
        let ids = store.games.map(\.id)
        let saved = store.settings
        store.matchUpright()
        store.settings.outline = nil
        store.settings.spread = nil
        store.apply(Look.named("ps5"))
        log("\(way): the PS5 style look, every shape and size")
        store.selection = long.id
        await wait(1.2)   // the row slides to it first
        for style in [CarouselStyle.flat, .fan] {
            pick(store, carousel: style)
            for shape in CardShape.allCases {
                for size in ["compact", "standard", "large"] {
                    store.settings.shape = shape
                    store.settings.cardSize = size
                    store.selection = long.id
                    await wait(0.35)
                    check("\(device) \(way) PS5 style \(style.rawValue) \(shape.rawValue) \(size)")
                }
            }
        }
        store.settings.cardSize = "standard"
        pick(store, carousel: .flat)
        store.settings.shape = .wide
        store.selection = ids[2]
        await wait(1)
        await snap("\(way)-ps5-wide")
        store.selection = ids[4]   // the one without key art
        await wait(1)
        await snap("\(way)-ps5-no-key-art")
        store.settings.shape = .square
        store.settings.cardSize = "compact"
        store.settings.spread = 0
        store.selection = ids[6]
        await wait(1)
        await snap("\(way)-ps5-square-compact-tight")
        // Quick changes end on the right game's art
        for id in ids { store.selection = id; await wait(0.06) }
        store.selection = ids[0]
        await wait(1)
        await snap("\(way)-ps5-after-quick-changes")
        store.settings = saved
        await wait(0.4)
    }

    /// The art cut out for the screen has the screen's shape and no more detail than it can show.
    private func sceneCutTests(_ store: AppStore) async {
        guard let game = store.games.first, let scene = game.scene else { return expect(false, "the first game has no key art") }
        for box in [CGSize(width: 440, height: 956), CGSize(width: 956, height: 440), CGSize(width: 390, height: 844)] {
            guard let image = await ImageKit.scene(scene.file, crop: scene.crop, box: box, sharp: true, smart: true) else {
                expect(false, "no picture cut out for \(box)")
                continue
            }
            expect(abs(image.size.width / image.size.height - box.width / box.height) < 0.01, "the picture for \(box) has another shape: \(image.size)")
            expect(image.size.height <= 621 && image.size.width <= box.width * 3 + 1, "the picture for \(box) is bigger than it needs: \(image.size)")
        }
        // The strip that fits upright is the one with the most to see in it
        var columns = [Double](repeating: 0.1, count: 48)
        for i in 34..<39 { columns[i] = 1 }
        let right = SmartCrop.best(columns, share: 0.15)
        expect(abs(right - (36.5 - 3.6) / (48 - 7.2)) < 0.03, "the best strip isn't round the busy part: \(right)")
        expect(SmartCrop.best(columns.reversed(), share: 0.15) < 0.3, "the best strip on the left isn't found")
        if let data = try? Data(contentsOf: Paths.cover(scene.file)), let seen = SmartCrop.columns(data) {
            expect(seen.count == 48 && seen.allSatisfy { $0 >= 0 && $0.isFinite }, "the strips of a picture don't add up: \(seen)")
            log("strips of the drawn key art: \(seen), best upright \(SmartCrop.best(seen, share: 0.15))")
        } else {
            expect(false, "the strips of a picture couldn't be measured")
        }
        let old = store.games[0].files
        expect(old.contains(scene.file), "key art isn't counted as one of the game's pictures, so it would be thrown away")
        expect(store.games[0].picture(for: .wide)?.file == store.games[0].cover, "key art showed up on a card")
    }

    /// Finds real key art online, the way the look does when it's picked, and takes pictures with it.
    private func sceneOnlineTests(_ store: AppStore, way: String) async {
        for title in ["Schedule I", "Hades II"] {
            guard let i = store.games.firstIndex(where: { $0.title == title }) else { continue }
            let id = store.games[i].id
            let before = store.games[i].art
            let urls = await ArtFinder.scenes(for: title, gridKey: nil, source: nil)
            log("key art for \(title): \(urls.map(\.lastPathComponent))")
            store.games[i].art = nil
            store.apply(Look.named("ps5"))
            UserDefaults.standard.removeObject(forKey: AppStore.sceneTries)
            let others = store.games.filter { $0.id != id }.map { ($0.id, Date().timeIntervalSince1970) }
            UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: others), forKey: AppStore.sceneTries)
            await store.findScenes()
            let got = store.games.first { $0.id == id }?.scene
            expect(urls.isEmpty || got != nil, "key art for \(title) was found but not kept")
            if let got, let data = try? Data(contentsOf: Paths.cover(got.file)), let size = ImageKit.pixelSize(data) {
                log("key art for \(title) is \(Int(size.width))x\(Int(size.height)), \(data.count / 1024) KB")
                expect(size.width / size.height > 2, "key art for \(title) isn't wide: \(size)")
                expect(got.crop?.columns?.count == 48, "nobody looked at what's in the key art for \(title)")
                log("strips of \(title): \(got.crop?.columns ?? []), best upright \(SmartCrop.best(got.crop?.columns ?? [], share: 0.148))")
            }
            pick(store, carousel: .flat)
            store.settings.shape = .wide
            store.selection = id
            await wait(1.5)
            await snap("\(way)-ps5-online-\(i)")
            if let n = store.games.firstIndex(where: { $0.id == id }) { store.games[n].art = before }
        }
        store.apply(Look.named("console"))
    }

    // MARK: 5. The real Settings screen

    private func views<T: UIView>(_ type: T.Type, in view: UIView) -> [T] {
        var found: [T] = []
        if let v = view as? T { found.append(v) }
        for sub in view.subviews { found += views(type, in: sub) }
        return found
    }

    /// Moves the real Spacing slider on the home screen's page, for both ways up, and checks the app follows.
    private func settingsTests(_ store: AppStore, way: String) async {
        store.matchUpright()
        pick(store, carousel: .fan)
        store.settings.spread = nil
        store.settings.loop = true
        guard let window else { return }
        let here = store.wide
        for side in [here, !here] {
            screen = .homeScreen("Cards", side)
            await wait(1.2)
            scroll(0.8)
            await wait(0.5)
            let name = "\(device) \(way), cards for \(side ? "sideways" : "upright")"
            guard let slider = views(UISlider.self, in: window).first else {
                expect(false, "\(name): there's no Spacing slider")
                continue
            }
            expect(abs(Double(slider.value) - Double(store.spread(wide: side))) < 0.02, "\(name): the slider starts at \(slider.value), not \(store.spread(wide: side))")
            let other = store.spread(wide: !side)
            for value in [0.9, 0.1] {
                slider.value = Float(value)
                slider.sendActions(for: .valueChanged)
                await wait(0.6)
                expect(abs(Double(store.spread(wide: side)) - value) < 0.02, "\(name): moving the slider to \(value) set the spacing to \(store.spread(wide: side))")
            }
            if side { expect(abs(store.spread(wide: !side) - other) < 0.001, "\(name): moving it changed the upright spacing too") }
        }
        await snap("\(way)-settings-cards")
        store.settings.spread = nil
        store.matchUpright()
        pick(store, carousel: .fan)
        screen = .home
        await wait(0.8)
    }

    // MARK: 5b. The PS5 style home screen and pages

    /// Where the tiles go: lined up at the top, in order, never over each other, with the picked one at the left.
    private func tileMathsTests() {
        for size in [CGSize(width: 440, height: 860), CGSize(width: 375, height: 647), CGSize(width: 832, height: 419), CGSize(width: 667, height: 375)] {
            for scale in [CGFloat(0.84), 1, 1.14] {
                let l = HomeLayout.make(size: size, shape: .wide, scale: scale, style: .tiles)
                expect(l.tiles && l.card.width == l.card.height && l.card.width >= 64, "the tile is \(l.card) on \(size)")
                expect(HomeLayout.topBar + l.carouselHeight + 190 <= size.height, "the tiles leave too little room on \(size)")
                for spread in [CGFloat(0), 0.5, 1] {
                    let t = CarouselTuning(style: .tiles, card: l.card, width: size.width, wide: l.wide, spread: spread, loop: true, round: false)
                    for step in 0...24 {
                        let p = CGFloat(step) / 4
                        let places = (0..<9).map { i -> (left: CGFloat, right: CGFloat, top: CGFloat) in
                            let at = Carousel3D.place(index: i, position: p, count: 9, tuning: t)
                            let w = l.card.width * at.scale
                            return (at.x + size.width / 2 - w / 2, at.x + size.width / 2 + w / 2, at.y - w / 2)
                        }
                        for i in 1..<9 {
                            expect(places[i].left - places[i - 1].right > 3, "tiles \(i - 1) and \(i) touch at \(p), spacing \(spread), on \(size)")
                        }
                        expect(places.allSatisfy { abs($0.top + l.card.width / 2) < 0.5 }, "the tiles don't line up at the top at \(p)")
                        if step % 4 == 0 {
                            let i = step / 4
                            expect(places[i].left >= Console.edge - 0.5 && places[i].right < size.width * 0.5, "the picked tile \(i) is at \(places[i].left) on \(size)")
                            if i > 0 { expect(places[i - 1].left >= Console.edge - 0.5, "the game before tile \(i) is off the screen") }
                            expect(places[i].right - places[i].left > (places[i + 1].right - places[i + 1].left) * 1.4, "the picked tile isn't bigger")
                        }
                    }
                }
            }
        }
    }

    /// Everything on the home screen is on the screen, clear of everything else, and easy to read over the art.
    private func checkTiles(_ label: String, closing: Bool = false, open: Bool = false) {
        layoutChecked += 1
        guard let window, let store else { return }
        let safe = window.bounds.inset(by: window.safeAreaInsets)
        let wide = window.bounds.width > window.bounds.height
        var issues: [String] = []
        let names = ["topbar", "card", "title", "subtitle", "trophies"] + (closing ? ["closeYes", "closeNo"] : ["play", "options"] + (open ? ["close"] : []))
        var found: [(String, CGRect)] = []
        for name in names {
            guard let r = probes[name], r.width > 0, r.height > 0 else { issues.append("\(name) missing"); continue }
            found.append((name, r))
            if !safe.insetBy(dx: -1.5, dy: -1.5).contains(r) { issues.append("\(name) runs off the screen: \(r) in \(safe)") }
        }
        for (i, a) in found.enumerated() {
            for b in found[(i + 1)...] where a.1.insetBy(dx: 1, dy: 1).intersects(b.1) { issues.append("\(a.0) and \(b.0) overlap") }
        }
        for (name, r) in found where ["play", "close", "options", "closeYes", "closeNo"].contains(name) && r.height < 44 { issues.append("\(name) is only \(Int(r.height)) high") }
        if let card = probes["card"], card.width < 60 || card.midX > safe.midX { issues.append("the picked tile is at \(card)") }
        if store.look.backdrop == .scene {
            for name in ["title", "subtitle"] {
                if let r = probes[name] {
                    let dark = SceneShade.dark(at: r.minY / window.bounds.height, wide: wide, tiles: true)
                    // Sideways the words are also in the shade from the left
                    let all = wide ? 1 - (1 - dark) * (1 - 0.5) : dark
                    if all < 0.5 { issues.append("the art behind the \(name) isn't dark enough (\(all))") }
                }
            }
        }
        if !issues.isEmpty {
            let text = label + ": " + issues.joined(separator: "; ")
            layoutProblems.append(text)
            log("LAYOUT " + text)
        }
    }

    private func tileHomeTests(_ store: AppStore, way: String, long: Game) async {
        log("\(way): the home screen with tiles")
        let ids = store.games.map(\.id)
        store.apply(Look.named("ps5"))
        store.matchUpright()
        store.settings.cardSize = "standard"
        store.settings.spread = nil
        pick(store, carousel: .tiles)
        screen = .home
        for (i, id) in ids.enumerated() {
            store.selection = id
            await wait(0.8)
            checkTiles("\(device) \(way) tiles, game \(i)")
            if [0, 2, 4, 6].contains(i) { await snap("\(way)-tiles-\(i)") }
        }
        store.selection = long.id
        for size in ["compact", "large"] {
            store.settings.cardSize = size
            await wait(0.5)
            checkTiles("\(device) \(way) tiles \(size)")
        }
        store.settings.cardSize = "standard"
        for look in Look.all {
            store.apply(look)
            await wait(0.4)
            checkTiles("\(device) \(way) tiles \(look.id)")
            if look.id == "handheld" || look.id == "console" { await snap("\(way)-tiles-look-\(look.id)") }
        }
        store.apply(Look.named("ps5"))
        // A game that's still open, and the question before it closes
        guard let i = store.games.firstIndex(where: { $0.id == long.id }) else { return }
        let before = store.games[i].hosted
        let host = TestHost()
        store.host = host
        store.games[i].hosted = "test.app"
        host.isOpen = true
        store.lookWhatsOpen()
        await wait(0.6)
        checkTiles("\(device) \(way) tiles, still open", open: true)
        await snap("\(way)-tiles-open")
        store.askToClose(long)
        await wait(0.7)
        checkTiles("\(device) \(way) tiles, closing", closing: true)
        await snap("\(way)-tiles-closing")
        store.closing = nil
        await wait(0.4)
        await openingStrip(store, long, way: way, name: "tiles")
        store.games[i].hosted = before
        store.host = nil
        await wait(0.3)
    }

    /// A picture of every page, with a library that's been played for a while.
    private func pagePictures(_ store: AppStore, way: String, long: Game) async {
        log("\(way): every page")
        let ids = store.games.map(\.id)
        let host = TestHost()
        host.title = "Schedule I"
        store.host = host
        guard let shop = store.games.firstIndex(where: { $0.title == "Schedule I" }) else { return }
        store.games[shop].hosted = "test.app"
        store.selection = store.games[shop].id
        func page(_ name: String, _ to: Screen, down: CGFloat? = nil) async {
            screen = to
            await wait(0.7)
            await snap("\(way)-page-\(name)")
            if let down {
                scroll(down)
                await snap("\(way)-page-\(name)-lower")
            }
        }
        await page("settings", .settings)
        for area in SettingsArea.allCases { await page("settings-" + area.rawValue, .area(area)) }
        await page("design", .design)
        await page("home-screen", .homeScreen("Layout", way == "sideways"))
        await page("home-tiles", .homeScreen("Tiles", way == "sideways"))
        pick(store, carousel: .flat)
        await page("home-cards", .homeScreen("Cards", way == "sideways"), down: 1)
        await page("home-outline", .homeScreen("Outline", way == "sideways"))
        pick(store, carousel: .tiles)
        await page("order", .order)
        await page("credits", .credits)
        await page("trophies", .play(.achievements), down: 0.7)
        await page("trophies-game", .play(.trophies(ids[0])), down: 0.5)
        await page("trophies-played", .play(.trophies(ids[6])))
        await page("trophy", .trophy("game:\(ids[0]):hours:5"))
        await page("trophy-to-do", .trophy("boss"))
        await page("playtime", .play(.time), down: 0.6)
        await page("playtime-game", .time(ids[0]), down: 0.7)
        if let s = store.play.sessions.first { await page("session", .session(s.id)) }
        await page("timing", .guide)
        await page("game-options", .editor(store.games[shop]))
        await page("stored-game", .inside(host.stored[0]))
        await page("new-trophy", .achievement(Achievement(id: "new", title: "Kart Legend", icon: "flag.checkered", tier: .gold, game: ids[0],
                                                          rule: AchievementRule(kind: .hours, amount: 20), custom: true)), down: 1)
        await page("ask", .ask)
        await host.film(game: "test.app", title: "Schedule I", began: Date(timeIntervalSinceNow: -7200), hue: 0.6)
        await host.film(game: "test.app", title: "Schedule I", began: Date(timeIntervalSinceNow: -90_000), hue: 0.05)
        await host.film(game: "gone.app", title: "Hades II", began: Date(), hue: 0.33)
        await page("recordings", .play(.recordings))
        screen = .home
        store.unlockedNow = store.achievements.filter { $0.id == "all:first" }
        await wait(0.4)
        await snap("\(way)-page-earned")
        store.unlockedNow = []
        store.toast = "Found art for Schedule I: wide, square, box."
        await wait(0.4)
        await snap("\(way)-page-message")
        store.toast = nil
        store.games[shop].hosted = nil
        store.host = nil
        await wait(0.4)
    }

    /// Some weeks of playing, so the pages have something to show.
    private func playedForAWhile(_ store: AppStore, long: Game) async {
        let ids = store.games.map(\.id)
        store.play = PlayLog()
        for (d, h, m) in [(0, 0, 25.0), (1, 14, 95), (2, 20, 62), (4, 21, 48), (5, 15, 130), (9, 13, 200)] { session(store, ids[0], daysAgo: d, hour: h, minutes: m) }
        for (d, h, m) in [(1, 17, 40.0), (3, 18, 55), (6, 12, 35)] { session(store, long.id, daysAgo: d, hour: h, minutes: m, exact: d != 3) }
        for (d, h, m) in [(2, 11, 20.0), (4, 9, 15)] { session(store, ids[2], daysAgo: d, hour: h, minutes: m) }
        session(store, "", daysAgo: 1, hour: 22, minutes: 42)
        store.play.earlier = [ids[6]: 131.0 * 3600]
        store.play.names = Dictionary(uniqueKeysWithValues: store.games.map { ($0.id, $0.title) })
        store.keep(Achievement(id: "boss", title: "Beat the Final Boss", icon: "crown.fill", tier: .gold, game: long.id, rule: AchievementRule(kind: .manual), custom: true))
        await wait(0.3)
        await store.celebrate()
        store.unlockedNow = []
        let set = store.trophySet(ids[6])
        expect(set?.platinum != nil && set?.tally.percent == 100 && set?.tally.platinum == 1, "131 hours doesn't finish a game's list: \(String(describing: set?.tally))")
        let other = store.trophySet(long.id)
        expect(other?.platinum == nil && other?.hasPlatinum == true && other?.items.contains { $0.id == "boss" } == true, "a trophy made by hand isn't in its game's list")
        expect(store.trophySets.flatMap(\.items).count == store.achievements.count, "the lists don't hold every trophy once")
    }

    // MARK: 5c. Pressing things
    // Finds buttons by what VoiceOver calls them, and presses them the way VoiceOver does.

    private func wakeAccessibility() {
        guard let handle = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let at = dlsym(handle, "_AXSSetAutomationEnabled") else {
            return expect(false, "the buttons can't be pressed by this test")
        }
        typealias Switch = @convention(c) (Bool) -> Void
        unsafeBitCast(at, to: Switch.self)(true)
    }

    private func elements(in object: NSObject, depth: Int = 0) -> [NSObject] {
        guard depth < 60 else { return [] }
        if let view = object as? UIView, view.isHidden || view.alpha < 0.01 || view.accessibilityElementsHidden { return [] }
        if object.isAccessibilityElement { return [object] }
        var children: [NSObject] = []
        if let list = object.accessibilityElements as? [NSObject], !list.isEmpty {
            children = list
        } else {
            let count = object.accessibilityElementCount()
            if count > 0, count != NSNotFound {
                children = (0..<count).compactMap { object.accessibilityElement(at: $0) as? NSObject }
            } else if let view = object as? UIView {
                children = view.subviews
            }
        }
        return children.flatMap { elements(in: $0, depth: depth + 1) }
    }

    /// The page that's in front: the top cover if there is one.
    private var front: UIView? {
        var top = window?.rootViewController
        while let next = top?.presentedViewController, !next.isBeingDismissed { top = next }
        return top?.view
    }

    private func press(_ name: String, whole: Bool = false) async {
        for _ in 0..<12 {
            let all = front.map { elements(in: $0) } ?? []
            let hit = all.last { $0.accessibilityLabel == name } ?? (whole ? nil : all.last { ($0.accessibilityLabel ?? "").hasPrefix(name) })
            if let hit {
                if !hit.accessibilityActivate() {
                    // A plain view: press where it is
                    log("note: \(name) didn't take the press")
                }
                await wait(0.7)
                return
            }
            await wait(0.25)
        }
        let seen = (front.map { elements(in: $0) } ?? []).compactMap(\.accessibilityLabel).prefix(40).joined(separator: " | ")
        expect(false, "\(device): there's no “\(name)” to press. On screen: \(seen)")
    }

    private func shows(_ name: String) -> Bool {
        (front.map { elements(in: $0) } ?? []).contains { ($0.accessibilityLabel ?? "").contains(name) || ($0.accessibilityValue ?? "").contains(name) }
    }

    /// Every button still does what it did before the pages were rebuilt.
    private func pressTests(_ store: AppStore, long: Game) async {
        log("pressing the buttons")
        wakeAccessibility()
        store.apply(Look.named("ps5"))
        pick(store, carousel: .tiles)
        store.selection = long.id
        let host = TestHost()
        store.host = host
        screen = .home
        await wait(1)
        func cover() -> Bool { window?.rootViewController?.presentedViewController != nil }

        await press("Settings")
        expect(cover() && shows("Saved Data and Game Settings"), "Settings didn't open")
        await press("System")
        await press("Design")
        await press("OLED")
        expect(store.settings.look == "oled", "picking a design didn't change it: \(store.settings.look)")
        await press("PS5 style")
        expect(store.settings.look == "ps5", "picking the PS5 style design didn't bring it back")
        await press("Back")
        await press("Home Screen")
        await press("3D Ring")
        expect(store.carousel == .ring, "picking the ring didn't change the home screen: \(store.carousel)")
        await press("Flat")
        expect(store.carousel == .flat && store.settings.carousel == nil, "picking the flat row didn't change the home screen")
        await press("Cards", whole: true)
        await press("Slim")
        expect(store.shape(wide: false) == .slim, "picking a card shape didn't change it: \(store.shape(wide: false))")
        await press("Size")
        await press("Large", whole: true)
        expect(store.sizeName(wide: false) == "large", "picking a card size didn't change it: \(store.sizeName(wide: false))")
        await press("Outline", whole: true)
        await press("HUD")
        expect(store.outline == .hud, "picking an outline didn't change it: \(store.outline)")
        await press("Pictures", whole: true)
        let crop = store.settings.smartCrop
        await press("Smart Crop")
        expect(store.settings.smartCrop != crop, "the smart crop switch didn't turn")
        store.settings.smartCrop = crop
        store.settings.outline = nil
        store.settings.cardSize = "standard"
        store.settings.shape = .wide
        pick(store, carousel: .tiles)
        await press("Back")
        await press("Back")
        await press("Accessories")
        let haptics = store.settings.haptics
        await press("Haptics")
        expect(store.settings.haptics != haptics, "the haptics switch didn't turn")
        store.settings.haptics = haptics
        await press("Back")
        await press("Saved Data and Game Settings")
        await press("Playtime", whole: true)
        await press("Exact Timing")
        expect(shows("Make a Focus"), "the exact timing page didn't open")
        await press("Back")
        await press("Back")
        await press("Back")
        await wait(0.5)
        expect(!cover(), "Back didn't close Settings")

        await press("Trophies and playtime")
        expect(cover() && shows("Trophy level"), "the trophies didn't open")
        await press("Playtime", whole: true)
        expect(shows("Last 7 Days"), "the playtime tab didn't open")
        await press("Back")
        await wait(0.5)
        expect(!cover(), "Back didn't close the trophies")

        await press("Trophies, ")
        expect(cover() && shows("Progress"), "a game's trophies didn't open from the home screen")
        await press("Mark as done")
        expect(store.play.unlocked["boss"] != nil, "ticking off a trophy didn't work")
        await press("Mark as not done")
        expect(store.play.unlocked["boss"] == nil, "taking the tick off a trophy didn't work")
        await press("Back")
        await wait(0.5)

        // The game's options: saving a change, and deleting only after a yes
        let count = store.games.count
        await press("Game options")
        expect(cover() && store.editing?.id == long.id, "the game's options didn't open")
        await press("Playtime", whole: true)
        await press("Cover and Art", whole: true)
        await press("Information", whole: true)
        await press("Delete This Game")
        expect(shows("Cancel"), "deleting a game doesn't ask first")
        await press("Cancel")
        expect(store.games.count == count && cover(), "Cancel still deleted the game, or closed its options")
        await press("Save")
        await wait(0.5)
        expect(!cover() && store.editing == nil, "Save didn't close the options")
        await press("Game options")
        await press("Delete This Game")
        await press("Delete", whole: true)
        await wait(0.5)
        expect(store.games.count == count - 1 && !store.games.contains { $0.id == long.id } && !cover(), "deleting a game didn't work")
        store.games.insert(long, at: 3)
        store.selection = long.id

        await press("Media")
        expect(cover() && shows("No recordings yet"), "the recordings didn't open")
        await press("Back")
        await wait(0.5)
        await press("Ask Launcher")
        expect(cover() && shows("Try one of these"), "the assistant didn't open")
        await press("Back")
        await wait(0.5)
        expect(!cover(), "Back didn't close the assistant")
        // Opening a page fades it in over the home screen, and closing fades it out
        await fadeStrip(store)
        store.host = nil
        await wait(0.3)
    }

    /// A page coming up and going away, as a strip of frames.
    private func fadeStrip(_ store: AppStore) async {
        guard let window else { return }
        let size = CGSize(width: window.bounds.width / 3, height: window.bounds.height / 3)
        var frames: [UIImage] = []
        func take() {
            frames.append(UIGraphicsImageRenderer(size: size).image { _ in
                for one in window.windowScene?.windows ?? [window] { _ = one.drawHierarchy(in: CGRect(origin: .zero, size: size), afterScreenUpdates: false) }
            })
        }
        store.page = .achievements
        for _ in 0..<5 { await wait(0.06); take() }
        await wait(0.6)
        store.page = nil
        for _ in 0..<4 { await wait(0.06); take() }
        await wait(0.6)
        let strip = UIImageView(frame: window.bounds)
        strip.backgroundColor = .darkGray
        strip.contentMode = .scaleAspectFit
        strip.image = UIGraphicsImageRenderer(size: CGSize(width: size.width * 3 + 8, height: size.height * 3 + 8)).image { _ in
            for (n, frame) in frames.enumerated() {
                frame.draw(at: CGPoint(x: CGFloat(n % 3) * (size.width + 4), y: CGFloat(n / 3) * (size.height + 4)))
            }
        }
        window.addSubview(strip)
        await snap("page-fades")
        strip.removeFromSuperview()
    }

    // MARK: 6. Playtime and achievements

    private func session(_ store: AppStore, _ game: String, daysAgo: Int, hour: Int, minutes: Double, exact: Bool = true) {
        let calendar = Calendar.current
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: Date())) ?? Date()
        let start = day.timeIntervalSince1970 + Double(hour) * 3600
        store.play.sessions.append(PlaySession(game: game, start: start, end: start + minutes * 60, exact: exact))
        store.play.sessions.sort { $0.start < $1.start }
    }

    private func playtimeTests(_ store: AppStore, long: Game) async {
        log("6. playtime and achievements")
        let ids = store.games.map(\.id)
        store.settings.pops = nil
        store.startTracking()
        await wait(0.5)

        // The real Focus filter, run the way iPhone runs it
        store.play = PlayLog()
        store.noteOpened(long)
        store.goAway()
        let filter = PlayingFocusFilter()
        expect(filter.tracking == false, "the Focus filter's switch doesn't start off")
        filter.tracking = true
        do { _ = try await filter.perform() } catch { expect(false, "the Focus filter failed: \(error)") }
        await wait(0.3)
        expect(store.play.signalCount == 1 && store.play.lastSignal?.on == true, "the app didn't hear the Focus turn on (\(store.play.signalCount))")
        do { _ = try await PlayingFocusFilter().perform() } catch { expect(false, "the Focus filter failed turning off: \(error)") }
        await wait(0.6)
        expect(store.play.signalCount == 2 && store.play.focusWorks, "the app didn't hear the Focus turn off (\(store.play.signalCount))")
        expect(store.play.sessions.isEmpty, "a second of play was counted: \(store.play.sessions)")
        log("the phone passes signals by: \(FocusMailbox.link)")

        // Fifty minutes in a game, then back
        let now = Date().timeIntervalSince1970
        let up = ProcessInfo.processInfo.systemUptime
        store.play = PlayLog()
        store.play.opened = OpenedGame(game: long.id, at: now - 3010, awake: up - 3010)
        store.awayAt = now - 3009
        store.play.hear([FocusSignal(at: now - 3008, awake: up - 3008, on: true), FocusSignal(at: now - 8, awake: up - 8, on: false)])
        store.comeBack()
        await wait(1.5)
        expect(store.play.sessions.count == 1 && store.play.sessions.first?.exact == true && abs((store.play.sessions.first?.length ?? 0) - 3000) < 1,
               "fifty minutes came out as \(store.play.sessions)")
        expect(store.play.unlocked["all:first"] != nil && store.unlockedNow.contains { $0.id == "all:first" }, "the first game didn't unlock anything")
        expect(store.timeLine(long.id) == "50 min played", "the line under the title says \(store.timeLine(long.id) ?? "nothing")")
        store.selection = long.id
        screen = .home
        await wait(0.6)
        await wait(5.5)   // the real one has gone by now, so this one stays for the picture
        store.unlockedNow = store.achievements.filter { $0.id == "all:first" }
        await snap("play-unlocked")
        store.unlockedNow = []

        // No signals and three hours away: it asks, and nothing long unlocks before the answer
        store.play = PlayLog()
        store.play.opened = OpenedGame(game: long.id, at: now - 11_000, awake: up - 11_000)
        store.awayAt = now - 10_999
        store.comeBack()
        await wait(1.5)
        expect(store.askAbout != nil, "a three-hour guess wasn't checked (sessions \(store.play.sessions.map(\.length)))")
        expect(store.play.unlocked.isEmpty, "something unlocked before the answer: \(store.play.unlocked.keys)")
        await snap("play-asking")
        store.answer(30)
        await wait(0.8)
        expect(store.askAbout == nil && abs(store.play.total(long.id) - 1800) < 1, "the answer wasn't used: \(store.play.total(long.id))")
        expect(store.play.unlocked["all:session:3"] == nil && store.play.unlocked["all:first"] != nil, "the wrong things unlocked: \(store.play.unlocked.keys)")
        store.unlockedNow = []

        // A pretend game folder, picked once and read later
        let folder = docs.appendingPathComponent("Schedule I")
        let money = folder.appendingPathComponent("Saves/SaveGame_1/Money.json")
        try? FileManager.default.createDirectory(at: money.deletingLastPathComponent(), withIntermediateDirectories: true)
        func writeMoney(_ balance: Int, _ rank: Int) {
            try? Data(#"{"DataType":"MoneyData","OnlineBalance":\#(balance),"Networth":\#(balance * 3),"LifetimeEarnings":\#(balance * 2)}"#.utf8).write(to: money)
            try? Data(#"{"Rank":\#(rank),"Tier":2,"XP":\#(rank * 340),"Quests":[{"Title":"First delivery","Done":\#(rank > 3)},{"Title":"Grow room","Done":false}]}"#.utf8)
                .write(to: folder.appendingPathComponent("Saves/SaveGame_1/Rank.json"))
        }
        writeMoney(1200, 3)
        let shop = store.games.first { $0.title == "Schedule I" } ?? long
        store.linkFolder(folder, to: shop.id)
        await wait(1)
        expect(store.games.first { $0.id == shop.id }?.folderName == "Schedule I", "the game's folder wasn't kept")
        store.keep(Achievement(id: "rich", title: "Big Money", icon: "dollarsign.circle.fill", tier: .gold, game: shop.id,
                               rule: AchievementRule(kind: .save, save: SaveTarget(file: "Saves/SaveGame_1/Money.json", key: "OnlineBalance", number: 5000)), custom: true))
        for _ in 0..<40 where store.saveChecks["rich"] == nil { await wait(0.25) }   // a busy Mac takes a while to read it
        expect(store.play.unlocked["rich"] == nil && store.saveChecks["rich"]?.value == 1200, "watching the save: \(String(describing: store.saveChecks["rich"]))")
        writeMoney(6400, 4)
        await store.finishPlay([shop.id])
        expect(store.play.unlocked["rich"] != nil, "reaching the goal in the save didn't unlock it: \(String(describing: store.saveChecks["rich"]))")
        let changed = GameFolder.changes(shop.id)
        expect(changed.contains { $0.key == "OnlineBalance" && $0.before == "1,200" && $0.after == "6,400" } && changed.contains { $0.key == "Quests/First delivery/Done" },
               "what changed in the save: \(changed)")

        // Backups carry it all, and adding one back counts nothing twice
        if let url = BackupIO.write(games: store.games, settings: store.settings, accent: "#ffffff", current: 0, play: store.play),
           let data = try? Data(contentsOf: url), let backup = BackupIO.parse(data) {
            expect(backup.play?.custom.map(\.id) == ["rich"] && backup.play?.sessions == store.play.sessions, "the backup lost playtime or achievements")
            var copy = store.play
            if let times = backup.play { copy.merge(times) }
            expect(copy.sessions == store.play.sessions && copy.custom.count == 1 && copy.unlocked == store.play.unlocked, "bringing a backup back counted things twice")
        } else {
            expect(false, "the backup couldn't be made or read")
        }
        // Games saved by 1.14 still load
        let old = #"{"games":[{"id":"x","title":"Old","link":"old://","hue":10,"played":0}],"settings":{"look":"console","shape":"box","header":"Games","smartCrop":true,"haptics":true},"selection":"x"}"#
        expect((try? JSONDecoder().decode(SavedState.self, from: Data(old.utf8)))?.games.count == 1, "a library saved by 1.14 doesn't load")

        // The assistant's tools
        let added = store.agentAddAchievement(title: "Kart Legend", game: "Mario Kart World", kind: .hours, amount: 20, note: nil)
        expect(store.play.custom.contains { $0.title == "Kart Legend" && $0.rule.amount == 20 && $0.game == ids[0] }, "the assistant's achievement: \(added)")
        expect(store.agentAddAchievement(title: "X", game: "Nope", kind: .hours, amount: 2, note: nil).contains("no game"), "an unknown game was accepted")
        expect(store.agentPlaytime("all").contains("All games") && store.agentPlaytime(long.title).contains("30 min"), "the assistant's playtime: \(store.agentPlaytime(long.title))")

        // A fuller history for the pictures
        store.play.sessions = []
        for (d, h, m) in [(0, 0, 25.0), (1, 14, 95), (2, 20, 62), (4, 21, 48), (5, 15, 130), (9, 13, 200)] { session(store, ids[0], daysAgo: d, hour: h, minutes: m) }
        for (d, h, m) in [(1, 17, 40.0), (3, 18, 55), (6, 12, 35)] { session(store, long.id, daysAgo: d, hour: h, minutes: m, exact: d != 3) }
        for (d, h, m) in [(2, 11, 20.0), (4, 9, 15)] { session(store, shop.id, daysAgo: d, hour: h, minutes: m) }
        session(store, "", daysAgo: 1, hour: 22, minutes: 42)
        store.play.earlier = [ids[6]: 31.0 * 3600]
        store.play.names = Dictionary(uniqueKeysWithValues: store.games.map { ($0.id, $0.title) })
        store.keep(Achievement(id: "boss", title: "Beat the Final Boss", icon: "crown.fill", tier: .gold, game: long.id, rule: AchievementRule(kind: .manual), custom: true))
        await store.celebrate()
        store.unlockedNow = []
        store.selection = ids[0]
        expect(store.timeLine(ids[0])?.contains(" played · ") == true, "the line under the title says \(store.timeLine(ids[0]) ?? "nothing")")

        for sideways in [false, true] {
            screen = .home
            await rotate(sideways)
            let way = sideways ? "sideways" : "upright"
            store.selection = ids[0]
            await snap("play-\(way)-home")
            screen = .play(.time)
            await snap("play-\(way)-time")
            scroll(0.55)
            await snap("play-\(way)-time-lower")
            screen = .play(.game(ids[0]))
            await snap("play-\(way)-game")
            screen = .play(.achievements)
            await snap("play-\(way)-achievements")
            scroll(0.35)
            await snap("play-\(way)-achievements-lower")
            screen = .achievement(Achievement(id: "new-hours", title: "Kart Legend", icon: "flag.checkered", tier: .gold, game: ids[0], rule: AchievementRule(kind: .hours, amount: 20), custom: true))
            await snap("play-\(way)-new-achievement")
            screen = .achievement(Achievement(id: "new-save", title: "Millionaire", icon: "dollarsign.circle.fill", tier: .gold, game: shop.id,
                                              rule: AchievementRule(kind: .save, save: SaveTarget(file: "Saves/SaveGame_1/Money.json", key: "OnlineBalance", number: 1_000_000)), custom: true))
            await wait(0.4)
            scroll(1)
            await snap("play-\(way)-new-achievement-save")
            screen = .browser(store.games.first { $0.id == shop.id } ?? shop)
            await wait(0.8)
            await snap("play-\(way)-pick-a-value")
            screen = .guide
            await snap("play-\(way)-focus-guide")
            screen = .editor(store.games.first { $0.id == shop.id } ?? shop)
            await wait(0.6)
            scroll(0.42)
            await snap("play-\(way)-game-options")
            // The main screen still fits with the time under the title and the extra button
            screen = .home
            await wait(0.6)
            store.play.earlier[long.id] = 1234.0 * 3600 + 2400   // the longest line it could need
            store.selection = long.id
            await wait(1.6)   // let the carousel finish gliding to it
            for style in Self.cardRows {
                pick(store, carousel: style)
                for shape in CardShape.allCases {
                    store.settings.shape = shape
                    store.selection = long.id
                    await wait(0.4)
                    await checkAndShow("\(device) \(way) \(style.rawValue) \(shape.rawValue) with playtime")
                }
            }
            store.play.earlier[long.id] = nil
            pick(store, carousel: .fan)
            store.settings.shape = .box
        }
        await rotate(false)
        store.play = PlayLog()
        store.saveChecks = [:]
        store.unlinkFolder(shop.id)
        expect(GameFolder.changes(shop.id).isEmpty, "notes about a forgotten folder were kept")
        store.settings.shape = .wide
        pick(store, carousel: .flat)
        store.savePlayNow()
        log("playtime and achievements done")
    }

    /// Scrolls the list on screen part of the way down.
    private func scroll(_ part: CGFloat) {
        guard let window else { return }
        let scrolls = views(UIScrollView.self, in: window).filter { $0.contentSize.height > $0.bounds.height + 20 }
        guard let list = scrolls.max(by: { $0.contentSize.height < $1.contentSize.height }) else { return }
        let top = -list.adjustedContentInset.top
        let bottom = list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom
        list.setContentOffset(CGPoint(x: 0, y: top + (bottom - top) * part), animated: false)
    }

    // MARK: Run

    /// Checks the layout, then takes a screenshot if that check found the first few problems.
    private func checkAndShow(_ label: String, expected: HomeLayout? = nil) async {
        check(label, expected: expected)
        if let name = wantShot {
            wantShot = nil
            await snap(name)
        }
    }

    func run(_ store: AppStore) async {
        self.store = store
        await wait(2.5)
        device = UIDevice.current.name.replacingOccurrences(of: "Tests ", with: "").replacingOccurrences(of: " ", with: "-")
        log("device \(device), iOS \(UIDevice.current.systemVersion)")
        let firstHome = store.settings.carousel
        setUp(store)
        await wait(1)
        await snap("00-start")
        guard let long = store.game(named: "The Legend of Zelda: Ocarina of Time") else {
            log("the test library is missing")
            finish()
            return
        }
        if ProcessInfo.processInfo.environment["ONLY"] == "inside" {
            for sideways in [false, true] {
                pick(store, carousel: .flat)
                await rotate(sideways)
                await wait(1)
                await insideTests(store, long: long, way: sideways ? "sideways" : "upright")
            }
            finish()
            return
        }
        if ProcessInfo.processInfo.environment["ONLY"] == "opening" {   // pressing Play with the game's art behind everything
            for sideways in [false, true] {
                await rotate(sideways)
                store.apply(Look.named("ps5"))
                pick(store, carousel: .flat)
                store.settings.shape = .wide
                store.selection = store.games[2].id
                await wait(2)
                await openingStrip(store, store.games[2], way: sideways ? "sideways" : "upright", name: "ps5")
            }
            finish()
            return
        }
        if ProcessInfo.processInfo.environment["ONLY"] == "look" {
            expect(store.settings.look == "ps5" && firstHome == "tiles", "the PS5 style didn't go on by itself the first time (\(store.settings.look), \(firstHome ?? "none"))")
            store.apply(Look.named("oled"))
            store.saveNow()
            expect(AppStore().settings.look == "oled", "the PS5 style look came back after another one was picked")
            await sceneCutTests(store)
            lookTests(store)
            for sideways in [false, true] {
                pick(store, carousel: .flat)
                await rotate(sideways)
                await wait(1)
                await sceneTests(store, way: sideways ? "sideways" : "upright", sideways: sideways, long: long)
                await sceneOnlineTests(store, way: sideways ? "sideways" : "upright")
            }
            await rotate(false)
            store.apply(Look.named("ps5"))
            screen = .settings
            await snap("ps5-settings")
            screen = .credits
            await snap("ps5-credits")
            finish()
            return
        }
        if ProcessInfo.processInfo.environment["ONLY"] == "pages" {   // the PS5 style home screen and every page
            expect(store.settings.look == "ps5" && firstHome == "tiles", "the PS5 style didn't go on by itself the first time (\(store.settings.look), \(firstHome ?? "none"))")
            tileMathsTests()
            await playedForAWhile(store, long: long)
            await pressTests(store, long: long)
            for sideways in [false, true] {
                screen = .home
                pick(store, carousel: .tiles)
                await rotate(sideways)
                await wait(0.6)
                await tileHomeTests(store, way: sideways ? "sideways" : "upright", long: long)
                await pagePictures(store, way: sideways ? "sideways" : "upright", long: long)
            }
            finish()
            return
        }
        if ProcessInfo.processInfo.environment["ONLY"] == "play" {
            await playtimeTests(store, long: long)
            finish()
            return
        }
        log("1. logic")
        logicTests(store)
        await playtimeTests(store, long: long)
        for sideways in [false, true] {
            // Turn the phone with the flat row showing, which has to re-centre the picked game itself
            pick(store, carousel: .flat)
            store.settings.shape = .wide
            store.settings.cardSize = "standard"
            store.settings.spread = nil
            store.selection = long.id
            await wait(0.8)
            await rotate(sideways)
            let way = sideways ? "sideways" : "upright"
            await wait(0.6)
            await checkAndShow("\(device) \(way) flat after turning the phone")
            log("2. layout, \(way)")
            await layoutChecks(store, way: way, long: long, sideways: sideways)
            log("3. pictures, \(way)")
            await pictureTests(store, way: way, sideways: sideways)
            log("4. screenshots, \(way)")
            await screenshots(store, way: way, long: long)
            await sceneTests(store, way: way, sideways: sideways, long: long)
            log("5. settings, \(way)")
            await settingsTests(store, way: way)
        }
        await rotate(false)
        finish()
    }

    private func finish() {
        let report: [String: Any] = ["device": device, "passed": passed, "failed": failures.count, "failures": failures,
                                     "layoutChecked": layoutChecked, "layoutProblems": layoutProblems, "measures": measures]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted]) {
            try? data.write(to: docs.appendingPathComponent("report.json"))
        }
        log("done: \(passed) checks passed, \(failures.count) failed; \(layoutChecked) layouts checked, \(layoutProblems.count) with problems")
        try? "done".write(to: docs.appendingPathComponent("done"), atomically: true, encoding: .utf8)
    }
}

// MARK: - A stand-in for the engine

/// One game, stored inside, that can be open or not, and a folder of short films.
@MainActor
final class TestHost: GameHost {
    var isOpen = false
    var isShowing = false
    var title = "Test"
    let data = FileManager.default.temporaryDirectory.appendingPathComponent("data-" + UUID().uuidString)
    let folder: URL = {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("recordings-" + UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    var stored: [HostedGame] { [HostedGame(key: "test.app", bundle: "test.game", title: title, version: "1.0", running: isOpen)] }
    func needs() -> [HostNeed] { [] }
    func load() async {}
    func add(_ ipa: URL, over key: String?, same: @escaping @MainActor (HostedGame) async -> Bool,
             before: @escaping @MainActor (HostedGame, String) async throws -> Void,
             progress: @escaping @MainActor (Double) -> Void) async throws -> HostedGame { throw SaveTrouble("Not in the tests.") }
    func open(_ key: String, progress: @escaping @MainActor (String) -> Void) async throws { isOpen = true }
    func close(_ key: String) async throws { isOpen = false }
    var recordings: URL? { folder }
    var showing: Bool { isShowing }
    func saves(for key: String) throws -> URL {
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        return data
    }
    func remove(_ key: String, saves: Bool) throws {}
    var wholes = WholeApps()
    func wholeApp(_ key: String) -> WholeApps.Why? { wholes.why(key, title, more: true) }
    func setWholeApp(_ key: String, _ on: Bool) { wholes.picked[key] = on }
    func setupPages(_ part: HostPart) -> AnyView {
        switch part {
        case .running: return AnyView(Group { NavigationLink("Certificate") { Text("Certificate") }; NavigationLink("Memory and Permissions") { Text("Memory") } })
        case .menu: return AnyView(Section { Toggle("Menu Button in Games", isOn: .constant(true)) } footer: { Text("The small house in a game opens a menu.") })
        }
    }

    /// Two seconds of one colour, with its note beside it, like the engine leaves them.
    func film(game: String, title: String, began: Date, hue: CGFloat, up: String? = nil) async {
        let url = folder.appendingPathComponent(UUID().uuidString + ".mp4")
        guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { return }
        let size = CGSize(width: 640, height: 296)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: size.width, AVVideoHeightKey: size.height])
        let frames = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        writer.startWriting()
        writer.startSession(atSourceTime: .zero)
        for n in 0..<3 {
            var buffer: CVPixelBuffer?
            CVPixelBufferCreate(nil, Int(size.width), Int(size.height), kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
            guard let buffer else { continue }
            CVPixelBufferLockBaseAddress(buffer, [])
            let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                    bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            context?.setFillColor(UIColor(hue: hue, saturation: 0.7, brightness: 0.5 + 0.2 * CGFloat(n), alpha: 1).cgColor)
            context?.fill(CGRect(origin: .zero, size: size))
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try? await Task.sleep(nanoseconds: 10_000_000) }
            frames.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(n), timescale: 1))
        }
        input.markAsFinished()
        await writer.finishWriting()
        var about: [String: Any] = ["game": game, "title": title, "began": began.timeIntervalSince1970]
        about["up"] = up
        try? JSONSerialization.data(withJSONObject: about).write(to: GameRecording.note(for: url))
    }
}
