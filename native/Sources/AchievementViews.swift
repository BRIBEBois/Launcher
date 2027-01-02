import SwiftUI

// MARK: - Cups

extension Tier {
    var color: Color { metal[0] }

    /// A light and a dark shade, so a cup looks like metal.
    var metal: [Color] {
        switch self {
        case .bronze: return [Color(hex: "#dd9d70"), Color(hex: "#8a5030")]
        case .silver: return [Color(hex: "#dfe4eb"), Color(hex: "#8b95a4")]
        case .gold: return [Color(hex: "#f5d47c"), Color(hex: "#b6832a")]
        }
    }

    static let platinum = [Color(hex: "#d8ecfb"), Color(hex: "#7ba6cd")]
}

/// A cup in one of the metals.
struct TrophyCup: View {
    let metal: [Color]
    var size: CGFloat = 18

    var body: some View {
        Image(systemName: "trophy.fill")
            .font(.system(size: size))
            .foregroundStyle(LinearGradient(colors: metal, startPoint: .top, endPoint: .bottom))
            .accessibilityHidden(true)
    }
}

/// How many of each metal are earned.
struct TrophyCounts: View {
    @EnvironmentObject var store: AppStore
    let tally: TrophyTally
    var size: CGFloat = 15
    var spread = false      // evenly across the page

    var body: some View {
        HStack(spacing: size * 1.1) {
            one(Tier.platinum, tally.platinum, "platinum")
            one(Tier.gold.metal, tally.gold, "gold")
            one(Tier.silver.metal, tally.silver, "silver")
            one(Tier.bronze.metal, tally.bronze, "bronze")
        }
    }

    private func one(_ metal: [Color], _ count: Int, _ name: String) -> some View {
        HStack(spacing: size * 0.4) {
            TrophyCup(metal: metal, size: size)
            Text("\(count)")
                .font(.system(size: size, design: store.look.design))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()
        }
        .frame(maxWidth: spread ? .infinity : nil, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(count) \(name)")
    }
}

/// A trophy's picture: the game's own when it has one, grey until it's earned.
struct AchievementIcon: View {
    @EnvironmentObject var store: AppStore
    let icon: String
    let tier: Tier
    let on: Bool
    var size: CGFloat = 56
    var picture: String? = nil
    @State private var loaded: UIImage? = nil

    var body: some View {
        let look = store.look
        let shape = RoundedRectangle(cornerRadius: size * 0.16, style: .continuous)
        ZStack {
            shape.fill(look.ink.opacity(0.08))
            if let loaded {
                Image(uiImage: loaded)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .saturation(on ? 1 : 0)
                    .opacity(on ? 1 : 0.4)
                    .clipShape(shape)
            } else {
                Image(systemName: icon)
                    .font(.system(size: size * 0.4))
                    .foregroundStyle(LinearGradient(colors: on ? tier.metal : [look.ink.opacity(0.32), look.ink.opacity(0.32)],
                                                    startPoint: .top, endPoint: .bottom))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: picture) { loaded = await AwardPictures.get(picture) }
    }
}

// MARK: - Rows

/// One trophy in a list: its picture, its metal, its name and how to get it, and when it was earned or how far along it is.
struct AchievementRow: View {
    @EnvironmentObject var store: AppStore
    let item: Achievement
    var showGame = false

    var body: some View {
        let look = store.look
        let unlock = store.play.unlocked[item.id]
        HStack(alignment: .center, spacing: 16) {
            AchievementIcon(icon: item.icon, tier: item.tier, on: unlock != nil, picture: item.picture)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    TrophyCup(metal: item.tier.metal, size: 12)
                    Text(item.tier.label)
                    if showGame, let game = store.title(of: item.game) { Text("· " + game).lineLimit(1) }
                }
                .font(.system(size: 13, design: look.design))
                .foregroundStyle(look.dim)
                Text(item.title)
                    .font(.system(size: 17, weight: .medium, design: look.design))
                    .foregroundStyle(look.ink.opacity(unlock == nil ? 0.75 : 1))
                Text(item.detail(store.title(of: item.game)))
                    .font(.system(size: 14, design: look.design))
                    .foregroundStyle(look.dim)
                    .lineLimit(3)
                if let unlock {
                    Text("Earned " + PlayText.when(unlock.at).lowercasedFirst)
                        .font(.system(size: 13, design: look.design))
                        .foregroundStyle(look.dim)
                } else if item.rule.kind != .manual {
                    bar
                }
            }
            .multilineTextAlignment(.leading)
            if item.rule.kind == .manual {
                Spacer(minLength: 0)
                Button {
                    store.tick(item, unlock == nil)
                } label: {
                    Image(systemName: unlock == nil ? "circle" : "checkmark.circle.fill")
                        .font(.system(size: 26, weight: .light))
                        .foregroundStyle(unlock == nil ? look.dim : look.ink)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(unlock == nil ? "Mark as done" : "Mark as not done")
            }
        }
    }

