import SwiftUI
import UniformTypeIdentifiers

// MARK: - Main screen

struct HomeView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.scenePhase) private var phase
    @State private var showSettings = false
    @State private var showAgent = false
    @State private var spot = TileSpot()

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let opening = store.launching != nil
            let w = size.width > size.height   // sideways
            let layout = HomeLayout.make(size: size, shape: store.cardShape(wide: w), scale: store.cardScale(wide: w),
                                         style: store.carousel, spread: store.spread(wide: w))
            // The middle of the whole screen, which isn't the middle of the part clear of the camera and the Home bar
            let down = (geo.safeAreaInsets.bottom - geo.safeAreaInsets.top) / 2
            let across = (geo.safeAreaInsets.trailing - geo.safeAreaInsets.leading) / 2
            let place = geo.frame(in: .global)
            let tile = spot.tile ?? place
            let grow = layout.tiles ? min(230, size.height * 0.46) / max(1, layout.card.height) : 1.04
            ZStack {
                BackdropView()
                Color.black.opacity(opening ? 0.6 : 0).ignoresSafeArea()
                VStack(spacing: 0) {
                    TopBar(showSettings: $showSettings, showAgent: $showAgent)
                        .opacity(opening ? 0 : 1)
                    if store.games.isEmpty {
                        Spacer(minLength: 4)
                        EmptyLibrary()
                        Spacer(minLength: 4)
                    } else if layout.tiles {
                        CarouselView(size: size, layout: layout)
                            .scaleEffect(opening ? grow : 1, anchor: UnitPoint(x: (tile.midX - place.minX) / max(1, size.width), y: 0.5))
                            .offset(x: opening ? place.midX + across - tile.midX : 0, y: opening ? place.midY + down - tile.midY : 0)
                            .zIndex(1)
                        InfoPanel(wide: w, hero: true)
                            .opacity(opening ? 0 : 1)
                    } else {
                        Spacer(minLength: 4)
                        CarouselView(size: size, layout: layout)
                            .scaleEffect(opening ? grow : 1)
                            .offset(y: opening ? place.midY + down - tile.midY : 0)
                            .zIndex(1)
                        InfoPanel(wide: layout.wide)
                            .opacity(opening ? 0 : 1)
                            .frame(height: layout.infoHeight, alignment: .top)
                            .padding(.top, layout.wide ? 2 : 14)
                        Spacer(minLength: 4)
                    }
                }
                .allowsHitTesting(!opening)
                .onPreferenceChange(ProbeKey.self) { found in
                    if store.launching == nil { spot.tile = found["card"] }
                }
                if let game = store.launching {
                    OpeningWheel(game: game, under: min(layout.card.height * grow * 0.5 + 46, size.height / 2 - 34) + down)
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
                if !store.unlockedNow.isEmpty {
                    UnlockBanner(items: store.unlockedNow)
                        .zIndex(5)
                }
            }
            .onAppear { store.noteScreen(size) }
            .onChange(of: size) { _, now in store.noteScreen(now) }
        }
        .ignoresSafeArea(.keyboard)
        .consoleQuestion(askTitle, isPresented: asking,
                         message: "The launcher couldn't tell when you stopped. Setting up exact timing on the Playtime page fixes this.",
                         cancel: nil, answers: askAnswers)
        .consoleCover(isPresented: $showSettings) {
            SettingsView().environmentObject(store)
        }
        .consoleCover(isPresented: $showAgent) {
            AgentView().environmentObject(store)
        }
        .consoleCover(item: $store.editing) { game in
            GameEditor(game: game, isNew: !store.games.contains(where: { $0.id == game.id }))
                .environmentObject(store)
        }
        .consoleCover(item: $store.page) { page in
            Group {
                if page == .recordings { RecordingsView() } else { PlayView(page: page) }
            }
            .environmentObject(store)
        }
        .onChange(of: phase) { _, now in
            switch now {
            case .active:
                store.cameBack()
                store.comeBack()
            case .background:
                store.goAway()
            default:
                break
            }
        }
    }

    private var askAnswers: [ConsoleAnswer] {
        guard let s = store.askAbout else { return [] }
        let shorter = [120.0, 60, 30].filter { $0 * 60 < s.length - 600 }
        return [ConsoleAnswer("Yes, about " + PlayText.length(s.length)) { store.answer(s.length / 60) }]
            + shorter.map { minutes in ConsoleAnswer("More like " + PlayText.length(minutes * 60)) { store.answer(minutes) } }
            + [ConsoleAnswer("I didn't play it", role: .destructive) { store.answer(nil) }]
    }

    private var askTitle: String {
        guard let s = store.askAbout else { return "" }
        return "Did you play \(store.title(of: s.game) ?? "a game") for \(PlayText.length(s.length))?"
    }

    /// Closing the question without answering keeps the guess. The button's own answer comes first, so this waits a moment.
    private var asking: Binding<Bool> {
        Binding(get: { store.askAbout != nil }, set: { shown in
            guard !shown else { return }
            DispatchQueue.main.async {
                if let s = store.askAbout { store.answer(s.length / 60) }
            }
        })
    }
}

