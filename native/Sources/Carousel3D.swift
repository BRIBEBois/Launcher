import SwiftUI
import QuartzCore

// MARK: - Carousel styles

/// How the games are laid out on the home screen.
enum CarouselStyle: String, CaseIterable, Identifiable {
    case tiles, flat, fan, ring

    var id: String { rawValue }

    var label: String {
        switch self {
        case .tiles: return "Tiles"
        case .flat: return "Flat"
        case .fan: return "3D Fan"
        case .ring: return "3D Ring"
        }
    }

    var note: String {
        switch self {
        case .tiles: return "Small tiles along the top, with the picked game filling the screen."
        case .flat: return "A straight row of cards in the middle."
        case .fan: return "The games either side turn to face the middle, like flicking through a shelf of game boxes."
        case .ring: return "The games stand on a wheel that spins round, and it loops back to the first game."
        }
    }
}

/// Everything that decides where the cards go.
struct CarouselTuning: Equatable {
    var style: CarouselStyle
    var card: CGSize
    var width: CGFloat      // how wide the screen is, for spreading the cards out to the edges sideways
    var wide: Bool          // the phone is sideways
    var spread: CGFloat     // 0 is close together, 0.5 is normal, 1 is far apart
    var loop: Bool          // the fan comes back round to the first game
    var round: Bool         // circle cards, which turn less so they don't go thin
    var shape: CardShape = .box   // the card shape for the way the phone is held
    var solid = false             // the games either side are darker instead of see-through, for looks with art behind them
}

// MARK: - The 3D carousels

/// The carousels (flat, fan and ring). The nearby cards are drawn in one stack and each is moved, turned and
/// scaled for where it is, so the nearest card is always on top and the carousel can go round in a loop. Swipe
/// or flick to move, tap a card to bring it to the middle, and tap the middle card to play.
struct Carousel3D: View {
    @EnvironmentObject var store: AppStore
    let tuning: CarouselTuning
    let height: CGFloat

    @State private var position: CGFloat = 0      // the game in the middle; in between while moving
    @State private var dragStart: CGFloat? = nil

    var body: some View {
        let games = store.games
        let n = games.count
        let t = tuning
        let shape = t.shape
        let _ = heal(count: n)
        ZStack {
            ForEach(Array(games.enumerated()), id: \.element.id) { index, game in
                if n <= 16 || abs(Carousel3D.offset(index: index, position: position, count: n, tuning: t)) < (t.style == .tiles ? 20 : 8) {
                    CoverCard(game: game, size: t.card, focused: game.id == store.selection, cardShape: shape, tile: t.style == .tiles)
                        .opacity(store.launching == nil || store.launching?.id == game.id ? 1 : 0)   // only the game that's opening stays
                        .contextMenu { CardMenu(game: game, shape: shape) }
                        .onTapGesture { tapped(game) }
                        .modifier(CarouselPlacement(position: position, index: index, count: n, tuning: t))
                }
            }
        }
        .frame(width: t.width, height: height)
        .contentShape(Rectangle())
        .gesture(drag(count: n))
        .onAppear { follow(animated: false) }
        .onChange(of: store.selection) { _, _ in follow(animated: true) }
        .onChange(of: n) { _, _ in follow(animated: false) }
        .onChange(of: t) { _, _ in follow(animated: false) }   // a new style, loop, size, spacing or way up
        .onChange(of: position) { _, now in store.carouselPosition = now }
    }

    // MARK: Moving

    /// Whether going past the end comes back round, from the app's current settings. (Change handlers can run
    /// with an older copy of this view, so they mustn't go by `tuning`.)
    private func looping(_ n: Int) -> Bool {
        Carousel3D.loops(store.carousel, count: n, loop: store.loopFan)
    }

    /// Whether the carousel is resting on the picked game (on any lap of a loop).
    private func inSync(count n: Int) -> Bool {
        guard n > 0, dragStart == nil else { return true }
        let i = CGFloat(store.games.firstIndex { $0.id == store.selection } ?? 0)
        let d = position - i
        if looping(n) {
            let m = CGFloat(n)
            return abs(d - (d / m).rounded() * m) < 0.01
        }
        return abs(d) < 0.01
    }

    /// If lots of changes at once left the carousel showing a different game from the picked one, glide back.
    /// Checked every time the carousel is drawn, so it can't stay out of step.
    private func heal(count n: Int) {
        guard !inSync(count: n) else { return }
        DispatchQueue.main.async { follow(animated: true) }
    }

