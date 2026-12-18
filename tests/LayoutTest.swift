// Layout checks for Launcher 2. Built with the app's own sources (all but App.swift) and run in the
// iPhone simulator: it tries every card shape, size, look and outline, upright and sideways, checks that
// nothing runs off the screen or overlaps, and asks the Mac to take screenshots along the way.

import SwiftUI
import UIKit

@main
struct LayoutTestApp: App {
    @StateObject private var store = AppStore()
    @StateObject private var runner = LayoutRunner()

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
    @ObservedObject var runner: LayoutRunner

    var body: some View {
        switch runner.screen {
        case .home: HomeView()
        case .editor(let game): GameEditor(game: game, isNew: false)
        case .settings: SettingsView()
        }
    }
}

@MainActor
final class LayoutRunner: ObservableObject {
    enum Screen: Equatable { case home, editor(Game), settings }

    @Published var screen: Screen = .home
    var probes: [String: CGRect] = [:]
    private var results: [[String: Any]] = []
    private var problems: [String] = []
    private var checked = 0
    private let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    private let started = Date()

    private var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }.first { $0.isKeyWindow }
    }

    private func log(_ message: String) {
        let text = String(format: "%6.1fs ", Date().timeIntervalSince(started)) + message
        print("[layout] " + text)
        let url = docs.appendingPathComponent("progress.log")
        let line = (text + "\n").data(using: .utf8) ?? Data()
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile(); handle.write(line); try? handle.close()
        } else {
            try? line.write(to: url)
        }
    }

    private func wait(_ seconds: Double) async {
        try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    }

    /// Asks the Mac to take a screenshot, and waits until it has.
    private func snap(_ name: String) async {
        await wait(0.9)
        let request = docs.appendingPathComponent("snap-request")
        try? name.write(to: request, atomically: true, encoding: .utf8)
        for _ in 0..<150 {
            await wait(0.1)
            if !FileManager.default.fileExists(atPath: request.path) { return }
        }
        log("screenshot \(name) was not taken")
    }

    private func rotate(_ sideways: Bool) async {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        window?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: sideways ? .landscapeRight : .portrait)) { error in
            print("[layout] rotate failed: \(error.localizedDescription)")
        }
        await wait(1.8)
        let bounds = window?.bounds ?? .zero
        log("rotated \(sideways ? "sideways" : "upright"): \(Int(bounds.width))x\(Int(bounds.height))")
    }

    // MARK: Test library

    private func photo(_ title: String, hue: CGFloat) -> Data? {
        let size = CGSize(width: 1500, height: 1000)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let colours = [UIColor(hue: hue, saturation: 0.6, brightness: 0.85, alpha: 1).cgColor,
                           UIColor(hue: hue + 0.08, saturation: 0.7, brightness: 0.35, alpha: 1).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours as CFArray, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            UIColor(white: 1, alpha: 0.85).setFill()
            context.cgContext.fillEllipse(in: CGRect(x: 980, y: 380, width: 360, height: 360))
            let text = NSAttributedString(string: title.uppercased(), attributes: [
                .font: UIFont.systemFont(ofSize: 92, weight: .black),
                .foregroundColor: UIColor.white
            ])
            text.draw(in: CGRect(x: 80, y: 90, width: 900, height: 600))
        }
        return image.jpegData(compressionQuality: 0.9)
    }

    private func setUp(_ store: AppStore) async {
        let titles = ["Hades II", "Schedule I", "The Legend of Zelda: Ocarina of Time",
                      "Mario Kart World", "Pokemon Pokopia", "Donkey Kong Bananza"]
        log("adding the test games")
        for (i, title) in titles.enumerated() {
            var game = Game()
            game.title = title
            game.link = i == 4 ? "" : "game\(i)://"
            game.played = i == 0 ? Date().timeIntervalSince1970 * 1000 - 3_600_000 : 0
            store.commit(game, coverData: photo(title, hue: CGFloat(i) / CGFloat(titles.count)), removeCover: false)
        }
        for _ in 0..<60 where !store.games.allSatisfy({ $0.cover != nil }) { await wait(0.5) }
        log("library ready: \(store.games.count) games, \(store.games.filter { $0.cover != nil }.count) with photos")
        for title in ["Hades II", "Schedule I"] {
            if let game = store.game(named: title) {
                log("finding art for \(title)")
                let note = await store.findArt(for: game.id)
                log(note)
            }
        }
        store.toast = nil
    }

    // MARK: Checks

    private func check(_ label: String) {
        checked += 1
        guard let window else { return }
        let safe = window.bounds.inset(by: window.safeAreaInsets)
        var issues: [String] = []
        func find(_ name: String) -> CGRect? {
            guard let r = probes[name], !r.isNull, r.width > 0, r.height > 0 else {
                issues.append("\(name) missing")
                return nil
            }
            return r
        }
        let top = find("topbar"), card = find("card"), title = find("title"), play = find("play"), options = find("options")
        let slack: CGFloat = 1.5
        for (name, rect) in [("top bar", top), ("card", card), ("title", title), ("play button", play), ("options button", options)] {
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
        if let card, card.height < 70 || card.width < 40 { issues.append("card is tiny (\(Int(card.width))x\(Int(card.height)))") }
        results.append(["combo": label, "ok": issues.isEmpty, "issues": issues,
                        "card": [Int(card?.width ?? 0), Int(card?.height ?? 0)],
                        "play": [Int(play?.minY ?? 0), Int(play?.maxY ?? 0)],
                        "screen": [Int(safe.width), Int(safe.height)]])
        if !issues.isEmpty { problems.append(label + ": " + issues.joined(separator: "; ")) }
    }

    // MARK: Run

    func run(_ store: AppStore) async {
        await wait(2.5)
        let device = UIDevice.current.name.replacingOccurrences(of: " ", with: "-")
        log("device \(device)")
        await snap("\(device)-00-empty")
        await setUp(store)
        guard let long = store.game(named: "The Legend of Zelda: Ocarina of Time"),
              let hades = store.game(named: "Hades II") else { log("test library missing"); return }

        let sizes = ["compact", "standard", "large"]
        for sideways in [false, true] {
            await rotate(sideways)
            let way = sideways ? "landscape" : "portrait"
            // Every look × shape × size, with the longest title showing
            for look in Look.all {
                store.apply(look)
                log("\(way): checking the \(look.id) look")
                for shape in CardShape.allCases {
                    for size in sizes {
                        store.settings.shape = shape
                        store.settings.cardSize = size
                        store.selection = long.id
                        await wait(0.55)
                        check("\(device) \(way) \(look.id) \(shape.rawValue) \(size)")
                    }
                }
            }
            // Screenshots: every shape, the console look, a game with real art
            store.apply(Look.named("console"))
            store.settings.cardSize = "standard"
            for shape in CardShape.allCases {
                store.settings.shape = shape
                store.selection = hades.id
                await snap("\(device)-\(way)-shape-\(shape.rawValue)")
            }
            // Every outline
            store.settings.shape = sideways ? .wide : .box
            for outline in CardOutline.allCases {
                store.settings.outline = outline == .rounded ? nil : outline.rawValue
                store.selection = hades.id
                await snap("\(device)-\(way)-outline-\(outline.rawValue)")
            }
            store.settings.outline = nil
            // The biggest cards with the longest title
            for shape in [CardShape.cinema, .bubble, .slim] {
                store.settings.shape = shape
                store.settings.cardSize = "large"
                store.selection = long.id
                await snap("\(device)-\(way)-large-\(shape.rawValue)")
            }
            store.settings.cardSize = "standard"
            // Every look
            for look in Look.all {
                store.apply(look)
                store.selection = long.id
                await snap("\(device)-\(way)-look-\(look.id)")
            }
            store.apply(Look.named("console"))
            // Opening a game, then the game's options and Settings
            for shape in [CardShape.cinema, .tall] {
                store.settings.shape = shape
                store.selection = hades.id
                await wait(0.4)
                store.launching = hades
                await snap("\(device)-\(way)-opening-\(shape.rawValue)")
                store.launching = nil
            }
            store.settings.shape = .wide
            if let game = store.game(named: "Schedule I") {
                screen = .editor(game)
                await snap("\(device)-\(way)-screen-game-options")
            }
            screen = .settings
            await snap("\(device)-\(way)-screen-settings")
            screen = .home
            await wait(0.5)
        }
        await rotate(false)

        let report: [String: Any] = ["device": device, "checked": checked, "problems": problems, "results": results]
        if let data = try? JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted]) {
            try? data.write(to: docs.appendingPathComponent("report.json"))
        }
        log("done: \(checked) layouts checked, \(problems.count) with problems")
        try? "done".write(to: docs.appendingPathComponent("done"), atomically: true, encoding: .utf8)
    }
}
