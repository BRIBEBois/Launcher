import SwiftUI
import UIKit

// MARK: - The launcher's own pages
// Every page is built from these parts, so they all look and work the same: a big light title, plain rows with a thin
// line between them, the answer at the right, and a bright outline round whatever is being pressed.

extension Look {
    /// Second lines, values and whatever isn't picked.
    var dim: Color { ink.opacity(0.6) }
    /// The line between two rows.
    var hair: Color { ink.opacity(0.13) }
    /// Behind something that stands out from the page.
    var panel: Color { ink.opacity(0.07) }
    var bad: Color { dark ? Color(hex: "#ff7a70") : Color(hex: "#c02418") }
    var warn: Color { dark ? Color(hex: "#ffb454") : Color(hex: "#a85800") }
    var good: Color { dark ? Color(hex: "#5fd38d") : Color(hex: "#1c7a45") }
}

enum Console {
    /// From the screen's edge to the words.
    static let edge: CGFloat = 24
    /// Above and below the words in a row. A row is at least 50 points high, so it's easy to hit.
    static let row: CGFloat = 13
    static let widest: CGFloat = 760
}

/// Near black with a soft light from the upper left. Looks with a light of their own use its colours.
struct ConsoleBackdrop: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        let look = store.look
        GeometryReader { geo in
            let reach = max(geo.size.width, geo.size.height)
            ZStack {
                look.bg
                if let light = look.light {
                    LinearGradient(colors: [Color(hex: "#0d121d"), look.bg], startPoint: .topLeading, endPoint: .bottomTrailing)
                    RadialGradient(colors: [light.near.opacity(0.42), light.far.opacity(0.28), Color.clear],
                                   center: UnitPoint(x: 0.14, y: -0.12), startRadius: 0, endRadius: reach * 0.72)
                } else if look.dark {
                    RadialGradient(colors: [look.ink.opacity(0.1), Color.clear],
                                   center: UnitPoint(x: 0.14, y: -0.12), startRadius: 0, endRadius: reach * 0.7)
                }
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Pages

/// A page with a title and rows under it.
struct ConsolePage<Content: View, Actions: View>: View {
    let title: String
    let game: String?
    let content: Content
    let actions: Actions

    init(_ title: String, game: String? = nil, @ViewBuilder content: () -> Content, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.game = game
        self.content = content()
        self.actions = actions()
    }

    var body: some View {
        VStack(spacing: 0) {
            ConsoleHeader(title: title, game: game) { actions }
            ConsoleScroll { ConsoleRows { content } }
        }
        .consoleScreen()
    }
}

extension ConsolePage where Actions == EmptyView {
    init(_ title: String, game: String? = nil, @ViewBuilder content: () -> Content) {
        self.init(title, game: game, content: content, actions: { EmptyView() })
    }
}

/// What a page scrolls, as wide as is comfortable to read.
struct ConsoleScroll<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            content
                .frame(maxWidth: Console.widest, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, Console.edge)
                .padding(.top, 10)
                .padding(.bottom, 36)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollEdgeEffectHidden(true, for: .all)
    }
}

/// Back, the page's name, and what can be done to the whole page.
struct ConsoleHeader<Actions: View>: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let title: String
    var game: String? = nil   // its picture goes beside the title
    @ViewBuilder let actions: Actions

    var body: some View {
        let look = store.look
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(look.ink.opacity(0.9))
                    .frame(width: 36, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back")
            if let game {
                GameThumb(id: game, size: 32)
            }
            Text(title)
                .font(.system(size: 24, weight: .light, design: look.design))
                .foregroundStyle(look.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            actions
                .buttonStyle(ConsolePill(small: true))
                .labelStyle(.titleOnly)
        }
        .padding(.leading, 10)
        .padding(.trailing, Console.edge)
        .frame(height: 56)
    }
}

extension View {
    /// The page's background, its colours, and going back with a swipe.
    func consoleScreen() -> some View { modifier(ConsoleScreen()) }

    /// For pages that stay an ordinary list, because they're long or can be put in order.
    func consoleList() -> some View { modifier(ConsoleList()) }
}

private struct ConsoleScreen: ViewModifier {
    @EnvironmentObject var store: AppStore

    func body(content: Content) -> some View {
        let look = store.look
        content
            .foregroundStyle(look.ink)
            .tint(look.ink)
            .background { ConsoleBackdrop() }
            .background { SwipeBack().frame(width: 0, height: 0) }
            .overlay { PageMessages() }
            .toolbar(.hidden, for: .navigationBar)
    }
}