// MARK: - Layout

/// How big the cards can be so the top bar, the cards and the game's details always fit on screen,
/// in every card shape and size, upright or sideways.
struct HomeLayout {
    let card: CGSize
    let carouselHeight: CGFloat
    let infoHeight: CGFloat
    let wide: Bool
    var shape: CardShape = .wide
    var tiles = false   // the row of small tiles, with the picked game filling the rest of the screen

    static let topBar: CGFloat = 56
    static let room: CGFloat = 48   // around the cards, for the lift and the shadow

    static func make(size: CGSize, shape: CardShape, scale: CGFloat, style: CarouselStyle = .flat,
                     spread: CGFloat = 0.5) -> HomeLayout {
        let wide = size.width > size.height
        if style == .tiles {
            let side = (min(size.width, size.height) * 0.215 * scale).rounded(.down)
            return HomeLayout(card: CGSize(width: side, height: side), carouselHeight: side + 20,
                              infoHeight: max(0, size.height - topBar - side - 20), wide: wide, shape: .square, tiles: true)
        }
        let info: CGFloat = wide ? 64 : 150   // one row sideways; title, details and buttons stacked upright
        let gaps: CGFloat = wide ? 12 : 24
        let fit = max(60, size.height - topBar - info - room - gaps)   // the tallest card that still fits
        // Sideways there's so little height that standard cards are already as tall as fits, so large cards
        // borrow some of the room kept round the cards, and compact ones are a step smaller than standard
        let big = wide && scale > 1.01
        let around: CGFloat = big ? 28 : room
        let bigFit = big ? max(60, size.height - topBar - info - around - 6) : fit
        let base = min(fit, size.height * (wide ? 0.62 : 0.44))
        let maxH = min(bigFit, base * scale)
        // Upright, the 3D carousels keep the middle card a little narrower so the turned cards beside it show,
        // and narrower still when they're spread further apart so they don't slide off the screen
        let share: CGFloat = wide ? 0.42 : (style == .flat ? 0.78 : 0.70 - 0.12 * spread)
        let maxW = max(60, size.width * share * scale)
        var w = min(maxW, maxH * shape.ratio)
        var h = w / shape.ratio
        if h > bigFit {
            h = bigFit
            w = h * shape.ratio
        }
        let card = CGSize(width: w.rounded(.down), height: h.rounded(.down))
        return HomeLayout(card: card, carouselHeight: card.height + around, infoHeight: info, wide: wide,
                          shape: shape)
    }
}

