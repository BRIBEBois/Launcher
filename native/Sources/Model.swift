import SwiftUI
import UIKit

// MARK: - Card shapes

/// Card shapes, from widest to tallest.
enum CardShape: String, Codable, CaseIterable, Identifiable {
    case cinema, banner, wide, square, bubble, box, tall, slim

    var id: String { rawValue }

    var ratio: CGFloat {
        switch self {
        case .cinema: return 21.0 / 9.0
        case .banner: return 920.0 / 430.0   // Steam's game headers
        case .wide: return 16.0 / 9.0
        case .square, .bubble: return 1
        case .box: return 3.0 / 4.0
        case .tall: return 2.0 / 3.0
        case .slim: return 9.0 / 16.0
        }
    }

    var label: String {
        switch self {
        case .cinema: return "Cinema"
        case .banner: return "Banner"
        case .wide: return "Wide"
        case .square: return "Square"
        case .bubble: return "Bubble"
        case .box: return "Box"
        case .tall: return "Tall"
        case .slim: return "Slim"
        }
    }

    /// The closest of the old launcher's shapes, for backups it can read.
    var classic: CardShape {
        switch self {
        case .cinema, .banner: return .wide
        case .bubble: return .square
        case .slim: return .tall
        default: return self
        }
    }
}

// MARK: - Looks

enum BackdropStyle: String, Codable {
    case blur, glow, solid
}

struct Look: Identifiable {
    let id: String
    let name: String
    let note: String
    let bg: Color
    let ink: Color
    let accent: Color
    let shape: CardShape
    let radius: CGFloat
    let design: Font.Design
    let backdrop: BackdropStyle
    let glow: Bool
    let dark: Bool

    static let all: [Look] = [
        Look(id: "console", name: "Console", note: "Wide cards over the game's own colours",
             bg: Color(hex: "#0a0b0d"), ink: Color(hex: "#f4f1ea"), accent: Color(hex: "#f4ead6"),
             shape: .wide, radius: 16, design: .default, backdrop: .blur, glow: true, dark: true),
        Look(id: "neon", name: "Neon", note: "Tall cards with a coloured glow",
             bg: Color(hex: "#05060a"), ink: Color(hex: "#e8fbff"), accent: Color(hex: "#22e4ff"),
             shape: .tall, radius: 14, design: .monospaced, backdrop: .glow, glow: true, dark: true),
        Look(id: "handheld", name: "Handheld", note: "Light and rounded, square cards",
             bg: Color(hex: "#ebedf0"), ink: Color(hex: "#1b1d22"), accent: Color(hex: "#2f6bff"),
             shape: .square, radius: 24, design: .rounded, backdrop: .solid, glow: false, dark: false),
        Look(id: "oled", name: "OLED", note: "Pure black, box-art cards",
             bg: Color(hex: "#000000"), ink: Color(hex: "#ffffff"), accent: Color(hex: "#ffffff"),
             shape: .box, radius: 10, design: .default, backdrop: .solid, glow: false, dark: true)
    ]

    static func named(_ id: String) -> Look {
        all.first { $0.id == id } ?? all[0]
    }
}

// MARK: - Games

/// Where the important part of a cover is. Rects and points go from 0 to 1, origin at the top left.
struct CropInfo: Codable, Equatable {
    var focus: CGRect? = nil     // the eye-catching part, found by Apple's Vision
    var faces: CGRect? = nil     // all faces together
    var manual: CGPoint? = nil   // a focus point picked by hand in the old launcher
    var text: CGRect? = nil      // titles and logos, found by Apple's text recognition
    var version: Int? = nil      // which version of the analysis made this
    var aspect: Double? = nil    // the picture's width ÷ height
}

/// Art made for one card shape, downloaded from the internet.
struct ArtImage: Codable, Equatable {
    var file: String
    var crop: CropInfo? = nil
}

