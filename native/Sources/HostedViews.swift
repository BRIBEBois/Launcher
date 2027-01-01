import SwiftUI
import UniformTypeIdentifiers

/// Settings › Games stored inside: adding games, what's stored, copies of saves, and the engine's setup.
struct HostedPage: View {
    @EnvironmentObject var store: AppStore
    @State private var games: [HostedGame] = []
    @State private var restoring: Backup? = nil
    @State private var askFolder = false

    struct Backup: Identifiable {
        var url: URL
        var manifest: SaveManifest
        var id: String { url.path }
    }

    var body: some View {
        Form {
            let needs = store.host?.needs() ?? []
            if !needs.isEmpty {
                Section("Set up first") {
                    ForEach(needs) { need in
                        VStack(alignment: .leading, spacing: 3) {
                            Label(need.title, systemImage: "exclamationmark.triangle").foregroundStyle(Color.orange)
                            Text(need.detail).font(.footnote).foregroundStyle(Color.secondary)
                        }
                    }
                }
            }
            savesSection
            Section {
                ForEach(games) { game in
                    NavigationLink {
                        HostedGamePage(picked: game)
                    } label: {
                        Text(game.title)
                    }
                }
                Button {
                    pickGame()
                } label: {
                    Label("Add a game from its IPA", systemImage: "plus")
                }
            } header: {
                Text("Games")
            } footer: {
                Text(store.settings.saveFolder == nil
                     ? "Back up your saves outside Launcher 2 once you play for real. Deleting Launcher 2 deletes the games and saves inside it."
                     : "The installed copy of a game stays on your phone and keeps its own saves. Delete it only once this one has played well for a while.")
            }
            if let host = store.host {
                Section("How games run") { host.setupPages() }
            }
        }
        .navigationTitle("Games stored inside")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { reload() }
        .onChange(of: store.busy) { _, _ in reload() }
        .overlay {
            if let text = store.busy { BusyView(text: text) } else if let text = store.toast { ToastView(text: text) }
        }
        .sheet(item: $restoring) { backup in
            RestorePage(backup: backup).environmentObject(store)
        }
    }

    /// The picker can't open while the question is still sliding away.
    private func afterDialog(_ work: @escaping @MainActor () -> Void) {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            work()
        }
    }

    private func pickGame() {
        let s = store
        FilePicker.shared.pickInPlace([UTType(filenameExtension: "ipa") ?? .data, .data]) { url in
            Task {
                await s.addInside(url)
                if FilePicker.inPlace, s.settings.saveFolder == nil, s.host?.stored.isEmpty == false { askFolder = true }
            }
        }
    }

    private func pickSaveFolder() {
        let s = store
        s.pickFolder { s.setSaveFolder($0) }
    }

    private var savesSection: some View {
        Section {
            if FilePicker.inPlace {
                Button {
                    askFolder = true
                } label: {
                    LabeledContent {
                        Text(store.settings.saveFolderName ?? "Choose")
                            .foregroundStyle(store.settings.saveFolder == nil ? Color.orange : Color.secondary)
                    } label: {
                        Label("Copies of saves go to", systemImage: "folder")
                    }
                }
                .alert("Where should copies of your saves go?", isPresented: $askFolder) {
                    Button("Choose a folder") { afterDialog { pickSaveFolder() } }
                    Button("Not now", role: .cancel) {}
                } message: {
                    Text("Open a folder in iCloud Drive, or make a new one there, then tap Open at the top. Files look grey because this step only takes a folder.")
                }
            }
            if let at = store.settings.savesKept {
                LabeledContent("Last copy", value: Date(timeIntervalSince1970: at).formatted(date: .abbreviated, time: .shortened))
            }
            Button {
                Task { await store.shareSaves() }
            } label: {
                Label("Back up every save now", systemImage: "square.and.arrow.up.on.square")
            }
            .disabled(games.isEmpty)
            Button {
                FilePicker.shared.pick([.zip, .data]) { url in open(url) }
            } label: {
                Label("Put saves back from a backup", systemImage: "arrow.uturn.backward")
            }
        } header: {
            Text("Saves")
        } footer: {
            Text(FilePicker.inPlace
                 ? "After every game a copy of all saves goes to that folder, so they're safe if Launcher 2 is ever deleted. A folder in iCloud Drive is best. It's an ordinary zip that you can open in Files."
                 : "Pick Save to Files when the share sheet opens, so your saves are safe if Launcher 2 is ever deleted. Copies can't go out by themselves, because iPhone doesn't let this copy of Launcher 2 open folders.")
        }
    }

    private func reload() { games = store.host?.stored ?? [] }

    private func open(_ url: URL) {
        Task {
            let result = await Task.detached(priority: .userInitiated) { Result { try SaveArchive.check(url) } }.value
            switch result {
            case .success(let manifest): restoring = Backup(url: url, manifest: manifest)
            case .failure(let error): store.show(error.localizedDescription, seconds: 9)
            }
        }
    }
}

