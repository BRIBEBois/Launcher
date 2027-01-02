import UIKit
import ImageIO
import Vision

// MARK: - Loading and storing pictures

enum ImageKit {
    static let cache = NSCache<NSString, UIImage>()
    /// Full-screen pictures are big, so only the last few are kept: a game beside the launcher needs the memory more.
    static let scenes: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 3
        return cache
    }()

    /// Decodes a picture at no more than maxPixel on its longest side, upright.
    static func downsample(_ data: Data, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Width and height in pixels, as the picture is shown (turned upright).
    static func pixelSize(_ data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let w = props[kCGImagePropertyPixelWidth as String] as? Int,
              let h = props[kCGImagePropertyPixelHeight as String] as? Int else { return nil }
        let orientation = props[kCGImagePropertyOrientation as String] as? Int ?? 1
        return orientation >= 5 ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
    }

    static func isJPEG(_ d: Data) -> Bool { d.starts(with: [0xFF, 0xD8]) }
    static func isPNG(_ d: Data) -> Bool { d.starts(with: [0x89, 0x50, 0x4E, 0x47]) }

    static func mime(_ d: Data) -> String { isPNG(d) ? "image/png" : "image/jpeg" }

    /// Keeps the photo exactly as it is (full resolution). Only pictures over 4096 px, or in formats
    /// other than JPEG and PNG (like HEIC), get redrawn, at high quality.
    static func prepare(_ data: Data) -> Data? {
        guard let size = pixelSize(data) else { return nil }
        let longest = Int(max(size.width, size.height))
        if (isJPEG(data) || isPNG(data)) && longest <= 4096 { return data }
        guard let image = downsample(data, maxPixel: min(longest, 4096)) else { return nil }
        return UIImage(cgImage: image).jpegData(compressionQuality: 0.95)
    }

    /// A copy of a stored cover sized for the screen, kept in memory for next time.
    static func image(_ name: String, maxPixel: Int) async -> UIImage? {
        let key = "\(name)#\(maxPixel)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let url = Paths.cover(name)
        let loaded = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let data = try? Data(contentsOf: url),
                  let image = ImageKit.downsample(data, maxPixel: maxPixel) else { return nil }
            return UIImage(cgImage: image)
        }.value
        if let loaded { cache.setObject(loaded, forKey: key) }
        return loaded
    }

    /// The part of a picture that goes behind everything, cut out and no bigger than the screen can show.
    /// A blurred one is small: nothing in it is sharp anyway.
    static func scene(_ name: String, crop: CropInfo?, box: CGSize, sharp: Bool, smart: Bool) async -> UIImage? {
        let spot = crop?.manual.map { "\($0.x),\($0.y)" } ?? (smart ? "smart" : "middle")
        let key = "\(name)#scene#\(Int(box.width))x\(Int(box.height))#\(sharp)#\(spot)" as NSString
        if let hit = scenes.object(forKey: key) { return hit }
        let url = Paths.cover(name)
        let made = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard box.width > 0, box.height > 0, let data = try? Data(contentsOf: url),
                  let whole = ImageKit.downsample(data, maxPixel: sharp ? 3840 : 400) else { return nil }
            let size = CGSize(width: whole.width, height: whole.height)
            let fit = min(size.width / box.width, size.height / box.height)   // picture pixels for each point of the screen
            let part = CGSize(width: box.width * fit, height: box.height * fit)
            var t = SmartCrop.position(image: size, box: box, crop: crop, smart: smart)
            if smart, box.height > box.width, part.width < size.width * 0.99, let columns = crop?.columns {
                t.x = SmartCrop.best(columns, share: part.width / size.width)   // upright only a narrow strip of it fits
            }
            let scale = min(1, 3 / fit)   // three pixels a point is as sharp as an iPhone gets
            let out = CGSize(width: max(1, (part.width * scale).rounded()), height: max(1, (part.height * scale).rounded()))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            return UIGraphicsImageRenderer(size: out, format: format).image { _ in
                UIImage(cgImage: whole).draw(in: CGRect(x: -(size.width - part.width) * t.x * scale, y: -(size.height - part.height) * t.y * scale,
                                                        width: size.width * scale, height: size.height * scale))
            }
        }.value
        if let made { scenes.setObject(made, forKey: key) }
        return made
    }

    static func forgetAll() {
        cache.removeAllObjects()
        scenes.removeAllObjects()
    }

    /// Decodes a data: URL from the old launcher's backups.
    static func data(fromDataURL s: String) -> Data? {
        guard let comma = s.firstIndex(of: ",") else { return nil }
        let meta = s[..<comma]
        let body = String(s[s.index(after: comma)...])
        if meta.contains(";base64") { return Data(base64Encoded: body, options: .ignoreUnknownCharacters) }
        return body.removingPercentEncoding?.data(using: .utf8)
    }
}

