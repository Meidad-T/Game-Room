import UIKit
import ImageIO
import UniformTypeIdentifiers

/// The photo thumbnail that travels in a move (`Move.p`), so both players see each other's pick at the reveal.
///
/// Format: base64 of `[flag] + JPEG bytes`. A 64 px center-square JPEG with its APPn segments removed, and — when
/// the encoder used the standard Huffman tables (Annex K; verified byte for byte) — without those 432 bytes of tables
/// (flag 1; the receiver re-inserts them). That leaves ~400-1300 bytes for the actual picture. Flag 0 = a complete JPEG.
/// Display only: the rules never read it.
enum ColorContestPhoto {
    static let side = 64
    /// Upper bound per photo (raw bytes); the URL budget usually decides first.
    static let maxBytes = 1300
    /// Target for the whole message URL (contract < 4500, a little margin for longer ids).
    static let urlBudget = 4300

    /// Best-quality thumbnail of `image` (any size; center-square cropped) for which `fits` holds, or nil.
    static func encode(_ image: UIImage, maxBytes: Int = maxBytes, fits: (String) -> Bool = { _ in true }) -> String? {
        for (px, qualities) in [(side, [0.72, 0.62, 0.54, 0.47, 0.41, 0.35, 0.3, 0.25, 0.2, 0.15, 0.1]), (48, [0.35, 0.22, 0.12])] {
            guard let cg = squareCG(image, side: px) else { continue }
            for q in qualities {
                guard let jpeg = jpegData(cg, quality: q) else { continue }
                let payload = compact(jpeg)
                guard payload.count <= maxBytes else { continue }
                let s = payload.base64EncodedString()
                if s.utf8.count <= ColorContestRules.maxPhotoChars, fits(s) { return s }
            }
        }
        return nil
    }

