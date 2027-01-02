import SwiftUI
import UniformTypeIdentifiers

// MARK: - Settings
// Sorted the way a console sorts them: a list of areas, each with its parts down the left and the picked part's settings
// at the right. How the launcher looks is under System › Appearance.

enum SettingsArea: String, CaseIterable, Identifiable {
    case games, system, storage, accessories, saves, notifications, captures

    var id: String { rawValue }

    var title: String {
        switch self {
        case .games: return "Games"
        case .system: return "System"
        case .storage: return "Storage"
        case .accessories: return "Accessories"
        case .saves: return "Saved Data and Game Settings"
        case .notifications: return "Notifications"
        case .captures: return "Captures"
        }
    }

    var symbol: String {
        switch self {
        case .games: return "square.grid.2x2"
        case .system: return "gearshape"
        case .storage: return "internaldrive"
        case .accessories: return "gamecontroller"
        case .saves: return "tray.full"
        case .notifications: return "bell"
        case .captures: return "camera.viewfinder"
        }
    }

    /// Only the version that stores games inside has these.
    var inside: Bool { self == .storage || self == .captures }

    @MainActor @ViewBuilder var page: some View {
        switch self {
        case .games: GamesSettings()
        case .system: SystemSettings()
        case .storage: StorageSettings()
        case .accessories: AccessorySettings()
        case .saves: SaveSettings()
        case .notifications: NotificationSettings()
        case .captures: CaptureSettings()
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        NavigationStack {
            ConsolePage("Settings") {
                Section {
                    ForEach(SettingsArea.allCases.filter { !$0.inside || store.host != nil }) { area in
                        NavigationLink {
                            area.page
                        } label: {
                            HStack(spacing: 22) {
                                Image(systemName: area.symbol)
                                    .font(.system(size: 22, weight: .light))
                                    .frame(width: 32)
                                Text(area.title)
                                    .font(.system(size: 18, design: store.look.design))
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Games

private struct GamesSettings: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        ConsoleSplit("Games", parts: [
            ConsolePart("Library") { library },
            ConsolePart("Game Art") { art }
        ])
    }

    @ViewBuilder private var library: some View {
        Section {
            ForEach(store.games) { game in
                NavigationLink {
                    GameEditor(game: game, isNew: false, embedded: true)
                } label: {
                    HStack(spacing: 16) {
                        GameThumb(id: game.id, size: 40)
                        Text(game.title).lineLimit(1)
                    }
                }
            }
        }
        Section {
            NavigationLink("Add a Game") { GameEditor(game: Game(), isNew: true, embedded: true) }
            if !store.games.isEmpty {
                NavigationLink("Change the Order or Delete Games") { LibraryOrderPage() }
            }
        }
    }

    @ViewBuilder private var art: some View {
        Section {
            LabeledContent("SteamGridDB Key") {
                SecureField("Optional", text: gridKey)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .foregroundStyle(store.look.ink)
            }
            if let site = URL(string: "https://www.steamgriddb.com/profile/preferences/api") {
                Link("Get a Free SteamGridDB Key", destination: site)
            }
            Button {
                Task { _ = await store.findArtForEveryGame() }
            } label: {
                HStack {
                    Text("Find Art for Every Game")
                    Spacer()
                    if !store.artWorking.isEmpty { ProgressView() }
                }
            }
            .disabled(!store.artWorking.isEmpty || store.games.isEmpty)
        } footer: {
            Text(store.artProgress ?? "Finds art made for each card shape. Steam games work without a key; a free SteamGridDB key covers everything else.")
        }
    }

    private var gridKey: Binding<String> {
        Binding(get: { store.settings.gridKey ?? "" }, set: { store.settings.gridKey = $0 })
    }
}

/// Dragging the games into order, and deleting them.
struct LibraryOrderPage: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            ConsoleHeader(title: "Order") { EmptyView() }
            List {
                ForEach(store.games) { game in
                    HStack(spacing: 16) {
                        GameThumb(id: game.id, size: 40)
                        Text(game.title).lineLimit(1)
                    }
                    .padding(.vertical, 4)
                    .listRowBackground(Color.clear)
                    .listRowSeparatorTint(store.look.hair)
                }
                .onMove { from, to in store.games.move(fromOffsets: from, toOffset: to) }
                .onDelete { offsets in
                    for i in offsets.sorted(by: >) { store.delete(store.games[i].id) }
                }
            }
            .consoleList()
            .environment(\.editMode, .constant(.active))
            .frame(maxWidth: Console.widest)
        }
        .consoleScreen()
    }
}

// MARK: - System

private struct SystemSettings: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var exported: URL? = nil

    var body: some View {
        ConsoleSplit("System", parts: parts)
    }

    private var parts: [ConsolePart] {
        var list = [ConsolePart("Appearance") { appearance }]
        if let host = store.host {
            list.append(ConsolePart("Running Games") { Section { host.setupPages(.running) } })
        }
        list.append(ConsolePart("Backup and Restore") { backup })
        list.append(ConsolePart("About") { about })
        return list
    }

    private var appearance: some View {
        Section {
            NavigationLink { DesignPage() } label: { LabeledContent("Design", value: store.look.name) }
            NavigationLink { HomeScreenPage() } label: { LabeledContent("Home Screen", value: store.carousel.label) }
            ColorPicker("Accent Color", selection: accent, supportsOpacity: false)
            LabeledContent("Title") {
                TextField("Games", text: $store.settings.header).foregroundStyle(store.look.ink)
            }
        } footer: {
            Text("The accent color is the outline round the picked game and the Play button. The title is at the top of the home screen.")
        }
    }

    private var accent: Binding<Color> {
        Binding(get: { store.accent }, set: { store.settings.accent = $0.hexString })
    }

    private var backup: some View {
        Section {
            Button("Make a Backup") { Task { exported = await store.exportBackup() } }
            if let exported {
                ShareLink(item: exported) { Text("Share the Backup") }
            }
            Button("Restore from a Backup File") {
                let s = store
                let close = dismiss
                FilePicker.shared.pick([UTType.json, UTType.item]) { url in
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 450_000_000)   // let the picker finish closing
                        close()
                        await s.importBackup(from: url, removeAfter: true)
                    }
                }
            }
        } footer: {
            Text("A backup holds your games, covers, playtime and trophies. Restoring replaces the games in Launcher 2, and adds the playtime and trophies to what's here. Backups work in both this app and your old launcher. You can also share a backup file to Launcher 2 from the Files app.")
        }
    }

    private var about: some View {
        Section {
            LabeledContent("Launcher 2", value: "Version 1.15")
            if let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String {
                LabeledContent("Build", value: build)
            }
            NavigationLink("Credits") { CreditsPage() }
        }
    }
}

// MARK: - Appearance

/// The launcher's designs: their colours, background and font.
struct DesignPage: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        ConsolePage("Design") {
            Section {
                ForEach(Look.all) { look in
                    Button {
                        store.apply(look)
                    } label: {
                        HStack(spacing: 18) {
                            LookPreview(look: look)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(look.name).fontWeight(look.id == store.settings.look ? .semibold : .regular)
                                Text(look.note)
                                    .font(.system(size: 14, design: store.look.design))
                                    .foregroundStyle(store.look.dim)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "checkmark")
                                .font(.system(size: 15, weight: .semibold))
                                .opacity(look.id == store.settings.look ? 1 : 0)
                        }
                    }
                    .accessibilityAddTraits(look.id == store.settings.look ? .isSelected : [])
                }
            } footer: {
                Text("A design changes the colors, background and font. The home screen keeps its layout."
                     + (store.look.backdrop == .scene
                        ? " This one finds each game's art online: Steam games work without a key, and a free SteamGridDB key covers the rest." : ""))
            }
        }
    }
}