    @ViewBuilder private var bar: some View {
        let progress = store.progress(item)
        if progress.goal > 1 || progress.value > 0 {
            HStack(spacing: 10) {
                ConsoleBar(part: progress.fraction).frame(maxWidth: 180)
                Text(item.progressText(progress))
                    .font(.system(size: 13, design: store.look.design))
                    .foregroundStyle(store.look.dim)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
            .padding(.top, 4)
        }
    }
}

extension Achievement {
    /// "6.5 of 10 hours"
    func progressText(_ p: AchievementProgress) -> String {
        let value = min(p.value, p.goal)
        switch rule.kind {
        case .hours, .session:
            let sofar = value < 1 ? "\(Int(value * 60)) min" : PlayText.number((value * 10).rounded(.down) / 10) + " h"
            return "\(sofar) of \(PlayText.number(p.goal)) h"
        case .night, .early:
            return "\(Int(value * 10)) of 10 min"
        default:
            return "\(PlayText.number(value.rounded(.down))) of \(PlayText.number(p.goal))"
        }
    }
}

// MARK: - Every game's trophies

extension AppStore {
    /// A list for each game, and one for playing in general. Ones made by hand are in the list of their game.
    var trophySets: [TrophySet] {
        let all = achievements
        return (games.map(\.id) + [Trophies.launcher]).compactMap { trophySet($0, from: all) }
    }

    func trophySet(_ id: String, from all: [Achievement]? = nil) -> TrophySet? {
        let list = all ?? achievements
        if let game = games.first(where: { $0.id == id }) {
            return TrophySet(id: id, title: game.title, items: list.filter { $0.game == id }, unlocked: play.unlocked)
        }
        guard id == Trophies.launcher else { return nil }
        let known = Set(games.map(\.id))   // one made for a game that's gone since still has to be somewhere
        return TrophySet(id: id, title: "All Games Together", items: list.filter { $0.game.map { !known.contains($0) } ?? true }, unlocked: play.unlocked)
    }

    func trophies(of game: String) -> TrophyTally { trophySet(game)?.tally ?? TrophyTally() }
}

/// The level, what's earned in all, the latest ones, and each game with how far along it is.
struct AchievementsPage: View {
    @EnvironmentObject var store: AppStore
    @Binding var editing: Achievement?

    var body: some View {
        let sets = store.trophySets
        let total = sets.reduce(TrophyTally()) { $0 + $1.tally }
        let done = sets.flatMap(\.items).filter { store.play.unlocked[$0.id] != nil }
        let latest = done.sorted { (store.play.unlocked[$0.id]?.at ?? 0) > (store.play.unlocked[$1.id]?.at ?? 0) }.prefix(8)
        ConsoleScroll {
            VStack(alignment: .leading, spacing: 26) {
                TrophySummary(tally: total)
                if !latest.isEmpty { LatestTrophies(items: Array(latest)) }
                ConsoleRows {
                    Section("Games") {
                        ForEach(sets) { set in
                            NavigationLink(value: PlayRoute.trophies(set.id)) { TrophySetRow(set: set) }
                        }
                    }
                    Section {
                        Button("New Trophy") {
                            editing = Achievement(game: store.selectedGame?.id, rule: AchievementRule(kind: .hours, amount: 10), custom: true)
                        }
                        Toggle("Show Trophies as They're Earned", isOn: store.popsOn)
                    } footer: {
                        Text(store.popNote)
                    }
                }
            }
        }
        .task {
            await store.checkSaves(played: false)
            await store.celebrate()
        }
    }
}

extension AppStore {
    var popsOn: Binding<Bool> {
        Binding(get: { self.settings.pops == true }, set: { on in Task { await self.setPops(on) } })
    }