    /// The thumbnail as an image (nil if it isn't a decodable photo).
    static func decode(_ p: String) -> UIImage? {
        guard ColorContestRules.isValidPhoto(p), let data = Data(base64Encoded: p), let jpeg = expand(data),
              let src = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil), cg.width > 0, cg.height > 0 else { return nil }
        return UIImage(cgImage: cg)
    }

    /// 32 x 32 average colors (0xRRGGBB, row 0 = top) — rebuilds the dot grid from a thumbnail.
    static func cellColors(_ image: UIImage) -> [UInt32]? {
        let n = 64
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let ok: Bool = px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.translateBy(x: 0, y: CGFloat(n))
            ctx.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(ctx)
            image.draw(in: ColorContestAnalyzer.squareFill(image.size, side: CGFloat(n)))
            UIGraphicsPopContext()
            return true
        }
        guard ok else { return nil }
        var out = [UInt32](repeating: 0, count: 1024)
        for cy in 0..<32 {
            for cx in 0..<32 {
                var r = 0, g = 0, b = 0
                for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                    let o = ((cy * 2 + dy) * n + cx * 2 + dx) * 4
                    r += Int(px[o]); g += Int(px[o + 1]); b += Int(px[o + 2])
                }
                out[cy * 32 + cx] = UInt32(r / 4) << 16 | UInt32(g / 4) << 8 | UInt32(b / 4)
            }
        }
        return out
    }

    // MARK: JPEG

    private static func squareCG(_ image: UIImage, side: Int) -> CGImage? {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        f.preferredRange = .standard
        let img = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).image { _ in
            image.draw(in: ColorContestAnalyzer.squareFill(image.size, side: CGFloat(side)))
        }
        return img.cgImage
    }

    private static func jpegData(_ cg: CGImage, quality: Double) -> Data? {
        let d = NSMutableData()
        guard let dst = CGImageDestinationCreateWithData(d, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dst, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dst) else { return nil }
        return d as Data
    }

    /// The four standard Huffman table segments (ITU T.81 Annex K) exactly as ImageIO writes them.
    static let standardTables: [UInt8] = [UInt8](Data(base64Encoded:
        "/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0Kx" +
        "wRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKj" +
        "pKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQF" +
        "BgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2" +
        "Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK" +
        "0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6") ?? Data())

    /// JPEG -> `[flag] + bytes`: drops APPn/COM segments, and the Huffman tables when they are the standard ones.
    static func compact(_ jpeg: Data) -> Data {
        let b = [UInt8](jpeg)
        guard b.count > 4, b[0] == 0xFF, b[1] == 0xD8 else { return Data([0]) + jpeg }
        var kept: [UInt8] = [], tables: [UInt8] = []
        var i = 2
        while i + 4 <= b.count {
            guard b[i] == 0xFF else { return Data([0]) + jpeg }
            let marker = b[i + 1]
            let len = Int(b[i + 2]) << 8 | Int(b[i + 3])
            guard len >= 2, i + 2 + len <= b.count else { return Data([0]) + jpeg }
            let segment = b[i..<(i + 2 + len)]
            if marker == 0xDA {
                kept += b[i...]          // scan data + EOI
                break
            }
            if (0xE0...0xEF).contains(marker) || marker == 0xFE {
                // metadata: not needed
            } else if marker == 0xC4 {
                tables += segment
            } else {
                kept += segment
            }
            i += 2 + len
        }
        guard kept.last == 0xD9 else { return Data([0]) + jpeg }
        if tables == standardTables { return Data([1] + kept) }
        return Data([0, 0xFF, 0xD8] + tables + kept)
    }

    /// `[flag] + bytes` -> a complete JPEG.
    static func expand(_ payload: Data) -> Data? {
        guard let flag = payload.first else { return nil }
        let rest = payload.dropFirst()
        switch flag {
        case 0: return Data(rest)
        case 1: return Data([0xFF, 0xD8] + standardTables) + rest
        default: return nil
        }
    }

    // MARK: Message budget

    /// Length of the message URL that will carry `move` by `seat` from `before` — rebuilt from the state the way the
    /// session sends it (moves of earlier messages without photos). If the turn continues after this move, a worst-case
    /// next move (incompressible mask + a photo as big as this one) is reserved, so two photos split the budget.
    static func urlLength(before: ColorContestRules.State, move: ColorContestRules.Move, seat: Seat) -> Int {
        typealias R = ColorContestRules
        var moves: [SeatedMove<R.Move>] = []
        for k in 0..<max(0, min(before.step, R.maxSteps)) {
            let (r, s) = R.slot(k)
            guard r < before.rounds.count, let p = before.rounds[r].picks[s] else { break }
            moves.append(SeatedMove(seat: s, move: R.Move(m: p.m, ms: p.ms, n: k == 0 ? before.planned : nil, p: p.p)))
        }
        var turnStart = moves.count
        while turnStart > 0, moves[turnStart - 1].s == seat { turnStart -= 1 }
        moves.append(SeatedMove(seat: seat, move: move))
        let after = R.apply(move, by: seat, to: before)
        if R.phase(of: after).activeSeat == seat {
            var rng = SeededRandom(raw: 0x9E37)
            let mask = Data((0..<R.maskBytes).map { _ in UInt8(rng.int(256)) }).base64EncodedString()
            let photo = move.p.map { noise(chars: $0.utf8.count, rng: &rng) }
            moves.append(SeatedMove(seat: seat, move: R.Move(m: mask, ms: 88_888, n: nil, p: photo)))
        }
        var rng = SeededRandom(raw: 0x1D5)
        let id = { (n: Int) in noise(chars: n, rng: &rng) }
        let record = MatchRecord<R>(gameID: ColorContestGame.descriptor.id, rulesVersion: ColorContestGame.descriptor.rulesVersion,
                                    matchID: id(20), seed: before.seed, players: [id(36), id(36)], options: [:], moves: moves)
        guard let url = try? MatchCodec.encode(record, finalState: after, senderID: record.players[seat], compactBefore: turnStart) else {
            return Int.max
        }
        return url.absoluteString.count
    }

    /// Incompressible base64-alphabet filler (stands in for a photo / id of that length).
    private static func noise(chars: Int, rng: inout SeededRandom) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/")
        return String((0..<max(0, chars)).map { _ in alphabet[rng.int(alphabet.count)] })
    }
}

