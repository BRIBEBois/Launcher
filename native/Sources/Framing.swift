import SwiftUI

// MARK: - Framing every game at once

extension AppStore {
    /// Whether a game's title fits in one card shape now that pictures always fill the card. nil when there's
    /// no picture, it hasn't been measured yet, or no title was found in it.
    func titleFits(_ game: Game, shape: CardShape) -> Bool? {
        guard let crop = game.picture(for: shape)?.crop, let aspect = crop.aspect, aspect > 0,
              let text = crop.text, !text.isNull, !text.isEmpty else { return nil }
        let picture = CGFloat(aspect), card = shape.ratio
        // How much of the picture's width (or height) the card shows
        let visible = picture > card ? card / picture : picture / card
        let span = picture > card ? text.width : text.height
        return span <= visible + 0.01
    }

    /// Measures every picture again and goes back to smart crop, which fills each card keeping titles and
    /// faces in view, in the shape in use or in every shape. Can also switch to the card shape that fits
    /// the pictures best. Says what it did, and which titles can't fully fit.
    func optimizeFraming(everyShape: Bool, pickShape: Bool) async -> String {
        await refreshFraming()   // every picture measured first
        var shapeNote = ""
        if pickShape {
            // How far each game's picture is from each card shape, on average
            var loss: [CardShape: (total: CGFloat, count: Int)] = [:]
            for shape in CardShape.allCases {
                for game in games {
                    guard let aspect = game.picture(for: shape)?.crop?.aspect, aspect > 0 else { continue }
                    let mismatch = max(CGFloat(aspect) / shape.ratio, shape.ratio / CGFloat(aspect))
                    let sofar = loss[shape] ?? (0, 0)
                    loss[shape] = (sofar.total + 1 - 1 / mismatch, sofar.count + 1)
                }
            }
            func average(_ shape: CardShape) -> CGFloat {
                guard let l = loss[shape], l.count > 0 else { return .infinity }
                return l.total / CGFloat(l.count)
            }
            let current = shownShape
            if let best = CardShape.allCases.filter({ loss[$0] != nil }).min(by: { a, b in
                if abs(average(a) - average(b)) < 0.001 { return a == current }
                return average(a) < average(b)
            }) {
                if best == current {
                    shapeNote = " \(best.label) cards already fit your pictures best."
                } else {
                    // The small tiles are always square, so another shape needs a row of cards
                    if carousel == .tiles { settings.carousel = nil }
                    setShape(best, wide: wide)
                    shapeNote = " \(best.label) cards fit your pictures best, so I switched to them."
                }
            }
        }

        let inUse = shownShape
        let shapes = everyShape ? CardShape.allCases : [inUse]
        var framed = 0
        for shape in shapes {
            for game in games where game.picture(for: shape) != nil {
                setFraming(nil, for: game.id, shape: shape)
                framed += 1
            }
        }
        if framed == 0 {
            return "There are no pictures to frame yet. Add photos or find art online first." + shapeNote
        }
        let place = everyShape ? "every card shape" : "\(inUse.label.lowercased()) cards"
        var note = "Framed \(framed) card\(framed == 1 ? "" : "s") in \(place) with smart crop, keeping titles and faces in view."
        let cut = games.filter { titleFits($0, shape: inUse) == false }.map(\.title)
        if !cut.isEmpty {
            note += " The title can't fully fit in \(inUse.label.lowercased()) cards for "
                + cut.joined(separator: ", ") + ". Try another picture or a wider card shape."
        }
        if !settings.smartCrop {
            note += " Smart crop is off, so pictures are centred. Turn it on to keep titles in view."
        }
        return note + shapeNote
    }
}
