import UIKit

/// Result of analyzing one photo against a target color (sender side only — any math is fine here; the
/// friend's phone never re-runs this, it re-scores the mask).
struct ColorContestAnalysis {
    /// 1024 cell flags (row 0 = top).
    var mask: [Bool]
    /// Average sRGB color of each 4x4 block (32x32 cells), packed 0xRRGGBB — drives the local dot animation.
    var cellColors: [UInt32]
    var cells: Int
    /// Center-square crop of the picked photo, for the card.
    var square: UIImage?

    func move(ms: Int, rounds: Int?) -> ColorContestRules.Move {
        ColorContestRules.Move(m: ColorContestRules.encodeMask(mask), ms: max(0, min(ColorContestRules.maxMillis, ms)), n: rounds, p: nil)
    }
}

enum ColorContestAnalyzer {
    /// A pixel matches when its CIE76 distance to the target is at most this (mid-tones; see `threshold(for:)`).
    static let deltaE: Double = 24

    /// Slightly tighter for very dark colors (every shadow would match) and near-whites (every bright sky / wall).
    static func threshold(for hex: UInt32) -> Double {
        let l = lab(hex).l
        if l < 30 { return deltaE - (30 - max(0, l)) * 0.15 }       // L* 0 -> 19.5
        if l > 90 { return deltaE - (min(100, l) - 90) * 0.25 }     // L* 100 -> 21.5
        return deltaE
    }
    /// Analysis resolution (128 = 32 cells x 4 px).
    static let side = 128

    struct Lab { var l: Double; var a: Double; var b: Double }

    // MARK: Analysis

