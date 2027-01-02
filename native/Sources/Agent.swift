import SwiftUI
import FoundationModels

// MARK: - What the assistant can do

@Generable
enum LookChoice {
    case console, neon, handheld, oled, ps5
}

@Generable
enum ShapeChoice {
    case cinema, banner, wide, square, bubble, box, tall, slim
}

@Generable
enum OutlineChoice {
    case rounded, sharp, squircle, gameboy, hud, slant, leaf, arch, pill
}

@Generable
enum SizeChoice {
    case compact, standard, large
}

@Generable
enum FramingChoice {
    case automatic, left, center, right, top, bottom
}

@Generable
enum CarouselChoice {
    case tiles, flat, fan, ring
}

@Generable
enum OrientationChoice {
    case upright, sideways, both
}

@Generable
enum SpacingChoice {
    case tight, close, normal, roomy, far
}

extension SpacingChoice {
    var value: Double {
        switch self {
        case .tight: return 0
        case .close: return 0.3
        case .normal: return 0.5
        case .roomy: return 0.75
        case .far: return 1
        }
    }
}

extension CarouselChoice {
    var style: CarouselStyle {
        switch self {
        case .tiles: return .tiles
        case .flat: return .flat
        case .fan: return .fan
        case .ring: return .ring
        }
    }
}

extension FramingChoice {
    /// The point of the picture to keep in view (0 is the left or top edge). nil is smart crop.
    var point: CGPoint? {
        switch self {
        case .left: return CGPoint(x: 0, y: 0.5)
        case .center: return CGPoint(x: 0.5, y: 0.5)
        case .right: return CGPoint(x: 1, y: 0.5)
        case .top: return CGPoint(x: 0.5, y: 0)
        case .bottom: return CGPoint(x: 0.5, y: 1)
        case .automatic: return nil
        }
    }
}

extension ShapeChoice {
    var shape: CardShape {
        switch self {
        case .cinema: return .cinema
        case .banner: return .banner
        case .wide: return .wide
        case .square: return .square
        case .bubble: return .bubble
        case .box: return .box
        case .tall: return .tall
        case .slim: return .slim
        }
    }
}

extension OutlineChoice {
    var outline: CardOutline {
        switch self {
        case .rounded: return .rounded
        case .sharp: return .sharp
        case .squircle: return .squircle
        case .gameboy: return .gameboy
        case .hud: return .hud
        case .slant: return .slant
        case .leaf: return .leaf
        case .arch: return .arch
        case .pill: return .pill
        }
    }
}

extension SizeChoice {
    var value: String {
        switch self {
        case .compact: return "compact"
        case .standard: return "standard"
        case .large: return "large"
        }
    }
}

@Generable
enum GoalChoice {
    case hoursPlayed, hoursInOneGo, timesPlayed, daysInARow, differentDays, tickItMyself
}

extension GoalChoice {
    var kind: AchievementRule.Kind {
        switch self {
        case .hoursPlayed: return .hours
        case .hoursInOneGo: return .session
        case .timesPlayed: return .opens
        case .daysInARow: return .streak
        case .differentDays: return .days
        case .tickItMyself: return .manual
        }
    }
}

/// Makes one of the player's own achievements.
struct AddAchievementTool: Tool {
    let store: AppStore
    let name = "addAchievement"
    let description = "Adds a custom trophy (an achievement) the user can earn."

    @Generable
    struct Arguments {
        @Guide(description: "A short, catchy name of one to four words.")
        var title: String
        @Guide(description: "The game's name, or all for every game together.")
        var game: String
        @Guide(description: "What unlocks it. tickItMyself is for things in a game that can't be measured, like beating a boss.")
        var goal: GoalChoice
        @Guide(description: "How many hours, times or days. 1 for tickItMyself.")
        var amount: Int
        @Guide(description: "What to do to unlock it, in a few words. Only for tickItMyself.")
        var note: String?
    }

    func call(arguments: Arguments) async throws -> String {
        await store.agentAddAchievement(title: arguments.title, game: arguments.game, kind: arguments.goal.kind,
                                        amount: arguments.amount, note: arguments.note)
    }
}

/// Looks up time played.
struct PlaytimeTool: Tool {
    let store: AppStore
    let name = "playtime"
    let description = "Looks up how long the user has played, for one game or all of them."