private struct ConsoleList: ViewModifier {
    @EnvironmentObject var store: AppStore

    func body(content: Content) -> some View {
        content
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollEdgeEffectHidden(true, for: .all)
            .font(.system(size: 17, design: store.look.design))
            .foregroundStyle(store.look.ink)
    }
}

/// Pages have a title of their own instead of iPhone's bar, and iPhone only goes back with a swipe when the bar shows.
private struct SwipeBack: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Helper { Helper() }
    func updateUIViewController(_ helper: Helper, context: Context) {}

    final class Helper: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let swipe = navigationController?.interactivePopGestureRecognizer else { return }
            swipe.isEnabled = true
            swipe.delegate = self
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            (navigationController?.viewControllers.count ?? 0) > 1
        }
    }
}

/// What the launcher has to say while a page is open.
private struct PageMessages: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        if let text = store.busy { BusyView(text: text) } else if let text = store.toast { ToastView(text: text) }
    }
}

// MARK: - Rows

/// Sections of rows, written like a Form. Each view in a section becomes a row with a thin line under it.
struct ConsoleRows<Content: View>: View {
    @EnvironmentObject var store: AppStore
    @ViewBuilder let content: Content

    var body: some View {
        let look = store.look
        VStack(alignment: .leading, spacing: 30) {
            ForEach(sections: content) { section in
                VStack(alignment: .leading, spacing: 0) {
                    if !section.header.isEmpty {
                        section.header
                            .font(.system(size: 14, weight: .medium, design: look.design))
                            .foregroundStyle(look.dim)
                            .padding(.bottom, 2)
                            .accessibilityAddTraits(.isHeader)
                    }
                    ForEach(section.content) { row in
                        VStack(spacing: 0) {
                            row
                                .frame(maxWidth: .infinity, minHeight: 24, alignment: .leading)
                                .padding(.vertical, Console.row)
                            if row.id != section.content.last?.id {
                                Rectangle().fill(look.hair).frame(height: 1)
                            }
                        }
                    }
                    if !section.footer.isEmpty {
                        section.footer
                            .font(.system(size: 13, design: look.design))
                            .foregroundStyle(look.dim)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, section.content.isEmpty ? 0 : 6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .consoleRowStyles()
    }
}

extension View {
    /// How everything in a row looks.
    func consoleRowStyles() -> some View { modifier(ConsoleRowStyles()) }
}

private struct ConsoleRowStyles: ViewModifier {
    @EnvironmentObject var store: AppStore

    func body(content: Content) -> some View {
        content
            .font(.system(size: 17, design: store.look.design))
            .foregroundStyle(store.look.ink)
            .tint(store.look.ink)
            .buttonStyle(ConsoleRowButton())
            .toggleStyle(ConsoleToggle())
            .labeledContentStyle(ConsoleValue())
            .labelStyle(.titleOnly)
            .textFieldStyle(.plain)
    }
}

/// A row that does something. Pressing it lights it up and outlines it.
struct ConsoleRowButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        @EnvironmentObject var store: AppStore
        @Environment(\.isEnabled) private var enabled
        let configuration: ButtonStyleConfiguration

        var body: some View {
            let look = store.look
            configuration.label
                .foregroundStyle(configuration.role == .destructive ? look.bad : look.ink)
                .opacity(enabled ? 1 : 0.35)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle().inset(by: -Console.row))
                .background {
                    ConsoleFocus(radius: 8)
                        .padding(.horizontal, -14)
                        .padding(.vertical, 1 - Console.row)
                        .opacity(configuration.isPressed ? 1 : 0)
                        .animation(configuration.isPressed ? nil : .easeOut(duration: 0.3), value: configuration.isPressed)
                }
        }
    }
}

/// The bright outline round what's being pressed.
struct ConsoleFocus: View {
    @EnvironmentObject var store: AppStore
    var radius: CGFloat = 10

    var body: some View {
        let ink = store.look.ink
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(ink.opacity(0.1))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(ink.opacity(0.95), lineWidth: 2)
            }
    }
}

/// A switch, with its name at the left. The whole row turns it.
struct ConsoleToggle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 16) {
                configuration.label
                Spacer(minLength: 0)
                ConsoleSwitch(on: configuration.isOn)
            }
        }
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch)
        }
    }
}

private struct ConsoleSwitch: View {
    @EnvironmentObject var store: AppStore
    let on: Bool

