import SwiftUI

// MARK: - Look

extension Tier {
    var color: Color {
        switch self {
        case .bronze: return Color(hex: "#d08c5b")
        case .silver: return Color(hex: "#aeb9c7")
        case .gold: return Color(hex: "#e9b949")
        }
    }
}

struct AchievementIcon: View {
    let icon: String
    let tier: Tier
    let on: Bool
    var size: CGFloat = 44
    var picture: String? = nil   // the game's own, when it has one
    @State private var loaded: UIImage? = nil

    var body: some View {
        ZStack {
            Circle()
                .fill(on ? tier.color : Color.secondary.opacity(0.16))
            if let loaded {
                Image(uiImage: loaded)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size, height: size)
                    .saturation(on ? 1 : 0)
                    .opacity(on ? 1 : 0.45)
                    .clipShape(Circle())
                Circle().strokeBorder(on ? tier.color : Color.secondary.opacity(0.3), lineWidth: on ? 2 : 1)
            } else {
                if on {
                    Circle().strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
                }
                Image(systemName: icon)
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(on ? Color.black.opacity(0.75) : Color.secondary)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: picture) { loaded = await AwardPictures.get(picture) }
    }
}

struct AchievementRow: View {
    @EnvironmentObject var store: AppStore
    let item: Achievement
    var showGame = false

    var body: some View {
        let unlock = store.play.unlocked[item.id]
        HStack(alignment: .top, spacing: 14) {
            AchievementIcon(icon: item.icon, tier: item.tier, on: unlock != nil, picture: item.picture)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.headline)
                    .foregroundStyle(unlock == nil ? Color.primary.opacity(0.8) : Color.primary)
                Text(item.detail(store.title(of: item.game)))
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                if let unlock {
                    Text(item.tier.label + " · " + PlayText.when(unlock.at))
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                } else if item.rule.kind != .manual {
                    bar
                }
            }
            if item.rule.kind == .manual {
                Spacer(minLength: 0)
                Button {
                    store.tick(item, unlock == nil)
                } label: {
                    Image(systemName: unlock == nil ? "circle" : "checkmark.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(unlock == nil ? Color.secondary : Color.green)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(unlock == nil ? "Mark as done" : "Mark as not done")
            }
        }
        .padding(.vertical, 3)
    }

