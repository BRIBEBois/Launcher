import SwiftUI
import Charts

// MARK: - The playtime screen

/// Which part of the playtime screen to open.
enum PlayPage: Identifiable, Equatable {
    case time
    case achievements
    case game(String)
    case recordings       // gameplay recorded in games stored inside

    var id: String {
        switch self {
        case .time: return "time"
        case .achievements: return "achievements"
        case .game(let game): return "game-" + game
        case .recordings: return "recordings"
        }
    }
}

enum PlayRoute: Hashable {
    case game(String)
    case session(String)
    case focus
}

struct PlayView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var achievements: Bool
    @State private var path: [PlayRoute]

    init(page: PlayPage) {
        var start: [PlayRoute] = []
        if case .game(let id) = page { start = [.game(id)] }
        _achievements = State(initialValue: page == .achievements)
        _path = State(initialValue: start)
    }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if achievements {
                    AchievementsPage()
                } else {
                    TimePage()
                }
            }
            .navigationTitle(achievements ? "Achievements" : "Playtime")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: PlayRoute.self) { route in
                switch route {
                case .game(let id): GameTimePage(gameID: id)
                case .session(let id): SessionPage(sessionID: id)
                case .focus: FocusGuide()
                }
            }
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Picker("Show", selection: $achievements) {
                        Text("Playtime").tag(false)
                        Text("Achievements").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 236)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

// MARK: - Playtime

struct TimePage: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        let log = store.play
        let days = log.lastDays(7)
        let week = days.reduce(0) { $0 + $1.seconds }
        List {
            Section {
                StatRow(stats: [Stat("Today", PlayText.short(days.last?.seconds ?? 0)),
                                Stat("Last 7 days", PlayText.short(week)),
                                Stat("All time", PlayText.short(log.total(nil)))])
                if week > 0 {
                    WeekChart(days: days, colour: store.accent)
                }
            }
            if !log.unknown.isEmpty { unknown(log.unknown) }
            games(log.ranking())
            timing
        }
    }

    private func games(_ ranking: [(game: String, seconds: Double)]) -> some View {
        let most = ranking.first?.seconds ?? 1
        return Section("Games") {
            if ranking.isEmpty {
                Text("Play a game from the launcher and its time shows up here.")
                    .foregroundStyle(Color.secondary)
            }
            ForEach(ranking, id: \.game) { row in
                NavigationLink(value: PlayRoute.game(row.game)) {
                    GameTimeRow(id: row.game, seconds: row.seconds, share: row.seconds / max(most, 1))
                }
            }
        }
    }

    /// Time in a game that was opened from the Home Screen, so the launcher couldn't tell which one.
    private func unknown(_ list: [PlaySession]) -> some View {
        Section {
            ForEach(Array(list.prefix(10))) { s in
                Menu {
                    ForEach(store.games) { game in
                        Button(game.title) { store.assign(s.id, to: game.id) }
                    }
                    Button("Not a game", role: .destructive) { store.assign(s.id, to: nil) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(PlayText.when(s.start))
                                .foregroundStyle(Color.primary)
                            Text(PlayText.length(s.length))
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                        }
                        Spacer()
                        Text("Pick the game")
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption)
                    }
                }
            }
        } header: {
            Text("Which game was this?")
        } footer: {
            Text("You opened these from the Home Screen, so the launcher couldn't tell.")
        }
    }

    private var timing: some View {
        let on = store.play.focusWorks
        return Section {
            NavigationLink(value: PlayRoute.focus) {
                HStack {
                    Label("Exact timing", systemImage: "timer")
                    Spacer()
                    Text(on ? "On" : "Set up")
                        .foregroundStyle(on ? Color.secondary : Color.orange)
                }
            }
        } footer: {
            Text(on
                 ? "iPhone tells the launcher when a game opens and closes, so only time in the game counts."
                 : "For now, time runs from when you open a game here until you come back. Set this up and it stops the moment you leave the game.")
        }
    }
}