/// A small drawing of the home screen in a design's colours.
private struct LookPreview: View {
    @EnvironmentObject var store: AppStore
    let look: Look

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: look.light.map { [$0.near, $0.far, look.bg] } ?? [look.bg, look.bg], startPoint: .topTrailing, endPoint: .bottomLeading)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 3) {
                    RoundedRectangle(cornerRadius: 2).fill(look.ink.opacity(0.55)).frame(width: 15, height: 15)
                        .overlay { RoundedRectangle(cornerRadius: 3).strokeBorder(look.accent, lineWidth: 1).padding(-2) }
                        .padding(.trailing, 1)
                    ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 1.5).fill(look.ink.opacity(0.28)).frame(width: 10, height: 10) }
                }
                Spacer(minLength: 0)
                Capsule().fill(look.ink.opacity(0.7)).frame(width: 34, height: 3)
                Capsule().fill(look.accent).frame(width: 22, height: 8).padding(.top, 4)
            }
            .padding(8)
        }
        .frame(width: 96, height: 58)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(store.look.ink.opacity(0.25), lineWidth: 1) }
        .accessibilityHidden(true)
    }
}

/// How the games are laid out, and their cards.
struct HomeScreenPage: View {
    @EnvironmentObject var store: AppStore
    var start: String? = nil
    var way: Bool? = nil                  // which way up to start with; the way the phone is held unless given
    @State private var sideways = false   // which way up the cards are being changed for
    @State private var framingNote: String? = nil