/// Reports where a view sits on screen, for the layout checks.
struct ProbeKey: PreferenceKey {
    static var defaultValue: [String: CGRect] { [:] }
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

extension View {
    func probe(_ name: String, _ on: Bool = true) -> some View {
        background {
            if on {
                GeometryReader { proxy in
                    Color.clear.preference(key: ProbeKey.self, value: [name: proxy.frame(in: .global)])
                }
            }
        }
    }
}

// MARK: - Top bar

/// Games and Media at the left, like tabs, and the launcher's own pages and the clock at the right.
struct TopBar: View {
    @EnvironmentObject var store: AppStore
    @Binding var showSettings: Bool
    @Binding var showAgent: Bool

    var body: some View {
        let look = store.look
        HStack(spacing: 20) {
            Text(store.settings.header)
                .font(.system(size: 20, weight: .semibold, design: look.design))
                .foregroundStyle(look.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            if store.host != nil {
                Button {
                    store.page = .recordings
                } label: {
                    Text("Media")
                        .font(.system(size: 20, weight: .regular, design: look.design))
                        .foregroundStyle(look.ink.opacity(0.6))
                        .fixedSize()
                        .frame(height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("Media, your recordings")
                .probe("films")
            }
            Spacer(minLength: 0)
            HStack(spacing: 2) {
                icon("sparkles", "Ask Launcher") { showAgent = true }
                icon("trophy", "Trophies and playtime") { store.page = .achievements }
                icon("gearshape", "Settings") { showSettings = true }
            }
            TimelineView(.periodic(from: .now, by: 20)) { context in
                Text(context.date, format: .dateTime.hour().minute())
                    .font(.system(size: 17, weight: .regular, design: look.design))
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .foregroundStyle(look.ink.opacity(0.9))
            }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Console.edge)
        .frame(height: HomeLayout.topBar)
        .probe("topbar")
    }

    private func icon(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .regular))
                .foregroundStyle(store.look.ink.opacity(0.9))
                .frame(width: 42, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(name)
    }
}

// MARK: - Carousel

struct CarouselView: View {
    @EnvironmentObject var store: AppStore
    let size: CGSize
    let layout: HomeLayout

    /// All three carousels share one engine, which keeps the picked game in the middle by itself whatever the
    /// card size, spacing or way up the phone is. (The flat row used to be a scroll view, which kept its scroll
    /// position when the cards changed size and could leave the picked game off centre.)
    var body: some View {
        Carousel3D(tuning: store.tuning(layout: layout, width: size.width), height: layout.carouselHeight)
            .onAppear {
                if store.selection == nil { store.selection = store.games.first?.id }
            }
    }
}

// MARK: - Cards

/// The long-press menu on a card.
struct CardMenu: View {
    @EnvironmentObject var store: AppStore
    let game: Game
    let shape: CardShape

    var body: some View {
        Button("Game options", systemImage: "slider.horizontal.3") { store.editing = game }
        FramingMenu(gameID: game.id, shape: shape)
        Button("Try another picture", systemImage: "arrow.triangle.2.circlepath") {
            Task { await store.nextArt(for: game.id, shape: shape) }
        }
        Button("Find art online", systemImage: "sparkle.magnifyingglass") {
            Task { _ = await store.findArt(for: game.id) }
        }
    }
}

/// How a picture fills one card shape: smart crop, or with one side kept in view.
struct FramingMenu: View {
    @EnvironmentObject var store: AppStore
    let gameID: String
    let shape: CardShape

    var body: some View {
        let game = store.games.first { $0.id == gameID }
        let shown = game?.picture(for: shape)
        let point = game?.framing?[shape.rawValue]
        let ratio = shown?.crop?.aspect.map { CGFloat($0) }
        let wider = ratio.map { $0 > shape.ratio * 1.03 }    // the sides can be trimmed
        let taller = ratio.map { $0 < shape.ratio / 1.03 }   // the top and bottom can be trimmed
        Menu("Framing", systemImage: "crop") {
            choice(store.settings.smartCrop ? "Automatic (smart crop)" : "Automatic (centred)", on: point == nil) {
                store.setFraming(nil, for: gameID, shape: shape)
            }
            if wider != false {
                Section("Keep in view") {
                    choice("The left", on: point == CGPoint(x: 0, y: 0.5)) { keep(0, 0.5) }
                    choice("The middle", on: point == CGPoint(x: 0.5, y: 0.5)) { keep(0.5, 0.5) }
                    choice("The right", on: point == CGPoint(x: 1, y: 0.5)) { keep(1, 0.5) }
                }
            }
            if taller != false {
                Section("Keep in view") {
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
    var tile = false                  // in the row of small tiles, which have corners and an outline of their own

    var body: some View {
        let look = store.look
        let shown = cardShape ?? store.shownShape
        let shape = CardOutlineShape(outline: tile ? .rounded : store.outline, radius: tile ? size.width * 0.13 : CardOutline.cornerRadius,
                                     circle: !tile && shown == .bubble && abs(size.width - size.height) < 1)
        ZStack {
            ArtView(game: game, design: look.design)
            if let picture = game.picture(for: shown) {
                CoverImage(file: picture.file, crop: picture.crop, box: size)
            }
        }
        .frame(width: size.width, height: size.height)
        .probe("card", focused)
        .clipShape(shape)
        .overlay {
            if tile {
                // Just clear of the picture, so it reads as an outline round it
                RoundedRectangle(cornerRadius: size.width * 0.13 + 4, style: .continuous)
                    .strokeBorder(focused ? store.accent : Color.clear, lineWidth: 2.5)
                    .padding(-5)
            } else {
                shape.stroke(focused ? store.accent.opacity(look.halo == nil ? 0.9 : 1) : Color.white.opacity(0.1),
                             lineWidth: focused ? (look.halo == nil ? 2.5 : 3) : 1)
            }
        }
        .shadow(color: tile ? Color.black.opacity(0.35) : shade(look), radius: tile ? 6 : focused ? 26 : 10,
                y: tile ? 2 : focused ? (look.halo == nil ? 10 : 0) : 6)
    }
}

extension CoverCard {
    /// What's round the card: its game's colour, the look's own light, or a plain shadow.
    private func shade(_ look: Look) -> Color {
        if focused, let halo = look.halo { return halo.opacity(0.45) }
        return (look.glow ? game.tint : Color.black).opacity(focused ? 0.55 : 0.25)
    }
}

/// A stored picture, slid so the important part stays in view.
struct CoverImage: View {
    @EnvironmentObject var store: AppStore
    let file: String
    let crop: CropInfo?
    let box: CGSize
    var maxPixel: Int = 1600
    @State var image: UIImage?

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let image {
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

/// The picked game: its name, its time and its buttons. With the row of tiles it fills the rest of the screen, its words
/// at the lower left over the game's art.
struct InfoPanel: View {
    @EnvironmentObject var store: AppStore
    let wide: Bool
    var hero = false

    var body: some View {
        let look = store.look
        if let game = store.selectedGame {
            let asking = store.closing == game.id || store.shutting == game.id
            if hero {
                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 0)
                    HStack(alignment: .bottom, spacing: 20) {
                        ZStack(alignment: .bottomLeading) {
                            if asking {
                                closing(game, look: look).transition(.opacity)
                            } else {
                                heroDetails(game, look: look).transition(.opacity)
                            }
                        }
                        if wide {
                            Spacer(minLength: 0)
                            TrophyCard(game: game).frame(width: 226)
                        }
                    }
                    if !wide { TrophyCard(game: game).padding(.top, 24) }
                }
                .padding(.horizontal, Console.edge)
                .padding(.bottom, wide ? 14 : 12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .contentShape(Rectangle())
                .gesture(swipe)
                .animation(.easeOut(duration: 0.2), value: asking)
            } else {
                ZStack {
                    if asking {
                        closing(game, look: look).transition(.opacity.combined(with: .scale(scale: 0.96)))
                    } else {
                        details(game, look: look).transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .animation(.spring(duration: 0.3, bounce: 0.12), value: asking)
            }
        }
    }

    /// Over the game's art, a swipe goes to the next game or the one before.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 24).onEnded { value in
            let x = value.translation.width
            guard abs(x) > 50, abs(x) > abs(value.translation.height) * 1.5 else { return }
            store.move(x < 0 ? 1 : -1)
        }
    }

    // MARK: Closing

    /// Asked right where Close was pressed, in place of the buttons, so nothing pops up over the game's tile.
    private func closing(_ game: Game, look: Look) -> some View {
        let words = VStack(alignment: wide || hero ? .leading : .center, spacing: wide && !hero ? 3 : 8) {
            Text(store.shutting == nil ? "Close \(game.title)?" : "Closing \(game.title)")
                .font(.system(size: hero ? 28 : wide ? 22 : 24, weight: look.weight, design: look.design))
                .foregroundStyle(look.ink)
                .lineLimit(wide && !hero ? 1 : 2)
                .minimumScaleFactor(0.7)
                .multilineTextAlignment(wide || hero ? .leading : .center)
                .probe("title")
            Text("Unsaved progress will be lost")
                .font(.system(size: 14, weight: .medium, design: look.design))
                .foregroundStyle(look.ink.opacity(look.backdrop == .scene ? 0.8 : 0.6))
                .lineLimit(1)
                .probe("subtitle")
        }
        let answers = HStack(spacing: 12) {
            Button {
                store.closeInside(game)
            } label: {
                ZStack {
                    Text("Close Game").opacity(store.shutting == nil ? 1 : 0)
                    if store.shutting != nil { ProgressView().tint(store.accent.isLight ? Color.black : Color.white) }
                }
            }
            .buttonStyle(ConsolePill(main: true))
            .probe("closeYes")
            if store.shutting == nil {
                Button("Keep Open") { store.closing = nil }
                    .buttonStyle(ConsolePill())
                    .probe("closeNo")
            }
        }
        .disabled(store.shutting != nil)
        return Group {
            if hero {
                VStack(alignment: .leading, spacing: 20) { words; answers }
            } else if wide {
                HStack(spacing: 22) { words; answers }
                    .frame(maxWidth: 680)
                    .padding(.horizontal, 28)
            } else {
                VStack(spacing: 8) { words; answers.padding(.top, 6) }
                    .padding(.horizontal, 24)
            }
        }
    }

    // MARK: The game

    private func heroDetails(_ game: Game, look: Look) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(game.title)
                .font(.system(size: wide ? 32 : 34, weight: look.weight, design: look.design))
                .foregroundStyle(look.ink)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .probe("title")
            subtitleLine(game, look: look)
                .padding(.top, 6)
            buttons(game, look: look)
                .padding(.top, wide ? 18 : 22)
        }
        .frame(maxWidth: 520, alignment: .leading)
    }

    private func details(_ game: Game, look: Look) -> some View {
        Group {
            if wide {
                // Sideways the details sit together under the middle card, like the upright layout
                HStack(spacing: 22) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(game.title)
                            .font(.system(size: 22, weight: look.weight, design: look.design))
                            .foregroundStyle(look.ink)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .probe("title")
                        subtitleLine(game, look: look)
                    }
                    buttons(game, look: look)
                }
                .frame(maxWidth: 680)
                .padding(.horizontal, 28)
            } else {
                VStack(spacing: 8) {
                    Text(game.title)
                        .font(.system(size: 24, weight: look.weight, design: look.design))
                        .foregroundStyle(look.ink)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                        .multilineTextAlignment(.center)
                        .probe("title")
                    subtitleLine(game, look: look)
                    buttons(game, look: look)
                        .padding(.top, 6)
                }
                .padding(.horizontal, 24)
            }
        }
    }

    private func buttons(_ game: Game, look: Look) -> some View {
        HStack(spacing: 12) {
            Button(game.canPlay ? "Play Game" : "Set Up") { store.launch(game) }
                .buttonStyle(ConsolePill(main: true))
                .probe("play")
            if store.isOpen(game) {
                Button("Close") { store.askToClose(game) }
                    .buttonStyle(ConsolePill())
                    .accessibilityLabel("Close \(game.title)")
                    .probe("close")
            }
            Button {
                store.editing = game
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .bold))
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(look.ink.opacity(0.12)))
                    .foregroundStyle(look.ink)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Game options")
            .probe("options")
        }
    }

    /// The game's time, or when it was last played. Tap the time for the whole story.
    private func subtitleLine(_ game: Game, look: Look) -> some View {
        Button {
            store.page = .game(game.id)
        } label: {
            Text(subtitle(game))
                .font(.system(size: hero ? 15 : 13, weight: .medium, design: look.design))
                .foregroundStyle(look.ink.opacity(look.backdrop == .scene ? 0.9 : 0.6))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .buttonStyle(.plain)
        .disabled(store.timeLine(game.id) == nil)
        .accessibilityHint("Shows your playtime")
        .probe("subtitle")
    }

    private func subtitle(_ game: Game) -> String {
        if !game.canPlay { return "Add its URL scheme to play" }
        if let time = store.timeLine(game.id) { return time }
        if game.played > 0 {
            let date = Date(timeIntervalSince1970: game.played / 1000)
            return "Last played " + RelativeDateTimeFormatter().localizedString(for: date, relativeTo: Date())
        }
        return "Ready to play"
    }
}

/// How far along the picked game's trophies are. Tap it for the list.
struct TrophyCard: View {
    @EnvironmentObject var store: AppStore
    let game: Game

    var body: some View {
        let look = store.look
        let tally = store.trophies(of: game.id)
        Button {
            store.page = .trophies(game.id)
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Trophies")
                        .font(.system(size: 14, weight: .medium, design: look.design))
                        .foregroundStyle(look.ink.opacity(0.75))
                    Spacer(minLength: 8)
                    Text("\(tally.percent)%")
                        .font(.system(size: 17, weight: .semibold, design: look.design))
                        .monospacedDigit()
                }
                ConsoleBar(part: tally.part)
                TrophyCounts(tally: tally, size: 13)
            }
            .foregroundStyle(look.ink)
            .padding(14)
            .background {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(look.bg.opacity(look.backdrop == .scene ? 0.62 : 0))
                    .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).fill(look.ink.opacity(0.08)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ConsoleCardButton(radius: 12))
        .accessibilityLabel("Trophies, \(tally.percent) percent, \(tally.earned) of \(tally.all) earned")
        .probe("trophies")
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
                case .scene:
                    SceneBackdrop(look: look)
                }
            }
            if look.backdrop != .scene {
                LinearGradient(colors: [look.bg.opacity(0), look.bg.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            }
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
            .task(id: game.picture(for: store.shownShape)?.file) {
                if let file = game.picture(for: store.shownShape)?.file {
                    image = await ImageKit.image(file, maxPixel: 320)
                } else {
                    image = nil
                }
            }
    }
}

/// The picked game's key art, sharp and edge to edge, shaded so the cards and the words on it stay easy to read.
/// A game without key art gets its cover, blurred, because a cover has its name on it and is on the card already.
struct SceneBackdrop: View {
    @EnvironmentObject var store: AppStore
    let look: Look
    @State private var shown: Picture? = nil
    @State private var turn = 0.0   // each new picture goes on top of the last one