    var body: some View {
        let look = store.look
        Capsule()
            .fill(on ? look.ink : Color.clear)
            .overlay { Capsule().strokeBorder(look.ink.opacity(on ? 1 : 0.55), lineWidth: 2) }
            .overlay(alignment: on ? .trailing : .leading) {
                Circle()
                    .fill(on ? look.bg : look.ink.opacity(0.75))
                    .frame(width: 16, height: 16)
                    .padding(.horizontal, 5)
            }
            .frame(width: 46, height: 26)
            .animation(.easeOut(duration: 0.16), value: on)
    }
}

/// A name at the left and what it says at the right.
struct ConsoleValue: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        @EnvironmentObject var store: AppStore
        let configuration: LabeledContentStyleConfiguration

        var body: some View {
            HStack(spacing: 16) {
                configuration.label
                Spacer(minLength: 0)
                configuration.content
                    .foregroundStyle(store.look.dim)
                    .multilineTextAlignment(.trailing)
            }
        }
    }
}

/// Picks one of a few. The choices open under the row, with a tick at the one that's on.
struct ConsoleChoice<Value: Hashable>: View {
    @EnvironmentObject var store: AppStore
    let title: String
    @Binding var value: Value
    let options: [(value: Value, label: String)]
    @State private var open = false

    init(_ title: String, value: Binding<Value>, options: [(value: Value, label: String)]) {
        self.title = title
        _value = value
        self.options = options
    }

    var body: some View {
        let look = store.look
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeOut(duration: 0.18)) { open.toggle() }
            } label: {
                HStack(spacing: 10) {
                    Text(title)
                    Spacer(minLength: 6)
                    Text(options.first { $0.value == value }?.label ?? "")
                        .foregroundStyle(look.dim)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(look.dim)
                        .rotationEffect(.degrees(open ? 180 : 0))
                }
            }
            .accessibilityValue(options.first { $0.value == value }?.label ?? "")
            if open {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(options.indices, id: \.self) { i in
                        ConsoleTick(options[i].label, on: options[i].value == value) {
                            value = options[i].value
                            withAnimation(.easeOut(duration: 0.18)) { open = false }
                        }
                        .padding(.vertical, 11)
                    }
                }
                .padding(.horizontal, 14)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(look.panel))
                .padding(.top, Console.row)
                .transition(.opacity)
            }
        }
    }
}

/// A number with a minus and a plus.
struct ConsoleStepper: View {
    @EnvironmentObject var store: AppStore
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let text: (Double) -> String

    init(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double, text: @escaping (Double) -> String) {
        self.title = title
        _value = value
        self.range = range
        self.step = step
        self.text = text
    }

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
            Spacer(minLength: 8)
            change("minus", "Less", -step)
            Text(text(value))
                .foregroundStyle(store.look.dim)
                .monospacedDigit()
                .lineLimit(1)
                .frame(minWidth: 84)
            change("plus", "More", step)
        }
    }

    private func change(_ symbol: String, _ name: String, _ by: Double) -> some View {
        let next = min(max(value + by, range.lowerBound), range.upperBound)
        return Button {
            value = next
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .frame(width: 40, height: 34)
                .background(Capsule().fill(store.look.ink.opacity(0.12)))
                .contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .disabled(next == value)
        .opacity(next == value ? 0.35 : 1)
        .accessibilityLabel("\(name), \(title)")
    }
}

/// One choice out of several, with a tick when it's the one.
struct ConsoleTick: View {
    @EnvironmentObject var store: AppStore
    let title: String
    let note: String?
    let on: Bool
    let action: () -> Void

