import SwiftUI
import PhotosUI
import UniformTypeIdentifiers

// MARK: - Game options

struct GameEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State var game: Game
    let isNew: Bool
    var embedded = false
    @State private var photo: PhotosPickerItem? = nil
    @State private var newCover: Data? = nil
    @State private var newPreview: UIImage? = nil
    @State private var removeCover = false
    @State private var askDelete = false
    @State private var hours = ""            // played before the launcher kept time
    @State private var hoursLoaded = false

    init(game: Game, isNew: Bool, embedded: Bool = false) {
        _game = State(initialValue: game)
        self.isNew = isNew
        self.embedded = embedded
    }

    var body: some View {
        if embedded {
            form
        } else {
            NavigationStack { form }
        }
    }

    private var form: some View {
        Form {
            Section {
                HStack {
                    Spacer()
                    preview
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }
            Section("Game") {
                TextField("Name", text: $game.title)
                if game.hosted != nil {
                    LabeledContent("Opens", value: "The copy stored inside")
                } else {
                    TextField("URL scheme, like hades2://", text: $game.link)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button("Test it") { store.test(game.link) }
                        .disabled(game.link.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            Section {
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Choose a photo", systemImage: "photo")
                }
                if hasCover {
                    Button("Remove the photo", role: .destructive) {
                        newCover = nil
                        newPreview = nil
                        removeCover = true
                    }
                }
            } header: {
                Text("Cover")
            } footer: {
                Text("Photos are kept at full resolution, and smart crop keeps faces and the important part in view in every card shape.")
            }
            timeSection
            if !isNew {
                artSection
                Section {
                    Button("Delete this game", role: .destructive) { askDelete = true }
                }
            }
        }
        .onAppear {
            guard !hoursLoaded else { return }
            hoursLoaded = true
            if let before = store.play.earlier[game.id], before > 0 {
                hours = PlayText.number(before / 3600).replacingOccurrences(of: ",", with: "")
            }
        }
        .navigationTitle(isNew ? "Add a game" : "Game options")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                if !embedded {
                    Button("Cancel") { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") {
                    store.commit(game, coverData: newCover, removeCover: removeCover && newCover == nil)
                    store.setEarlier(game.id, hours: PlayText.typed(hours))
                    dismiss()
                }
                .disabled(game.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    newCover = data
                    removeCover = false
                    newPreview = ImageKit.downsample(data, maxPixel: 900).map { UIImage(cgImage: $0) }
                }
            }
        }
        .confirmationDialog("Delete \(game.title)?", isPresented: $askDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete(game.id)
                dismiss()
            }
        } message: {
            if game.hosted != nil { Text("This removes its card. The game and its saves stay under Settings › Games stored inside.") }
        }
    }

    private var hasCover: Bool { newCover != nil || (game.cover != nil && !removeCover) }

    private var timeSection: some View {
        Section {
            HStack {
                Text("Hours already played")
                Spacer()
                TextField("0", text: $hours)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 80)
            }
            if !isNew {
                if let name = live.folderName, live.folder != nil {
                    HStack {
                        Label(name, systemImage: "folder")
                            .lineLimit(1)
                        Spacer()
                        Button("Forget", role: .destructive) { store.unlinkFolder(game.id) }
                            .buttonStyle(.borderless)
                    }
                } else {
                    Button {
                        let s = store
                        let id = game.id
                        s.pickFolder { s.linkFolder($0, to: id) }
                    } label: {
                        Label("Choose its folder in Files", systemImage: "folder.badge.plus")
                    }
                }
            }
        } header: {
            Text("Playtime and achievements")
        } footer: {
            Text(isNew ? "Hours from before the launcher kept time are added to its total."
                       : "Hours from before the launcher kept time are added to its total. Choosing the game's folder, under On My iPhone, lets achievements read its save files.")
        }
    }

    private var withoutCover: Game {
        var g = game
        g.cover = nil
        return g
    }

    /// The game as the launcher has it now, including art found while this screen is open.
    private var live: Game { store.games.first { $0.id == game.id } ?? game }

    /// What the previews show: your edits, with the newest art.
    private var shown: Game {
        var g = removeCover ? withoutCover : game
        g.art = live.art
        return g
    }

    private var artSection: some View {
        let working = store.artWorking.contains(game.id)
        return Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 14) {
                    ForEach(CardShape.allCases) { shape in
                        VStack(spacing: 6) {
                            CoverCard(game: shown, size: CGSize(width: 76 * shape.ratio, height: 76), cardShape: shape)
                                .contextMenu {
                                    FramingMenu(gameID: game.id, shape: shape)
                                    Button("Try another picture", systemImage: "arrow.triangle.2.circlepath") {
                                        Task { await store.nextArt(for: game.id, shape: shape) }
                                    }
                                    if live.art?[shape.rawValue] != nil {
                                        Button("Use my photo instead", systemImage: "photo") {
                                            store.setArt(nil, for: game.id, shape: shape)
                                        }
                                    }
                                }
                            Text(shape.label)
                                .font(.caption)
                                .foregroundStyle(Color.secondary)
                        }
                    }
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 6)
            }
            if store.hasGridKey {
                NavigationLink {
                    ArtSourcePicker(gameID: game.id, title: live.title)
                } label: {
                    HStack {
                        Text("Art is for")
                        Spacer()
                        Text(live.artSourceName ?? (store.artMatches[game.id] != nil ? "Pick the game" : "Matched by name"))
                            .foregroundStyle(store.artMatches[game.id] != nil ? Color.orange : Color.secondary)
                            .lineLimit(1)
                    }
                }
            }
            Button {
                Task { _ = await store.findArt(for: game.id) }
            } label: {
                HStack {
                    Label("Find art online", systemImage: "sparkle.magnifyingglass")
                    Spacer()
                    if working { ProgressView() }
                }
            }
            .disabled(working)
            if live.art != nil {
                Button("Remove art found online", role: .destructive) { store.clearArt(for: game.id) }
            }
        } header: {
            Text("Art for each card shape")
        } footer: {
            Text(store.artNotes[game.id] ?? "Press and hold a picture to frame it or try another one. Steam games work right away; a free SteamGridDB key in Settings covers the rest.")
        }
    }

    @ViewBuilder private var preview: some View {
        let ratio = store.shownShape.ratio
        let height = min(150, 290 / ratio)   // wide shapes stay inside the form
        let size = CGSize(width: height * ratio, height: height)
        if let picked = newPreview {
            Image(uiImage: picked)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipShape(CardOutlineShape(outline: store.outline, radius: CardOutline.cornerRadius,
                                            circle: store.shownShape == .bubble))
        } else {
            CoverCard(game: shown, size: size)
        }
    }
}