struct Stat: Identifiable {
    let label: String
    let value: String
    var id: String { label }

    init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }
}

/// Up to three figures side by side.
struct StatRow: View {
    @EnvironmentObject var store: AppStore
    let stats: [Stat]

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(stats) { stat in
                VStack(alignment: .leading, spacing: 3) {
                    Text(stat.label)
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                    Text(stat.value)
                        .font(.system(size: 21, weight: .bold, design: store.look.design))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.vertical, 6)
    }
}

/// Time on each of the last seven days. Tap or drag along it to read a day.
struct WeekChart: View {
    let days: [PlayLog.Day]
    let colour: Color
    @State private var picked: Date? = nil

    private var hours: Bool { (days.map(\.seconds).max() ?? 0) >= 5400 }

    private var pickedDay: PlayLog.Day? {
        guard let picked else { return nil }
        return days.first { Calendar.current.isDate($0.date, inSameDayAs: picked) }
    }

    var body: some View {
        let unit: Double = hours ? 3600 : 60
        VStack(alignment: .leading, spacing: 10) {
            Text(caption)
                .font(.caption)
                .foregroundStyle(Color.secondary)
            Chart(days) { day in
                BarMark(x: .value("Day", day.date, unit: .day),
                        y: .value(hours ? "Hours" : "Minutes", day.seconds / unit),
                        width: .fixed(24))
                    .foregroundStyle(colour.opacity(pickedDay == nil || pickedDay == day ? 1 : 0.35))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: 4, topTrailingRadius: 4))
                    .accessibilityLabel(day.date.formatted(.dateTime.weekday(.wide)))
                    .accessibilityValue(PlayText.short(day.seconds))
            }
            .chartXSelection(value: $picked)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine().foregroundStyle(Color.secondary.opacity(0.18))
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(PlayText.number(v) + (hours ? " h" : " min"))
                        }
                    }
                }
            }
            .frame(height: 150)
        }
        .padding(.vertical, 6)
    }

    private var caption: String {
        if let day = pickedDay {
            return day.date.formatted(.dateTime.weekday(.wide).day().month(.wide)) + ": " + PlayText.short(day.seconds)
        }
        return "Time each day"
    }
}

/// A game's picture as a small square.
struct GameThumb: View {
    @EnvironmentObject var store: AppStore
    let id: String
    var size: CGFloat = 46

    var body: some View {
        let game = store.games.first { $0.id == id }
        ZStack {
            if let picture = game?.picture(for: .square) {
                CoverImage(file: picture.file, crop: picture.crop, box: CGSize(width: size, height: size), maxPixel: 300)
            } else {
                Rectangle().fill(game?.tint.opacity(0.5) ?? Color.secondary.opacity(0.2))
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: size * 0.36))
                    .foregroundStyle(Color.white.opacity(0.8))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        .accessibilityHidden(true)
    }
}

struct GameTimeRow: View {
    @EnvironmentObject var store: AppStore
    let id: String
    let seconds: Double
    let share: Double      // of the most played game

    var body: some View {
        HStack(spacing: 14) {
            GameThumb(id: id)
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    Text(store.title(of: id) ?? "Removed game")
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text(PlayText.length(seconds))
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.15))
                        Capsule().fill(store.accent).frame(width: max(6, geo.size.width * share))
                    }
                }
                .frame(height: 6)
                .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 3)
    }
}

// MARK: - One game

struct GameTimePage: View {
    @EnvironmentObject var store: AppStore
    let gameID: String