    /// Glides to the picked game, the shortest way round when it loops.
    private func follow(animated: Bool) {
        guard dragStart == nil else { return }
        let games = store.games
        let n = games.count
        guard n > 0 else { return }
        let i = CGFloat(games.firstIndex { $0.id == store.selection } ?? 0)
        var target = i
        if looping(n) {
            let m = CGFloat(n)
            target = i - ((i - position) / m).rounded() * m
        }
        guard abs(target - position) > 0.001 else { return }
        if animated {
            withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { position = target }
        } else {
            position = target
        }
    }

    /// Picks the game nearest the middle, so the title and haptics follow along while swiping.
    private func select(_ p: CGFloat, count n: Int) {
        guard n > 0 else { return }
        var i = Int(p.rounded())
        if looping(n) {
            i = (i % n + n) % n
        } else {
            i = max(0, min(n - 1, i))
        }
        let id = store.games[i].id
        if store.selection != id { store.selection = id }
    }

    private func tapped(_ game: Game) {
        if game.id == store.selection {
            store.launch(game)
        } else {
            store.selection = game.id   // the carousel glides there
        }
    }

    private func drag(count n: Int) -> some Gesture {
        let unit = Carousel3D.unit(tuning)
        let wraps = looping(n)
        return DragGesture(minimumDistance: 6)
            .onChanged { value in
                let start = dragStart ?? position
                if dragStart == nil { dragStart = start }
                var p = start - value.translation.width / unit
                if !wraps {
                    let last = CGFloat(max(0, n - 1))
                    if p < 0 { p *= 0.35 } else if p > last { p = last + (p - last) * 0.35 }   // stretchy at the ends
                }
                position = p
                select(p, count: n)
            }
            .onEnded { value in
                let start = dragStart ?? position
                dragStart = nil
                let flung = start - value.predictedEndTranslation.width / unit
                let most: CGFloat = tuning.style == .tiles ? 8 : 4   // tiles are small, so a flick passes more of them
                var target = min(max(flung, position - most), position + most).rounded()
                if !wraps {
                    target = min(max(target, 0), CGFloat(max(0, n - 1)))
                }
                withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { position = target }
                select(target, count: n)
            }
    }

    // MARK: Where each card goes

    /// Where one card goes, how far it's turned and how bright it is.
    struct Placement {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var scale: CGFloat = 1
        var angle: Double = 0     // degrees about the card's upright middle line; positive turns it to face right
        var dim: Double = 0
        var opacity: Double = 1
        var depth: Double = 0     // nearer cards are drawn on top
    }

    /// The fan's measurements.
    struct FanMetrics {
        var gap: CGFloat          // from the middle card to the ones beside it
        var step: CGFloat         // between the cards further out, which stack up behind
        var angle: Double         // how far the cards beside the middle one turn
        var side: CGFloat         // how big the cards beside the middle one are
        var reach: CGFloat        // how many games show on each side
    }

    /// Upright the fan stays tight, with the cards beside the middle one tucked behind it. Sideways there's far
    /// more room, so the cards spread out towards the edges and turn less so more of each picture shows.
    static func fan(_ t: CarouselTuning) -> FanMetrics {
        let w = t.card.width
        let s = t.spread
        var m: FanMetrics
        if t.wide {
            let gap = w * (0.55 + 0.45 * s)
            let room = (t.width / 2 - gap) / 2.4          // about three cards out to the edge
            let step = min(w * (0.3 + 0.2 * s), max(w * 0.16, room))
            m = FanMetrics(gap: gap, step: step, angle: 50, side: 0.84, reach: 5)
        } else {
            m = FanMetrics(gap: w * (0.4 + 0.4 * s), step: w * (0.14 + 0.2 * s), angle: 58, side: 0.8, reach: 4)
        }
        if t.round { m.angle *= 0.78 }   // a turned circle goes thin quickly
        m.gap = max(24, m.gap)
        m.step = max(8, m.step)
        return m
    }

    /// The ring's measurements: how far the next card sits from the middle one, and the angle between them.
    /// Sideways the wheel is bigger with the cards closer round it, so it reaches out towards the edges.
    static func ring(_ t: CarouselTuning) -> (gap: CGFloat, step: Double) {
        let w = t.card.width
        let s = t.spread
        let gap = t.wide ? w * (0.75 + 0.5 * s) : w * (0.5 + 0.32 * s)
        return (max(40, gap), t.wide ? 26 : 40)
    }

    /// The space between cards in the flat row.
    static func flatSpacing(wide: Bool, spread: CGFloat) -> CGFloat {
        (wide ? 26 : 16) * (0.4 + 1.2 * spread)
    }