    struct Picture {
        let wanted: Wanted
        let image: UIImage
    }

    /// Which picture belongs behind everything now. The picture on screen changes when this does.
    struct Wanted: Equatable {
        let file: String
        let sharp: Bool
        let crop: CropInfo?
        let size: CGSize
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                if let light = look.light {
                    EllipticalGradient(stops: [.init(color: light.near, location: 0), .init(color: light.far, location: 0.45),
                                               .init(color: look.bg, location: 0.8)],
                                       center: UnitPoint(x: 0.85, y: -0.1), startRadiusFraction: 0, endRadiusFraction: 1.1)
                }
                if let shown {
                    Image(uiImage: shown.image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: size.width, height: size.height)
                        .blur(radius: shown.wanted.sharp ? 0 : 44, opaque: true)
                        .opacity(shown.wanted.sharp ? 1 : 0.8)
                        .clipped()
                        .id(turn)
                        .zIndex(turn)
                        // The new picture comes up over the old one, which goes once it's covered
                        .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 1.04)),
                                                removal: .opacity.animation(.linear(duration: 0.05).delay(0.5))))
                }
                SceneShade(bg: look.bg, wide: size.width > size.height, tiles: store.carousel == .tiles)
                    .zIndex(.greatestFiniteMagnitude)
            }
            .task(id: wanted(size)) { await load(wanted(size)) }
        }
        .task(id: store.games.map(\.id)) { await store.findScenes() }
    }

    private func wanted(_ size: CGSize) -> Wanted? {
        guard let game = store.selectedGame, size.width > 0, size.height > 0 else { return nil }
        if let art = game.scene { return Wanted(file: art.file, sharp: true, crop: art.crop, size: size) }
        return game.picture(for: store.shownShape).map { Wanted(file: $0.file, sharp: false, crop: $0.crop, size: size) }
    }

    private func load(_ wanted: Wanted?) async {
        guard let wanted else {
            withAnimation(.easeInOut(duration: 0.4)) { shown = nil }
            return
        }
        // Games that only pass by on the way to another one don't load anything
        if shown != nil { try? await Task.sleep(nanoseconds: 140_000_000) }
        guard !Task.isCancelled else { return }
        let image = await ImageKit.scene(wanted.file, crop: wanted.crop, box: wanted.size, sharp: wanted.sharp,
                                         smart: store.settings.smartCrop)
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 0.5)) {
            turn += 1
            shown = image.map { Picture(wanted: wanted, image: $0) }
        }
    }
}

