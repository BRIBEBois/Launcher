import SwiftUI
import UniformTypeIdentifiers

// MARK: - Main screen

struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.scenePhase) private var phase
    @State private var showSettings = false
    @State private var showAgent = false

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let wide = size.width > size.height
            ZStack {
                BackdropView()
                VStack(spacing: 0) {
                    TopBar(showSettings: $showSettings, showAgent: $showAgent)
                    Spacer(minLength: 6)
                    if store.games.isEmpty {
                        EmptyLibrary()
                    } else {
                        CarouselView(size: size)
                        InfoPanel(wide: wide)
                            .padding(.top, wide ? 2 : 14)
                    }
                    Spacer(minLength: 6)
                }
                if let game = store.launching {
                    LaunchOverlay(game: game)
                        .transition(.opacity)
                        .zIndex(2)
                }
                if let text = store.toast {
                    ToastView(text: text)
                        .zIndex(3)
                }
                if let text = store.busy {
                    BusyView(text: text)
                        .zIndex(4)
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView().environmentObject(store)
        }
        .sheet(isPresented: $showAgent) {
            AgentView().environmentObject(store)
        }
        .sheet(item: $store.editing) { game in
            GameEditor(game: game, isNew: !store.games.contains(where: { $0.id == game.id }))
                .environmentObject(store)
        }
        .onChange(of: phase) { _, now in
            if now == .active { store.cameBack() }
        }
    }
}

// MARK: - Top bar

struct TopBar: View {
    @EnvironmentObject var store: AppStore
    @Binding var showSettings: Bool
    @Binding var showAgent: Bool

    var body: some View {
        let look = store.look
        HStack(spacing: 14) {
            Text(store.settings.header.uppercased())
                .font(.system(size: 13, weight: .semibold, design: look.design))
                .tracking(2.5)
                .foregroundStyle(look.ink.opacity(0.7))
                .lineLimit(1)
            Spacer()
            TimelineView(.periodic(from: .now, by: 20)) { context in
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(size: 15, weight: .semibold, design: look.design))
                    .monospacedDigit()
                    .foregroundStyle(look.ink.opacity(0.85))
            }
            Button {
                showAgent = true
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(look.ink.opacity(0.85))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(look.ink.opacity(0.08)))
            }
            .accessibilityLabel("Ask Launcher")
            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(look.ink.opacity(0.85))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(look.ink.opacity(0.08)))
            }
            .accessibilityLabel("Settings")
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
    }
}

// MARK: - Carousel

struct CarouselView: View {
    @EnvironmentObject var store: AppStore
    let size: CGSize

