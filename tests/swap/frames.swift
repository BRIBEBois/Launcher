// Says what a video of the screen shows from moment to moment, and makes a sheet of the pictures that are neither the
// launcher, the game nor black.
import AVFoundation
import AppKit

let args = CommandLine.arguments
let asset = AVURLAsset(url: URL(fileURLWithPath: args[1]))
let maker = AVAssetImageGenerator(asset: asset)
maker.requestedTimeToleranceBefore = .zero
maker.requestedTimeToleranceAfter = .zero
maker.maximumSize = CGSize(width: 120, height: 260)
let length = CMTimeGetSeconds(asset.duration), step = 1.0 / 30
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func name(_ image: CGImage) -> String {
    var pixels = [UInt8](repeating: 0, count: 24 * 52 * 4)
    let context = CGContext(data: &pixels, width: 24, height: 52, bitsPerComponent: 8, bytesPerRow: 96, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.draw(image, in: CGRect(x: 0, y: 0, width: 24, height: 52))
    var launcher = 0, game = 0, black = 0
    for i in 0..<(24 * 52) {
        let r = Int(pixels[i * 4]), g = Int(pixels[i * 4 + 1]), b = Int(pixels[i * 4 + 2])
        if r < 24 && g < 24 && b < 24 { black += 1 } else if r > g * 3 && r > b * 3 { launcher += 1 } else if g > r * 2 && g > b * 2 { game += 1 }
    }
    for (words, count) in [("launcher", launcher), ("game", game), ("black", black)] where count * 100 > 24 * 52 * 93 { return words }
    return "other"
}

var last = "", began = 0.0, seconds = 0.0, line: [String] = [], others: [CGImage] = []
while seconds < length {
    if let image = try? maker.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil) {
        let now = name(image)
        if now != last {
            if !last.isEmpty { line.append(String(format: "%@ %.2f", last, seconds - began)) }
            last = now
            began = seconds
        }
        if now == "other" && line.count > 1 { others.append(image) }   // not the home screen before it began
    }
    seconds += step
}
line.append(String(format: "%@ %.2f", last, seconds - began))
print("SEEN " + line.joined(separator: " > "))

let few = others.count <= 24 ? others : (0..<24).map { others[$0 * others.count / 24] }
guard let first = few.first else { exit(0) }
let w = first.width + 4, h = first.height + 4, across = 12, rows = (few.count + across - 1) / across
let sheet = CGContext(data: nil, width: across * w, height: rows * h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
for (i, one) in few.enumerated() { sheet.draw(one, in: CGRect(x: (i % across) * w, y: (rows - 1 - i / across) * h, width: one.width, height: one.height)) }
let data = NSBitmapImageRep(cgImage: sheet.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.6])!
print("PICTURE \(args[2]) \(data.base64EncodedString())")