    var popNote: String {
        if settings.pops != true { return "You'll always see them when you come back to the launcher." }
        return play.canCancelPops
            ? "Hour milestones show while you play. The rest show just after you leave a game."
            : "They show after you leave a game. Hour milestones also show while you play once exact timing is on."
    }
}

/// The trophy level and the way to the next one.
struct TrophySummary: View {
    @EnvironmentObject var store: AppStore
    let tally: TrophyTally

    var body: some View {
        let look = store.look
        let level = TrophyLevel.at(tally.worth)
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 36) {
                rank(level, look).frame(minWidth: 300)
                VStack(alignment: .leading, spacing: 10) {
                    Text("Earned").font(.system(size: 14, design: look.design)).foregroundStyle(look.dim)
                    TrophyCounts(tally: tally, size: 18)
                }
                .fixedSize()
            }
            VStack(alignment: .leading, spacing: 22) {
                rank(level, look)
                TrophyCounts(tally: tally, size: 18, spread: true)
            }
        }
        .padding(.top, 4)
    }

    private func rank(_ level: TrophyLevel, _ look: Look) -> some View {
        HStack(alignment: .bottom, spacing: 18) {
            TrophyCup(metal: metal(level.level), size: 52)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .lastTextBaseline) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Trophy Level")
                            .font(.system(size: 14, design: look.design))
                            .foregroundStyle(look.dim)
                        Text("\(level.level)")
                            .font(.system(size: 36, weight: .light, design: look.design))
                            .monospacedDigit()
                    }
                    Spacer(minLength: 12)
                    Text("\(Int(level.part * 100))%")
                        .font(.system(size: 15, design: look.design))
                        .foregroundStyle(look.dim)
                        .monospacedDigit()
                }
                ConsoleBar(part: level.part)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Trophy level \(level.level), \(Int(level.part * 100)) percent of the way to the next")
    }

    /// The level's cup goes from bronze to platinum.
    private func metal(_ level: Int) -> [Color] {
        switch level {
        case ..<300: return Tier.bronze.metal
        case ..<600: return Tier.silver.metal
        case ..<Trophies.highest: return Tier.gold.metal
        default: return Tier.platinum
        }
    }
}

/// The last few that were earned, as cards to swipe through.
private struct LatestTrophies: View {
    @EnvironmentObject var store: AppStore
    let items: [Achievement]

    var body: some View {
        let look = store.look
        VStack(alignment: .leading, spacing: 12) {
            Text("Latest")
                .font(.system(size: 14, weight: .medium, design: look.design))
                .foregroundStyle(look.dim)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(items) { item in
                        NavigationLink(value: PlayRoute.trophy(item.id)) {
                            VStack(alignment: .leading, spacing: 0) {
                                AchievementIcon(icon: item.icon, tier: item.tier, on: true, size: 64, picture: item.picture)
                                    .frame(maxWidth: .infinity)
                                Spacer(minLength: 12)
                                HStack(spacing: 5) {
                                    TrophyCup(metal: item.tier.metal, size: 11)
                                    Text(item.tier.label).font(.system(size: 12, design: look.design)).foregroundStyle(look.dim)
                                }
                                Text(item.title)
                                    .font(.system(size: 15, weight: .medium, design: look.design))
                                    .lineLimit(1)
                                    .padding(.top, 2)
                                Text(store.title(of: item.game) ?? "All games")
                                    .font(.system(size: 13, design: look.design))
                                    .foregroundStyle(look.dim)
                                    .lineLimit(1)
                            }
                            .foregroundStyle(look.ink)
                            .padding(13)
                            .frame(width: 148, height: 164, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(look.panel))
                        }
                        .buttonStyle(ConsoleCardButton(radius: 10))
                    }
                }
                .padding(.horizontal, Console.edge)
            }
            .padding(.horizontal, -Console.edge)
        }
    }
}

private struct TrophySetRow: View {
    @EnvironmentObject var store: AppStore
    let set: TrophySet