    var body: some View {
        let shape = store.settings.shape
        let wide = size.width > size.height
        let scale = wide ? min(store.cardScale, 1) : store.cardScale   // never bigger in landscape: no room
        let maxH = size.height * (wide ? 0.56 : 0.4) * scale
        let maxW = size.width * (wide ? 0.46 : 0.74) * scale
        let w = min(maxW, maxH * shape.ratio)
        let h = w / shape.ratio
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: wide ? 26 : 16) {
                    ForEach(store.games) { game in
                        CoverCard(game: game, size: CGSize(width: w, height: h), focused: game.id == store.selection)
                            .contextMenu {
                                Button("Game options", systemImage: "slider.horizontal.3") { store.editing = game }
                                FramingMenu(gameID: game.id, shape: shape)
                                Button("Try another picture", systemImage: "arrow.triangle.2.circlepath") {
                                    Task { await store.nextArt(for: game.id, shape: shape) }
                                }
                                Button("Find art online", systemImage: "sparkle.magnifyingglass") {
                                    Task { _ = await store.findArt(for: game.id) }
                                }
                            }
                            .scrollTransition(.interactive, axis: .horizontal) { content, phase in
                                content
                                    .scaleEffect(phase.isIdentity ? 1 : 0.84)
                                    .opacity(phase.isIdentity ? 1 : 0.55)
                                    .rotation3DEffect(.degrees(phase.value * -16), axis: (x: 0, y: 1, z: 0))
                            }
                            .onTapGesture {
                                if game.id == store.selection {
                                    store.launch(game)
                                } else {
                                    withAnimation(.snappy) { store.selection = game.id }
                                }
                            }
                            .id(game.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $store.selection, anchor: .center)
            .contentMargins(.horizontal, max(0, (size.width - w) / 2), for: .scrollContent)
            .scrollClipDisabled()
            .onAppear {
                // Start on the game you had picked last time, centred
                if store.selection == nil { store.selection = store.games.first?.id }
                if let id = store.selection {
                    DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
        .frame(height: h + 56)
    }
}

// MARK: - Cards

/// How a picture sits in one card shape: whole, filling the card, or with one side kept in view.
struct FramingMenu: View {
    @EnvironmentObject var store: AppStore
    let gameID: String
    let shape: CardShape

    var body: some View {
        let game = store.games.first { $0.id == gameID }
        let shown = game?.picture(for: shape, wholeArt: store.wholeArt)
        let point = game?.framing?[shape.rawValue]
        let ratio = shown?.crop?.aspect.map { CGFloat($0) }
        let wider = ratio.map { $0 > shape.ratio * 1.03 }    // the sides can be trimmed
        let taller = ratio.map { $0 < shape.ratio / 1.03 }   // the top and bottom can be trimmed
        Menu("Framing", systemImage: "crop") {
            choice("Show the whole picture", on: point == nil && shown?.whole == true) {
                store.setView("whole", for: gameID, shape: shape)
            }
            choice("Fill the card (smart crop)", on: point == nil && shown?.whole == false) {
                store.setView("fill", for: gameID, shape: shape)
            }
            if wider != false {
                Section("Fill the card, keeping in view") {
                    choice("The left", on: point == CGPoint(x: 0, y: 0.5)) { keep(0, 0.5) }
                    choice("The middle", on: point == CGPoint(x: 0.5, y: 0.5)) { keep(0.5, 0.5) }
                    choice("The right", on: point == CGPoint(x: 1, y: 0.5)) { keep(1, 0.5) }
                }
            }
            if taller != false {
                Section("Fill the card, keeping in view") {
                    choice("The top", on: point == CGPoint(x: 0.5, y: 0)) { keep(0.5, 0) }
                    if wider == nil {
                        choice("The bottom", on: point == CGPoint(x: 0.5, y: 1)) { keep(0.5, 1) }
                    } else {
                        choice("The middle", on: point == CGPoint(x: 0.5, y: 0.5)) { keep(0.5, 0.5) }
                        choice("The bottom", on: point == CGPoint(x: 0.5, y: 1)) { keep(0.5, 1) }
                    }
                }
            }
            if wider == false && taller == false {
                Text("This picture is almost the same shape as the card, so there's nothing to move.")
            }
        }
    }

    private func keep(_ x: CGFloat, _ y: CGFloat) {
        store.setFraming(CGPoint(x: x, y: y), for: gameID, shape: shape)
    }

    private func choice(_ title: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            if on {
                Label(title, systemImage: "checkmark")
            } else {
                Text(title)
            }
        }
    }
}

struct CoverCard: View {
    @EnvironmentObject var store: AppStore
    let game: Game
    let size: CGSize
    var focused = false
    var cardShape: CardShape? = nil   // defaults to the shape picked in Settings

    var body: some View {
        let look = store.look
        let shown = cardShape ?? store.settings.shape
        let shape = CardOutlineShape(outline: store.outline, radius: look.radius,
                                     circle: shown == .bubble && abs(size.width - size.height) < 1)
        ZStack {
            ArtView(game: game, design: look.design)
            if let picture = game.picture(for: shown, wholeArt: store.wholeArt) {
                CoverImage(file: picture.file, crop: picture.crop, whole: picture.whole, box: size)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay {
            shape.stroke(focused ? store.accent.opacity(0.9) : Color.white.opacity(0.1), lineWidth: focused ? 2.5 : 1)
        }
        .shadow(color: (look.glow ? game.tint : Color.black).opacity(focused ? 0.55 : 0.25),
                radius: focused ? 26 : 10, y: focused ? 10 : 6)
    }
}

/// A stored picture, slid so the important part stays in view.
struct CoverImage: View {
    @EnvironmentObject var store: AppStore
    let file: String
    let crop: CropInfo?
    var whole = false
    let box: CGSize
    var maxPixel: Int = 1600
    @State var image: UIImage?

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let image, whole {
                // All of the picture, centred, with a soft copy of it filling the rest of the card
                ZStack {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: box.width, height: box.height)
                        .blur(radius: 18, opaque: true)
                        .overlay(Color.black.opacity(0.28))
                    Image(uiImage: image)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFit()
                        .frame(width: box.width, height: box.height)
                }
                .frame(width: box.width, height: box.height)
            } else if let image {
                let iw = max(image.size.width, 1)
                let ih = max(image.size.height, 1)
                let scale = max(box.width / iw, box.height / ih)
                let sw = iw * scale
                let sh = ih * scale
                let t = SmartCrop.position(image: image.size, box: box, crop: crop, smart: store.settings.smartCrop)
                Image(uiImage: image)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: sw, height: sh)
                    .offset(x: -(sw - box.width) * t.x, y: -(sh - box.height) * t.y)
            }
        }
        .frame(width: box.width, height: box.height, alignment: .topLeading)
        .clipped()
        .task(id: file) {
            image = await ImageKit.image(file, maxPixel: maxPixel)
        }
    }
}

