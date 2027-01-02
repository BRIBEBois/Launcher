import SwiftUI
import UniformTypeIdentifiers

/// A backup of saves that was picked, with what's in it.
struct SaveBackup: Identifiable {
    var url: URL
    var manifest: SaveManifest
    var id: String { url.path }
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
        ConsoleSplit(game.title, game: store.games.first { $0.hosted == game.key }?.id, parts: [
            ConsolePart("Game") { general },
            ConsolePart("Saved Data") { saves },
            ConsolePart("Files") { files },
            ConsolePart("Memory") { memory }
        ])
        .onAppear {
            why = store.host?.wholeApp(game.key)
            whole = why != nil
            lookForUndo()
        }
        .onChange(of: store.busy) { _, _ in lookForUndo() }
        .task {
            guard let root = try? store.host?.saves(for: game.key) else { return }
            folder = root
            plan = await Task.detached { try? SaveArchive.plan(root) }.value
        }
        .consoleQuestion("Put back the earlier saves?", isPresented: $undoing, message: "The saves that are there now are kept as a copy first.",
                         answers: [ConsoleAnswer("Put Them Back", role: .destructive) {
                             let s = store
                             let now = game
                             Task { await s.undoSaves(now) }
                         }])
        .consoleQuestion("Remove \(game.title)?", isPresented: $asking,
                         message: "With its saves kept, adding the game again picks up where you left off.",
                         answers: [ConsoleAnswer("Remove the Game, Keep Its Saves") { remove(saves: false) },
                                   ConsoleAnswer("Remove the Game and Its Saves", role: .destructive) { remove(saves: true) }])
    }

    @ViewBuilder private var general: some View {
        Section {
            LabeledContent("Version", value: game.version)
            Button("Update") {
                let s = store
                let old = game
                FilePicker.shared.pickInPlace([UTType(filenameExtension: "ipa") ?? .data, .data]) { url in
                    Task { await s.updateInside(old, with: url) }
                }
            }
            .disabled(game.running || store.busy != nil)
            if !store.games.contains(where: { $0.hosted == game.key }) {
                Button("Add Its Card Back") { store.card(for: game) }
            }
        } footer: {
            Text(game.running ? "Close the game before you update it."
                 : "Pick the new version's IPA. It doesn't have to be signed first. The saves are backed up before anything changes, and your playtime and card stay.")
        }
        Section {
            Button("Remove This Game", role: .destructive) { asking = true }.disabled(game.running)
        } footer: {
            if game.running { Text("Close the game first.") }
        }
    }

    @ViewBuilder private var saves: some View {
        Section {
            Button("Add Saves") {
                let s = store
                let now = game
                FilePicker.shared.pick([.zip, .data]) { url in Task { await s.addSaves(url, to: now) } }
            }
            .disabled(game.running || store.busy != nil)
            if undo {
                Button("Put Back the Earlier Saves") { undoing = true }.disabled(game.running)
            }
        } header: {
            Text("Saves from another copy")
        } footer: {
            Text("Played \(game.title) somewhere else? Open it here once first. Then in Files, hold the folder with the saves, tap Compress, and pick that zip here. The saves it has now are kept.")
        }
        if let plan {
            Section {
                LabeledContent("Saves and Settings", value: "\(plan.files.count) files, " + size(plan.bytes))
                ForEach(plan.leftOut, id: \.path) { item in
                    LabeledContent(item.path, value: size(item.bytes)).font(.system(size: 14, design: store.look.design))
                }
            } header: {
                Text("What a backup takes")
            } footer: {
                if !plan.leftOut.isEmpty { Text("The items listed are big game files, so backups leave them out.") }
            }
        }
    }

    private var files: some View {
        Section {
            if let folder {
                LabeledContent("Folder", value: folder.pathComponents.suffix(2).joined(separator: " › "))
                Button("Open It in Files") {
                    if let link = GameFolders.link(folder) { UIApplication.shared.open(link) }
                }
            }
        } footer: {
            Text(folderNote)
        }
    }

    private var memory: some View {
        Section {
            Toggle("Give It the Whole App", isOn: $whole)
                .onChange(of: whole) { _, on in
                    guard on != (why != nil) else { return }
                    store.host?.setWholeApp(game.key, on)
                    why = store.host?.wholeApp(game.key)
                }
        } footer: {
            Text(wholeNote)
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
    let backup: SaveBackup
    @State private var picked: SaveManifest.Item? = nil

    var body: some View {
        ConsolePage("Put Saves Back") {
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
        .consoleQuestion("Replace \(picked?.title ?? "the game")'s saves?", isPresented: Binding(get: { picked != nil }, set: { if !$0 { picked = nil } }),
                         message: "The saves that are there now are kept as a copy first.",
                         answers: picked.map { item in
                             [ConsoleAnswer("Replace Them", role: .destructive) {
                                 let s = store
                                 let url = backup.url
                                 dismiss()
                                 Task { await s.restoreSaves(item, from: url) }
                             }]
                         } ?? [])
    }
}