// MARK: - Which game the art comes from

/// Lists the games on SteamGridDB with names like this one, with their years, so you can pick your version.
struct ArtSourcePicker: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let gameID: String
    @State private var query: String
    @State private var results: [ArtFinder.Match] = []
    @State private var searching = false

    init(gameID: String, title: String) {
        self.gameID = gameID
        _query = State(initialValue: title)
    }

    var body: some View {
        let current = store.games.first { $0.id == gameID }?.artSource
        List {
            Section {
                TextField("Game name", text: $query)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .onSubmit { Task { await search() } }
            } footer: {
                Text("Pick your exact version so the art matches it. The year tells an original from a remake.")
            }
            Section {
                if searching {
                    ProgressView()
                } else if results.isEmpty {
                    Text("No games found. Try another name.")
                        .foregroundStyle(Color.secondary)
                }
                ForEach(results) { match in
                    Button {
                        let s = store
                        let id = gameID
                        Task { await s.useArtSource(match, for: id) }
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(match.name)
                                    .foregroundStyle(Color.primary)
                                if let year = match.year {
                                    Text(String(year))
                                        .font(.caption)
                                        .foregroundStyle(Color.secondary)
                                }
                            }
                            Spacer()
                            if current == match.id {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    }
                }
            }
            if current != nil {
                Section {
                    Button("Go back to matching by name") {
                        store.clearArtSource(for: gameID)
                        dismiss()
                    }
                }
            }
        }
        .navigationTitle("Which game?")
        .navigationBarTitleDisplayMode(.inline)
        .task { await search() }
    }

    private func search() async {
        let key = (store.settings.gridKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        searching = true
        results = await ArtFinder.searchGames(for: query, key: key)
        searching = false
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var exported: URL? = nil
    @State private var framingNote: String? = nil
    @State private var sideways = false   // which way up the Card layout section is changing

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(Look.all) { look in
                        Button {
                            store.apply(look)
                        } label: {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(LinearGradient(colors: look.light.map { [$0.near, $0.far, look.bg] } ?? [look.bg],
                                                         startPoint: .topTrailing, endPoint: .bottomLeading))
                                    .frame(width: 34, height: 34)
                                    .overlay { Circle().fill(look.accent).frame(width: 12, height: 12) }
                                    .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.15)) }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(look.name).foregroundStyle(Color.primary)
                                    Text(look.note).font(.caption).foregroundStyle(Color.secondary)
                                }
                                Spacer()
                                if look.id == store.settings.look {
                                    Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Look")
                } footer: {
                    Text(store.look.backdrop == .scene
                         ? "A look changes the colours, background and font. Your cards keep their shape, size and spacing. "
                            + "This one finds each game's art online: Steam games work without a key, and a free SteamGridDB key covers the rest."
                         : "A look changes the colours, background and font. Your cards keep their shape, size and spacing.")
                }
                carouselSection
                layoutSection
                Section("Cards") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(CardOutline.allCases) { outline in
                                outlineChip(outline)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    Text(store.outline.note)
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                    Toggle("Smart crop", isOn: $store.settings.smartCrop)
                    Button {
                        framingNote = "Working on it…"
                        Task { framingNote = await store.optimizeFraming(everyShape: true, pickShape: false) }
                    } label: {
                        Label("Optimise framing for every game", systemImage: "wand.and.stars")
                    }
                    if let framingNote {
                        Text(framingNote)
                            .font(.footnote)
                            .foregroundStyle(Color.secondary)
                    }
                    ColorPicker("Accent colour", selection: accent, supportsOpacity: false)
                    Toggle("Haptics", isOn: $store.settings.haptics)
                }
                Section("Top bar") {
                    TextField("Title", text: $store.settings.header)
                }
                Section("Playtime and achievements") {
                    NavigationLink {
                        FocusGuide()
                    } label: {
                        HStack {
                            Label("Exact timing", systemImage: "timer")
                            Spacer()
                            Text(store.play.focusWorks ? "On" : "Set up")
                                .foregroundStyle(store.play.focusWorks ? Color.secondary : Color.orange)
                        }
                    }
                    Toggle("Pop up when an achievement unlocks", isOn: pops)
                }
                if store.host != nil {
                    Section {
                        NavigationLink {
                            HostedPage()
                        } label: {
                            Label("Games stored inside", systemImage: "shippingbox")
                        }
                    }
                }
                Section("Games") {
                    ForEach(store.games) { game in
                        NavigationLink {
                            GameEditor(game: game, isNew: false, embedded: true)
                        } label: {
                            Text(game.title)
                        }
                    }
                    .onMove { from, to in store.games.move(fromOffsets: from, toOffset: to) }
                    .onDelete { offsets in
                        for i in offsets.sorted(by: >) { store.delete(store.games[i].id) }
                    }
                    NavigationLink {
                        GameEditor(game: Game(), isNew: true, embedded: true)
                    } label: {
                        Label("Add a game", systemImage: "plus")
                    }
                }
                Section {
                    SecureField("SteamGridDB key (optional)", text: gridKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Link(destination: URL(string: "https://www.steamgriddb.com/profile/preferences/api")!) {
                        Label("Get a free SteamGridDB key", systemImage: "key")
                    }
                    Button {
                        Task { _ = await store.findArtForEveryGame() }
                    } label: {
                        HStack {
                            Label("Find art for every game", systemImage: "sparkle.magnifyingglass")
                            Spacer()
                            if !store.artWorking.isEmpty { ProgressView() }
                        }
                    }
                    .disabled(!store.artWorking.isEmpty || store.games.isEmpty)
                    if let progress = store.artProgress {
                        Text(progress)
                            .font(.footnote)
                            .foregroundStyle(Color.secondary)
                    }
                } header: {
                    Text("Game art")
                } footer: {
                    Text("Finds art made for each card shape. Steam games work without a key; a free SteamGridDB key covers everything else.")
                }
                Section {
                    Button {
                        let s = store
                        let close = dismiss
                        FilePicker.shared.pick([UTType.json, UTType.item]) { url in
                            Task { @MainActor in
                                try? await Task.sleep(nanoseconds: 450_000_000)   // let the picker finish closing
                                close()
                                await s.importBackup(from: url, removeAfter: true)
                            }
                        }
                    } label: {
                        Label("Import a backup file", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        Task { exported = await store.exportBackup() }
                    } label: {
                        Label("Make a backup", systemImage: "doc.badge.plus")
                    }
                    if let exported {
                        ShareLink(item: exported) {
                            Label("Share the backup", systemImage: "square.and.arrow.up")
                        }
                    }
                } header: {
                    Text("Backup")
                } footer: {
                    Text("Importing replaces the games in Launcher 2. Playtime and achievements in the backup are added to what's here. Backups work in both this app and your old launcher. You can also share a backup file to Launcher 2 from the Files app.")
                }
                Section {
                    NavigationLink("Credits") { CreditsPage() }
                    Text("Launcher 2 · version 1.15").foregroundStyle(Color.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { sideways = store.wide }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    /// Which carousel, the same both ways up.
    private var carouselSection: some View {
        Section {
            Picker("Carousel", selection: carousel) {
                ForEach(CarouselStyle.allCases) { style in
                    Text(style.label).tag(style.rawValue)
                }
            }
            .pickerStyle(.segmented)
            Text(store.carousel.note)
                .font(.footnote)
                .foregroundStyle(Color.secondary)
            if store.carousel == .fan {
                Toggle("Loop round", isOn: loop)
            }
        } header: {
            Text("Carousel")
        } footer: {
            if store.carousel == .fan {
                Text(store.loopFan
                     ? "Loop round goes from the last game back to the first, so there are always games on both sides."
                     : "Loop round is off, so the first and last games have an empty side.")
            }
        }
    }

    /// The card shape, size and spacing, set separately for upright and sideways, with a preview of each.
    private var layoutSection: some View {
        Section {
            Picker("Which way up", selection: $sideways) {
                Text("Upright").tag(false)
                Text("Sideways").tag(true)
            }
            .pickerStyle(.segmented)
            CarouselPreview(wide: sideways)
                .listRowInsets(EdgeInsets(top: 10, leading: 12, bottom: 10, trailing: 12))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 16) {
                    ForEach(CardShape.allCases) { shape in
                        shapeChip(shape)
                    }
                }
                .padding(.vertical, 6)
            }
            Picker("Card size", selection: cardSize) {
                Text("Compact").tag("compact")
                Text("Standard").tag("standard")
                Text("Large").tag("large")
            }
            .pickerStyle(.segmented)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Spacing")
                    Spacer()
                    Text(spacingWord)
                        .foregroundStyle(Color.secondary)
                }
                HStack(spacing: 10) {
                    Image(systemName: "arrow.right.and.line.vertical.and.arrow.left")
                        .foregroundStyle(Color.secondary)
                    Slider(value: spread, in: 0...1)
                        .accessibilityLabel(sideways ? "Sideways spacing" : "Upright spacing")
                    Image(systemName: "arrow.left.and.line.vertical.and.arrow.right")
                        .foregroundStyle(Color.secondary)
                }
            }
            if sideways && store.sidewaysOwnCards {
                Button("Use the upright cards sideways too") { store.matchUpright() }
            }
        } header: {
            Text(sideways ? "Cards when sideways" : "Cards when upright")
        } footer: {
            Text(sideways && !store.sidewaysOwnCards
                 ? "Sideways uses the upright cards until you change something here. Then the two are set separately."
                 : "Upright and sideways each keep their own card shape, size and spacing.")
        }
    }

    /// A small picture of a card shape, to tap.
    private func shapeChip(_ shape: CardShape) -> some View {
        let on = store.shape(wide: sideways) == shape
        let width = min(64, 40 * shape.ratio)
        let chip = CardOutlineShape(outline: store.outline, radius: 5, circle: shape == .bubble)
        return Button {
            store.setShape(shape, wide: sideways)
        } label: {
            VStack(spacing: 6) {
                chip
                    .fill(on ? store.accent : Color.secondary.opacity(0.22))
                    .frame(width: width, height: width / shape.ratio)
                    .frame(width: 64, height: 44, alignment: .bottom)
                Text(shape.label)
                    .font(.caption)
                    .fontWeight(on ? .semibold : .regular)
                    .foregroundStyle(on ? Color.primary : Color.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(shape.label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// A small card in one outline, to tap.
    private func outlineChip(_ outline: CardOutline) -> some View {
        let on = store.outline == outline
        return Button {
            store.settings.outline = outline == .rounded ? nil : outline.rawValue
        } label: {
            VStack(spacing: 6) {
                CardOutlineShape(outline: outline, radius: 7)
                    .fill(on ? store.accent : Color.secondary.opacity(0.22))
                    .frame(width: 46, height: 34)
                Text(outline.label)
                    .font(.caption)
                    .fontWeight(on ? .semibold : .regular)
                    .foregroundStyle(on ? Color.primary : Color.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(outline.label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var cardSize: Binding<String> {
        Binding(get: { store.sizeName(wide: sideways) }, set: { store.setSize($0, wide: sideways) })
    }

    private var carousel: Binding<String> {
        Binding(get: { store.carousel.rawValue },
                set: { store.settings.carousel = $0 == CarouselStyle.flat.rawValue ? nil : $0 })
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

    private var pops: Binding<Bool> {
        Binding(get: { store.settings.pops == true }, set: { on in Task { await store.setPops(on) } })
    }

    private var gridKey: Binding<String> {
        Binding(get: { store.settings.gridKey ?? "" }, set: { store.settings.gridKey = $0 })
    }

    private var accent: Binding<Color> {
        Binding(get: { store.accent }, set: { store.settings.accent = $0.hexString })
    }
}

// MARK: - Credits

/// Work by other people that's in the launcher's screens. Their licence asks for this text to go with every copy.
struct CreditsPage: View {
    var body: some View {
        Form {
            Section {
                Text("The PS5 style look is adapted from PS5 Dashboard, a theme for the Steam Deck by kromossomo.")
                Link("PS5 Dashboard on GitHub", destination: URL(string: "https://github.com/kromossomom-debug/decky-ps5-dashboard")!)
                Text("It's a fan's design and isn't made or approved by Sony. PlayStation and PS5 are Sony's trademarks.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            } header: {
                Text("PS5 style")
            }
            Section("Its licence") {
                Text(Self.licence)
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .textSelection(.enabled)
            }
        }
        .navigationTitle("Credits")
        .navigationBarTitleDisplayMode(.inline)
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