    /// The row of tiles: how big the ones that aren't picked are, the space between them, and the edge they start from.
    static func tiles(_ t: CarouselTuning) -> (small: CGFloat, gap: CGFloat, edge: CGFloat) {
        (t.card.width * 0.64, 5 + 10 * t.spread, Console.edge)
    }

    /// The left edge of the picked tile. From the second game on, the one before it stays in view, to go back to.
    static func tileLead(_ t: CarouselTuning, position: CGFloat) -> CGFloat {
        let m = tiles(t)
        return m.edge + max(0, min(1, position)) * (m.small + m.gap)
    }

    /// How far a swipe moves to go one game along.
    static func unit(_ t: CarouselTuning) -> CGFloat {
        switch t.style {
        case .tiles: return tiles(t).small + tiles(t).gap
        case .fan: return fan(t).gap
        case .ring: return ring(t).gap
        case .flat: return t.card.width + flatSpacing(wide: t.wide, spread: t.spread)
        }
    }

    /// Whether going past the last game comes back round to the first. That needs at least three games.
    static func loops(_ style: CarouselStyle, count: Int, loop: Bool) -> Bool {
        switch style {
        case .ring: return count >= 3
        case .fan: return loop && count >= 3
        case .flat, .tiles: return false
        }
    }

    static func loops(_ t: CarouselTuning, count: Int) -> Bool {
        loops(t.style, count: count, loop: t.loop)
    }

    /// How far a game is from the middle, in games; the shortest way round when it loops.
    static func offset(index: Int, position: CGFloat, count: Int, tuning t: CarouselTuning) -> CGFloat {
        var r = CGFloat(index) - position
        if loops(t, count: count) {
            let m = CGFloat(count)
            r -= (r / m).rounded() * m
        }
        return r
    }

    static func place(index: Int, position: CGFloat, count: Int, tuning t: CarouselTuning) -> Placement {
        let r = offset(index: index, position: position, count: count, tuning: t)
        let looped = loops(t, count: count)
        // Where a loop joins up, a game jumps from one end to the other, so it has faded out completely by then
        let seam = looped ? Double((CGFloat(count) / 2 - 0.1 - abs(r)) / 0.4) : 1
        var p = Placement()
        switch t.style {
        case .tiles:
            // The picked tile is big and the others line up with its top, to its right
            let m = tiles(t)
            let full = t.card.width
            let wide = full - min(1, abs(r)) * (full - m.small)
            let left: CGFloat
            if r >= 1 { left = full + m.gap + (r - 1) * (m.small + m.gap) }
            else if r >= 0 { left = r * (full + m.gap) }
            else { left = r * (m.small + m.gap) }
            p.x = tileLead(t, position: position) + left + wide / 2 - t.width / 2
            p.y = (wide - full) / 2
            p.scale = wide / max(1, full)
            p.depth = -Double(abs(r))
        case .ring:
            let m = ring(t)
            let step = m.step * Double.pi / 180                 // the angle between neighbours on the wheel
            let phi = Double(r) * step
            guard abs(phi) < Double.pi / 2 else {                // round the back of the wheel: hidden
                p.opacity = 0
                p.depth = -1000
                return p
            }
            let radius = m.gap / CGFloat(sin(step))
            let z = radius * CGFloat(cos(phi) - 1)               // 0 at the front, below 0 further round
            let eye = radius * 3 + t.card.width
            let s = eye / (eye - z)
            p.x = radius * CGFloat(sin(phi)) * s
            p.y = z * 0.1                                         // the far side rises a little, as if seen from above
            p.scale = s
            p.angle = phi * 180 / Double.pi                       // facing out from the wheel
            p.dim = -0.3 * (1 - cos(phi))
            let fade = (cos(phi) - 0.1) / 0.3                     // gone before a card turns side-on
            p.opacity = max(0, min(1, min(fade, seam)))
            p.depth = Double(z)
        case .fan:
            let m = fan(t)
            let a = max(-1, min(1, r))                            // the nearest neighbours turn the most
            p.x = a * m.gap + (r - a) * m.step                    // further ones stack up behind them
            p.angle = -Double(a) * m.angle                        // turned to face the middle
            p.scale = 1 - abs(a) * (1 - m.side)
            p.dim = -0.1 * Double(min(abs(r), 3))
            let fade = Double(m.reach + 1 - abs(r))
            p.opacity = max(0, min(1, min(fade, seam)))
            p.depth = -Double(abs(r))
        case .flat:
            // A straight row: the games either side are a little smaller, dimmer and turned to the middle
            let a = max(-1, min(1, r))
            p.x = r * unit(t)
            p.scale = 1 - abs(a) * 0.16
            p.angle = -Double(a) * 16
            let edge = (t.width / 2 + t.card.width - abs(p.x)) / max(1, t.card.width * 0.5)   // gone past the edge
            p.opacity = (t.solid ? 1 : 1 - Double(abs(a)) * 0.45) * Double(max(0, min(1, edge)))
            if t.solid { p.dim = -0.22 * Double(abs(a)) }
            p.depth = -Double(abs(r))
        }
        return p
    }