/// Stand-in art for games without a photo.
struct ArtView: View {
    let game: Game
    let design: Font.Design

    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(hue: game.hue / 360, saturation: 0.55, brightness: 0.42),
                                    Color(hue: (game.hue + 40).truncatingRemainder(dividingBy: 360) / 360, saturation: 0.6, brightness: 0.16)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Text(game.title.isEmpty ? "New game" : game.title)
                .font(.system(size: 26, weight: .heavy, design: design))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.white.opacity(0.92))
                .minimumScaleFactor(0.4)
                .padding(16)
        }
    }
}

// MARK: - Game info under the carousel

struct InfoPanel: View {
    @EnvironmentObject var store: AppStore
    let wide: Bool

    var body: some View {
        let look = store.look
        if let game = store.selectedGame {
            VStack(spacing: 8) {
                Text(game.title)
                    .font(.system(size: wide ? 26 : 24, weight: .bold, design: look.design))
                    .foregroundStyle(look.ink)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text(subtitle(game))
                    .font(.system(size: 13, weight: .medium, design: look.design))
                    .foregroundStyle(look.ink.opacity(0.55))
                HStack(spacing: 12) {
                    Button {
                        store.launch(game)
                    } label: {
                        Label(game.url == nil ? "Set up" : "Play", systemImage: game.url == nil ? "link" : "play.fill")
                            .font(.system(size: 16, weight: .bold, design: look.design))
                            .padding(.horizontal, 26)
                            .padding(.vertical, 12)
                            .background(Capsule().fill(store.accent))
                            .foregroundStyle(store.accent.isLight ? Color.black.opacity(0.85) : Color.white)
                    }
                    Button {
                        store.editing = game
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 16, weight: .semibold))
                            .frame(width: 46, height: 46)
                            .background(Circle().fill(look.ink.opacity(0.1)))
                            .foregroundStyle(look.ink.opacity(0.85))
                    }
                    .accessibilityLabel("Game options")
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 24)
        }
    }

    private func subtitle(_ game: Game) -> String {
        if game.url == nil { return "Add its URL scheme to play" }
        if game.played > 0 {
            let date = Date(timeIntervalSince1970: game.played / 1000)
            return "Last played " + RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
        }
        return "Ready to play"
    }
}

