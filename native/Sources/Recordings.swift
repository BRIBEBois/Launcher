import AVKit
import Photos
import SwiftUI

// MARK: - Recorded gameplay
// Recordings come from the Record button in a game's menu (engine/LiveContainer/Tweaks/L2Recorder.m). Each one is a
// film with a small note beside it: which game, what it was called, and when it began.

struct GameRecording: Identifiable, Hashable {
    var url: URL
    var game: String          // the folder name of the game, which Game.hosted holds
    var title: String         // what the game was called then
    var began: Date
    var size: Int64
    var changed: Date         // when the file was last written, so a turned one gets a new picture
    var id: String { url.lastPathComponent }

    private struct Note: Codable {
        var game: String?
        var title: String?
        var began: Double?
        var up: String?       // iPhone's own recorder films a phone held sideways upright: the side that was really up
    }

    /// Every recording in a folder, the newest first.
    static func all(in folder: URL?) -> [GameRecording] {
        guard let folder else { return [] }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey])) ?? []
        return files.filter { $0.pathExtension.lowercased() == "mp4" }.map { file in
            var about = (try? Data(contentsOf: note(for: file))).flatMap { try? JSONDecoder().decode(Note.self, from: $0) }
            if let up = about?.up, (try? FilmTurn.set(file, quarter: up == "left" ? 1 : 3)) != nil {
                about?.up = nil
                if let done = try? JSONEncoder().encode(about) { try? done.write(to: note(for: file), options: .atomic) }
            }
            let facts = try? file.resourceValues(forKeys: [.fileSizeKey, .creationDateKey, .contentModificationDateKey])
            return GameRecording(url: file, game: about?.game ?? "", title: about?.title ?? "",
                                 began: about?.began.map(Date.init(timeIntervalSince1970:)) ?? facts?.creationDate ?? .distantPast,
                                 size: Int64(facts?.fileSize ?? 0), changed: facts?.contentModificationDate ?? .distantPast)
        }
        .sorted { $0.began > $1.began }
    }

    static func note(for film: URL) -> URL { film.deletingPathExtension().appendingPathExtension("json") }

    func remove() throws {
        try FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: Self.note(for: url))
    }

    var sizeText: String { ByteCountFormatter.string(fromByteCount: size, countStyle: .file) }
}

/// The recordings of one game.
struct RecordingShelf: Identifiable, Equatable {
    var id: String
    var title: String
    var films: [GameRecording]

    /// Sorted by game, the one recorded last first. Games go by the name they have now, if they're still there.
    static func sort(_ films: [GameRecording], names: [String: String]) -> [RecordingShelf] {
        var shelves: [RecordingShelf] = []
        for film in films {
            let key = film.game.isEmpty ? "title:" + film.title : film.game
            if let i = shelves.firstIndex(where: { $0.id == key }) {
                shelves[i].films.append(film)
            } else {
                let title = names[film.game] ?? film.title
                shelves.append(RecordingShelf(id: key, title: title.isEmpty ? "Unknown game" : title, films: [film]))
            }
        }
        return shelves
    }
}

// MARK: - The library

struct RecordingsView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var films: [GameRecording] = []
    @State private var looked = false

    var body: some View {
        NavigationStack {
            Group {
                if looked && films.isEmpty { empty } else { list }
            }
            .navigationTitle("Recordings")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: GameRecording.self) { film in
                RecordingPage(film: film, title: title(film)) { reload() }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .onAppear { reload() }
    }

    private var names: [String: String] {
        Dictionary(store.games.compactMap { game in game.hosted.map { ($0, game.title) } }, uniquingKeysWith: { first, _ in first })
    }

    private func title(_ film: GameRecording) -> String {
        let title = names[film.game] ?? film.title
        return title.isEmpty ? "Unknown game" : title
    }

    private func reload() {
        films = GameRecording.all(in: store.host?.recordings)
        looked = true
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: "film.stack")
                .font(.system(size: 44))
                .foregroundStyle(Color.secondary)
            Text("No recordings yet")
                .font(.headline)
            Text("In a game, tap the small house, then Record. Open the menu again and tap Stop when you're done.")
                .foregroundStyle(Color.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: 420, maxHeight: .infinity)
    }

    private var list: some View {
        let shelves = RecordingShelf.sort(films, names: names)
        return List {
            ForEach(shelves) { shelf in
                Section(shelf.title) {
                    ForEach(shelf.films) { film in
                        NavigationLink(value: film) { RecordingRow(film: film) }
                    }
                    .onDelete { spots in
                        for spot in spots { try? shelf.films[spot].remove() }
                        reload()
                    }
                }
            }
            Section {
            } footer: {
                Text("They take up \(ByteCountFormatter.string(fromByteCount: films.reduce(0) { $0 + $1.size }, countStyle: .file)). Recordings are kept inside Launcher 2, so save the ones you love to Photos too.")
            }
        }
    }
}