    var body: some View {
        let log = store.play
        let goes = log.sittings(gameID)
        let sessions = Array(log.sessions.filter { $0.game == gameID }.suffix(60).reversed())
        let days = log.lastDays(7, game: gameID)
        let title = store.title(of: gameID) ?? "Removed game"
        List {
            Section {
                HStack(spacing: 16) {
                    GameThumb(id: gameID, size: 64)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.headline)
                            .lineLimit(2)
                        Text(PlayText.length(log.total(gameID)))
                            .font(.system(size: 26, weight: .bold, design: store.look.design))
                    }
                }
                .padding(.vertical, 4)
                StatRow(stats: [Stat("Last time", goes.last.map { PlayText.short($0.length) } ?? "–"),
                                Stat("Longest", goes.map(\.length).max().map(PlayText.short) ?? "–"),
                                Stat("Days played", "\(log.days(gameID).count)")])
                if days.contains(where: { $0.seconds > 0 }) {
                    WeekChart(days: days, colour: store.accent)
                }
                if log.missingFromFocus(gameID) {
                    Label("The last time is an estimate. Check that \(title) is in your Focus, so it's timed exactly.", systemImage: "timer")
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
                if let before = log.earlier[gameID], before > 0 {
                    HStack {
                        Text("Before the launcher")
                        Spacer()
                        Text(PlayText.length(before)).foregroundStyle(Color.secondary)
                    }
                }
            }
            if let game = store.games.first(where: { $0.id == gameID }) {
                Section("Achievements") {
                    ForEach(store.achievements.filter { $0.game == gameID }) { item in
                        AchievementRow(item: item)
                    }
                    AwardNote(game: game)
                }
            }
            Section {
                if sessions.isEmpty {
                    Text("Nothing yet").foregroundStyle(Color.secondary)
                }
                ForEach(sessions) { s in
                    NavigationLink(value: PlayRoute.session(s.id)) {
                        HStack {
                            Text(PlayText.when(s.start))
                            Spacer()
                            Text((s.exact ? "" : "about ") + PlayText.length(s.length))
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
                .onDelete { offsets in
                    for i in offsets { store.assign(sessions[i].id, to: nil) }
                }
            } header: {
                Text("When you played")
            } footer: {
                if !sessions.isEmpty { Text("Tap one to correct it, or swipe to remove it.") }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// Correcting one stretch of time.
struct SessionPage: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let sessionID: String

    var body: some View {
        if let s = store.play.sessions.first(where: { $0.id == sessionID }) {
            Form {
                Section {
                    LabeledContent("Started", value: PlayText.when(s.start))
                    Stepper(value: minutes(s), in: 1...1440, step: 5) {
                        LabeledContent("Played for", value: PlayText.length(s.length))
                    }
                    Picker("Game", selection: game(s)) {
                        if !store.games.contains(where: { $0.id == s.game }) {
                            Text(store.title(of: s.game) ?? "Not sure").tag(s.game)
                        }
                        ForEach(store.games) { Text($0.title).tag($0.id) }
                    }
                } footer: {
                    Text(s.exact ? "Timed exactly." : "Worked out from when you came back to the launcher.")
                }
                Section {
                    Button("Remove this", role: .destructive) {
                        dismiss()
                        store.assign(sessionID, to: nil)
                    }
                }
            }
            .navigationTitle("Correct the time")
            .navigationBarTitleDisplayMode(.inline)
        } else {
            Text("This was removed.").foregroundStyle(Color.secondary)
        }
    }

    private func minutes(_ s: PlaySession) -> Binding<Double> {
        Binding(get: { max(1, (s.length / 60).rounded()) },
                set: { store.play.setLength(sessionID, minutes: $0) })
    }

    private func game(_ s: PlaySession) -> Binding<String> {
        Binding(get: { s.game }, set: { store.assign(sessionID, to: $0) })
    }
}

// MARK: - Setting up exact timing

/// How to let iPhone tell the launcher when games open and close, and whether it's working.
struct FocusGuide: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        let log = store.play
        let on = log.focusWorks
        List {
            Section {
                HStack(spacing: 14) {
                    Image(systemName: on ? "checkmark.circle.fill" : "circle.dashed")
                        .font(.system(size: 28))
                        .foregroundStyle(on ? Color.green : Color.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(on ? "Exact timing is on" : log.signalCount > 0 ? "Almost there" : "Not set up yet")
                            .font(.headline)
                        Text(status(log))
                            .font(.subheadline)
                            .foregroundStyle(Color.secondary)
                    }
                }
                .padding(.vertical, 4)
            } footer: {
                Text("A Focus can turn on by itself when a game opens and off when you leave it. Launcher 2 listens for that to time your games. It doesn't use Shortcuts and it doesn't change your games.")
            }
            Section("Once, in the Settings app") {
                GuideStep(1, "Make a Focus", "Settings, Focus, the + at the top, Custom. Call it Playing.")
                GuideStep(2, "Keep your notifications", "In its People and Apps, choose Silence Notifications From and leave the list empty, so nothing gets silenced.")
                GuideStep(3, "Add your games", "Tap Add Schedule, then App, and pick a game. Do this for each one.")
                GuideStep(4, "Add Launcher 2", "Under Focus Filters tap Add Filter, choose Launcher 2, switch on Track playtime and tap Add.")
                GuideStep(5, "Keep it to this iPhone", "Back on the main Focus page, turn off Share Across Devices. Otherwise games on your other devices count here too.")
                Button {
                    openFocusSettings()
                } label: {
                    Label("Open Focus settings", systemImage: "gear")
                }
            }
            Section("Then try it") {
                Text("Open a game from the launcher, wait half a minute and come back. This page should then say exact timing is on.")
            }
            Section {
                DisclosureGroup("Details") {
                    LabeledContent("Signals so far", value: "\(log.signalCount)")
                    LabeledContent("Latest", value: log.lastSignal.map { ($0.on ? "Opened, " : "Closed, ") + PlayText.when($0.at) } ?? "None")
                    LabeledContent("Heard by", value: log.lastSignal.map { $0.by == "app" ? "The app" : "Its extension" } ?? "–")
                    LabeledContent("Passed on by", value: FocusMailbox.link)
                }
            }
        }
        .navigationTitle("Exact timing")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func status(_ log: PlayLog) -> String {
        if log.switchLeftOff { return "Launcher 2 is in your Focus, but Track playtime is switched off there. See step 4." }
        if let last = log.lastSignal {
            return (last.on ? "A game opened " : "A game closed ") + PlayText.when(last.at).lowercasedFirst
        }
        return "Times are estimates until then."
    }

    /// Goes to the Focus page when iPhone allows it, or to the launcher's own page in Settings.
    private func openFocusSettings() {
        Task {
            if let focus = URL(string: "App-prefs:DO_NOT_DISTURB"), await UIApplication.shared.open(focus) { return }
            if let own = URL(string: UIApplication.openSettingsURLString) { _ = await UIApplication.shared.open(own) }
        }
    }
}

struct GuideStep: View {
    let number: Int
    let title: String
    let text: String

    init(_ number: Int, _ title: String, _ text: String) {
        self.number = number
        self.title = title
        self.text = text
    }

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Text("\(number)")
                .font(.system(size: 14, weight: .bold))
                .frame(width: 26, height: 26)
                .background(Circle().fill(Color.secondary.opacity(0.18)))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(Color.secondary)
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .combine)
    }
}

extension PlayText {
    /// For figures: "0 min" rather than "under a minute".
    static func short(_ seconds: Double) -> String {
        seconds < 60 ? "0 min" : length(seconds)
    }

    /// "Today at 3:12 PM", "Yesterday at 9:40 AM", "Mon 21 Dec at 8:05 PM"
    static func when(_ at: Double) -> String {
        let date = Date(timeIntervalSince1970: at)
        let time = date.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today at " + time }
        if calendar.isDateInYesterday(date) { return "Yesterday at " + time }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: Date())
        let day = sameYear ? date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
                           : date.formatted(.dateTime.day().month(.abbreviated).year())
        return day + " at " + time
    }
}

extension String {
    var lowercasedFirst: String {
        guard let first else { return self }
        return first.lowercased() + dropFirst()
    }
}