    var body: some View {
        let look = store.look
        HStack(spacing: 16) {
            TrophySetPicture(id: set.id, size: 60)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(set.title)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("\(set.tally.percent)%")
                        .monospacedDigit()
                        .foregroundStyle(look.dim)
                }
                ConsoleBar(part: set.tally.part)
                TrophyCounts(tally: set.tally, size: 13)
                    .foregroundStyle(look.dim)
            }
        }
    }
}

/// The game's picture, or a cup for the list that isn't about one game.
struct TrophySetPicture: View {
    @EnvironmentObject var store: AppStore
    let id: String
    let size: CGFloat

    var body: some View {
        if id == Trophies.launcher {
            RoundedRectangle(cornerRadius: size * 0.13, style: .continuous)
                .fill(store.look.panel)
                .overlay { Image(systemName: "square.grid.2x2").font(.system(size: size * 0.38, weight: .light)).foregroundStyle(store.look.ink) }
                .frame(width: size, height: size)
        } else {
            GameThumb(id: id, size: size)
        }
    }
}

// MARK: - One game's trophies

struct GameTrophiesPage: View {
    enum Order: String, CaseIterable {
        case usual = "Default", left = "Not Earned", newest = "Date Earned", metal = "Grade"
    }

    @EnvironmentObject var store: AppStore
    let id: String
    @State private var order = Order.usual
    @State private var editing: Achievement? = nil

    var body: some View {
        let set = store.trophySet(id) ?? TrophySet(id: id, title: store.title(of: id) ?? "Removed game", items: [], unlocked: [:])
        VStack(spacing: 0) {
            ConsoleHeader(title: set.title, game: id == Trophies.launcher ? nil : id) {
                Button("New") {
                    editing = Achievement(game: id == Trophies.launcher ? nil : id, rule: AchievementRule(kind: .hours, amount: 10), custom: true)
                }
                .accessibilityLabel("New trophy")
            }
            ConsoleScroll {
                VStack(alignment: .leading, spacing: 20) {
                    summary(set)
                    ConsoleRows {
                        Section {
                            ConsoleChoice("Sort By", value: $order, options: Order.allCases.map { (value: $0, label: $0.rawValue) })
                        }
                        Section {
                            if set.hasPlatinum { platinum(set) }
                            ForEach(sorted(set.items)) { item in
                                NavigationLink(value: PlayRoute.trophy(item.id)) { AchievementRow(item: item) }
                            }
                        } footer: {
                            if let game = store.games.first(where: { $0.id == id }) { AwardNote(game: game) }
                        }
                    }
                }
            }
        }
        .consoleScreen()
        .consoleCover(item: $editing) { item in
            AchievementEditor(item: item, isNew: true).environmentObject(store)
        }
        .task {
            await store.checkSaves(id == Trophies.launcher ? nil : [id], played: false)
            await store.celebrate()
        }
    }

    private func summary(_ set: TrophySet) -> some View {
        let look = store.look
        let figures = HStack(alignment: .bottom, spacing: 24) {
            TrophyCup(metal: set.platinum == nil ? [look.ink.opacity(0.3), look.ink.opacity(0.16)] : Tier.platinum, size: 46)
            figure("Progress", "\(set.tally.percent)%", look)
            figure("Earned", "\(set.tally.earned)/\(set.tally.all)", look)
        }
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .bottom, spacing: 34) {
                figures
                TrophyCounts(tally: set.tally, size: 18).fixedSize().padding(.bottom, 7)
            }
            VStack(alignment: .leading, spacing: 18) {
                figures
                TrophyCounts(tally: set.tally, size: 17, spread: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func figure(_ name: String, _ value: String, _ look: Look) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name)
                .font(.system(size: 14, design: look.design))
                .foregroundStyle(look.dim)
            Text(value)
                .font(.system(size: 30, weight: .light, design: look.design))
                .monospacedDigit()
        }
        .lineLimit(1)
        .fixedSize()
    }

    private func platinum(_ set: TrophySet) -> some View {
        let look = store.look
        return HStack(spacing: 16) {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(look.ink.opacity(0.08))
                .overlay { TrophyCup(metal: set.platinum == nil ? [look.ink.opacity(0.32), look.ink.opacity(0.32)] : Tier.platinum, size: 26) }
                .frame(width: 56, height: 56)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    TrophyCup(metal: Tier.platinum, size: 12)
                    Text("Platinum")
                }
                .font(.system(size: 13, design: look.design))
                .foregroundStyle(look.dim)
                Text("Everything Earned")
                    .font(.system(size: 17, weight: .medium, design: look.design))
                    .foregroundStyle(look.ink.opacity(set.platinum == nil ? 0.75 : 1))
                Text(set.platinum.map { "Earned " + PlayText.when($0).lowercasedFirst } ?? "Earn every other trophy in \(set.title)")
                    .font(.system(size: 14, design: look.design))
                    .foregroundStyle(look.dim)
            }
            .multilineTextAlignment(.leading)
        }
        .accessibilityElement(children: .combine)
    }

    private func sorted(_ items: [Achievement]) -> [Achievement] {
        func at(_ a: Achievement) -> Double { store.play.unlocked[a.id]?.at ?? 0 }
        func worth(_ a: Achievement) -> Int { Trophies.points(a.tier) }
        switch order {
        case .usual: return items
        case .left: return items.filter { at($0) == 0 } + items.filter { at($0) > 0 }
        case .newest: return items.filter { at($0) > 0 }.sorted { at($0) > at($1) } + items.filter { at($0) == 0 }
        case .metal: return items.enumerated().sorted { (worth($0.element), $1.offset) > (worth($1.element), $0.offset) }.map(\.element)
        }
    }
}