    @Generable
    struct Arguments {
        @Guide(description: "The game's name, or all for every game.")
        var game: String
    }

    func call(arguments: Arguments) async throws -> String {
        await store.agentPlaytime(arguments.game)
    }
}

/// Picks the best framing for every game at once.
struct OptimizeFramingTool: Tool {
    let store: AppStore
    let name = "optimizeFraming"
    let description = "Frames every game's picture with smart crop, which fills the card keeping titles and faces in view, and says which titles can't fully fit. Can also switch to the card shape that fits the pictures best."

    @Generable
    struct Arguments {
        @Guide(description: "true to frame every card shape, false for just the shape in use now.")
        var everyShape: Bool
        @Guide(description: "true to also switch to the card shape that fits the pictures best. Only when the user asks which shape or size fits best.")
        var pickBestShape: Bool
    }

    func call(arguments: Arguments) async throws -> String {
        await store.optimizeFraming(everyShape: arguments.everyShape, pickShape: arguments.pickBestShape)
    }
}

/// Slides a game's picture inside its card.
struct FrameArtTool: Tool {
    let store: AppStore
    let name = "frameArt"
    let description = "Changes which part of a game's picture stays in view. Pictures always fill the card. left, center, right, top and bottom keep that part in view. automatic goes back to smart crop, which keeps titles and faces in view."

    @Generable
    struct Arguments {
        @Guide(description: "The game's name.")
        var game: String
        @Guide(description: "Which part of the picture to keep in view. If a title or logo is cut off on one side, keep that side. automatic lets smart crop decide.")
        var keep: FramingChoice
        @Guide(description: "The card shape to change. Leave out to change the shape in use now.")
        var shape: ShapeChoice?
        @Guide(description: "true to change this game's picture in every card shape, not just one.")
        var everyShape: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        await store.frame(named: arguments.game, keep: arguments.keep, shape: arguments.shape?.shape,
                          everyShape: arguments.everyShape ?? false)
    }
}

/// Changes the launcher's look.
struct ChangeLookTool: Tool {
    let store: AppStore
    let name = "changeLook"
    let description = "Changes how the game launcher looks. Fill in only what should change."

    @Generable
    struct Arguments {
        @Guide(description: "A colour theme. It never changes the cards. console: dark and warm over the game's colours. neon: black with a cyan glow. handheld: light with a rounded font. oled: pure black and white. ps5: like a PlayStation 5, the game's art across the whole screen with white outlines.")
        var look: LookChoice?
        @Guide(description: "Card shape. cinema is 21:9, banner is like Steam's game headers, wide is 16:9 like a TV, square is 1:1, box is 3:4 like a game box, tall is 2:3 like a poster, slim is 9:16 like a phone screen.")
        var shape: ShapeChoice?
        @Guide(description: "How big the cards are.")
        var cardSize: SizeChoice?
        @Guide(description: "How the games are laid out. flat is a straight row. fan is 3D like Cover Flow: the games either side turn to face the middle. ring is 3D: the games stand on a wheel that spins round and loops.")
        var carousel: CarouselChoice?
        @Guide(description: "How far apart the cards in the carousel are, from tight to far. normal is the usual spacing.")
        var spacing: SpacingChoice?
        @Guide(description: "Which way up the phone the shape, size and spacing are for: upright, sideways or both. Leave out for both.")
        var orientation: OrientationChoice?
        @Guide(description: "Whether the 3D fan loops from the last game back to the first, so there are always games on both sides.")
        var loop: Bool?
        @Guide(description: "The card outline. squircle is the iPhone app icon shape, gameboy has one big curved corner, hud has cut corners like sci-fi menus, slant has angled sides like Persona's menus, leaf rounds two opposite corners, arch has a rounded top, pill has fully rounded ends.")
        var outline: OutlineChoice?
        @Guide(description: "Accent colour for buttons and highlights, as a hex code like #ff3b30.")
        var accent: String?
        @Guide(description: "New text for the title at the top of the screen.")
        var header: String?
        @Guide(description: "Whether smart crop is on.")
        var smartCrop: Bool?
        @Guide(description: "Whether haptic feedback is on.")
        var haptics: Bool?
    }

