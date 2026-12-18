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
                TextField("URL scheme, like hades2://", text: $game.link)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Test it") { store.test(game.link) }
                    .disabled(game.link.trimmingCharacters(in: .whitespaces).isEmpty)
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
            if !isNew {
                Section {
                    Button("Delete this game", role: .destructive) { askDelete = true }
                }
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
        }
    }

    private var hasCover: Bool { newCover != nil || (game.cover != nil && !removeCover) }

    private var withoutCover: Game {
        var g = game
        g.cover = nil
        return g
    }

    @ViewBuilder private var preview: some View {
        let ratio = store.settings.shape.ratio
        let size = CGSize(width: 150 * ratio, height: 150)
        if let picked = newPreview {
            Image(uiImage: picked)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: store.look.radius, style: .continuous))
        } else {
            CoverCard(game: removeCover ? withoutCover : game, size: size)
        }
    }
}

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var exported: URL? = nil

    var body: some View {
        NavigationStack {
            Form {
                Section("Look") {
                    ForEach(Look.all) { look in
                        Button {
                            store.apply(look)
                        } label: {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(look.bg)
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
                }
                Section("Cards") {
                    Picker("Shape", selection: $store.settings.shape) {
                        ForEach(CardShape.allCases) { shape in
                            Text(shape.label).tag(shape)
                        }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Smart crop", isOn: $store.settings.smartCrop)
                    ColorPicker("Accent colour", selection: accent, supportsOpacity: false)
                    Toggle("Haptics", isOn: $store.settings.haptics)
                }
                Section("Top bar") {
                    TextField("Title", text: $store.settings.header)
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
                    Text("Importing replaces the games in Launcher 2. Backups work in both this app and your old launcher. You can also share a backup file to Launcher 2 from the Files app.")
                }
                Section {
                    Text("Launcher 2 · version 1.2").foregroundStyle(Color.secondary)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var accent: Binding<Color> {
        Binding(get: { store.accent }, set: { store.settings.accent = $0.hexString })
    }
}