/// One trophy on its own, big, with what can be done to it.
struct TrophyPage: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var editing: Achievement? = nil

    var body: some View {
        let look = store.look
        if let item = store.achievements.first(where: { $0.id == id }) {
            let unlock = store.play.unlocked[id]
            let progress = store.progress(item)
            ConsolePage(store.title(of: item.game) ?? "All Games Together", game: item.game) {
                Section {
                    HStack(alignment: .center, spacing: 22) {
                        AchievementIcon(icon: item.icon, tier: item.tier, on: unlock != nil, size: 112, picture: item.picture)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(spacing: 7) {
                                TrophyCup(metal: item.tier.metal, size: 14)
                                Text(item.tier.label)
                            }
                            .font(.system(size: 15, design: look.design))
                            .foregroundStyle(look.dim)
                            Text(item.title)
                                .font(.system(size: 24, weight: .medium, design: look.design))
                            Text(item.detail(store.title(of: item.game)))
                                .font(.system(size: 16, design: look.design))
                                .foregroundStyle(look.dim)
                        }
                    }
                }
                Section {
                    if let unlock {
                        LabeledContent("Earned", value: PlayText.when(unlock.at))
                    } else if item.rule.kind != .manual {
                        LabeledContent("Progress", value: progress.goal > 1 || progress.value > 0 ? item.progressText(progress) : "Not earned yet")
                    }
                    if item.rule.kind == .manual {
                        Button(unlock == nil ? "Mark as Done" : "Mark as Not Done") { store.tick(item, unlock == nil) }
                    }
                    if item.custom {
                        Button("Edit") { editing = item }
                        Button("Delete", role: .destructive) {
                            dismiss()
                            store.remove(item)
                        }
                    }
                }
            }
            .consoleCover(item: $editing) { item in
                AchievementEditor(item: item, isNew: false).environmentObject(store)
            }
        } else {
            ConsolePage("Trophy") { Section { Text("This trophy isn't in the launcher any more.").foregroundStyle(look.dim) } }
        }
    }
}

// MARK: - Just earned

/// Comes down at the top when something unlocks: in the corner when the phone is sideways, in the middle when it's upright.
struct UnlockBanner: View {
    @EnvironmentObject var store: AppStore
    let items: [Achievement]