/// Dark at the top behind the clock, clear round the cards, and dark again from the game's name down. With the row of
/// tiles the art shows in the middle, and the words are at the lower left.
struct SceneShade: View {
    let bg: Color
    let wide: Bool
    var tiles = false

    /// How dark it gets, from the top of the screen (0) to the bottom (1). Upright the game's name can be halfway down;
    /// sideways it's near the bottom.
    static func stops(wide: Bool, tiles: Bool = false) -> [(dark: Double, at: CGFloat)] {
        if tiles {
            return wide ? [(0.72, 0), (0.6, 0.14), (0.44, 0.34), (0.16, 0.46), (0.3, 0.58), (0.72, 0.8), (0.9, 1)]
                        : [(0.72, 0), (0.6, 0.08), (0.42, 0.19), (0.04, 0.3), (0.04, 0.48), (0.58, 0.66), (0.84, 0.78), (0.96, 1)]
        }
        return wide ? [(0.62, 0), (0.5, 0.13), (0.1, 0.3), (0.18, 0.48), (0.74, 0.64), (0.92, 0.8), (1, 1)]
                    : [(0.62, 0), (0.5, 0.1), (0.1, 0.22), (0.12, 0.34), (0.62, 0.52), (0.8, 0.62), (0.82, 0.78), (0.95, 1)]
    }