struct RecordingRow: View {
    let film: GameRecording
    @State private var picture: UIImage? = nil
    @State private var length: Double? = nil

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Color.black
                if let picture {
                    Image(uiImage: picture).resizable().scaledToFill()
                } else {
                    Image(systemName: "film").foregroundStyle(Color.white.opacity(0.5))
                }
            }
            .frame(width: 96, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(film.began, format: .dateTime.month().day().hour().minute())
                    .font(.body.weight(.medium))
                Text([length.map(RecordingRow.clock), film.sizeText].compactMap { $0 }.joined(separator: " · "))
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }
        }
        .task(id: film.changed) { await look() }
    }

    static func clock(_ seconds: Double) -> String {
        Duration.seconds(max(0, seconds.rounded())).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    private func look() async {
        let asset = AVURLAsset(url: film.url)
        if let time = try? await asset.load(.duration), time.isNumeric { length = time.seconds }
        let maker = AVAssetImageGenerator(asset: asset)
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 384, height: 384)
        let at = CMTime(seconds: min(2, (length ?? 0) / 2), preferredTimescale: 600)
        if let made = try? await maker.image(at: at) { picture = UIImage(cgImage: made.image) }
    }
}

// MARK: - One recording

struct RecordingPage: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let film: GameRecording
    let title: String
    let changed: () -> Void
    @State private var player: AVPlayer
    @State private var removing = false
    @State private var saving = false
    @State private var said: String? = nil

    init(film: GameRecording, title: String, changed: @escaping () -> Void) {
        self.film = film
        self.title = title
        self.changed = changed
        _player = State(initialValue: AVPlayer(url: film.url))
    }

    var body: some View {
        List {
            Section {
                RecordingPlayer(player: player)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .listRowInsets(EdgeInsets())
            } footer: {
                Text(film.began.formatted(date: .long, time: .shortened) + " · " + film.sizeText)
            }
            Section {
                Button { save() } label: { Label(saving ? "Saving…" : "Save to Photos", systemImage: "photo.badge.arrow.down") }
                    .disabled(saving)
                ShareLink(item: film.url) { Label("Share", systemImage: "square.and.arrow.up") }
                Button { turn() } label: { Label("Turn the video", systemImage: "rotate.right") }
                Button(role: .destructive) { removing = true } label: { Label("Delete", systemImage: "trash") }
            } footer: {
                if let said { Text(said) }
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            // Heard even with the ringer switched off, like any video
            try? AVAudioSession.sharedInstance().setCategory(.playback)
        }
        .onDisappear {
            player.pause()
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
        }
        .confirmationDialog("Delete this recording?", isPresented: $removing, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                player.replaceCurrentItem(with: nil)
                do {
                    try film.remove()
                    changed()
                    dismiss()
                } catch { said = "It couldn't be deleted. " + error.localizedDescription }
            }
        } message: {
            Text("A copy you saved to Photos stays there.")
        }
    }

    private func turn() {
        player.pause()
        do {
            try FilmTurn.set(film.url, quarter: FilmTurn.quarter(of: film.url) + 1)
            player.replaceCurrentItem(with: AVPlayerItem(url: film.url))
            said = nil
            changed()
        } catch { said = "It couldn't be turned. " + error.localizedDescription }
    }

    private func save() {
        saving = true
        said = nil
        let film = film.url
        Task {
            defer { saving = false }
            let answer = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard answer == .authorized || answer == .limited else {
                said = "Launcher 2 isn't allowed to add to Photos. You can change that in Settings › Apps › Launcher 2 One › Photos."
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: film, options: nil)
                }
                said = "Saved to Photos."
            } catch { said = "It couldn't be saved. " + error.localizedDescription }
        }
    }
}

/// iPhone's own video player, with its full-screen button.
struct RecordingPlayer: UIViewControllerRepresentable {
    let player: AVPlayer

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let made = AVPlayerViewController()
        made.player = player
        return made
    }

    func updateUIViewController(_ shown: AVPlayerViewController, context: Context) {}
}