    var body: some View {
        GeometryReader { geo in
            VStack {
                if let first = items.first {
                    Button {
                        withAnimation { store.unlockedNow = [] }
                        store.page = .achievements
                    } label: {
                        HStack(spacing: 14) {
                            AchievementIcon(icon: first.icon, tier: first.tier, on: true, size: 46, picture: first.picture)
                                .environment(\.colorScheme, .dark)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    TrophyCup(metal: first.tier.metal, size: 12)
                                    Text(items.count > 1 ? "\(items.count) trophies earned" : "Trophy earned")
                                        .font(.system(size: 13, design: store.look.design))
                                        .foregroundStyle(Color.white.opacity(0.7))
                                }
                                Text(items.count > 1 ? items.prefix(3).map(\.title).joined(separator: ", ") : first.title)
                                    .font(.system(size: 17, weight: .medium, design: store.look.design))
                                    .foregroundStyle(Color.white)
                                    .lineLimit(1)
                            }
                            .padding(.trailing, 8)
                        }
                        .padding(10)
                        .padding(.trailing, 6)
                        .background(ConsoleNotice())
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: 400)
                    .fixedSize(horizontal: geo.size.width > geo.size.height, vertical: false)
                    .frame(maxWidth: .infinity, alignment: geo.size.width > geo.size.height ? .trailing : .center)
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .accessibilityElement(children: .combine)
                }
                Spacer()
            }
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

// MARK: - Making your own

extension AchievementRule.Kind {
    var label: String {
        switch self {
        case .hours: return "Hours played"
        case .session: return "Hours in one go"
        case .opens: return "Times played"
        case .days: return "Different days"
        case .streak: return "Days in a row"
        case .games: return "Different games"
        case .shelf: return "Every game"
        case .night: return "After midnight"
        case .early: return "Early morning"
        case .save: return "Something in its save"
        case .manual: return "I'll tick it off myself"
        case .own: return "The game's own"
        }
    }

    var unit: String {
        switch self {
        case .hours, .session: return "hours"
        case .opens: return "times"
        case .games: return "games"
        default: return "days"
        }
    }

    var counts: Bool { self != .save && self != .manual && self != .own }
}

struct AchievementEditor: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var item: Achievement
    @State private var amount: String
    @State private var target: String
    let isNew: Bool

    static let icons = ["trophy.fill", "star.fill", "crown.fill", "medal.fill", "flag.checkered", "flame.fill", "bolt.fill", "heart.fill",
                        "shield.fill", "dollarsign.circle.fill", "map.fill", "key.fill", "leaf.fill", "sparkles", "target", "car.fill",
                        "wand.and.stars", "hourglass", "moon.stars.fill", "gamecontroller.fill"]

    init(item: Achievement, isNew: Bool) {
        _item = State(initialValue: item)
        _amount = State(initialValue: PlayText.number(item.rule.amount).replacingOccurrences(of: ",", with: ""))
        let save = item.rule.save
        _target = State(initialValue: save.map { $0.text.isEmpty ? PlayText.number($0.number).replacingOccurrences(of: ",", with: "") : $0.text } ?? "")
        self.isNew = isNew
    }

    var body: some View {
        NavigationStack {
            ConsolePage(isNew ? "New Trophy" : "Edit Trophy") {
                Section {
                    AchievementRow(item: preview)
                }
                Section("What It's Called") {
                    LabeledContent("Name") { TextField("Your trophy", text: $item.title).foregroundStyle(store.look.ink) }
                    icons
                    ConsoleChoice("Grade", value: $item.tier, options: Tier.allCases.map { (value: $0, label: $0.label) })
                }
                Section("What Unlocks It") {
                    ConsoleChoice("Game", value: $item.game,
                                  options: [(value: String?.none, label: "Every game")] + store.games.map { (value: String?.some($0.id), label: $0.title) })
                    ConsoleChoice("Goal", value: $item.rule.kind, options: kinds.map { (value: $0, label: $0.label) })
                    if item.rule.kind.counts {
                        LabeledContent("How Many") {
                            HStack(spacing: 8) {
                                TextField("10", text: $amount)
                                    .keyboardType(.decimalPad)
                                    .foregroundStyle(store.look.ink)
                                    .frame(width: 90)
                                Text(item.rule.kind.unit)
                            }
                        }
                    }
                }
                if item.rule.kind == .save { saveSection }
                if !isNew {
                    Section {
                        Button("Delete This Trophy", role: .destructive) {
                            store.remove(item)
                            dismiss()
                        }
                    }
                }
            } actions: {
                Button("Save") {
                    store.keep(finished)
                    dismiss()
                }
                .disabled(!ready)
            }
            .onChange(of: item.game) { old, now in
                if old != now { item.rule.save = nil }   // a value belongs to one game
                if now == nil && item.rule.kind == .save { item.rule.kind = .hours }
                if now != nil && item.rule.kind == .games { item.rule.kind = .hours }
            }
        }
    }