    var body: some View {
        ConsoleSplit("Home Screen", start: start, parts: parts)
            .onAppear { sideways = way ?? store.wide }
    }

    private var parts: [ConsolePart] {
        let tiles = store.carousel == .tiles
        var list = [ConsolePart("Layout") { layout }, ConsolePart(tiles ? "Tiles" : "Cards") { cards }]
        if !tiles { list.append(ConsolePart("Outline") { outline }) }
        list.append(ConsolePart("Pictures") { pictures })
        return list
    }

    private var preview: some View {
        CarouselPreview(wide: sideways)
    }

    @ViewBuilder private var layout: some View {
        Section { preview }
        Section {
            ForEach(CarouselStyle.allCases) { style in
                ConsoleTick(style.label, note: style.note, on: store.carousel == style) {
                    store.settings.carousel = style == .flat ? nil : style.rawValue
                }
            }
        }
        if store.carousel == .fan {
            Section {
                Toggle("Loop Round", isOn: loop)
            } footer: {
                Text(store.loopFan
                     ? "Loop round goes from the last game back to the first, so there are always games on both sides."
                     : "Loop round is off, so the first and last games have an empty side.")
            }
        }
    }

    @ViewBuilder private var cards: some View {
        let tiles = store.carousel == .tiles
        Section { preview }
        Section {
            ConsoleChoice("For the Phone", value: $sideways, options: [(value: false, label: "Upright"), (value: true, label: "Sideways")])
            if !tiles {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(alignment: .bottom, spacing: 16) {
                        ForEach(CardShape.allCases) { shapeChip($0) }
                    }
                    .padding(.horizontal, Console.edge)
                }
                .padding(.horizontal, -Console.edge)
            }
            ConsoleChoice("Size", value: cardSize, options: [(value: "compact", label: "Small"), (value: "standard", label: "Standard"),
                                                             (value: "large", label: "Large")])
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Spacing", value: spacingWord)
                Slider(value: spread, in: 0...1)
                    .tint(store.look.ink)
                    .accessibilityLabel(sideways ? "Sideways spacing" : "Upright spacing")
            }
            if sideways && store.sidewaysOwnCards {
                Button("Use the Upright Ones Sideways Too") { store.matchUpright() }
            }
        } footer: {
            Text(sideways && !store.sidewaysOwnCards
                 ? "Sideways uses the upright settings until you change something here. Then the two are set separately."
                 : "Upright and sideways each keep their own settings.")
        }
    }

    private var outline: some View {
        Section {
            preview
            ForEach(CardOutline.allCases) { outline in
                Button {
                    store.settings.outline = outline == .rounded ? nil : outline.rawValue
                } label: {
                    HStack(spacing: 18) {
                        CardOutlineShape(outline: outline, radius: 7)
                            .fill(store.look.ink.opacity(store.outline == outline ? 0.9 : 0.3))
                            .frame(width: 50, height: 36)
                        Text(outline.label).fontWeight(store.outline == outline ? .semibold : .regular)
                        Spacer(minLength: 0)
                        Image(systemName: "checkmark")
                            .font(.system(size: 15, weight: .semibold))
                            .opacity(store.outline == outline ? 1 : 0)
                    }
                }
                .accessibilityAddTraits(store.outline == outline ? .isSelected : [])
            }
        } footer: {
            Text(store.outline.note)
        }
    }

    private var pictures: some View {
        Section {
            Toggle("Smart Crop", isOn: $store.settings.smartCrop)
            Button("Optimize Framing for Every Game") {
                framingNote = "Working on it…"
                Task { framingNote = await store.optimizeFraming(everyShape: true, pickShape: false) }
            }
        } footer: {
            Text(framingNote ?? "Smart crop keeps faces, titles and the important part of a picture in view.")
        }
    }

    /// A small picture of a card shape, to tap.
    private func shapeChip(_ shape: CardShape) -> some View {
        let on = store.shape(wide: sideways) == shape
        let width = min(64, 40 * shape.ratio)
        return Button {
            store.setShape(shape, wide: sideways)
        } label: {
            VStack(spacing: 7) {
                CardOutlineShape(outline: store.outline, radius: 5, circle: shape == .bubble)
                    .fill(store.look.ink.opacity(on ? 0.9 : 0.28))
                    .frame(width: width, height: width / shape.ratio)
                    .frame(width: 64, height: 44, alignment: .bottom)
                Text(shape.label)
                    .font(.system(size: 13, weight: on ? .semibold : .regular, design: store.look.design))
                    .foregroundStyle(on ? store.look.ink : store.look.dim)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(shape.label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var cardSize: Binding<String> {
        Binding(get: { store.sizeName(wide: sideways) }, set: { store.setSize($0, wide: sideways) })
    }

    private var spread: Binding<Double> {
        Binding(get: { Double(store.spread(wide: sideways)) }, set: { store.setSpread($0, wide: sideways) })
    }

    private var loop: Binding<Bool> {
        Binding(get: { store.loopFan }, set: { store.settings.loop = $0 })
    }

    private var spacingWord: String {
        let s = store.spread(wide: sideways)
        if abs(s - 0.5) < 0.04 { return "Normal" }
        if s < 0.2 { return "Tight" }
        if s < 0.5 { return "Close" }
        if s < 0.8 { return "Roomy" }
        return "Far apart"
    }
}

// MARK: - Storage

/// The games stored inside the launcher.
private struct StorageSettings: View {
    @EnvironmentObject var store: AppStore
    @State private var games: [HostedGame] = []
    @State private var askFolder = false

    var body: some View {
        let look = store.look
        ConsolePage("Storage") {
            let needs = store.host?.needs() ?? []
            if !needs.isEmpty {
                Section("Set Up First") {
                    ForEach(needs) { need in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(need.title).foregroundStyle(look.warn)
                            Text(need.detail).font(.system(size: 14, design: look.design)).foregroundStyle(look.dim)
                        }
                    }
                }
            }
            if !needs.isEmpty, let host = store.host {
                Section("Running Games") { host.setupPages(.running) }
            }
            Section("Games Stored Inside") {
                ForEach(games) { game in
                    NavigationLink {
                        HostedGamePage(picked: game)
                    } label: {
                        HStack(spacing: 16) {
                            GameThumb(id: store.games.first { $0.hosted == game.key }?.id ?? "", size: 48)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(game.title).lineLimit(1)
                                Text("Version " + game.version + (game.running ? ", open now" : ""))
                                    .font(.system(size: 14, design: look.design))
                                    .foregroundStyle(look.dim)
                            }
                        }
                    }
                }
                if games.isEmpty { Text("No games are stored inside yet.").foregroundStyle(look.dim) }
            }
            Section {
                Button("Add a Game from Its IPA") { pickGame() }
            } footer: {
                Text(store.settings.saveFolder == nil
                     ? "Back up your saves outside Launcher 2 once you play for real. Deleting Launcher 2 deletes the games and saves inside it."
                     : "The installed copy of a game stays on your phone and keeps its own saves. Delete it only once this one has played well for a while.")
            }
        }
        .onAppear { reload() }
        .onChange(of: store.busy) { _, _ in reload() }
        .saveFolderQuestion($askFolder, store)
    }

    private func reload() { games = store.host?.stored ?? [] }

    private func pickGame() {
        let s = store
        FilePicker.shared.pickInPlace([UTType(filenameExtension: "ipa") ?? .data, .data]) { url in
            Task {
                await s.addInside(url)
                if FilePicker.inPlace, s.settings.saveFolder == nil, s.host?.stored.isEmpty == false { askFolder = true }
            }
        }
    }
}

private extension View {
    /// Where copies of saves go. The picker can't open while the question is still fading away.
    func saveFolderQuestion(_ shown: Binding<Bool>, _ store: AppStore) -> some View {
        consoleQuestion("Where should copies of your saves go?", isPresented: shown,
                        message: "Open a folder in iCloud Drive, or make a new one there, then tap Open at the top. Files look grey because this step only takes a folder.",
                        cancel: "Not Now",
                        answers: [ConsoleAnswer("Choose a Folder") {
                            Task { @MainActor in
                                try? await Task.sleep(for: .milliseconds(450))
                                store.pickFolder { store.setSaveFolder($0) }
                            }
                        }])
    }
}

// MARK: - Accessories

private struct AccessorySettings: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        ConsoleSplit("Accessories", parts: parts)
    }

    private var parts: [ConsolePart] {
        var list = [ConsolePart("General") {
            Section {
                Toggle("Haptics", isOn: $store.settings.haptics)
            } footer: {
                Text("A small tap you can feel when you move from game to game and when you earn a trophy.")
            }
        }]
        if let host = store.host {
            list.append(ConsolePart("In-Game Menu") { host.setupPages(.menu) })
        }
        return list
    }
}