// MARK: - Smart crop

/// Uses Apple's on-device Vision to find faces and the most eye-catching part of a picture,
/// then slides every card's view of the picture so those stay in frame.
enum SmartCrop {
    /// Pictures analysed by an older version get looked at again.
    static let version = 3

    static func analyze(_ data: Data) -> CropInfo {
        var info = CropInfo()
        info.version = version
        guard let image = ImageKit.downsample(data, maxPixel: 1024) else { return info }
        info.aspect = Double(image.width) / Double(max(image.height, 1))
        let attention = VNGenerateAttentionBasedSaliencyImageRequest()
        let faces = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        do { try handler.perform([attention, faces]) } catch { return info }
        if let objects = attention.results?.first?.salientObjects, !objects.isEmpty {
            info.focus = objects.map { flip($0.boundingBox) }.reduce(CGRect.null) { $0.union($1) }
        }
        if let found = faces.results, !found.isEmpty {
            info.faces = found.map { flip($0.boundingBox) }.reduce(CGRect.null) { $0.union($1) }
        }
        // Titles and logos: the big lines of text, not small print like ratings or "TM"
        let words = VNRecognizeTextRequest()
        words.recognitionLevel = .accurate
        words.usesLanguageCorrection = false
        if (try? handler.perform([words])) != nil, let found = words.results {
            let boxes = found.map { flip($0.boundingBox) }.filter { $0.height >= 0.03 && $0.width >= 0.06 }
            if let tallest = boxes.map({ $0.height }).max() {
                info.text = boxes.filter { $0.height >= tallest * 0.4 }.reduce(CGRect.null) { $0.union($1) }
            }
        }
        return info
    }

    /// How much there is to see in each of 48 strips of a wide picture, left to right: colour, detail, and what Apple's
    /// Vision says people look at first.
    static func columns(_ data: Data) -> [Double]? {
        guard let image = ImageKit.downsample(data, maxPixel: 768) else { return nil }
        let count = 48, w = count * 4, h = 64
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        guard let context = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        func at(_ x: Int, _ y: Int, _ c: Int) -> Double { Double(pixels[(y * w + x) * 4 + c]) / 255 }
        func bright(_ x: Int, _ y: Int) -> Double { 0.3 * at(x, y, 0) + 0.59 * at(x, y, 1) + 0.11 * at(x, y, 2) }
        var own = [Double](repeating: 0, count: count)
        for y in 0..<(h - 1) {
            for x in 0..<(w - 1) {
                let high = max(at(x, y, 0), at(x, y, 1), at(x, y, 2)), low = min(at(x, y, 0), at(x, y, 1), at(x, y, 2))
                let detail = abs(bright(x, y) - bright(x + 1, y)) + abs(bright(x, y) - bright(x, y + 1))
                own[x / 4] += (high - low) * high * 0.5 + detail
            }
        }
        func even(_ v: [Double]) -> [Double] { let top = v.max() ?? 0; return top > 0 ? v.map { $0 / top } : v }
        own = even(own)
        let attention = VNGenerateAttentionBasedSaliencyImageRequest()
        if (try? VNImageRequestHandler(cgImage: image, options: [:]).perform([attention])) != nil,
           let map = attention.results?.first?.pixelBuffer, CVPixelBufferGetPixelFormatType(map) == kCVPixelFormatType_OneComponent32Float {
            CVPixelBufferLockBaseAddress(map, .readOnly)
            defer { CVPixelBufferUnlockBaseAddress(map, .readOnly) }
            let mw = CVPixelBufferGetWidth(map), mh = CVPixelBufferGetHeight(map), row = CVPixelBufferGetBytesPerRow(map)
            if let base = CVPixelBufferGetBaseAddress(map), mw > 0 {
                var seen = [Double](repeating: 0, count: count)
                for y in 0..<mh {
                    let line = base.advanced(by: y * row).assumingMemoryBound(to: Float.self)
                    for x in 0..<mw { seen[min(count - 1, x * count / mw)] += Double(line[x]) }
                }
                own = zip(own, even(seen)).map { $0 + 1.5 * $1 }
            }
        }
        return own.map { ($0 * 1000).rounded() / 1000 }
    }