    static func dark(at y: CGFloat, wide: Bool, tiles: Bool = false) -> Double {
        let all = stops(wide: wide, tiles: tiles)
        guard let after = all.firstIndex(where: { $0.at >= y }), after > 0 else { return y <= 0 ? all[0].dark : all[all.count - 1].dark }
        let a = all[after - 1], b = all[after]
        return a.dark + (b.dark - a.dark) * Double((y - a.at) / (b.at - a.at))
    }

    var body: some View {
        ZStack {
            LinearGradient(stops: Self.stops(wide: wide, tiles: tiles).map { .init(color: bg.opacity($0.dark), location: $0.at) },
                           startPoint: .top, endPoint: .bottom)
            if tiles && wide {
                // Behind the game's name, which sits over the art at the left
                LinearGradient(stops: [.init(color: bg.opacity(0.7), location: 0), .init(color: bg.opacity(0.5), location: 0.28),
                                       .init(color: bg.opacity(0), location: 0.62)], startPoint: .leading, endPoint: .trailing)
            }
        }
    }
}

// MARK: - Overlays

/// While a game opens, its own tile glides to the middle of the screen and everything else fades away. This is the
/// wheel under it. iPhone draws the wheel by itself, so it keeps turning while the launcher is busy starting the game.
struct OpeningWheel: View {
    @EnvironmentObject var store: AppStore
    let game: Game
    let under: CGFloat          // from the middle of the screen
    @State private var shown = false