    static func analyze(_ image: UIImage, target hex: UInt32, threshold: Double? = nil, keepSquare: Bool = true) -> ColorContestAnalysis {
        let n = side
        var px = [UInt8](repeating: 0, count: n * n * 4)
        let space = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        px.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            ctx.interpolationQuality = .high
            ctx.setFillColor(UIColor.black.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: n, height: n))
            // UIKit orientation (row 0 = top) so image.draw honors EXIF orientation.
            ctx.translateBy(x: 0, y: CGFloat(n))
            ctx.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(ctx)
            image.draw(in: squareFill(image.size, side: CGFloat(n)))
            UIGraphicsPopContext()
        }

        let target = lab(hex)
        let th = threshold ?? Self.threshold(for: hex)
        let t2 = th * th
        var mask = [Bool](repeating: false, count: 1024)
        var colors = [UInt32](repeating: 0, count: 1024)
        for cy in 0..<32 {
            for cx in 0..<32 {
                var hits = 0
                var r = 0, g = 0, b = 0
                for y in (cy * 4)..<(cy * 4 + 4) {
                    for x in (cx * 4)..<(cx * 4 + 4) {
                        let o = (y * n + x) * 4
                        let pr = px[o], pg = px[o + 1], pb = px[o + 2]
                        r += Int(pr); g += Int(pg); b += Int(pb)
                        let c = lab(pr, pg, pb)
                        let dl = c.l - target.l, da = c.a - target.a, db = c.b - target.b
                        if dl * dl + da * da + db * db <= t2 { hits += 1 }
                    }
                }
                let i = cy * 32 + cx
                mask[i] = hits >= 8
                colors[i] = UInt32(r / 16) << 16 | UInt32(g / 16) << 8 | UInt32(b / 16)
            }
        }
        let cells = mask.reduce(0) { $0 + ($1 ? 1 : 0) }
        return ColorContestAnalysis(mask: mask, cellColors: colors, cells: cells,
                                    square: keepSquare ? squareImage(image, side: 720) : nil)
    }

    /// Aspect-fill rect that center-crops `size` into a `side` x `side` square.
    static func squareFill(_ size: CGSize, side: CGFloat) -> CGRect {
        guard size.width > 0, size.height > 0 else { return CGRect(x: 0, y: 0, width: side, height: side) }
        let k = side / min(size.width, size.height)
        let w = size.width * k, h = size.height * k
        return CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h)
    }

    /// Center-square crop, `side` px.
    static func squareImage(_ image: UIImage, side: CGFloat) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: f).image { _ in
            image.draw(in: squareFill(image.size, side: side))
        }
    }

    // MARK: Color math

    private static let linear: [Double] = (0..<256).map { i in
        let c = Double(i) / 255
        return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    static func lab(_ hex: UInt32) -> Lab { lab(UInt8((hex >> 16) & 0xFF), UInt8((hex >> 8) & 0xFF), UInt8(hex & 0xFF)) }

    static func lab(_ r8: UInt8, _ g8: UInt8, _ b8: UInt8) -> Lab {
        let r = linear[Int(r8)], g = linear[Int(g8)], b = linear[Int(b8)]
        let x = (0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / 0.95047
        let y = 0.2126729 * r + 0.7151522 * g + 0.0721750 * b
        let z = (0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / 1.08883
        func f(_ t: Double) -> Double { t > 0.008856 ? cbrt(t) : 7.787 * t + 16.0 / 116.0 }
        let fx = f(x), fy = f(y), fz = f(z)
        return Lab(l: 116 * fy - 16, a: 500 * (fx - fy), b: 200 * (fy - fz))
    }

    static func deltaE(_ p: Lab, _ q: Lab) -> Double {
        let dl = p.l - q.l, da = p.a - q.a, db = p.b - q.b
        return (dl * dl + da * da + db * db).squareRoot()
    }

    // MARK: Generated test photos (Lab demo + tests)

    static let demoNames = ["Park", "Sunset", "Brick wall", "Beach", "Lavender field", "Coffee table"]

    /// Procedural "photos" drawn with CoreGraphics (portrait 3:4 like a phone photo).
    static func demoImage(_ index: Int, size: CGSize = CGSize(width: 600, height: 800)) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = true
        let k = ((index % demoNames.count) + demoNames.count) % demoNames.count
        return UIGraphicsImageRenderer(size: size, format: f).image { r in
            let ctx = r.cgContext
            let rect = CGRect(origin: .zero, size: size)
            let w = size.width, h = size.height
            var rng = SeededRandom(raw: UInt64(k) &+ 77)
            func fill(_ hex: UInt32, _ rr: CGRect) { ctx.setFillColor(UIColor(hex: hex).cgColor); ctx.fill(rr) }
            func grad(_ a: UInt32, _ b: UInt32, _ rr: CGRect) {
                GameArt.linearGradient(ctx, in: rr, colors: [UIColor(hex: a), UIColor(hex: b)],
                                       start: CGPoint(x: rr.midX, y: rr.minY), end: CGPoint(x: rr.midX, y: rr.maxY))
            }
            func blob(_ hex: UInt32, _ c: CGPoint, _ rad: CGFloat) {
                ctx.setFillColor(UIColor(hex: hex).cgColor)
                ctx.fillEllipse(in: CGRect(x: c.x - rad, y: c.y - rad, width: rad * 2, height: rad * 2))
            }
            switch k {
            case 0: // Park: blue sky, clouds, trees, lawn.
                grad(0x5FA8E6, 0x9CCDF2, CGRect(x: 0, y: 0, width: w, height: h * 0.58))
                for _ in 0..<4 {
                    let c = CGPoint(x: CGFloat(rng.unit()) * w, y: h * CGFloat(0.08 + rng.unit() * 0.25))
                    for j in 0..<4 { blob(0xF4F6F8, CGPoint(x: c.x + CGFloat(j) * 28 - 40, y: c.y + CGFloat(j % 2) * 10), 30) }
                }
                for i in 0..<9 { blob(i % 2 == 0 ? 0x3F7F33 : 0x4E9A3A, CGPoint(x: CGFloat(i) * w / 8, y: h * 0.56), 70) }
                grad(0x78AD45, 0x4F8A33, CGRect(x: 0, y: h * 0.6, width: w, height: h * 0.4))
                fill(0x8C8A86, CGRect(x: w * 0.42, y: h * 0.6, width: w * 0.16, height: h * 0.4))
            case 1: // Sunset over hills.
                grad(0x5B4677, 0xF28C28, CGRect(x: 0, y: 0, width: w, height: h * 0.45))
                grad(0xF28C28, 0xF6B48F, CGRect(x: 0, y: h * 0.45, width: w, height: h * 0.25))
                blob(0xF7D26A, CGPoint(x: w * 0.55, y: h * 0.62), w * 0.13)
                fill(0x2B2440, CGRect(x: 0, y: h * 0.7, width: w, height: h * 0.3))
            case 2: // Brick wall + door.
                fill(0xCBB894, rect)
                let bw: CGFloat = 70, bh: CGFloat = 30
                var row = 0
                var y: CGFloat = 0
                while y < h {
                    var x: CGFloat = row % 2 == 0 ? 0 : -bw / 2
                    while x < w {
                        let tones: [UInt32] = [0xA8432F, 0x9E3D2B, 0xB14B35, 0x983A29]
                        fill(tones[rng.int(tones.count)], CGRect(x: x + 3, y: y + 3, width: bw - 6, height: bh - 6))
                        x += bw
                    }
                    y += bh; row += 1
                }
                fill(0x2F4A5A, CGRect(x: w * 0.3, y: h * 0.45, width: w * 0.4, height: h * 0.55))
            case 3: // Beach: sky, ocean, sand.
                grad(0x7DB9E8, 0xB7DBF4, CGRect(x: 0, y: 0, width: w, height: h * 0.4))
                grad(0x1F6FA8, 0x2A86B8, CGRect(x: 0, y: h * 0.4, width: w, height: h * 0.25))
                grad(0xE2D0AE, 0xD3BC94, CGRect(x: 0, y: h * 0.65, width: w, height: h * 0.35))
            case 4: // Lavender rows under a pale sky.
                grad(0xC9D8EA, 0xE8E4F0, CGRect(x: 0, y: 0, width: w, height: h * 0.3))
                fill(0x5E7A4A, CGRect(x: 0, y: h * 0.3, width: w, height: h * 0.7))
                for i in 0..<12 {
                    let y0 = h * 0.3 + CGFloat(i) * h * 0.06
                    fill(i % 2 == 0 ? 0xA99AD6 : 0x9A88CC, CGRect(x: 0, y: y0, width: w, height: h * 0.045))
                }
            default: // Coffee on a wooden table.
                grad(0x7A5639, 0x5E412B, rect)
                blob(0xF3EEE6, CGPoint(x: w * 0.5, y: h * 0.5), w * 0.3)
                blob(0x6B4A33, CGPoint(x: w * 0.5, y: h * 0.5), w * 0.22)
                blob(0xB88A5E, CGPoint(x: w * 0.5, y: h * 0.5), w * 0.08)
            }
            // A little sensor-like noise so it isn't perfectly flat.
            for _ in 0..<1400 {
                ctx.setFillColor(UIColor(white: rng.chance(0.5) ? 1 : 0, alpha: 0.05).cgColor)
                ctx.fill(CGRect(x: CGFloat(rng.unit()) * w, y: CGFloat(rng.unit()) * h, width: 3, height: 3))
            }
        }
    }
}