    func call(arguments: Arguments) async throws -> String {
        let look: String?
        switch arguments.look {
        case .console?: look = "console"
        case .neon?: look = "neon"
        case .handheld?: look = "handheld"
        case .oled?: look = "oled"
        case .ps5?: look = "ps5"
        case nil: look = nil
        }
        return await store.agentChange(look: look, shape: arguments.shape?.shape, size: arguments.cardSize?.value,
                                       carousel: arguments.carousel?.style, outline: arguments.outline?.outline,
                                       accent: arguments.accent, header: arguments.header,
                                       smartCrop: arguments.smartCrop, haptics: arguments.haptics,
                                       spacing: arguments.spacing?.value, loop: arguments.loop,
                                       sideways: arguments.orientation.flatMap { o -> Bool? in
                                           switch o {
                                           case .upright: return false
                                           case .sideways: return true
                                           case .both: return nil
                                           }
                                       })
    }
}

/// Downloads art made for each card shape.
struct FindArtTool: Tool {
    let store: AppStore
    let name = "findArt"
    let description = "Downloads English cover art made for every card shape from the internet, for one game or for all games."

    @Generable
    struct Arguments {
        @Guide(description: "The game's name, or all for every game.")
        var game: String
        @Guide(description: "Which version, when several games share a name: a year like 1998, or words like original, remake, 3D, HD or Switch 2. Leave out unless the user says which.")
        var version: String?
    }

    func call(arguments: Arguments) async throws -> String {
        await store.findArt(matching: arguments.game, version: arguments.version)
    }
}

extension AppStore {
    /// The assistant's way of moving a picture inside a card. Returns what happened, in words.
    func frame(named name: String, keep: FramingChoice, shape: CardShape?, everyShape: Bool) -> String {
        guard let game = game(named: name) else { return "There's no game called \(name) in the launcher." }
        let shapes = (everyShape ? CardShape.allCases : [shape ?? shownShape]).filter { game.picture(for: $0) != nil }
        guard !shapes.isEmpty else { return "\(game.title) has no picture there yet." }
        for s in shapes {
            setFraming(keep.point, for: game.id, shape: s)
        }
        let card = everyShape ? "\(game.title)'s cards" : "\(game.title)'s \(shapes[0].label.lowercased()) card"
        guard let point = keep.point else {
            return "\(card) \(everyShape ? "are" : "is") back to smart crop."
        }
        let side = point.x == 0 ? "left" : point.x == 1 ? "right" : point.y == 0 ? "top" : point.y == 1 ? "bottom" : "middle"
        return "\(card) now \(everyShape ? "keep" : "keeps") the \(side) of the picture in view."
    }

