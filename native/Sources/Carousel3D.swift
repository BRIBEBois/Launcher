import SwiftUI
import QuartzCore

// MARK: - Carousel styles

/// How the games are laid out on the home screen.
enum CarouselStyle: String, CaseIterable, Identifiable {
    case flat, fan, ring

    var id: String { rawValue }

    var label: String {
        switch self {
        case .flat: return "Flat"
        case .fan: return "3D Fan"
        case .ring: return "3D Ring"
        }
    }

    var note: String {
        switch self {
        case .flat: return "A straight row that scrolls."
        case .fan: return "The games either side turn to face the middle, like flicking through a shelf of game boxes."
        case .ring: return "The games stand on a wheel that spins round, and it loops back to the first game."
        }
    }

    /// Whether going past the last game comes back round to the first.
    var loops: Bool { self == .ring }
}

// MARK: - The 3D carousels

/// The 3D carousels. The nearby cards are drawn in one stack and each is moved, turned and scaled for where it
/// is, so the nearest card is always on top and the ring can spin round in a loop. Swipe or flick to move, tap
/// a card to bring it to the middle, and tap the middle card to play.
struct Carousel3D: View {
    @EnvironmentObject var store: AppStore
    let style: CarouselStyle
    let size: CGSize
    let layout: HomeLayout

    @State private var position: CGFloat = 0      // the game in the middle; in between while moving
    @State private var dragStart: CGFloat? = nil

    var body: some View {
        let games = store.games
        let n = games.count
        let card = layout.card
        let wide = layout.wide
        let shape = store.settings.shape
        let unit = Carousel3D.unit(style, card: card, wide: wide)
        ZStack {
            ForEach(Array(games.enumerated()), id: \.element.id) { index, game in
                if n <= 16 || abs(Carousel3D.offset(index: index, position: position, count: n, style: style)) < 8 {
                    CoverCard(game: game, size: card, focused: game.id == store.selection)
                        .contextMenu { CardMenu(game: game, shape: shape) }
                        .onTapGesture { tapped(game) }
                        .modifier(CarouselPlacement(position: position, index: index, count: n, style: style,
                                                    card: card, wide: wide))
                }
            }
        }
        .frame(width: size.width, height: layout.carouselHeight)
        .contentShape(Rectangle())
        .gesture(drag(count: n, unit: unit))
        .onAppear { follow(animated: false) }
        .onChange(of: store.selection) { _, _ in follow(animated: true) }
        .onChange(of: n) { _, _ in follow(animated: false) }
        .onChange(of: style) { _, _ in follow(animated: false) }
    }

    // MARK: Moving

    /// Glides to the picked game, the shortest way round on a ring.
    private func follow(animated: Bool) {
        guard dragStart == nil else { return }
        let games = store.games
        let n = games.count
        guard n > 0 else { return }
        let i = CGFloat(games.firstIndex { $0.id == store.selection } ?? 0)
        var target = i
        if Carousel3D.loops(style, count: n) {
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
        if Carousel3D.loops(style, count: n) {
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

    private func drag(count n: Int, unit: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                let start = dragStart ?? position
                if dragStart == nil { dragStart = start }
                var p = start - value.translation.width / unit
                if !Carousel3D.loops(style, count: n) {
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
                var target = min(max(flung, position - 4), position + 4).rounded()
                if !Carousel3D.loops(style, count: n) {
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

    /// Whether the carousel loops round. A ring needs at least three games for that.
    static func loops(_ style: CarouselStyle, count: Int) -> Bool {
        style.loops && count >= 3
    }

    /// How far a game is from the middle, in games; on a ring, the shortest way round.
    static func offset(index: Int, position: CGFloat, count: Int, style: CarouselStyle) -> CGFloat {
        var r = CGFloat(index) - position
        if loops(style, count: count) {
            let m = CGFloat(count)
            r -= (r / m).rounded() * m
        }
        return r
    }

    /// How far the next card sits from the middle one, which is also how far a swipe moves by one game.
    static func unit(_ style: CarouselStyle, card: CGSize, wide: Bool) -> CGFloat {
        let share: CGFloat = style == .ring ? (wide ? 0.62 : 0.66) : (wide ? 0.66 : 0.6)
        return max(40, card.width * share)
    }

    static func place(index: Int, position: CGFloat, count: Int, style: CarouselStyle,
                      card: CGSize, wide: Bool) -> Placement {
        let r = offset(index: index, position: position, count: count, style: style)
        let gap = unit(style, card: card, wide: wide)
        var p = Placement()
        if style == .ring {
            let step = (wide ? 32.0 : 40.0) * Double.pi / 180     // the angle between neighbours on the wheel
            let phi = Double(r) * step
            guard abs(phi) < Double.pi / 2 else {                // round the back of the wheel: hidden
                p.opacity = 0
                p.depth = -1000
                return p
            }
            let radius = gap / CGFloat(sin(step))
            let z = radius * CGFloat(cos(phi) - 1)               // 0 at the front, below 0 further round
            let eye = radius * 3 + card.width
            let s = eye / (eye - z)
            p.x = radius * CGFloat(sin(phi)) * s
            p.y = z * 0.1                                         // the far side rises a little, as if seen from above
            p.scale = s
            p.angle = phi * 180 / Double.pi                       // facing out from the wheel
            p.dim = -0.3 * (1 - cos(phi))
            var fade = (cos(phi) - 0.1) / 0.3                     // gone before a card turns side-on
            if loops(style, count: count) {
                fade = min(fade, Double((CGFloat(count) / 2 - abs(r)) / 0.5))   // and where the wheel joins up
            }
            p.opacity = max(0, min(1, fade))
            p.depth = Double(z)
        } else {
            let a = max(-1, min(1, r))                            // the nearest neighbours turn the most
            p.x = a * gap + (r - a) * card.width * 0.24          // further ones stack up behind them
            p.angle = -Double(a) * 58                             // turned to face the middle
            p.scale = 1 - abs(a) * 0.2
            p.dim = -0.1 * Double(min(abs(r), 3))
            p.opacity = Double(max(0, min(1, 5 - abs(r))))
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
    let style: CarouselStyle
    let card: CGSize
    let wide: Bool

    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    func body(content: Content) -> some View {
        let p = Carousel3D.place(index: index, position: position, count: count, style: style, card: card, wide: wide)
        content
            .brightness(p.dim)
            .projectionEffect(Carousel3D.turn(p.angle, size: card))
            .scaleEffect(p.scale)
            .offset(x: p.x, y: p.y)
            .opacity(p.opacity)
            .allowsHitTesting(p.opacity > 0.3)
            .zIndex(p.depth)
    }
}
