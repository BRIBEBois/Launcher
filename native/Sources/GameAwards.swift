import SwiftUI
import UIKit

// MARK: - Finding a game's achievements
// Steam lists every game's achievements for free, without an account. Telling that one was reached is in Awards.

enum AwardFinder {
    enum Found {
        case list(AwardSet)
        case nothing    // no game with exactly this name, or one without achievements
        case offline    // couldn't ask, so it's worth trying again
    }

    static func find(_ titles: [String], app: Int? = nil) async -> Found {
        if let app { return await list(app, titles.first ?? "") }
        for title in titles {
            guard var search = URLComponents(string: "https://store.steampowered.com/api/storesearch/") else { return .nothing }
            search.queryItems = [URLQueryItem(name: "term", value: title), URLQueryItem(name: "l", value: "english"), URLQueryItem(name: "cc", value: "US")]
            guard let url = search.url, let data = await get(url), let found = try? JSONDecoder().decode(ArtFinder.SteamSearch.self, from: data) else { return .offline }
            // Only the same name. Another game's achievements would be worse than none.
            let want = ArtFinder.simplify(title)
            if !want.isEmpty, let game = found.items?.first(where: { ArtFinder.simplify($0.name) == want }) { return await list(game.id, game.name) }
        }
        return .nothing
    }

    private static func list(_ app: Int, _ name: String) async -> Found {
        guard let url = Awards.steamList(app), let data = await get(url), let set = Awards.read(data, app: app, name: name) else { return .offline }
        return set.awards.isEmpty ? .nothing : .list(set)
    }