    private func meansAll(_ name: String) -> Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return n.isEmpty || ["all", "every game", "all games", "any", "any game", "everything"].contains(n)
    }

    /// The assistant's way of making an achievement.
    func agentAddAchievement(title: String, game name: String, kind: AchievementRule.Kind, amount: Int, note: String?) -> String {
        var found: Game? = nil
        if !meansAll(name) {
            found = game(named: name)
            if found == nil { return "There's no game called \(name) in the launcher." }
        }
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return "It needs a name." }
        let icons: [AchievementRule.Kind: String] = [.hours: "hourglass", .session: "flame.fill", .opens: "gamecontroller.fill",
                                                     .streak: "calendar", .days: "calendar", .manual: "flag.checkered"]
        let goal = kind == .manual ? 1 : Double(min(max(amount, 1), 10_000))
        let item = Achievement(title: String(title.prefix(40)), icon: icons[kind] ?? "trophy.fill", tier: .silver, game: found?.id,
                               rule: AchievementRule(kind: kind, amount: goal), note: kind == .manual ? note : nil, custom: true)
        keep(item)
        return "Added \(item.title): \(item.detail(found?.title)). It's with \(found?.title ?? "all games together") under Trophies."
    }

    /// The assistant's way of looking up time played.
    func agentPlaytime(_ name: String) -> String {
        let log = play
        if !meansAll(name) {
            guard let game = game(named: name) else { return "There's no game called \(name) in the launcher." }
            guard let line = timeLine(game.id) else { return "No time recorded for \(game.title) yet." }
            return "\(game.title): \(line). On \(log.days(game.id).count) different days."
        }
        let week = log.lastDays(7).reduce(0) { $0 + $1.seconds }
        let top = log.ranking().prefix(5).map { "\(title(of: $0.game) ?? "a removed game") \(PlayText.length($0.seconds))" }.joined(separator: ", ")
        let done = achievements.filter { log.unlocked[$0.id] != nil }.count
        return "All games: \(PlayText.length(log.total(nil))). Last 7 days: \(PlayText.short(week)). Today: \(PlayText.short(log.today())). Most played: \(top.isEmpty ? "nothing yet" : top). \(done) trophies earned."
    }

    /// The assistant's way of changing settings. Returns what changed, in words.
    func agentChange(look: String?, shape: CardShape?, size: String?, carousel: CarouselStyle?, outline: CardOutline?,
                     accent: String?, header: String?, smartCrop: Bool?, haptics: Bool?,
                     spacing: Double? = nil, loop: Bool? = nil, sideways: Bool? = nil) -> String {
        var done: [String] = []
        // Shape, size and spacing are set upright, sideways or (when sideways is nil) both
        let ways: [Bool] = sideways.map { [$0] } ?? [false, true]
        let which = sideways.map { $0 ? " sideways" : " upright" } ?? ""
        if let look, let preset = Look.all.first(where: { $0.id == look }) {
            apply(preset)
            done.append("the look to \(preset.name)")
        }
        // The row of tiles has a shape of its own, so asking for another shape goes back to cards
        if shape != nil || outline != nil, carousel == nil, self.carousel == .tiles {
            settings.carousel = nil
            done.append("the home screen to a row of cards")
        }
        if let shape {
            for w in ways { setShape(shape, wide: w) }
            done.append("cards to \(shape.label.lowercased())\(which)")
        }
        if let size {
            for w in ways { setSize(size, wide: w) }
            done.append("card size to \(size)\(which)")
        }
        if let carousel {
            settings.carousel = carousel == .flat ? nil : carousel.rawValue
            done.append("the carousel to \(carousel.label)")
        }
        if let spacing {
            for w in ways { setSpread(w || spacing != 0.5 ? spacing : nil, wide: w) }
            done.append("the card spacing\(which)")
        }
        if let loop {
            settings.loop = loop
            done.append("looping \(loop ? "on" : "off")")
        }
        if let outline {
            settings.outline = outline == .rounded ? nil : outline.rawValue
            done.append("the card outline to \(outline.label)")
        }
        if let accent {
            let hex = accent.trimmingCharacters(in: CharacterSet(charactersIn: "# ")).lowercased()
            if hex.count == 6, hex.allSatisfy({ $0.isHexDigit }) {
                settings.accent = "#" + hex
                done.append("the accent to #\(hex)")
            }
        }
        if let header, !header.trimmingCharacters(in: .whitespaces).isEmpty {
            settings.header = header
            done.append("the title to \(header)")
        }
        if let smartCrop {
            settings.smartCrop = smartCrop
            done.append("smart crop \(smartCrop ? "on" : "off")")
        }
        if let haptics {
            settings.haptics = haptics
            done.append("haptics \(haptics ? "on" : "off")")
        }
        return done.isEmpty ? "Nothing changed." : "Changed " + done.joined(separator: ", ") + "."
    }
}

// MARK: - The conversation

@MainActor
final class Agent: ObservableObject {
    struct Message: Identifiable {
        let id = UUID()
        let mine: Bool
        let text: String
    }

    @Published var messages: [Message] = []
    @Published var thinking = false
    @Published var canUndo = false

    private var session: LanguageModelSession? = nil
    private var before: (Prefs, [Game], [Achievement])? = nil

