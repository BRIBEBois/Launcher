import Foundation

/// Turns a film a quarter at a time. Which way up a film is played is one small line in its index, so this only rewrites
/// those 36 bytes: it's instant whatever the length, and the picture itself isn't touched.
enum FilmTurn {
    struct Trouble: LocalizedError {
        var errorDescription: String? { "The video's index can't be read." }
    }

    /// Quarters clockwise, 0 to 3.
    static func quarter(of url: URL) throws -> Int {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let m = try line(in: file).now
        switch (m[0].signum(), m[1].signum()) {
        case (0, 1): return 1
        case (-1, 0): return 2
        case (0, -1): return 3
        default: return 0
        }
    }

    static func set(_ url: URL, quarter: Int) throws {
        let file = try FileHandle(forUpdating: url)
        defer { try? file.close() }
        let (place, _, w, h) = try line(in: file)
        let one: Int32 = 0x10000
        let m: [Int32]
        switch ((quarter % 4) + 4) % 4 {
        case 1: m = [0, one, 0, -one, 0, 0, h, 0]
        case 2: m = [-one, 0, 0, 0, -one, 0, w, h]
        case 3: m = [0, -one, 0, one, 0, 0, 0, w]
        default: m = [one, 0, 0, 0, one, 0, 0, 0]
        }
        var bytes = Data()
        for value in m + [0x4000_0000] { withUnsafeBytes(of: value.bigEndian) { bytes.append(contentsOf: $0) } }
        try file.seek(toOffset: place)
        try file.write(contentsOf: bytes)
    }

    /// Where the line is in the file, what it says now, and how big the picture is.
    private static func line(in file: FileHandle) throws -> (place: UInt64, now: [Int32], w: Int32, h: Int32) {
        let end = try file.seekToEnd()
        var at: UInt64 = 0
        while at + 8 <= end {
            try file.seek(toOffset: at)
            guard let head = try file.read(upToCount: 16), head.count >= 8 else { break }
            var size = UInt64(number(head, 0))
            if size == 1, head.count == 16 { size = UInt64(number(head, 8)) << 32 | UInt64(number(head, 12)) }
            if size == 0 { size = end - at }
            guard size >= 8 else { break }
            if name(head, 4) == "moov" {
                guard size < 200_000_000 else { break }
                try file.seek(toOffset: at)
                guard let index = try file.read(upToCount: Int(size)) else { break }
                for track in boxes(index, 8..<index.count) where track.name == "trak" {
                    let inside = boxes(index, (track.range.lowerBound + 8)..<track.range.upperBound)
                    guard let media = inside.first(where: { $0.name == "mdia" }), let about = inside.first(where: { $0.name == "tkhd" }),
                          let kind = boxes(index, (media.range.lowerBound + 8)..<media.range.upperBound).first(where: { $0.name == "hdlr" }),
                          kind.range.count >= 20, name(index, kind.range.lowerBound + 16) == "vide" else { continue }
                    let from = about.range.lowerBound + (index[about.range.lowerBound + 8] == 1 ? 60 : 48)
                    guard from + 44 <= about.range.upperBound else { continue }
                    return (at + UInt64(from), (0..<9).map { Int32(bitPattern: number(index, from + $0 * 4)) },
                            Int32(bitPattern: number(index, from + 36)), Int32(bitPattern: number(index, from + 40)))
                }
            }
            at += size
        }
        throw Trouble()
    }

    private static func number(_ data: Data, _ at: Int) -> UInt32 {
        data[(data.startIndex + at)..<(data.startIndex + at + 4)].reduce(0) { $0 << 8 | UInt32($1) }
    }

    private static func name(_ data: Data, _ at: Int) -> String {
        String(decoding: data[(data.startIndex + at)..<(data.startIndex + at + 4)], as: UTF8.self)
    }

    private static func boxes(_ data: Data, _ range: Range<Int>) -> [(name: String, range: Range<Int>)] {
        var found: [(String, Range<Int>)] = []
        var at = range.lowerBound
        while at + 8 <= range.upperBound {
            let size = Int(number(data, at))
            guard size >= 8, at + size <= range.upperBound else { break }
            found.append((name(data, at + 4), at..<(at + size)))
            at += size
        }
        return found
    }
}