// MARK: - Saved data

private struct SaveSettings: View {
    @EnvironmentObject var store: AppStore
    @State private var restoring: SaveBackup? = nil
    @State private var askFolder = false

    var body: some View {
        ConsoleSplit(SettingsArea.saves.title, parts: parts)
            .saveFolderQuestion($askFolder, store)
            .consoleCover(item: $restoring) { backup in
                RestorePage(backup: backup).environmentObject(store)
            }
    }

    private var parts: [ConsolePart] {
        var list: [ConsolePart] = []
        if store.host != nil { list.append(ConsolePart("Saved Data") { saves }) }
        list.append(ConsolePart("Playtime") { playtime })
        return list
    }

    private var saves: some View {
        Section {
            if FilePicker.inPlace {
                Button {
                    askFolder = true
                } label: {
                    LabeledContent("Copies of Saves Go To") {
                        Text(store.settings.saveFolderName ?? "Choose")
                            .foregroundStyle(store.settings.saveFolder == nil ? store.look.warn : store.look.dim)
                    }
                }
            }
            if let at = store.settings.savesKept {
                LabeledContent("Last Copy", value: Date(timeIntervalSince1970: at).formatted(date: .abbreviated, time: .shortened))
            }
            Button("Back Up Every Save Now") { Task { await store.shareSaves() } }
                .disabled(store.host?.stored.isEmpty != false)
            Button("Put Saves Back from a Backup") {
                FilePicker.shared.pick([.zip, .data]) { url in open(url) }
            }
        } footer: {
            Text(FilePicker.inPlace
                 ? "After every game a copy of all saves goes to that folder, so they're safe if Launcher 2 is ever deleted. A folder in iCloud Drive is best. It's an ordinary zip that you can open in Files."
                 : "Pick Save to Files when the share sheet opens, so your saves are safe if Launcher 2 is ever deleted. Copies can't go out by themselves, because iPhone doesn't let this copy of Launcher 2 open folders.")
        }
    }