// MARK: - Background

struct BackdropView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        let look = store.look
        ZStack {
            look.bg
            if let game = store.selectedGame {
                switch look.backdrop {
                case .blur:
                    BlurredCover(game: game)
                        .id(game.id)
                        .transition(.opacity)
                case .glow:
                    RadialGradient(colors: [game.tint.opacity(0.45), Color.clear], center: .center, startRadius: 10, endRadius: 520)
                        .id(game.id)
                        .transition(.opacity)
                case .solid:
                    EmptyView()
                }
            }
            LinearGradient(colors: [look.bg.opacity(0), look.bg.opacity(0.75)], startPoint: .top, endPoint: .bottom)
        }
        .animation(.easeInOut(duration: 0.45), value: store.selection)
        .ignoresSafeArea()
    }
}

struct BlurredCover: View {
    @EnvironmentObject var store: AppStore
    let game: Game
    @State var image: UIImage?

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .blur(radius: 46)
                        .opacity(0.6)
                } else {
                    RadialGradient(colors: [game.tint.opacity(0.4), Color.clear], center: .center, startRadius: 10, endRadius: 520)
                }
            }
            .clipped()
            .task(id: game.picture(for: store.settings.shape)?.file) {
                if let file = game.picture(for: store.settings.shape)?.file {
                    image = await ImageKit.image(file, maxPixel: 320)
                } else {
                    image = nil
                }
            }
    }
}

// MARK: - Overlays

struct LaunchOverlay: View {
    @EnvironmentObject var store: AppStore
    let game: Game
    @State var pulse = false

    var body: some View {
        let look = store.look
        let h: CGFloat = 170
        ZStack {
            look.bg.opacity(0.94).ignoresSafeArea()
            VStack(spacing: 16) {
                CoverCard(game: game, size: CGSize(width: h * store.settings.shape.ratio, height: h), focused: true)
                    .scaleEffect(pulse ? 1.03 : 0.97)
                Text(game.title)
                    .font(.system(size: 22, weight: .bold, design: look.design))
                    .foregroundStyle(look.ink)
                Text("Starting…")
                    .font(.system(size: 14, weight: .medium, design: look.design))
                    .foregroundStyle(look.ink.opacity(0.6))
                ProgressView()
                    .tint(store.accent)
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

struct ToastView: View {
    @EnvironmentObject var store: AppStore
    let text: String

    var body: some View {
        VStack {
            Text(text)
                .font(.system(size: 14, weight: .medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(Color.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.8)))
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .onTapGesture { withAnimation { store.toast = nil } }
            Spacer()
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

struct BusyView: View {
    let text: String

    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(text).font(.system(size: 15, weight: .semibold))
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.regularMaterial))
    }
}

// MARK: - First run

struct EmptyLibrary: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        let look = store.look
        VStack(spacing: 14) {
            Image(systemName: "gamecontroller.fill")
                .font(.system(size: 44))
                .foregroundStyle(store.accent)
            Text("No games yet")
                .font(.system(size: 24, weight: .bold, design: look.design))
                .foregroundStyle(look.ink)
            Text("Bring in your games from the old launcher's backup file, or add them one by one.")
                .font(.system(size: 15))
                .multilineTextAlignment(.center)
                .foregroundStyle(look.ink.opacity(0.65))
                .padding(.horizontal, 30)
            Button {
                let s = store
                FilePicker.shared.pick([UTType.json, UTType.item]) { url in
                    Task { await s.importBackup(from: url, removeAfter: true) }
                }
            } label: {
                Label("Import backup", systemImage: "square.and.arrow.down")
                    .font(.system(size: 16, weight: .bold))
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                    .background(Capsule().fill(store.accent))
                    .foregroundStyle(store.accent.isLight ? Color.black.opacity(0.85) : Color.white)
            }
            Button("Add a game") { store.editing = Game() }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(look.ink.opacity(0.8))
        }
    }
}