    private static func get(_ url: URL) async -> Data? {
        guard let answer = try? await URLSession.shared.data(for: URLRequest(url: url, timeoutInterval: 20)),
              (answer.1 as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return answer.0
    }
}

/// The games' own pictures for their achievements, kept on the phone once they've been seen.
enum AwardPictures {
    private static let kept = NSCache<NSString, UIImage>()
    private static let folder: URL = {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("achievements", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    static func get(_ address: String?) async -> UIImage? {
        guard let address, let url = URL(string: address), url.scheme == "https" else { return nil }
        if let image = kept.object(forKey: address as NSString) { return image }
        let file = folder.appendingPathComponent(url.pathComponents.suffix(2).joined(separator: "-"))
        var data = try? Data(contentsOf: file)
        if data == nil, let answer = try? await URLSession.shared.data(from: url), (answer.1 as? HTTPURLResponse)?.statusCode == 200, answer.0.count < 2_000_000 {
            data = answer.0
            try? answer.0.write(to: file, options: .atomic)
        }
        guard let data, let image = UIImage(data: data) else { return nil }
        kept.setObject(image, forKey: address as NSString)
        return image
    }
}

// MARK: - Setting them up and watching for them

extension AppStore {
    /// Finds the achievements of games that don't have theirs yet. What's found is looked up again after a month, in case
    /// the game got more.
    func setUpAwards(_ ids: Set<String>? = nil) async {
        for game in games where ids?.contains(game.id) ?? true {
            guard game.hosted != nil && host != nil || game.folder != nil, !awardsBusy.contains(game.id) else { continue }
            let old = awards[game.id], now = Date().timeIntervalSince1970
            if let old, now - old.looked < 30 * 86_400 { continue }
            let id = game.id
            awardsBusy.insert(id)
            defer { awardsBusy.remove(id) }
            let card = game.title.replacingOccurrences(of: " (inside)", with: "")
            let title = host?.stored.first { $0.key == game.hosted }?.title ?? card
            let start = old ?? Awards.known(title) ?? Awards.known(card) ?? AwardSet(source: .none, name: title)
            var set = start
            switch await AwardFinder.find(title == card ? [title] : [title, card], app: start.app) {
            case .list(let found): set = Awards.merge(start, found)
            case .nothing: set.looked = now
            case .offline: break   // next time
            }
            guard games.contains(where: { $0.id == id }) else { continue }
            awards[id] = set
            await checkAwards([id], learn: true)
            let told = awards[id]?.listed.filter { $0.made != true }.count ?? 0
            if (old?.listed.isEmpty ?? true), told > 0, host?.showing != true {
                show("\(title)'s own achievements are in the launcher now. \(told) of them unlock by themselves as you play.", seconds: 8)
            }
            await celebrate()
        }
    }

    /// Goes through games' saves and logs for achievements that were reached.
    func checkAwards(_ ids: Set<String>? = nil, learn: Bool, since: Double = 0) async {
        for game in games where ids?.contains(game.id) ?? true {
            guard let set = awards[game.id], !set.awards.isEmpty || learn else { continue }
            let id = game.id, began = Date().timeIntervalSince1970
            let inside = game.hosted.flatMap { try? host?.saves(for: $0) }, folder = game.folder
            let look = await Task.detached(priority: .utility) { () -> Awards.Look? in
                if let inside { return Awards.look(set, game: id, in: inside, learn: learn, since: since) }
                return folder.flatMap { GameFolder.open($0) { Awards.look(set, game: id, in: $0, learn: learn, since: since) } }
            }.value
            guard let look, awards[id] == set else { continue }   // something newer came in between
            awards[id] = look.set
            awardsRead[id] = began
            for (key, check) in look.checks where saveChecks[key] != check { saveChecks[key] = check }
        }
    }

    /// While a game is in front, looks every few seconds whether its save or its log says something new, so an achievement
    /// shows when it's reached and not only once you're back.
    func watchAwards(_ id: String) {
        awardWatch?.cancel()
        guard let key = games.first(where: { $0.id == id })?.hosted, let root = try? host?.saves(for: key) else { return }
        awardWatch = Task { [weak self] in
            var seen = Date().timeIntervalSince1970
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                guard !Task.isCancelled, let self, self.host?.showing == true else { continue }
                guard self.awards[id]?.awards.isEmpty == false else { continue }
                let last = seen
                let newest = await Task.detached(priority: .utility) { SaveReader.newest(in: root) }.value
                guard let newest, newest > last, !Task.isCancelled else { continue }
                await self.checkAwards([id], learn: false, since: last - 10)
                seen = newest
                if !Task.isCancelled { await self.celebrate() }
            }
        }
    }

    /// What the list leaves out, in a sentence.
    func awardNote(_ game: Game) -> String? {
        guard game.hosted != nil || game.folder != nil else { return nil }
        guard let set = awards[game.id] else { return awardsBusy.contains(game.id) ? "Looking for its achievements…" : nil }
        let own = set.awards.filter { $0.made != true }.count, told = set.listed.filter { $0.made != true }.count
        if own > 0 {
            if told == own { return nil }
            return told == 0 ? "\(set.name) has \(own) achievements of its own, but nothing it saves shows when you reach one, so they aren't listed."
                             : "\(set.name) has \(own) achievements of its own. The other \(own - told) aren't listed, because nothing it saves shows when you reach them."
        }
        if !set.listed.isEmpty { return "No list of achievements exists for \(set.name), so these goals come from its save." }
        return set.looked == 0 ? "Its achievements can be found once there's internet." : "No list of achievements exists for \(set.name). Goals from its save can show up here once you've played."
    }
}

struct AwardNote: View {
    @EnvironmentObject var store: AppStore
    let game: Game

    var body: some View {
        if let text = store.awardNote(game) {
            Text(text).font(.footnote).foregroundStyle(Color.secondary)
        }
    }
}

// MARK: - Over a game

/// An unlocked achievement over the game that's in front. It takes no touches, so it never gets in the way.
@MainActor
enum OverGame {
    private static var showing: UIViewController?

    static func show(_ items: [Achievement], _ store: AppStore) {
        guard let window = FilePicker.topController()?.view.window else { return }
        showing?.view.removeFromSuperview()
        let host = UIHostingController(rootView: UnlockBanner(items: items).environmentObject(store))
        guard let banner = host.view else { return }
        showing = host
        banner.backgroundColor = .clear
        banner.isUserInteractionEnabled = false
        banner.accessibilityViewIsModal = false
        banner.frame = window.bounds
        banner.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        banner.layer.zPosition = 900   // over the game, under the fade that opens one
        banner.transform = CGAffineTransform(translationX: 0, y: -110)
        banner.alpha = 0
        window.addSubview(banner)
        UIView.animate(withDuration: 0.5, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0) {
            banner.transform = .identity
            banner.alpha = 1
        }
        UIView.animate(withDuration: 0.3, delay: 4.5, options: .curveEaseIn) {
            banner.transform = CGAffineTransform(translationX: 0, y: -110)
        } completion: { _ in
            banner.removeFromSuperview()
            if showing === host { showing = nil }
        }
    }
}