    /// How far to slide a wide picture so the strip with the most to see is in view, its best part near the middle.
    /// 0 shows the left end, 1 the right end.
    static func best(_ columns: [Double], share: CGFloat) -> CGFloat {
        let n = columns.count
        guard n > 1, share > 0, share < 1 else { return 0.5 }
        let width = Double(share) * Double(n), room = Double(n) - width
        var top = -1.0, found = 0.5
        for step in 0...100 {
            let start = room * Double(step) / 100, middle = start + width / 2
            var sum = 0.0
            for (i, value) in columns.enumerated() {
                let inside = min(Double(i + 1), start + width) - max(Double(i), start)
                if inside > 0 { sum += value * inside * (1 - 0.6 * min(1, abs(Double(i) + 0.5 - middle) / (width / 2))) }
            }
            if sum > top + 1e-9 { top = sum; found = Double(step) / 100 }
        }
        return CGFloat(found)
    }

    /// Analyses a stored picture again, away from the screen.
    static func analyzeFile(_ name: String) async -> CropInfo? {
        let url = Paths.cover(name)
        return await Task.detached(priority: .utility) { () -> CropInfo? in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return SmartCrop.analyze(data)
        }.value
    }

    /// Vision measures from the bottom left; the rest of the app measures from the top left.
    static func flip(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height)
    }

    /// How far to slide a picture inside a box: 0 shows the first edge, 1 the last edge.
    static func position(image: CGSize, box: CGSize, crop: CropInfo?, smart: Bool) -> CGPoint {
        let middle = CGPoint(x: 0.5, y: 0.5)
        guard image.width > 0, image.height > 0, box.width > 0, box.height > 0 else { return middle }
        let ia = image.width / image.height
        let ba = box.width / box.height
        if abs(ia - ba) < 0.01 { return middle }
        let across = ba < ia                    // the picture is wider than the box, so its sides get trimmed
        let win = across ? ba / ia : ia / ba    // how much of that side stays visible
        let maxStart = 1 - win
        func clamp(_ s: CGFloat) -> CGFloat { min(max(s, 0), maxStart) }
        func span(_ r: CGRect) -> (CGFloat, CGFloat) { across ? (r.minX, r.maxX) : (r.minY, r.maxY) }

        var start = maxStart / 2
        if let m = crop?.manual {
            start = clamp((across ? m.x : m.y) - win / 2)
        } else if smart, let crop = crop {
            var faceBox: CGRect? = nil
            if let f = crop.faces {   // room for hair and shoulders around faces
                faceBox = f.insetBy(dx: -f.width * 0.35, dy: -f.height * 0.35).offsetBy(dx: 0, dy: -f.height * 0.1)
            }
            let subject = faceBox ?? crop.focus
            if let found = crop.text, !found.isNull, !found.isEmpty {
                // Titles and logos come first: keep all of the text in, with room around it when there's space,
                // then as much of the rest as fits
                let pad = found.height * 0.3
                let roomy = found.insetBy(dx: -pad, dy: -pad).intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
                let text = span(roomy).1 - span(roomy).0 <= win ? roomy : found
                let (t0, t1) = span(text)
                if t1 - t0 <= win {
                    let lo = max(0, t1 - win), hi = min(maxStart, t0)
                    var ideal = maxStart / 2
                    if let subject {
                        let (s0, s1) = span(subject.union(text))
                        ideal = (s0 + s1) / 2 - win / 2
                    }
                    start = min(max(ideal, lo), hi)
                } else {
                    start = clamp(across ? (t0 + t1) / 2 - win / 2 : t0)
                }
            } else if let primary = subject {
                let both = crop.focus.map { $0.union(primary) } ?? primary
                let (b0, b1) = span(both)
                let (p0, p1) = span(primary)
                if b1 - b0 <= win {
                    start = clamp((b0 + b1) / 2 - win / 2)
                } else if p1 - p0 <= win {
                    start = clamp((p0 + p1) / 2 - win / 2)
                } else {
                    // Too big to fit: keep the middle across, and the top (faces, titles) up and down
                    start = clamp(across ? (p0 + p1) / 2 - win / 2 : p0)
                }
            }
        }
        let t = maxStart > 0 ? start / maxStart : 0.5
        return across ? CGPoint(x: t, y: 0.5) : CGPoint(x: 0.5, y: t)
    }
}