    var body: some View {
        ProgressView()
            .controlSize(.large)
            .tint(Color.white)
            .opacity(shown ? 0.9 : 0)
            .offset(y: under)
            .accessibilityLabel("Opening \(game.title)")
            .onAppear {
                withAnimation(.easeOut(duration: 0.2).delay(0.12)) { shown = true }
            }
    }
}

/// Where the picked game's tile is on the screen. It changes with every swipe, so nothing is redrawn for it.
final class TileSpot {
    var tile: CGRect? = nil
}

struct ToastView: View {
    @EnvironmentObject var store: AppStore
    let text: String

    var body: some View {
        VStack {
            Text(text)
                .font(.system(size: 15, design: store.look.design))
                .multilineTextAlignment(.leading)
                .foregroundStyle(Color.white)
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .background(ConsoleNotice())
                .frame(maxWidth: 460)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .onTapGesture { withAnimation { store.toast = nil } }
            Spacer()
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// Behind a message that comes up over everything.
struct ConsoleNotice: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color(hex: "#191d27").opacity(0.97))
            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.12), lineWidth: 1) }
            .shadow(color: Color.black.opacity(0.45), radius: 18, y: 6)
    }
}

struct BusyView: View {
    let text: String

    var body: some View {
        HStack(spacing: 14) {
            ProgressView().tint(Color.white)
            Text(text).font(.system(size: 16)).foregroundStyle(Color.white)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 17)
        .background(ConsoleNotice())
        .padding(.horizontal, 24)
    }
}

// MARK: - First run

struct EmptyLibrary: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        let look = store.look
        VStack(spacing: 12) {
            Text("No games yet")
                .font(.system(size: 30, weight: .light, design: look.design))
                .foregroundStyle(look.ink)
            Text("Bring in your games from the old launcher's backup file, or add them one by one.")
                .font(.system(size: 16, design: look.design))
                .multilineTextAlignment(.center)
                .foregroundStyle(look.dim)
                .frame(maxWidth: 420)
                .padding(.horizontal, 30)
            HStack(spacing: 12) {
                Button("Import Backup") {
                    let s = store
                    FilePicker.shared.pick([UTType.json, UTType.item]) { url in
                        Task { await s.importBackup(from: url, removeAfter: true) }
                    }
                }
                .buttonStyle(ConsolePill(main: true))
                Button("Add a Game") { store.editing = Game() }
                    .buttonStyle(ConsolePill())
            }
            .padding(.top, 14)
            if store.host != nil {
                Text("To store games inside Launcher 2, open Settings › Storage.")
                    .font(.system(size: 14, design: look.design))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(look.dim)
                    .padding(.horizontal, 30)
                    .padding(.top, 8)
            }
        }
    }
}
