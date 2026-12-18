import SwiftUI

// MARK: - Card outlines, each borrowed from a real interface

enum CardOutline: String, Codable, CaseIterable, Identifiable {
    case rounded, sharp, squircle, gameboy, hud, slant, leaf, arch, pill

    var id: String { rawValue }

    var label: String {
        switch self {
        case .rounded: return "Rounded"
        case .sharp: return "Sharp"
        case .squircle: return "Squircle"
        case .gameboy: return "Game Boy"
        case .hud: return "HUD"
        case .slant: return "Slant"
        case .leaf: return "Leaf"
        case .arch: return "Arch"
        case .pill: return "Pill"
        }
    }

    /// Where the idea comes from, for Settings.
    var note: String {
        switch self {
        case .rounded: return "Rounded corners"
        case .sharp: return "Square corners, like Netflix and Xbox tiles"
        case .squircle: return "The iPhone app icon's smooth corners"
        case .gameboy: return "Rounded, with one big curved corner like the original Game Boy"
        case .hud: return "Cut corners, like sci-fi game menus"
        case .slant: return "Angled sides, like Persona's menus"
        case .leaf: return "Two opposite corners rounded"
        case .arch: return "A rounded top, like an arched window"
        case .pill: return "Fully rounded ends"
        }
    }
}

extension CardOutline {
    /// The corner size for every card, whatever the look.
    static let cornerRadius: CGFloat = 16
}

/// The outline of a card. Bubble cards are always circles.
struct CardOutlineShape: Shape {
    let outline: CardOutline
    let radius: CGFloat
    var circle = false

    func path(in rect: CGRect) -> Path {
        let short = min(rect.width, rect.height)
        if circle { return Circle().path(in: rect) }
        switch outline {
        case .rounded:
            return RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
        case .sharp:
            return RoundedRectangle(cornerRadius: min(3, radius), style: .continuous).path(in: rect)
        case .squircle:
            return RoundedRectangle(cornerRadius: short * 0.2237, style: .continuous).path(in: rect)
        case .gameboy:
            let r = min(radius, short * 0.12)
            return UnevenRoundedRectangle(topLeadingRadius: r, bottomLeadingRadius: r,
                                          bottomTrailingRadius: short * 0.34, topTrailingRadius: r,
                                          style: .continuous).path(in: rect)
        case .hud:
            let c = short * 0.13
            var p = Path()
            p.move(to: CGPoint(x: rect.minX + c, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - c))
            p.addLine(to: CGPoint(x: rect.maxX - c, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + c))
            p.closeSubpath()
            return p
        case .slant:
            let s = short * 0.12
            var p = Path()
            p.move(to: CGPoint(x: rect.minX + s, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - s, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
            p.closeSubpath()
            return p
        case .leaf:
            let big = short * 0.32, small = min(4, radius)
            return UnevenRoundedRectangle(topLeadingRadius: big, bottomLeadingRadius: small,
                                          bottomTrailingRadius: big, topTrailingRadius: small,
                                          style: .continuous).path(in: rect)
        case .arch:
            let top = min(rect.width / 2, rect.height * 0.75)
            let bottom = min(radius, short * 0.08)
            return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom,
                                          bottomTrailingRadius: bottom, topTrailingRadius: top,
                                          style: .continuous).path(in: rect)
        case .pill:
            return Capsule(style: .continuous).path(in: rect)
        }
    }
}
