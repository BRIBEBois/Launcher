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
    var body: some View {
        NavigationStack { RecordingsPage() }
    }
}

/// Everything that's been recorded, sorted by game.
struct RecordingsPage: View {
    @EnvironmentObject var store: AppStore
    @State private var films: [GameRecording] = []
    @State private var looked = false
    @State private var removing: GameRecording? = nil

    var body: some View {
        VStack(spacing: 0) {
            ConsoleHeader(title: "Media Gallery") { EmptyView() }
            if looked && films.isEmpty { empty } else { gallery }
        }
        .consoleScreen()
        .navigationDestination(for: GameRecording.self) { film in
            RecordingPage(film: film, title: title(film)) { reload() }
        }
        .onAppear { reload() }
        .consoleQuestion("Delete this recording?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                         message: "A copy you saved to Photos stays there.",
                         answers: removing.map { film in
                             [ConsoleAnswer("Delete", role: .destructive) {
                                 try? film.remove()
                                 reload()
                             }]
                         } ?? [])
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
        VStack(spacing: 10) {
            Text("No recordings yet")
                .font(.system(size: 22, weight: .light, design: store.look.design))
            Text("In a game, tap the small house, then Record. Open the menu again and tap Stop when you're done.")
                .font(.system(size: 16, design: store.look.design))
                .foregroundStyle(store.look.dim)
                .multilineTextAlignment(.center)
        }
        .padding(32)
        .frame(maxWidth: 440, maxHeight: .infinity)
    }

    private var gallery: some View {
        let look = store.look
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                ForEach(RecordingShelf.sort(films, names: names)) { shelf in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(shelf.title)
                            .font(.system(size: 18, design: look.design))
                            .accessibilityAddTraits(.isHeader)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 156, maximum: 240), spacing: 14, alignment: .topLeading)],
                                  alignment: .leading, spacing: 18) {
                            ForEach(shelf.films) { film in
                                NavigationLink(value: film) { RecordingRow(film: film) }
                                    .buttonStyle(ConsoleCardButton(radius: 8))
                                    .contextMenu {
                                        Button("Delete", role: .destructive) { removing = film }
                                    }
                            }
                        }
                    }
                }
                Text("They take up \(ByteCountFormatter.string(fromByteCount: films.reduce(0) { $0 + $1.size }, countStyle: .file)). Recordings are kept inside Launcher 2, so save the ones you love to Photos too.")
                    .font(.system(size: 13, design: look.design))
                    .foregroundStyle(look.dim)
            }
            .padding(.horizontal, Console.edge)
            .padding(.top, 10)
            .padding(.bottom, 36)
        }
        .scrollEdgeEffectHidden(true, for: .all)
    }
}

/// One recording in the gallery: a picture from it, how long it is, and when it was made.
struct RecordingRow: View {
    @EnvironmentObject var store: AppStore
    let film: GameRecording
    @State private var picture: UIImage? = nil
    @State private var length: Double? = nil

    var body: some View {
        let look = store.look
        VStack(alignment: .leading, spacing: 7) {
            Color.black
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    if let picture { Image(uiImage: picture).resizable().scaledToFill() }
                }
                .overlay(alignment: .bottomTrailing) {
                    if let length {
                        Text(RecordingRow.clock(length))
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(Color.black.opacity(0.7)))
                            .padding(6)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(film.began, format: .dateTime.month().day().hour().minute())
                .font(.system(size: 14, design: look.design))
                .foregroundStyle(look.ink)
            Text(film.sizeText)
                .font(.system(size: 13, design: look.design))
                .foregroundStyle(look.dim)
                .padding(.top, -4)
        }
        .lineLimit(1)
        .contentShape(Rectangle())
        .task(id: film.changed) { await load() }
    }

    static func clock(_ seconds: Double) -> String {
        Duration.seconds(max(0, seconds.rounded())).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
    }

    private func load() async {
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
        ConsolePage(title) {
            Section {
                RecordingPlayer(player: player)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            } footer: {
                Text(film.began.formatted(date: .long, time: .shortened) + " · " + film.sizeText)
            }
            Section {
                Button(saving ? "Saving…" : "Save to Photos") { save() }
                    .disabled(saving)
                ShareLink(item: film.url) { Text("Share") }
                Button("Turn the Video") { turn() }
                Button("Delete", role: .destructive) { removing = true }
            } footer: {
                if let said { Text(said) }
            }
        }
        .onAppear {
            // Heard even with the ringer switched off, like any video
            try? AVAudioSession.sharedInstance().setCategory(.playback)
        }
        .onDisappear {
            player.pause()
            try? AVAudioSession.sharedInstance().setCategory(.ambient)
        }
        .consoleQuestion("Delete this recording?", isPresented: $removing, message: "A copy you saved to Photos stays there.",
                         answers: [ConsoleAnswer("Delete", role: .destructive) {
                             player.replaceCurrentItem(with: nil)
                             do {
                                 try film.remove()
                                 changed()
                                 dismiss()
                             } catch { said = "It couldn't be deleted. " + error.localizedDescription }
                         }])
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