    @ViewBuilder private var bar: some View {
        let progress = store.progress(item)
        let words = item.progressText(progress)
        if progress.goal > 1 || progress.value > 0 {
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: progress.fraction)
                    .tint(store.accent)
                Text(words)
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
            .padding(.top, 3)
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

// MARK: - The page

struct AchievementsPage: View {
    @EnvironmentObject var store: AppStore
    @State private var editing: Achievement? = nil

    var body: some View {
        let list = store.achievements
        let done = list.filter { store.play.unlocked[$0.id] != nil }
        let latest = done.sorted { (store.play.unlocked[$0.id]?.at ?? 0) > (store.play.unlocked[$1.id]?.at ?? 0) }.prefix(3)
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("\(done.count) of \(list.count) unlocked")
                        .font(.system(size: 21, weight: .bold, design: store.look.design))
                    ProgressView(value: Double(done.count), total: Double(max(list.count, 1)))
                        .tint(store.accent)
                }
                .padding(.vertical, 6)
                Button {
                    editing = Achievement(game: store.selectedGame?.id, rule: AchievementRule(kind: .hours, amount: 10), custom: true)
                } label: {
                    Label("New achievement", systemImage: "plus")
                }
                Toggle("Pop up when one unlocks", isOn: pops)
            } footer: {
                Text(popNote)
            }
            if !latest.isEmpty {
                Section("Latest") {
                    ForEach(Array(latest)) { AchievementRow(item: $0) }
                }
            }
            if !store.play.custom.isEmpty { mine }
            Section("All games together") {
                ForEach(list.filter { $0.game == nil && !$0.custom }) { AchievementRow(item: $0) }
            }
            Section("Each game") {
                ForEach(store.games) { game in
                    group(game, list.filter { $0.game == game.id && !$0.custom })
                }
            }
        }
        .sheet(item: $editing) { item in
            AchievementEditor(item: item, isNew: !store.play.custom.contains(where: { $0.id == item.id }))
                .environmentObject(store)
        }
        .task {
            await store.checkSaves(played: false)
            await store.celebrate()
        }
    }

    private var mine: some View {
        Section {
            ForEach(store.play.custom) { item in
                AchievementRow(item: item)
                    .contentShape(Rectangle())
                    .onTapGesture { editing = item }
            }
            .onDelete { offsets in
                let items = offsets.map { store.play.custom[$0] }
                for item in items { store.remove(item) }
            }
        } header: {
            Text("Yours")
        } footer: {
            Text("Tap one to change it, or swipe to delete it.")
        }
    }

    private func group(_ game: Game, _ items: [Achievement]) -> some View {
        let done = items.filter { store.play.unlocked[$0.id] != nil }.count
        return DisclosureGroup {
            ForEach(items) { AchievementRow(item: $0) }
            AwardNote(game: game)
        } label: {
            HStack(spacing: 12) {
                GameThumb(id: game.id, size: 36)
                Text(game.title).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(done) of \(items.count)")
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
                    .fixedSize()
            }
        }
    }

    private var pops: Binding<Bool> {
        Binding(get: { store.settings.pops == true }, set: { on in Task { await store.setPops(on) } })
    }

    private var popNote: String {
        if store.settings.pops != true { return "You'll always see them when you come back to the launcher." }
        return store.play.canCancelPops
            ? "Hour milestones pop up while you play. The rest show just after you leave a game."
            : "They show after you leave a game. Hour milestones also pop up while you play once exact timing is on."
    }
}

/// Slides in at the top when something unlocks.
struct UnlockBanner: View {
    @EnvironmentObject var store: AppStore
    let items: [Achievement]