    /// Why Apple's on-device AI can't be used right now, if it can't.
    static var problem: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            return nil
        case .unavailable(let reason):
            switch reason {
            case .deviceNotEligible:
                return "This iPhone can't run Apple Intelligence, which the assistant needs."
            case .appleIntelligenceNotEnabled:
                return "Turn on Apple Intelligence in the Settings app (Apple Intelligence & Siri), then try again."
            case .modelNotReady:
                return "Apple Intelligence is still getting ready on this iPhone. Try again in a little while."
            @unknown default:
                return "Apple Intelligence isn't available right now."
            }
        @unknown default:
            return "Apple Intelligence isn't available right now."
        }
    }

    private func makeSession(_ store: AppStore) -> LanguageModelSession {
        let s = store.settings
        let titles = store.games.map { $0.title }.joined(separator: ", ")
        let instructions = """
        You are the assistant inside Launcher 2, a game launcher on the user's iPhone.
        changeLook changes the look (colours only), the card shape, the card size, the spacing and the carousel. findArt downloads cover art for every card shape. \
        frameArt changes which part of one game's picture stays in view. optimizeFraming frames every game with smart crop at once. \
        addAchievement makes a custom achievement, which the launcher calls a trophy. playtime looks up time played; never guess times.
        Looks are colour themes and never change the cards: console (dark and warm), neon (black, cyan glow), handheld (light, rounded font), oled (pure black), ps5 (like a PlayStation 5: the game's art across the screen, white outlines). \
        Card shape, size and spacing are set separately for upright and sideways; use orientation when the user says which way up.
        Card shapes from widest to tallest: cinema 21:9, banner (like Steam's game headers), wide 16:9, square, bubble (round, like the PS Vita), box 3:4, tall 2:3, slim 9:16. Card sizes: compact, standard, large.
        Card outlines: rounded, sharp, squircle, gameboy, hud, slant, leaf, arch, pill.
        Carousels: tiles (small square tiles along the top with the picked game filling the screen, like a PlayStation 5; card shape and outline don't apply), flat (a straight row), fan (3D, like Cover Flow), ring (3D, a spinning wheel that loops). "3D carousel" means ring unless the user says fan or Cover Flow. \
        Card spacing goes tight, close, normal, roomy, far; "further apart" or "spread out" means one step more than now. The fan can loop round or stop at the ends.
        Pictures always fill the card; there is no option to show the whole picture.
        When asked to optimise, fix or tidy the framing, sizing or cropping, use optimizeFraming (everyShape true unless the user means one shape). \
        When one game's title or logo is cut off, use frameArt to keep that side in view, or automatic to let smart crop find it. \
        If findArt says several games share a name, ask the user which version (give the years), then call findArt again with version. \
        The exact game matters: an original and its remake have different art.
        The user's games: \(titles.isEmpty ? "none yet" : titles).
        Right now: look \(s.look), upright \(store.shape(wide: false).rawValue) cards at \(store.sizeName(wide: false)) size and \(spacingName(store.spread(wide: false))) spacing, sideways \(store.shape(wide: true).rawValue) cards at \(store.sizeName(wide: true)) size and \(spacingName(store.spread(wide: true))) spacing, \(store.outline.rawValue) outline, \(store.carousel.rawValue) carousel, fan looping \(store.loopFan ? "on" : "off"), accent \(s.accent ?? store.look.accent.hexString), title "\(s.header)".
        Always use the tools to make changes. Then reply in one or two short sentences saying what you changed. \
        If the user asks for something the tools can't do, say it isn't possible yet.
        """
        let tools: [any Tool] = [ChangeLookTool(store: store), FindArtTool(store: store),
                                 FrameArtTool(store: store), OptimizeFramingTool(store: store),
                                 AddAchievementTool(store: store), PlaytimeTool(store: store)]
        return LanguageModelSession(tools: tools) {
            instructions
        }
    }

    /// The spacing in the assistant's words.
    private func spacingName(_ s: CGFloat) -> String {
        if s < 0.15 { return "tight" }
        if s < 0.4 { return "close" }
        if s < 0.62 { return "normal" }
        if s < 0.88 { return "roomy" }
        return "far"
    }

    func send(_ prompt: String, store: AppStore) async {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !thinking else { return }
        messages.append(Message(mine: true, text: text))
        if let problem = Agent.problem {
            messages.append(Message(mine: false, text: problem))
            return
        }
        thinking = true
        before = (store.settings, store.games, store.play.custom)
        let session = self.session ?? makeSession(store)
        self.session = session
        do {
            let reply = try await session.respond(to: text)
            messages.append(Message(mine: false, text: reply.content))
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize:
                self.session = nil
                messages.append(Message(mine: false, text: "This chat got too long for me to keep track of, so I've started fresh. Please ask again."))
            case .guardrailViolation:
                messages.append(Message(mine: false, text: "Apple's AI wouldn't answer that one. Try wording it differently."))
            default:
                messages.append(Message(mine: false, text: "Something went wrong: \(error.localizedDescription)"))
            }
        } catch {
            messages.append(Message(mine: false, text: "Something went wrong: \(error.localizedDescription)"))
        }
        thinking = false
        if let before { canUndo = before.0 != store.settings || before.1 != store.games || before.2 != store.play.custom }
    }

    func undo(_ store: AppStore) {
        guard let before else { return }
        store.settings = before.0
        store.games = before.1
        store.play.custom = before.2
        self.before = nil
        canUndo = false
        messages.append(Message(mine: false, text: "Undone. Everything is back how it was."))
    }
}

