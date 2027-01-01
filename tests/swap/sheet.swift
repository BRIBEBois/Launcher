// Puts the moments of a screen video at which something changed side by side, each with its time in seconds.
// Usage: sheet <video> <name>
import AVFoundation
import AppKit

let args = CommandLine.arguments
let asset = AVURLAsset(url: URL(fileURLWithPath: args[1]))
let maker = AVAssetImageGenerator(asset: asset)
maker.requestedTimeToleranceBefore = .zero
maker.requestedTimeToleranceAfter = .zero
maker.maximumSize = CGSize(width: 150, height: 330)
let length = CMTimeGetSeconds(asset.duration), space = CGColorSpace(name: CGColorSpace.sRGB)!

func small(_ image: CGImage) -> [UInt8] {
    var pixels = [UInt8](repeating: 0, count: 24 * 52 * 4)
    let context = CGContext(data: &pixels, width: 24, height: 52, bitsPerComponent: 8, bytesPerRow: 96, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .medium
    context.draw(image, in: CGRect(x: 0, y: 0, width: 24, height: 52))
    return pixels
}

var kept: [(Double, CGImage)] = [], last: [UInt8] = [], seconds = 0.0
while seconds < length {
    if let image = try? maker.copyCGImage(at: CMTime(seconds: seconds, preferredTimescale: 600), actualTime: nil) {
        let now = small(image)
        let change = last.isEmpty ? 999 : zip(now, last).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) } / now.count
        if change >= 4 { kept.append((seconds, image)); last = now }
    }
    seconds += 1.0 / 15
}
print("CHANGES in \(args[2]), \(String(format: "%.1f", length)) s: " + kept.map { String(format: "%.2f", $0.0) }.joined(separator: " "))
let few = kept.count <= 36 ? kept : (0..<36).map { kept[$0 * kept.count / 36] }
guard let first = few.first else { exit(0) }
let w = first.1.width + 4, h = first.1.height + 20, across = 12, rows = (few.count + across - 1) / across
let sheet = CGContext(data: nil, width: across * w, height: rows * h, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
sheet.setFillColor(CGColor(gray: 0.35, alpha: 1)); sheet.fill(CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height))
NSGraphicsContext.current = NSGraphicsContext(cgContext: sheet, flipped: false)
for (i, one) in few.enumerated() {
    let x = (i % across) * w, y = (rows - 1 - i / across) * h
    sheet.draw(one.1, in: CGRect(x: x, y: y, width: one.1.width, height: one.1.height))
    (String(format: "%.2f", one.0) as NSString).draw(at: NSPoint(x: x + 2, y: y + one.1.height + 2), withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.white])
}
let data = NSBitmapImageRep(cgImage: sheet.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.6])!
print("PICTURE \(args[2]) \(data.base64EncodedString())")
