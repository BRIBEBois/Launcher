import SwiftUI

// MARK: - Picking the best framing for every game

extension AppStore {
    /// How a game's picture should sit in one card shape: "whole" (all of it, centred) or "fill"
    /// (fills the card with smart crop). nil when there's no picture, or it hasn't been measured yet.
    func bestView(for game: Game, shape: CardShape) -> String? {
        guard let shown = game.picture(for: shape, wholeArt: wholeArt),
              let aspect = shown.crop?.aspect, aspect > 0 else { return nil }
        let picture = CGFloat(aspect), card = shape.ratio
        let mismatch = max(picture / card, card / picture)   // 1 means the same shape as the card
        if mismatch < 1.03 { return "fill" }                 // fits: nothing cut off, nothing empty

        // Filling the card would cut through the title: show it whole instead
        if let text = shown.crop?.text, !text.isNull, !text.isEmpty {
            let titleSpan = picture > card ? text.width : text.height
            if titleSpan > 1 / mismatch { return "whole" }
        }
        // Art found online was made to be seen whole: keep it whole unless that leaves a lot of empty card
        if game.art?[shape.rawValue] != nil { return mismatch <= 1.3 ? "whole" : "fill" }
        // Photos fill the card, with smart crop keeping faces and titles in view
        return "fill"
    }

    /// Optionally switches to the card shape that fits the pictures best, then picks the framing for every
    /// game, in the shape in use or in every shape. Says what it did.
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
            let current = settings.shape
            if let best = CardShape.allCases.filter({ loss[$0] != nil }).min(by: { a, b in
                if abs(average(a) - average(b)) < 0.001 { return a == current }
                return average(a) < average(b)
            }) {
                if best == current {
                    shapeNote = " \(best.label) cards already fit your pictures best."
                } else {
                    settings.shape = best
                    shapeNote = " \(best.label) cards fit your pictures best, so I switched to them."
                }
            }
        }

        let shapes = everyShape ? CardShape.allCases : [settings.shape]
        var whole = 0, fill = 0
        for shape in shapes {
            for game in games {
                guard let choice = bestView(for: game, shape: shape) else { continue }
                setView(choice, for: game.id, shape: shape)
                if choice == "whole" { whole += 1 } else { fill += 1 }
            }
        }
        if whole + fill == 0 {
            return "There are no pictures to frame yet. Add photos or find art online first." + shapeNote
        }
        let place = everyShape ? "every card shape" : "\(settings.shape.label.lowercased()) cards"
        return "Framed \(whole + fill) card\(whole + fill == 1 ? "" : "s") in \(place): "
            + "\(whole) showing the whole picture, \(fill) filling the card with smart crop." + shapeNote
    }
}