    /// Turns a card about its upright middle line, with perspective. Positive degrees turn it to face right:
    /// its right edge goes back and its left edge comes forward.
    static func turn(_ degrees: Double, size: CGSize) -> ProjectionTransform {
        guard abs(degrees) > 0.05, size.width > 0, size.height > 0 else { return ProjectionTransform() }
        var t = CATransform3DMakeTranslation(-size.width / 2, -size.height / 2, 0)
        t = CATransform3DConcat(t, CATransform3DMakeRotation(CGFloat(degrees * Double.pi / 180), 0, 1, 0))
        var perspective = CATransform3DIdentity
        perspective.m34 = -1 / (max(size.width, size.height) * 2.6)
        t = CATransform3DConcat(t, perspective)
        t = CATransform3DConcat(t, CATransform3DMakeTranslation(size.width / 2, size.height / 2, 0))
        return ProjectionTransform(t)
    }
}

/// Puts one card where it belongs for the carousel's position. It's animatable, so while the carousel glides
/// every frame is worked out again and the cards travel round the wheel instead of cutting across it.
struct CarouselPlacement: ViewModifier, Animatable {
    var position: CGFloat
    let index: Int
    let count: Int
    let tuning: CarouselTuning

    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    func body(content: Content) -> some View {
        let p = Carousel3D.place(index: index, position: position, count: count, tuning: tuning)
        content
            .brightness(p.dim)
            .projectionEffect(Carousel3D.turn(p.angle, size: tuning.card))
            .scaleEffect(p.scale)
            .offset(x: p.x, y: p.y)
            .opacity(p.opacity)
            .allowsHitTesting(p.opacity > 0.3)
            .zIndex(p.depth)
    }
}

// MARK: - Preview in Settings

/// A small copy of the home screen's carousel, upright or sideways, so changes to the carousel, the cards and
/// their spacing show straight away while Settings is open.
struct CarouselPreview: View {
    @EnvironmentObject var store: AppStore
    var wide: Bool? = nil   // sideways or upright; the way the phone is held unless picked

    var body: some View {
        let sideways = wide ?? store.wide
        let screen = CarouselPreview.screen(store, wide: sideways)
        let layout = HomeLayout.make(size: screen, shape: store.cardShape(wide: sideways),
                                     scale: store.cardScale(wide: sideways), style: store.carousel,
                                     spread: store.spread(wide: sideways))
        let t = store.tuning(layout: layout, width: screen.width)
        let games = store.games
        let n = games.count
        let middle = games.firstIndex { $0.id == store.selection } ?? 0
        let height = layout.carouselHeight
        Color.clear
            .aspectRatio(screen.width / max(1, height), contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    ZStack {
                        ForEach(Array(games.enumerated()), id: \.element.id) { index, game in
                            if abs(Carousel3D.offset(index: index, position: CGFloat(middle), count: n, tuning: t)) < 7 {
                                CoverCard(game: game, size: t.card, focused: index == middle, cardShape: t.shape, tile: t.style == .tiles)
                                    .modifier(CarouselPlacement(position: CGFloat(middle), index: index, count: n,
                                                                tuning: t))
                            }
                        }
                    }
                    .frame(width: screen.width, height: height)
                    .scaleEffect(geo.size.width / max(1, screen.width))
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .background(store.look.bg)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The home screen's size that way up: as last seen, or the other way's turned round.
    static func screen(_ store: AppStore, wide: Bool) -> CGSize {
        if let seen = store.lastScreen[wide] { return seen }
        let now = store.screen.width > 10 ? store.screen : CGSize(width: 402, height: 800)
        if (now.width > now.height) == wide { return now }
        // Turned round, allowing for the bits of screen kept clear at the top, bottom and sides
        return wide ? CGSize(width: now.height - 28, height: now.width - 21)
                    : CGSize(width: now.height + 21, height: now.width + 28)
    }
}