    init(_ title: String, note: String? = nil, on: Bool, action: @escaping () -> Void) {
        self.title = title
        self.note = note
        self.on = on
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .fontWeight(on ? .semibold : .regular)
                    if let note {
                        Text(note)
                            .font(.system(size: 13, design: store.look.design))
                            .foregroundStyle(store.look.dim)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "checkmark")
                    .font(.system(size: 15, weight: .semibold))
                    .opacity(on ? 1 : 0)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A round-ended button: white when it's the main one.
struct ConsolePill: ButtonStyle {
    var main = false
    var small = false

    func makeBody(configuration: Configuration) -> some View { Pill(configuration: configuration, main: main, small: small) }

    private struct Pill: View {
        @EnvironmentObject var store: AppStore
        @Environment(\.isEnabled) private var enabled
        let configuration: ButtonStyleConfiguration
        let main: Bool
        let small: Bool

        var body: some View {
            let look = store.look
            configuration.label
                .font(.system(size: small ? 15 : 17, weight: .semibold, design: look.design))
                .lineLimit(1)
                .fixedSize()
                .foregroundStyle(main ? (store.accent.isLight ? Color.black.opacity(0.88) : Color.white)
                                 : configuration.role == .destructive ? look.bad : look.ink)
                .padding(.horizontal, small ? 16 : 26)
                .frame(minHeight: small ? 34 : 46)
                .background(Capsule().fill(main ? store.accent : look.ink.opacity(0.12)))
                .overlay { Capsule().strokeBorder(look.ink, lineWidth: 2).padding(-4).opacity(configuration.isPressed ? 1 : 0) }
                .opacity(enabled ? 1 : 0.35)
                .contentShape(Capsule().inset(by: -5))
        }
    }
}

/// A card that can be pressed. It keeps its own look and gets the outline while it's pressed.
struct ConsoleCardButton: ButtonStyle {
    var radius: CGFloat = 12

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay { if configuration.isPressed { ConsoleFocus(radius: radius) } }
    }
}

/// How far along something is.
struct ConsoleBar: View {
    @EnvironmentObject var store: AppStore
    let part: Double
    var height: CGFloat = 4

    var body: some View {
        let ink = store.look.ink
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(ink.opacity(0.2))
                if part > 0 { Capsule().fill(store.accent).frame(width: max(height, geo.size.width * min(1, part))) }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

// MARK: - Pages in parts

/// One part of a page, like Appearance in System.
struct ConsolePart: Identifiable {
    let id: String
    let content: AnyView

    init<V: View>(_ name: String, @ViewBuilder _ content: () -> V) {
        id = name
        self.content = AnyView(content())
    }
}

/// A page with its parts listed down the left and the picked one's rows at the right. Upright there's no room beside
/// the rows, so the parts go across the top.
struct ConsoleSplit<Actions: View>: View {
    @EnvironmentObject var store: AppStore
    let title: String
    let game: String?
    let parts: [ConsolePart]
    let actions: Actions
    @State private var picked: String

    init(_ title: String, game: String? = nil, start: String? = nil, parts: [ConsolePart], @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.game = game
        self.parts = parts
        self.actions = actions()
        _picked = State(initialValue: start ?? parts.first?.id ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            ConsoleHeader(title: title, game: game) { actions }
            GeometryReader { geo in
                if geo.size.width > 600 {
                    HStack(alignment: .top, spacing: 0) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(parts) { name($0, down: true) }
                            }
                            .padding(.leading, 56)
                            .padding(.trailing, 12)
                            .padding(.top, 10)
                            .padding(.bottom, 30)
                        }
                        .scrollEdgeEffectHidden(true, for: .all)
                        .frame(width: min(270, geo.size.width * 0.32))
                        rows
                    }
                } else {
                    VStack(spacing: 0) {
                        if parts.count > 1 {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 24) {
                                    ForEach(parts) { name($0, down: false) }
                                }
                                .padding(.horizontal, Console.edge)
                            }
                            .frame(height: 44)
                        }
                        rows
                    }
                }
            }
        }
        .consoleScreen()
    }

    private var rows: some View {
        ConsoleScroll {
            ConsoleRows { (parts.first { $0.id == picked } ?? parts.first)?.content }
        }
        .id(picked)
        .transition(.opacity)
    }

    private func name(_ part: ConsolePart, down: Bool) -> some View {
        let on = part.id == picked
        let look = store.look
        return Button {
            withAnimation(.easeOut(duration: 0.16)) { picked = part.id }
        } label: {
            Text(part.id)
                .font(.system(size: 17, weight: on ? .medium : .regular, design: look.design))
                .foregroundStyle(look.ink.opacity(on ? 1 : 0.45))
                .lineLimit(down ? 2 : 1)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: down ? .infinity : nil, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension ConsoleSplit where Actions == EmptyView {
    init(_ title: String, game: String? = nil, start: String? = nil, parts: [ConsolePart]) {
        self.init(title, game: game, start: start, parts: parts, actions: { EmptyView() })
    }
}

// MARK: - Questions

/// One answer to a question that fills the screen.
struct ConsoleAnswer {
    let title: String
    var role: ButtonRole? = nil
    let action: @MainActor () -> Void

    init(_ title: String, role: ButtonRole? = nil, action: @escaping @MainActor () -> Void) {
        self.title = title
        self.role = role
        self.action = action
    }
}

extension View {
    /// A question over the whole page, with its answers under it. Cancel is always there.
    func consoleQuestion(_ title: String, isPresented: Binding<Bool>, message: String? = nil, cancel: String? = "Cancel",
                         answers: [ConsoleAnswer]) -> some View {
        modifier(ConsoleAsks(title: title, shown: isPresented, message: message, cancel: cancel, answers: answers))
    }
}

private struct ConsoleAsks: ViewModifier {
    let title: String
    @Binding var shown: Bool
    let message: String?
    let cancel: String?
    let answers: [ConsoleAnswer]

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(shown)
            .overlay {
                if shown {
                    ConsoleQuestion(title: title, message: message, cancel: cancel, answers: answers) { shown = false }
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.18), value: shown)
    }
}

struct ConsoleQuestion: View {
    @EnvironmentObject var store: AppStore
    let title: String
    var message: String? = nil
    var cancel: String? = "Cancel"
    let answers: [ConsoleAnswer]
    let close: @MainActor () -> Void

    var body: some View {
        let look = store.look
        ZStack {
            Rectangle().fill(.ultraThinMaterial).ignoresSafeArea()
            look.bg.opacity(0.78).ignoresSafeArea()
            ViewThatFits(in: .vertical) {
                words(look)
                ScrollView { words(look).padding(.vertical, 20) }
            }
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(.isModal)
    }

    private func words(_ look: Look) -> some View {
        VStack(spacing: 0) {
            Text(title)
                .font(.system(size: 21, weight: .regular, design: look.design))
                .multilineTextAlignment(.center)
                .accessibilityAddTraits(.isHeader)
            if let message {
                Text(message)
                    .font(.system(size: 15, design: look.design))
                    .foregroundStyle(look.dim)
                    .multilineTextAlignment(.center)
                    .padding(.top, 10)
            }
            VStack(spacing: 10) {
                ForEach(answers.indices, id: \.self) { i in
                    answer(answers[i].title, role: answers[i].role, look) {
                        close()
                        answers[i].action()
                    }
                }
                if let cancel { answer(cancel, role: nil, look) { close() } }
            }
            .padding(.top, 26)
        }
        .foregroundStyle(look.ink)
        .frame(maxWidth: 420)
        .padding(.horizontal, 28)
    }

    private func answer(_ title: String, role: ButtonRole?, _ look: Look, _ action: @escaping @MainActor () -> Void) -> some View {
        Button(role: role, action: action) {
            Text(title).frame(maxWidth: .infinity)
        }
        .buttonStyle(ConsoleAnswerButton())
    }
}

private struct ConsoleAnswerButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Answer(configuration: configuration) }

    private struct Answer: View {
        @EnvironmentObject var store: AppStore
        let configuration: ButtonStyleConfiguration

        var body: some View {
            let look = store.look
            configuration.label
                .font(.system(size: 17, weight: .medium, design: look.design))
                .multilineTextAlignment(.center)
                .foregroundStyle(configuration.role == .destructive ? look.bad : look.ink)
                .padding(.horizontal, 18)
                .frame(minHeight: 48)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(look.ink.opacity(0.1)))
                .overlay { if configuration.isPressed { ConsoleFocus(radius: 10) } }
                .contentShape(Rectangle())
        }
    }
}

