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
        ConsoleSplit(isNew ? "Add a Game" : live.title, game: isNew ? nil : game.id, parts: parts) {
            Button("Save") {
                store.commit(game, coverData: newCover, removeCover: removeCover && newCover == nil)
                store.setEarlier(game.id, hours: PlayText.typed(hours))
                dismiss()
            }
            .disabled(game.title.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .onAppear {
            guard !hoursLoaded else { return }
            hoursLoaded = true
            if let before = store.play.earlier[game.id], before > 0 {
                hours = PlayText.number(before / 3600).replacingOccurrences(of: ",", with: "")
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
        .consoleQuestion("Delete \(game.title)?", isPresented: $askDelete,
                         message: game.hosted == nil ? nil : "This removes its card. The game and its saves stay under Settings › Storage.",
                         answers: [ConsoleAnswer("Delete", role: .destructive) {
                             store.delete(game.id)
                             dismiss()
                         }])
    }

    private var parts: [ConsolePart] {
        var list = [
            ConsolePart("Information") { information },
            ConsolePart("Cover and Art") {
                cover
                if !isNew { artSection }
            },
            ConsolePart("Playtime") { timeSection }
        ]
        if let stored = store.host?.stored.first(where: { $0.key == game.hosted }) {
            list.append(ConsolePart("Stored Game") {
                Section {
                    LabeledContent("Version", value: stored.version)
                    NavigationLink("Update, Saves and Memory") { HostedGamePage(picked: stored) }
                }
            })
        }
        return list
    }

    @ViewBuilder private var information: some View {
        Section {
            LabeledContent("Name") { TextField("The game's name", text: $game.title).foregroundStyle(store.look.ink) }
            if game.hosted != nil {
                LabeledContent("Opens", value: "The copy stored inside")
            } else {
                LabeledContent("Opens") {
                    TextField("URL scheme, like hades2://", text: $game.link)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .foregroundStyle(store.look.ink)
                }
                Button("Test It") { store.test(game.link) }
                    .disabled(game.link.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        if !isNew {
            Section { Button("Delete This Game", role: .destructive) { askDelete = true } }
        }
    }

    private var cover: some View {
        Section {
            preview
            PhotosPicker(selection: $photo, matching: .images) { Text("Choose a Photo") }
            if hasCover {
                Button("Remove the Photo", role: .destructive) {
                    newCover = nil
                    newPreview = nil
                    removeCover = true
                }
            }
        } footer: {
            Text("Photos are kept at full resolution, and smart crop keeps faces and the important part in view in every card shape.")
        }
    }

    private var hasCover: Bool { newCover != nil || (game.cover != nil && !removeCover) }

    private var timeSection: some View {
        Section {
            LabeledContent("Hours Already Played") {
                TextField("0", text: $hours)
                    .keyboardType(.decimalPad)
                    .foregroundStyle(store.look.ink)
                    .frame(width: 90)
            }
            if !isNew {
                if let name = live.folderName, live.folder != nil {
                    LabeledContent("Its Folder", value: name)
                    Button("Forget Its Folder", role: .destructive) { store.unlinkFolder(game.id) }
                } else {
                    Button("Choose Its Folder in Files") {
                        let s = store
                        let id = game.id
                        s.pickFolder { s.linkFolder($0, to: id) }
                    }
                }
            }
        } footer: {
            Text(isNew ? "Hours from before the launcher kept time are added to its total."
                       : "Hours from before the launcher kept time are added to its total. Choosing the game's folder, under On My iPhone, lets trophies read its save files.")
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
                        VStack(spacing: 8) {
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
                                .font(.system(size: 13, design: store.look.design))
                                .foregroundStyle(store.look.dim)
                        }
                    }
                }
                .padding(.vertical, 8)
                .padding(.horizontal, Console.edge)
            }
            .padding(.horizontal, -Console.edge)
            if store.hasGridKey {
                NavigationLink {
                    ArtSourcePicker(gameID: game.id, title: live.title)
                } label: {
                    LabeledContent("Art Is For") {
                        Text(live.artSourceName ?? (store.artMatches[game.id] != nil ? "Pick the game" : "Matched by name"))
                            .foregroundStyle(store.artMatches[game.id] != nil ? store.look.warn : store.look.dim)
                            .lineLimit(1)
                    }
                }
            }
            Button {
                Task { _ = await store.findArt(for: game.id) }
            } label: {
                HStack {
                    Text("Find Art Online")
                    Spacer()
                    if working { ProgressView() }
                }
            }
            .disabled(working)
            if live.art != nil {
                Button("Remove Art Found Online", role: .destructive) { store.clearArt(for: game.id) }
            }
        } header: {
            Text("Art for each card shape")
        } footer: {
            Text(store.artNotes[game.id] ?? "Press and hold a picture to frame it or try another one. Steam games work right away; a free SteamGridDB key covers the rest, under Settings › Games › Game Art.")
        }
    }

    @ViewBuilder private var preview: some View {
        let ratio = store.shownShape.ratio
        let height = min(150, 270 / ratio)   // wide shapes stay inside the page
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
        let look = store.look
        let current = store.games.first { $0.id == gameID }?.artSource
        ConsolePage("Which Game?", game: gameID) {
            Section {
                LabeledContent("Name") {
                    TextField("Game name", text: $query)
                        .submitLabel(.search)
                        .autocorrectionDisabled()
                        .foregroundStyle(look.ink)
                        .onSubmit { Task { await search() } }
                }
            } footer: {
                Text("Pick your exact version so the art matches it. The year tells an original from a remake.")
            }
            Section {
                if searching {
                    ProgressView()
                } else if results.isEmpty {
                    Text("No games found. Try another name.")
                        .foregroundStyle(look.dim)
                }
                ForEach(results) { match in
                    ConsoleTick(match.name, note: match.year.map { String($0) }, on: current == match.id) {
                        let s = store
                        let id = gameID
                        Task { await s.useArtSource(match, for: id) }
                        dismiss()
                    }
                }
            }
            if current != nil {
                Section {
                    Button("Go Back to Matching by Name") {
                        store.clearArtSource(for: gameID)
                        dismiss()
                    }
                }
            }
        }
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