    var body: some View {
        VStack {
            if let first = items.first {
                Button {
                    withAnimation { store.unlockedNow = [] }
                    store.page = .achievements
                } label: {
                    HStack(spacing: 13) {
                        AchievementIcon(icon: first.icon, tier: first.tier, on: true, size: 42, picture: first.picture)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(items.count > 1 ? "\(items.count) achievements unlocked" : "Achievement unlocked")
                                .font(.system(size: 12, weight: .semibold, design: store.look.design))
                                .foregroundStyle(Color.white.opacity(0.7))
                            Text(items.count > 1 ? items.prefix(3).map(\.title).joined(separator: ", ") : first.title)
                                .font(.system(size: 16, weight: .bold, design: store.look.design))
                                .foregroundStyle(Color.white)
                                .lineLimit(1)
                        }
                        .padding(.trailing, 10)
                    }
                    .padding(.leading, 9)
                    .padding(.trailing, 14)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(Color(hex: "#17191e").opacity(0.97)))
                    .overlay(Capsule().strokeBorder(first.tier.color.opacity(0.6), lineWidth: 1))
                    .shadow(color: Color.black.opacity(0.35), radius: 16, y: 6)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: 420)
                .padding(.horizontal, 24)
                .padding(.top, 8)
                .accessibilityElement(children: .combine)
            }
            Spacer()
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
            Form {
                Section {
                    AchievementRow(item: preview)
                }
                Section("What it's called") {
                    TextField("Name", text: $item.title)
                    icons
                    Picker("Level", selection: $item.tier) {
                        ForEach(Tier.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("What unlocks it") {
                    Picker("Game", selection: $item.game) {
                        Text("Every game").tag(String?.none)
                        ForEach(store.games) { Text($0.title).tag(String?.some($0.id)) }
                    }
                    Picker("Goal", selection: $item.rule.kind) {
                        ForEach(kinds) { Text($0.label).tag($0) }
                    }
                    if item.rule.kind.counts {
                        HStack {
                            Text("How many")
                            Spacer()
                            TextField("10", text: $amount)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 90)
                            Text(item.rule.kind.unit).foregroundStyle(Color.secondary)
                        }
                    }
                }
                if item.rule.kind == .save { saveSection }
                if !isNew {
                    Section {
                        Button("Delete this achievement", role: .destructive) {
                            store.remove(item)
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle(isNew ? "New achievement" : "Achievement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.keep(finished)
                        dismiss()
                    }
                    .disabled(!ready)
                }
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
                        AchievementIcon(icon: icon, tier: item.tier, on: item.icon == icon, size: 40)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(icon.replacingOccurrences(of: ".", with: " "))
                    .accessibilityAddTraits(item.icon == icon ? .isSelected : [])
                }
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: Save files

    @ViewBuilder private var saveSection: some View {
        let game = store.games.first { $0.id == item.game }
        Section {
            if let game, game.folder == nil {
                Button {
                    let s = store
                    s.pickFolder { s.linkFolder($0, to: game.id) }
                } label: {
                    Label("Choose \(game.title)'s folder", systemImage: "folder")
                }
            } else if let game {
                NavigationLink {
                    SaveBrowser(game: game) { picked in
                        item.rule.save = picked
                        target = picked.text.isEmpty ? PlayText.number(picked.number).replacingOccurrences(of: ",", with: "") : picked.text
                    }
                } label: {
                    HStack {
                        Text("Value")
                        Spacer()
                        Text(item.rule.save?.name ?? "Pick one")
                            .foregroundStyle(item.rule.save == nil ? Color.orange : Color.secondary)
                            .lineLimit(1)
                    }
                }
                if let save = item.rule.save {
                    Picker("When it", selection: test) {
                        if PlayText.typed(target) != nil || save.test != .equals {
                            Text("Reaches").tag(SaveTarget.Test.atLeast)
                            Text("Drops to").tag(SaveTarget.Test.atMost)
                        }
                        Text("Is exactly").tag(SaveTarget.Test.equals)
                        Text("Changes").tag(SaveTarget.Test.changes)
                    }
                    if save.test != .changes {
                        HStack {
                            Text("Goal")
                            Spacer()
                            TextField("100", text: $target)
                                .multilineTextAlignment(.trailing)
                                .autocorrectionDisabled()
                                .frame(maxWidth: 180)
                        }
                    }
                }
            }
        } header: {
            Text("From its save files")
        } footer: {
            Text("In Files, a game's folder is under On My iPhone. The launcher only reads it. Some games scramble their saves, and those can't be read.")
        }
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
        if a.title.isEmpty { a.title = "Your achievement" }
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
        List {
            if gone {
                Text("That folder can't be opened any more. This happens after reinstalling a game. Pick it again in \(game.title)'s options.")
                    .foregroundStyle(Color.secondary)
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
                    Text("Reading \(game.title)'s save files…").foregroundStyle(Color.secondary)
                }
            }
        }
        .searchable(text: $query, prompt: "Money, level, stars…")
        .autocorrectionDisabled()
        .navigationTitle("Pick a value")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func fits(_ key: String) -> Bool {
        query.isEmpty || key.localizedCaseInsensitiveContains(query) || PlayText.spaced(key).localizedCaseInsensitiveContains(query)
    }

    private func nothing(_ scan: SaveScan) -> some View {
        Text(scan.unreadable > 0
             ? "\(game.title) scrambles its saves, so they can't be read. You can still make achievements for time played, or tick them off yourself."
             : "There are no save files here that can be read. Save once in the game, then look again.")
            .foregroundStyle(Color.secondary)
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
                        .foregroundStyle(Color.secondary)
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
                    Text(name).foregroundStyle(Color.primary)
                    if !inside.isEmpty {
                        Text(inside)
                            .font(.caption)
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
                Spacer(minLength: 0)
                Text(text.isEmpty ? "empty" : text)
                    .foregroundStyle(Color.secondary)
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