    private var kinds: [AchievementRule.Kind] {
        item.game == nil ? [.hours, .session, .opens, .days, .streak, .games, .manual]
                         : [.hours, .session, .opens, .days, .streak, .save, .manual]
    }

    private var icons: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Self.icons, id: \.self) { icon in
                    Button {
                        item.icon = icon
                    } label: {
                        AchievementIcon(icon: icon, tier: item.tier, on: item.icon == icon, size: 48)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(icon.replacingOccurrences(of: ".", with: " "))
                    .accessibilityAddTraits(item.icon == icon ? .isSelected : [])
                }
            }
            .padding(.horizontal, Console.edge)
        }
        .padding(.horizontal, -Console.edge)
    }

    // MARK: Save files

    @ViewBuilder private var saveSection: some View {
        let game = store.games.first { $0.id == item.game }
        Section {
            if let game, game.folder == nil {
                Button("Choose \(game.title)'s Folder") {
                    let s = store
                    s.pickFolder { s.linkFolder($0, to: game.id) }
                }
            } else if let game {
                NavigationLink {
                    SaveBrowser(game: game) { picked in
                        item.rule.save = picked
                        target = picked.text.isEmpty ? PlayText.number(picked.number).replacingOccurrences(of: ",", with: "") : picked.text
                    }
                } label: {
                    LabeledContent("Value") {
                        Text(item.rule.save?.name ?? "Pick one")
                            .foregroundStyle(item.rule.save == nil ? store.look.warn : store.look.dim)
                            .lineLimit(1)
                    }
                }
                if let save = item.rule.save {
                    ConsoleChoice("When It", value: test, options: tests(save))
                    if save.test != .changes {
                        LabeledContent("Goal") {
                            TextField("100", text: $target)
                                .autocorrectionDisabled()
                                .foregroundStyle(store.look.ink)
                                .frame(maxWidth: 180)
                        }
                    }
                }
            }
        } header: {
            Text("From Its Save Files")
        } footer: {
            Text("In Files, a game's folder is under On My iPhone. The launcher only reads it. Some games scramble their saves, and those can't be read.")
        }
    }

    private func tests(_ save: SaveTarget) -> [(value: SaveTarget.Test, label: String)] {
        var list: [(value: SaveTarget.Test, label: String)] = [(value: .equals, label: "Is exactly"), (value: .changes, label: "Changes")]
        if PlayText.typed(target) != nil || save.test != .equals {
            list.insert(contentsOf: [(value: .atLeast, label: "Reaches"), (value: .atMost, label: "Drops to")], at: 0)
        }
        return list
    }

    private var test: Binding<SaveTarget.Test> {
        Binding(get: { item.rule.save?.test ?? .atLeast }, set: { item.rule.save?.test = $0 })
    }

    // MARK: Finishing

    /// The achievement with what's typed in the boxes.
    private var finished: Achievement {
        var a = item
        a.title = a.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if a.rule.kind.counts { a.rule.amount = min(max(PlayText.typed(amount) ?? 0, 0), 100_000) } else { a.rule.amount = 1 }
        if a.rule.kind != .save {
            a.rule.save = nil
        } else if var save = a.rule.save {
            let typed = target.trimmingCharacters(in: .whitespacesAndNewlines)
            if let n = PlayText.typed(typed) {
                save.number = n
                save.text = ""
            } else {
                save.text = typed
            }
            a.rule.save = save
        }
        return a
    }

    private var preview: Achievement {
        var a = finished
        a.id = "preview"
        if a.title.isEmpty { a.title = "Your trophy" }
        if a.rule.kind == .save && a.rule.save == nil { a.note = "Pick a value from its save files" }
        return a
    }

    private var ready: Bool {
        let a = finished
        if a.title.isEmpty { return false }
        if a.rule.kind.counts { return a.rule.amount > 0 }
        if a.rule.kind == .save {
            guard let save = a.rule.save else { return false }
            return save.test == .changes || !target.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return true
    }
}