struct Game: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var title: String = ""
    var link: String = ""
    var hue: Double = Double(Int.random(in: 0..<360))
    var cover: String? = nil      // file name in the covers folder
    var played: Double = 0        // milliseconds since 1970, same as the old launcher
    var crop: CropInfo? = nil
    var art: [String: ArtImage]? = nil   // card shape → art found online for that shape
    var framing: [String: CGPoint]? = nil   // card shape → the part of the picture to keep in view, picked by hand
    var view: [String: String]? = nil       // card shape → "whole" (show all of it) or "fill" (smart crop), picked by hand
    var artSource: Int? = nil               // the SteamGridDB game art comes from, picked by hand
    var artSourceName: String? = nil        // its name and year, to show

    /// What a card shows, and whether the whole picture fits inside it or it fills the card.
    struct Shown {
        let file: String
        let crop: CropInfo?
        let whole: Bool
    }

    /// Art made for that shape if there is some, otherwise the photo. Art found online is shown whole by
    /// default (it was designed to be seen that way); photos fill the card with smart crop.
    func picture(for shape: CardShape, wholeArt: Bool = true) -> Shown? {
        let key = shape.rawValue
        let file: String, info: CropInfo?, isArt: Bool
        if let a = art?[key] {
            file = a.file; info = a.crop; isArt = true
        } else if let c = cover {
            file = c; info = crop; isArt = false
        } else {
            return nil
        }
        if let point = framing?[key] {
            var adjusted = info ?? CropInfo()
            adjusted.manual = point
            return Shown(file: file, crop: adjusted, whole: false)
        }
        switch view?[key] {
        case "whole": return Shown(file: file, crop: info, whole: true)
        case "fill": return Shown(file: file, crop: info, whole: false)
        default: return Shown(file: file, crop: info, whole: isArt && wholeArt && shape != .bubble)   // circles always fill
        }
    }

    /// Every stored picture this game uses.
    var files: [String] {
        var list = art.map { $0.values.map(\.file) } ?? []
        if let cover { list.append(cover) }
        return list
    }

    var url: URL? {
        let t = link.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        return URL(string: t.contains(":") ? t : t + "://")
    }

    var tint: Color { Color(hue: hue / 360, saturation: 0.62, brightness: 0.8) }
}

// MARK: - Settings and saved state

struct Prefs: Codable, Equatable {
    var look: String = "console"
    var shape: CardShape = .wide
    var accent: String? = nil
    var header: String = "Games"
    var smartCrop: Bool = true
    var haptics: Bool = true
    var gridKey: String? = nil   // SteamGridDB key for finding art online
    var wholeArt: Bool? = nil    // show online art whole instead of cropping it (on unless turned off)
    var cardSize: String? = nil  // "compact", "standard" or "large"
    var outline: String? = nil   // a CardOutline; rounded unless picked
}

struct SavedState: Codable {
    var games: [Game]
    var settings: Prefs
    var selection: String?
}

enum Paths {
    static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Launcher2", isDirectory: true)
        try? FileManager.default.createDirectory(at: base.appendingPathComponent("covers", isDirectory: true),
                                                 withIntermediateDirectories: true)
        return base
    }()

    static var state: URL { folder.appendingPathComponent("state.json") }
    static var covers: URL { folder.appendingPathComponent("covers", isDirectory: true) }
    static func cover(_ name: String) -> URL { covers.appendingPathComponent(name) }
}

// MARK: - Colours

extension Color {
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        let v = UInt64(s, radix: 16) ?? 0
        let r: Double, g: Double, b: Double
        if s.count == 3 {
            r = Double((v >> 8) & 0xF) / 15
            g = Double((v >> 4) & 0xF) / 15
            b = Double(v & 0xF) / 15
        } else {
            r = Double((v >> 16) & 0xFF) / 255
            g = Double((v >> 8) & 0xFF) / 255
            b = Double(v & 0xFF) / 255
        }
        self.init(red: r, green: g, blue: b)
    }

    private var rgb: (CGFloat, CGFloat, CGFloat) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a)
        return (min(max(r, 0), 1), min(max(g, 0), 1), min(max(b, 0), 1))
    }

    var hexString: String {
        let c = rgb
        return String(format: "#%02x%02x%02x", Int((c.0 * 255).rounded()), Int((c.1 * 255).rounded()), Int((c.2 * 255).rounded()))
    }

    var isLight: Bool {
        let c = rgb
        return 0.299 * c.0 + 0.587 * c.1 + 0.114 * c.2 > 0.6
    }
}