    private var playtime: some View {
        Section {
            NavigationLink { FocusGuide() } label: {
                LabeledContent("Exact Timing") {
                    Text(store.play.focusWorks ? "On" : "Set up").foregroundStyle(store.play.focusWorks ? store.look.dim : store.look.warn)
                }
            }
        } footer: {
            Text("For games installed on their own. Games stored inside are always timed exactly.")
        }
    }

    private func open(_ url: URL) {
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try SaveArchive.check(url) } }.value
            switch result {
            case .success(let manifest): restoring = SaveBackup(url: url, manifest: manifest)
            case .failure(let error): store.show(error.localizedDescription, seconds: 9)
            }
        }
    }
}

// MARK: - Notifications and captures

private struct NotificationSettings: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        ConsolePage("Notifications") {
            Section {
                Toggle("Show Trophies as They're Earned", isOn: store.popsOn)
            } footer: {
                Text(store.popNote)
            }
        }
    }
}

private struct CaptureSettings: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        ConsolePage("Captures") {
            Section {
                NavigationLink("Media Gallery") { RecordingsPage() }
            } footer: {
                Text("To record, tap the small house in a game, then Record. Open the menu again and tap Stop when you're done.")
            }
        }
    }
}

// MARK: - Credits

/// Work by other people that's in the launcher's screens. Their licence asks for this text to go with every copy.
struct CreditsPage: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        ConsolePage("Credits") {
            Section("PS5 Style") {
                Text("The PS5 style design is adapted from PS5 Dashboard, a theme for the Steam Deck by kromossomo.")
                if let site = URL(string: "https://github.com/kromossomom-debug/decky-ps5-dashboard") {
                    Link("PS5 Dashboard on GitHub", destination: site)
                }
                Text("It's a fan's design and isn't made or approved by Sony. PlayStation and PS5 are Sony's trademarks.")
                    .foregroundStyle(store.look.dim)
            }
            Section("Its Licence") {
                Text(Self.licence)
                    .font(.system(size: 13, design: store.look.design))
                    .foregroundStyle(store.look.dim)
                    .textSelection(.enabled)
            }
        }
    }

    static let licence = """
    MIT License

    Copyright (c) 2026 kromossomo

    Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated \
    documentation files (the "Software"), to deal in the Software without restriction, including without limitation the \
    rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to permit \
    persons to whom the Software is furnished to do so, subject to the following conditions:

    The above copyright notice and this permission notice shall be included in all copies or substantial portions of the \
    Software.

    THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE \
    WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR \
    COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR \
    OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
    """
}