/// Everything readable in a game's save files, to pick a value from.
struct SaveBrowser: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let game: Game
    let pick: (SaveTarget) -> Void
    @State private var scan: SaveScan? = nil
    @State private var changes: [SaveChange] = []
    @State private var gone = false
    @State private var query = ""

    var body: some View {
        let look = store.look
        VStack(spacing: 0) {
            ConsoleHeader(title: "Pick a Value", game: game.id) { EmptyView() }
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(look.dim)
                TextField("Money, level, stars…", text: $query)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark").foregroundStyle(look.dim).frame(width: 30, height: 30) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Clear")
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(look.panel))
            .frame(maxWidth: Console.widest)
            .padding(.horizontal, Console.edge)
            .padding(.bottom, 8)
            List {
                Group {
                    if gone {
                        Text("That folder can't be opened any more. This happens after reinstalling a game. Pick it again in \(game.title)'s options.")
                            .foregroundStyle(look.dim)
                    } else if let scan {
                        if scan.files.isEmpty { nothing(scan) }
                        let changed = changes.filter { fits($0.key) }
                        if !changed.isEmpty {
                            Section {
                                ForEach(Array(changed.prefix(query.isEmpty ? 12 : 60))) { changeRow($0) }
                            } header: {
                                Text("Changed last time you played")
                            } footer: {
                                Text("Do the thing you want to reward, come back, and look here for what moved.")
                            }
                        }
                        ForEach(Array(scan.files.prefix(query.isEmpty ? 25 : 200))) { fileSection($0) }
                    } else {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text("Reading \(game.title)'s save files…").foregroundStyle(look.dim)
                        }
                    }
                }
                .listRowBackground(Color.clear)
                .listRowSeparatorTint(look.hair)
            }
            .consoleList()
        }
        .consoleScreen()
        .task { await load() }
    }

    private func fits(_ key: String) -> Bool {
        query.isEmpty || key.localizedCaseInsensitiveContains(query) || PlayText.spaced(key).localizedCaseInsensitiveContains(query)
    }

    private func nothing(_ scan: SaveScan) -> some View {
        Text(scan.unreadable > 0
             ? "\(game.title) scrambles its saves, so they can't be read. You can still make achievements for time played, or tick them off yourself."
             : "There are no save files here that can be read. Save once in the game, then look again.")
            .foregroundStyle(store.look.dim)
    }

    @ViewBuilder private func fileSection(_ file: SaveFile) -> some View {
        let values = file.values.filter { fits($0.key) }
        let most = query.isEmpty ? 40 : 150
        if !values.isEmpty {
            Section(file.path) {
                ForEach(Array(values.prefix(most)), id: \.key) { value in
                    row(name: value.name, inside: value.inside, text: value.text) { choose(value, in: file.path) }
                }
                if values.count > most {
                    Text("\(values.count - most) more. Search to find them.")
                        .font(.footnote)
                        .foregroundStyle(store.look.dim)
                }
            }
        }
    }

    private func changeRow(_ change: SaveChange) -> some View {
        let value = SaveValue(key: change.key, text: change.after, number: Double(change.after.replacingOccurrences(of: ",", with: "")))
        let text = (change.before.map { $0 + " → " } ?? "") + change.after
        return row(name: value.name, inside: value.inside, text: text) { choose(value, in: change.file, changed: true) }
    }

    private func row(name: String, inside: String, text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).foregroundStyle(store.look.ink)
                    if !inside.isEmpty {
                        Text(inside)
                            .font(.caption)
                            .foregroundStyle(store.look.dim)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
                Spacer(minLength: 0)
                Text(text.isEmpty ? "empty" : text)
                    .foregroundStyle(store.look.dim)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    private func choose(_ value: SaveValue, in file: String, changed: Bool = false) {
        var target = SaveTarget(file: file, key: value.key, was: value.text)
        if value.text == "true" || value.text == "false" {
            target.test = .equals
            target.text = changed ? value.text : "true"   // for a switch, usually something getting done
        } else if let number = value.number {
            target.number = number
        } else {
            target.test = .equals
            target.text = value.text
        }
        pick(target)
        dismiss()
    }

    private func load() async {
        guard let folder = store.games.first(where: { $0.id == game.id })?.folder else {
            gone = true
            return
        }
        let id = game.id
        let found = await Task.detached(priority: .userInitiated) { () -> (SaveScan, [SaveChange])? in
            guard let scan = GameFolder.open(folder, { SaveReader.scan($0) }) else { return nil }
            return (scan, GameFolder.changes(id))
        }.value
        if let found {
            scan = found.0
            changes = found.1
        } else {
            gone = true
        }
    }
}