// MARK: - The Ask screen

struct AgentView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var agent = Agent()
    @State private var text = ""

    private var ideas: [String] {
        var list = ["Find art for every game", "Use the PS5 style tiles", "Spin my games on a 3D ring", "Make it neon with slim cards",
                    "Optimize the framing for every card shape", "Spread my games further apart"]
        if let game = store.selectedGame {
            list.append("Make a trophy for 20 hours in \(game.title)")
            list.append("How long have I played this week?")
            list.append("Keep the left of \(game.title)'s picture in view")
        }
        list += ["Game Boy outline with box cards", "HUD outline, cinema cards", "Bubble cards like the PS Vita"]
        return list
    }

    var body: some View {
        let look = store.look
        VStack(spacing: 0) {
            ConsoleHeader(title: "Ask Launcher") {
                Button("Undo") { agent.undo(store) }
                    .disabled(!agent.canUndo || agent.thinking)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if agent.messages.isEmpty { intro }
                        ForEach(agent.messages) { message in
                            bubble(message).id(message.id)
                        }
                        if agent.thinking {
                            HStack(spacing: 10) {
                                ProgressView()
                                Text(store.artProgress ?? "Working on it…")
                                    .foregroundStyle(look.dim)
                            }
                            .padding(.top, 4)
                        }
                    }
                    .frame(maxWidth: Console.widest, alignment: .leading)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, Console.edge)
                    .padding(.vertical, 12)
                }
                .scrollDismissesKeyboard(.interactively)
                .scrollEdgeEffectHidden(true, for: .all)
                .onChange(of: agent.messages.count) { _, _ in
                    if let last = agent.messages.last?.id {
                        withAnimation { proxy.scrollTo(last, anchor: .bottom) }
                    }
                }
            }
            inputBar
        }
        .font(.system(size: 17, design: look.design))
        .consoleScreen()
        .onDisappear { store.cleanUpFiles() }
    }

    private var intro: some View {
        let look = store.look
        return VStack(alignment: .leading, spacing: 22) {
            Text("Tell me how you want the launcher to look, or ask me to find art, make trophies or look up your playtime.")
                .foregroundStyle(look.dim)
            if let problem = Agent.problem {
                Text(problem)
                    .font(.system(size: 14, design: look.design))
                    .foregroundStyle(look.warn)
            }
            ConsoleRows {
                Section("Try one of these") {
                    ForEach(ideas, id: \.self) { idea in
                        Button(idea) { Task { await agent.send(idea, store: store) } }
                    }
                }
            }
        }
    }

    private func bubble(_ message: Agent.Message) -> some View {
        let look = store.look
        return HStack {
            if message.mine { Spacer(minLength: 40) }
            Text(message.text)
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(message.mine ? store.accent : look.ink.opacity(0.1)))
                .foregroundStyle(message.mine ? (store.accent.isLight ? Color.black : Color.white) : look.ink)
            if !message.mine { Spacer(minLength: 40) }
        }
    }

    private var inputBar: some View {
        let look = store.look
        return HStack(spacing: 12) {
            TextField("Ask for a change…", text: $text)
                .submitLabel(.send)
                .onSubmit(send)
                .padding(.horizontal, 16)
                .frame(height: 46)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(look.ink.opacity(0.1)))
            Button("Send", action: send)
                .buttonStyle(ConsolePill(main: true))
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || agent.thinking)
        }
        .frame(maxWidth: Console.widest)
        .padding(.horizontal, Console.edge)
        .padding(.vertical, 10)
    }

    private func send() {
        let prompt = text
        text = ""
        Task { await agent.send(prompt, store: store) }
    }
}