/// One game inside.
struct HostedGamePage: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let picked: HostedGame
    @State private var whole = false
    @State private var why: WholeApps.Why? = nil
    @State private var undo = false
    @State private var plan: SaveArchive.Plan? = nil
    @State private var folder: URL? = nil
    @State private var asking = false
    @State private var undoing = false

    /// The game as it is now, since an update changes its version.
    private var game: HostedGame { store.host?.stored.first { $0.key == picked.key } ?? picked }

    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: game.version)
                Button {
                    let s = store
                    let old = game
                    FilePicker.shared.pickInPlace([UTType(filenameExtension: "ipa") ?? .data, .data]) { url in
                        Task { await s.updateInside(old, with: url) }
                    }
                } label: {
                    Label("Update", systemImage: "arrow.down.circle")
                }
                .disabled(game.running || store.busy != nil)
                if !store.games.contains(where: { $0.hosted == game.key }) {
                    Button("Add its card back") { store.card(for: game) }
                }
            } footer: {
                Text(game.running ? "Close the game before you update it."
                     : "Pick the new version's IPA. It doesn't have to be signed first. The saves are backed up before anything changes, and your playtime and card stay.")
            }
            Section {
                Button {
                    let s = store
                    let now = game
                    FilePicker.shared.pick([.zip, .data]) { url in Task { await s.addSaves(url, to: now) } }
                } label: {
                    Label("Add saves", systemImage: "square.and.arrow.down")
                }
                .disabled(game.running || store.busy != nil)
                if undo {
                    Button("Put back the earlier saves") { undoing = true }.disabled(game.running)
                }
            } header: {
                Text("Saves from another copy")
            } footer: {
                Text("Played \(game.title) somewhere else? Open it here once first. Then in Files, hold the folder with the saves, tap Compress, and pick that zip here. The saves it has now are kept.")
            }
            if let folder {
                Section {
                    LabeledContent("Folder", value: folder.pathComponents.suffix(2).joined(separator: " › "))
                    Button {
                        if let link = GameFolders.link(folder) { UIApplication.shared.open(link) }
                    } label: {
                        Label("Open it in Files", systemImage: "folder")
                    }
                } header: {
                    Text("Its files")
                } footer: {
                    Text(folderNote)
                }
            }
            Section {
                Toggle("Give it the whole app", isOn: $whole)
                    .onChange(of: whole) { _, on in
                        guard on != (why != nil) else { return }
                        store.host?.setWholeApp(game.key, on)
                        why = store.host?.wholeApp(game.key)
                    }
            } footer: {
                Text(wholeNote)
            }
            if let plan {
                Section {
                    LabeledContent("Saves and settings", value: "\(plan.files.count) files, " + size(plan.bytes))
                    ForEach(plan.leftOut, id: \.path) { item in
                        LabeledContent(item.path, value: size(item.bytes)).font(.footnote)
                    }
                } header: {
                    Text("What a backup takes")
                } footer: {
                    if !plan.leftOut.isEmpty { Text("The items listed are big game files, so backups leave them out.") }
                }
            }
            Section {
                Button("Remove this game", role: .destructive) { asking = true }.disabled(game.running)
            } footer: {
                if game.running { Text("Close the game first.") }
            }
        }
        .navigationTitle(game.title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            why = store.host?.wholeApp(game.key)
            whole = why != nil
            lookForUndo()
        }
        .onChange(of: store.busy) { _, _ in lookForUndo() }
        .overlay {
            if let text = store.busy { BusyView(text: text) } else if let text = store.toast { ToastView(text: text) }
        }
        .confirmationDialog("Put back the earlier saves?", isPresented: $undoing, titleVisibility: .visible) {
            Button("Put them back", role: .destructive) {
                let s = store
                let now = game
                Task { await s.undoSaves(now) }
            }
        } message: {
            Text("The saves that are there now are kept as a copy first.")
        }
        .task {
            guard let root = try? store.host?.saves(for: game.key) else { return }
            folder = root
            plan = await Task.detached { try? SaveArchive.plan(root) }.value
        }
        .confirmationDialog("Remove \(game.title)?", isPresented: $asking, titleVisibility: .visible) {
            Button("Remove the game, keep its saves") { remove(saves: false) }
            Button("Remove the game and its saves", role: .destructive) { remove(saves: true) }
        } message: {
            Text("With its saves kept, adding the game again picks up where you left off.")
        }
    }

    private var folderNote: String {
        let card = store.games.first { $0.hosted == game.key }
        return GameFolders.note(game.title, came: (UserDefaults.standard.dictionary(forKey: AppStore.cameKey)?[game.key] as? NSNumber)?.doubleValue,
                                last: (card?.played ?? 0) / 1000, played: card.map { store.play.total($0.id) } ?? 0)
    }

    private var wholeNote: String {
        let what = "Launcher 2 closes itself and becomes the game, and opens again when you next tap it."
        switch why {
        case .known: return "On by itself, because \(game.title) needs more memory than it gets beside the launcher. \(what)"
        case .ranOut: return "On by itself, because \(game.title) ran out of memory beside the launcher. \(what)"
        default: return "Gives the game more memory. It turns on by itself for a game that needs it. \(what)"
        }
    }

    private func lookForUndo() { undo = FileManager.default.fileExists(atPath: store.beforeUpdate(picked.key).path) }

    private func size(_ bytes: Int) -> String { ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }

    private func remove(saves: Bool) {
        let s = store
        Task {
            await s.keepSaves()
            do {
                try s.host?.remove(game.key, saves: saves)
                s.games.removeAll { $0.hosted == game.key }
                dismiss()
            } catch { s.show("Couldn't remove \(game.title). \(error.localizedDescription)", seconds: 8) }
        }
    }
}

/// Picks which game's saves to put back.
struct RestorePage: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let backup: HostedPage.Backup
    @State private var picked: SaveManifest.Item? = nil

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(backup.manifest.games) { item in
                        let inside = store.host?.stored.contains { $0.bundle == item.bundle } ?? false
                        Button {
                            picked = item
                        } label: {
                            LabeledContent(item.title, value: inside ? "\(item.files) files" : "Add the game first")
                        }
                        .disabled(!inside || item.files == 0)
                    }
                } header: {
                    Text("From " + Date(timeIntervalSince1970: backup.manifest.made).formatted(date: .abbreviated, time: .shortened))
                } footer: {
                    Text("Every file in this backup was checked. Saves are put back one game at a time.")
                }
            }
            .navigationTitle("Put saves back")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .confirmationDialog("Replace \(picked?.title ?? "the game")'s saves?", isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }),
                                titleVisibility: .visible, presenting: picked) { item in
                Button("Replace them", role: .destructive) {
                    let s = store
                    let url = backup.url
                    dismiss()
                    Task { await s.restoreSaves(item, from: url) }
                }
            } message: { _ in
                Text("The saves that are there now are kept as a copy first.")
            }
        }
    }
}