/// Photos seen in a match, on disk (Caches/ColorContestPhotos, keyed by seed + round + seat), so past rounds stay
/// viewable after later messages arrive without them. Main thread only.
enum ColorContestPhotoCache {
    private static var images: [String: UIImage] = [:]
    private static var pruned = false

    private static var dir: URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let d = base.appendingPathComponent("ColorContestPhotos", isDirectory: true)
        if !FileManager.default.fileExists(atPath: d.path) {
            try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        }
        return d
    }

    static func key(_ seed: MatchSeed, _ round: Int, _ seat: Seat) -> String { "\(seed)-\(round)-\(seat)" }

    /// Remember a photo (no-op if this round/seat already has one).
    static func store(_ p: String, seed: MatchSeed, round: Int, seat: Seat) {
        let k = key(seed, round, seat)
        guard ColorContestRules.isValidPhoto(p), let dir, let data = Data(base64Encoded: p) else { return }
        let url = dir.appendingPathComponent(k)
        if !FileManager.default.fileExists(atPath: url.path) { try? data.write(to: url, options: .atomic) }
        prune(dir)
    }

    /// Keep a sharper copy of the local player's own pick (240 px), preferred over the travelling thumbnail.
    static func storeLocal(_ image: UIImage, seed: MatchSeed, round: Int, seat: Seat) {
        let k = key(seed, round, seat)
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        let side: CGFloat = 240
        let img = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).image { _ in
            image.draw(in: ColorContestAnalyzer.squareFill(image.size, side: side))
        }
        images[k] = img
        guard let dir, let data = img.jpegData(compressionQuality: 0.8) else { return }
        try? data.write(to: dir.appendingPathComponent(k + "-hd"), options: .atomic)
        prune(dir)
    }

    /// The photo for a round/seat: the sharp local copy, else `p` (cached on the way), else the cached thumbnail.
    static func image(seed: MatchSeed, round: Int, seat: Seat, p: String? = nil) -> UIImage? {
        let k = key(seed, round, seat)
        if let p { store(p, seed: seed, round: round, seat: seat) }
        if let img = images[k] { return img }
        var result: UIImage?
        if let dir, let hd = UIImage(contentsOfFile: dir.appendingPathComponent(k + "-hd").path) {
            result = hd
        } else {
            var payload = p
            if payload == nil, let dir, let data = try? Data(contentsOf: dir.appendingPathComponent(k)) {
                payload = data.base64EncodedString()
            }
            result = payload.flatMap(ColorContestPhoto.decode)
        }
        guard let img = result else { return nil }
        if images.count > 64 { images.removeAll() }
        images[k] = img
        return img
    }

    /// Harvest every photo a state carries.
    static func harvest(_ state: ColorContestRules.State) {
        for (r, round) in state.rounds.enumerated() {
            for (seat, pick) in round.picks.enumerated() {
                if let p = pick?.p { store(p, seed: state.seed, round: r, seat: seat) }
            }
        }
    }

    /// Photos older than 60 days are forgotten (checked once per process).
    private static func prune(_ dir: URL) {
        guard !pruned else { return }
        pruned = true
        let fm = FileManager.default
        let cutoff = Date().addingTimeInterval(-60 * 86_400)
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        for f in files {
            if let d = try? f.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, d < cutoff {
                try? fm.removeItem(at: f)
            }
        }
    }

    #if DEBUG
    static func clearAll() {
        images.removeAll()
        if let dir { try? FileManager.default.removeItem(at: dir) }
    }
    #endif
}