// MARK: - Opening a page over the home screen

extension View {
    /// Fills the screen with a page that fades in and out, instead of a card that slides up.
    func consoleCover<C: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> C) -> some View {
        background {
            Color.clear
                .fullScreenCover(isPresented: isPresented) { content().modifier(ConsoleFade()) }
                .transaction(value: isPresented.wrappedValue) { if isPresented.wrappedValue { $0.disablesAnimations = true } }
        }
    }

    func consoleCover<Item: Identifiable, C: View>(item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> C) -> some View {
        background {
            Color.clear
                .fullScreenCover(item: item) { content($0).modifier(ConsoleFade()) }
                .transaction(value: item.wrappedValue?.id) { if item.wrappedValue != nil { $0.disablesAnimations = true } }
        }
    }
}

private struct ConsoleFade: ViewModifier {
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .background { FadesAway().frame(width: 0, height: 0) }
            .presentationBackground(.clear)
            .onAppear { withAnimation(.easeOut(duration: 0.22)) { shown = true } }
    }
}

/// Has iPhone fade the page out when it closes.
private struct FadesAway: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Helper { Helper() }
    func updateUIViewController(_ helper: Helper, context: Context) {}

    final class Helper: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            var page: UIViewController = self
            while let parent = page.parent { page = parent }
            page.modalTransitionStyle = .crossDissolve
        }
    }
}
