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
    case scene   // the game's own key art, sharp and edge to edge
}

/// A colour theme: background, text, accent, font and glow. Looks never change the cards' shape, size or corners.
struct Look: Identifiable {
    let id: String
    let name: String
    let note: String
    let bg: Color
    let ink: Color
    let accent: Color
    let design: Font.Design
    let backdrop: BackdropStyle
    let glow: Bool
    let dark: Bool
    var weight: Font.Weight = .bold   // names and the Play button
    var capitals = true               // the title in the top bar
    var halo: Color? = nil            // the light round the picked card, when it isn't the game's own colour
    var light: (near: Color, far: Color)? = nil   // lights an empty background from the upper right

    static let all: [Look] = [
        Look(id: "console", name: "Console", note: "Dark and warm, over the game's own colours",
             bg: Color(hex: "#0a0b0d"), ink: Color(hex: "#f4f1ea"), accent: Color(hex: "#f4ead6"),
             design: .default, backdrop: .blur, glow: true, dark: true),
        Look(id: "neon", name: "Neon", note: "Black with a cyan glow and a code-style font",
             bg: Color(hex: "#05060a"), ink: Color(hex: "#e8fbff"), accent: Color(hex: "#22e4ff"),
             design: .monospaced, backdrop: .glow, glow: true, dark: true),
        Look(id: "handheld", name: "Handheld", note: "Light, with a rounded font and blue buttons",
             bg: Color(hex: "#ebedf0"), ink: Color(hex: "#1b1d22"), accent: Color(hex: "#2f6bff"),
             design: .rounded, backdrop: .solid, glow: false, dark: false),
        Look(id: "oled", name: "OLED", note: "Pure black and white",
             bg: Color(hex: "#000000"), ink: Color(hex: "#ffffff"), accent: Color(hex: "#ffffff"),
             design: .default, backdrop: .solid, glow: false, dark: true),
        // Adapted from PS5 Dashboard by kromossomo (MIT, see CreditsPage), a Steam Deck theme: its colours, its shade
        // over the art, its white outline with a soft light and its white Play button. Nothing of Sony's is in it.
        Look(id: "ps5", name: "PS5 style", note: "The game's art across the whole screen, with white outlines",
             bg: Color(hex: "#04060c"), ink: Color(hex: "#ffffff"), accent: Color(hex: "#ffffff"),
             design: .default, backdrop: .scene, glow: false, dark: true, weight: .semibold, capitals: false,
             halo: Color.white, light: (near: Color(hex: "#00437d"), far: Color(hex: "#03172c")))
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
    var columns: [Double]? = nil // key art: how much there is to see in each strip from left to right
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
    var artSource: Int? = nil               // the SteamGridDB game art comes from, picked by hand
    var artSourceName: String? = nil        // its name and year, to show
    var folder: Data? = nil                 // lets the launcher read the game's folder in Files, picked once
    var folderName: String? = nil
    var hosted: String? = nil               // the game is stored inside Launcher 2, under this folder name

    /// Whether there's something to open: the game inside, or its link.
    var canPlay: Bool { hosted != nil || url != nil }

    /// What a card shows: the picture and how to frame it. Pictures always fill the card.
    struct Shown {
        let file: String
        let crop: CropInfo?
    }

    /// Art made for that shape if there is some, otherwise the photo, filling the card with smart crop
    /// (or with the part picked by hand kept in view).
    func picture(for shape: CardShape) -> Shown? {
        let key = shape.rawValue
        let file: String, info: CropInfo?
        if let a = art?[key] {
            file = a.file; info = a.crop
        } else if let c = cover {
            file = c; info = crop
        } else {
            return nil
        }
        if let point = framing?[key] {
            var adjusted = info ?? CropInfo()
            adjusted.manual = point
            return Shown(file: file, crop: adjusted)
        }
        return Shown(file: file, crop: info)
    }

    /// Wide key art without a title on it, for looks that fill the whole screen with the game. Kept beside the cards' art.
    static let sceneKey = "scene"
    var scene: Shown? { art?[Game.sceneKey].map { Shown(file: $0.file, crop: $0.crop) } }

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
    var carousel: String? = nil  // a CarouselStyle; flat unless picked
    var cardSize: String? = nil  // "compact", "standard" or "large"
    var outline: String? = nil   // a CardOutline; rounded unless picked
    var spread: Double? = nil    // how far apart the cards are, 0 to 1; 0.5 unless picked
    var loop: Bool? = nil        // whether the 3D fan loops back round to the first game; on unless turned off
    // Sideways has its own card shape, size and spacing; each goes by the upright one until it's picked
    var shapeSideways: CardShape? = nil
    var cardSizeSideways: String? = nil
    var spreadSideways: Double? = nil
    var pops: Bool? = nil        // achievements pop up while you play and after; off until it's turned on
    var saveFolder: Data? = nil  // where copies of saves from games stored inside go, picked once in Files
    var saveFolderName: String? = nil
    var savesKept: Double? = nil // when the last copy was made, seconds since 1970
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
    static var play: URL { folder.appendingPathComponent("play.json") }
    static var awards: URL { folder.appendingPathComponent("awards.json") }   // what's known about each game's own achievements
    static var hosted: URL { folder.appendingPathComponent("hosted", isDirectory: true) }   // times written down by the engine
    static var replaced: URL { folder.appendingPathComponent("replaced", isDirectory: true) }   // saves from before a restore
    static var saves: URL { folder.appendingPathComponent("saves", isDirectory: true) }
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
