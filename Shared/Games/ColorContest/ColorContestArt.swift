import SpriteKit
import UIKit

/// RENDERING ONLY: textures, labels and the dot grid for Color Contest ("Dusk & calm": flat, the color is the hero).
enum ColorContestArt {
    static func color(_ hex: UInt32) -> UIColor { UIColor(hex: hex) }

    /// Relative luminance (sRGB, approx.) — for picking dark vs light text on a swatch.
    static func luminance(_ hex: UInt32) -> CGFloat {
        let r = CGFloat((hex >> 16) & 0xFF) / 255, g = CGFloat((hex >> 8) & 0xFF) / 255, b = CGFloat(hex & 0xFF) / 255
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    static func background(size: CGSize) -> SKTexture {
        GameArt.texture("cc-bg", size: size, scale: 1) { ctx, rect in
            GameArt.linearGradient(ctx, in: rect, colors: [Theme.Dusk.skyTop, UIColor(hex: 0x1C1A3C), Theme.Dusk.skyMid],
                                   locations: [0, 0.55, 1], start: CGPoint(x: rect.midX, y: 0), end: CGPoint(x: rect.midX, y: rect.height))
            FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: rect.height * 1.02), radius: rect.width * 0.9,
                         color: Theme.Dusk.skyLow, strength: 0.45)
            FlatArt.stars(ctx, rect, count: 34, seed: 0xC0105, maxY: rect.height * 0.42)
        }
    }

    /// Soft radial glow in `hex` (behind the hero swatch / cards).
    static func glow(_ hex: UInt32, side: CGFloat, strength: CGFloat = 0.5) -> SKTexture {
        GameArt.texture("cc-glow-\(hex)-\(strength)", size: CGSize(width: side, height: side)) { ctx, rect in
            FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2, color: color(hex), strength: strength)
        }
    }

    /// Flat disc (no gloss).
    static func disc(_ hex: UInt32, side: CGFloat) -> SKTexture {
        GameArt.texture("cc-disc-\(hex)", size: CGSize(width: side, height: side)) { ctx, rect in
            ctx.setFillColor(color(hex).cgColor)
            ctx.fillEllipse(in: rect.insetBy(dx: 1, dy: 1))
        }
    }

    static let dot: SKTexture = GameArt.texture("cc-dot", size: CGSize(width: 24, height: 24), scale: 2) { ctx, rect in
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: rect.insetBy(dx: 0.5, dy: 0.5))
    }

    /// Glass card (ink @ 55% + hairline), continuous-ish corners.
    static func card(size: CGSize, radius: CGFloat = 24, alpha: CGFloat = 0.55) -> SKTexture {
        let fill = Theme.Dusk.ink.withAlphaComponent(alpha)
        return GameArt.texture("cc-card-\(radius)-\(alpha)", size: size) { ctx, rect in
            let p = UIBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), cornerRadius: radius)
            ctx.addPath(p.cgPath)
            ctx.setFillColor(fill.cgColor)
            ctx.fillPath()
            ctx.addPath(p.cgPath)
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.12).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }

    /// Solid pill (primary = white, secondary = glass).
    static func pill(size: CGSize, primary: Bool) -> SKTexture {
        GameArt.texture("cc-pill-\(primary)", size: size) { ctx, rect in
            let p = UIBezierPath(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), cornerRadius: rect.height / 2)
            ctx.addPath(p.cgPath)
            ctx.setFillColor(primary ? UIColor.white.cgColor : UIColor(white: 1, alpha: 0.12).cgColor)
            ctx.fillPath()
            if !primary {
                ctx.addPath(p.cgPath)
                ctx.setStrokeColor(UIColor(white: 1, alpha: 0.16).cgColor)
                ctx.setLineWidth(1)
                ctx.strokePath()
            }
        }
    }

    /// The picked photo, rounded (for the analysis card).
    static func photo(_ image: UIImage, side: CGFloat, radius: CGFloat) -> SKTexture {
        let img = GameArt.image(size: CGSize(width: side, height: side)) { ctx, rect in
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: radius).cgPath)
            ctx.clip()
            image.draw(in: rect)
        }
        return SKTexture(image: img)
    }

    /// A small "image" glyph (mountain + sun in a rounded frame) for the sealed card.
    static func photoGlyph(side: CGFloat) -> SKTexture {
        GameArt.texture("cc-glyph", size: CGSize(width: side, height: side * 0.8)) { ctx, rect in
            let r = rect.insetBy(dx: 2, dy: 2)
            let frame = UIBezierPath(roundedRect: r, cornerRadius: r.height * 0.2)
            ctx.addPath(frame.cgPath)
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.85).cgColor)
            ctx.setLineWidth(2.5)
            ctx.strokePath()
            ctx.setFillColor(UIColor(white: 1, alpha: 0.85).cgColor)
            ctx.fillEllipse(in: CGRect(x: r.minX + r.width * 0.62, y: r.minY + r.height * 0.18, width: r.width * 0.16, height: r.width * 0.16))
            ctx.move(to: CGPoint(x: r.minX + r.width * 0.14, y: r.maxY - r.height * 0.2))
            ctx.addLine(to: CGPoint(x: r.minX + r.width * 0.4, y: r.minY + r.height * 0.42))
            ctx.addLine(to: CGPoint(x: r.minX + r.width * 0.58, y: r.minY + r.height * 0.62))
            ctx.addLine(to: CGPoint(x: r.minX + r.width * 0.7, y: r.minY + r.height * 0.52))
            ctx.addLine(to: CGPoint(x: r.minX + r.width * 0.86, y: r.maxY - r.height * 0.2))
            ctx.closePath()
            ctx.fillPath()
        }
    }
}

/// SKLabelNode with SF Pro / SF Mono via attributed text (system fonts can't be used by name).
final class ColorContestLabel: SKLabelNode {
    var uiFont: UIFont { didSet { refresh() } }
    var uiColor: UIColor { didSet { refresh() } }
    var kern: CGFloat
    var string: String = "" { didSet { if string != oldValue { refresh() } } }

    init(_ text: String = "", font: UIFont, color: UIColor = .white, kern: CGFloat = 0) {
        uiFont = font
        uiColor = color
        self.kern = kern
        super.init()
        verticalAlignmentMode = .center
        horizontalAlignmentMode = .center
        string = text
        refresh()
    }

    required init?(coder aDecoder: NSCoder) { fatalError() }

    private func refresh() {
        attributedText = NSAttributedString(string: string, attributes: [.font: uiFont, .foregroundColor: uiColor, .kern: kern])
    }

    /// Shrinks the label (never grows it) so it is at most `maxWidth` wide (long names on small phones).
    func fit(_ maxWidth: CGFloat) {
        let w = frame.width / max(0.01, xScale)
        setScale(w > maxWidth && w > 0 ? maxWidth / w : 1)
    }

    /// Small uppercase tracked label (DESIGN §3).
    static func caps(_ text: String, size: CGFloat = 12, alpha: CGFloat = 0.7) -> ColorContestLabel {
        ColorContestLabel(text.uppercased(), font: Theme.pro(size, .semibold), color: UIColor(white: 1, alpha: alpha), kern: size * 0.14)
    }
}

/// Plain RGB for fast per-frame blending.
struct ColorContestRGB {
    var r: CGFloat, g: CGFloat, b: CGFloat
    init(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) { self.r = r; self.g = g; self.b = b }
    init(hex: UInt32) {
        r = CGFloat((hex >> 16) & 0xFF) / 255; g = CGFloat((hex >> 8) & 0xFF) / 255; b = CGFloat(hex & 0xFF) / 255
    }
    init(gray: CGFloat) { r = gray; g = gray; b = gray }
    func mix(_ o: ColorContestRGB, _ t: CGFloat) -> ColorContestRGB {
        ColorContestRGB(r + (o.r - r) * t, g + (o.g - g) * t, b + (o.b - b) * t)
    }
    var ui: UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }
    var luma: CGFloat { 0.2126 * r + 0.7152 * g + 0.0722 * b }
    /// Perceptual lightness 0...1 (CIE L* / 100), same scale as the 4-bit luma grid that travels.
    var lightness: CGFloat {
        func lin(_ c: CGFloat) -> CGFloat { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        let y = 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
        return (y > 0.008856 ? 1.16 * pow(y, 1.0 / 3) - 0.16 : 9.033 * y)
    }
}

/// 32x32 dot grid that a diagonal wave sweeps across (bottom-left -> top-right).
/// Each dot blends from `start` to `end`; matched dots spring-pop, others shrink and dim.
final class ColorContestDotGrid: SKNode {
    static let n = ColorContestRules.gridSide
    private(set) var side: CGFloat
    private var dots: [SKSpriteNode] = []
    private var start: [ColorContestRGB]
    private var end: [ColorContestRGB]
    private(set) var matched: [Bool]
    /// Wave arrival per dot, 0...1 (fraction of the wave duration).
    private var arrival: [Double] = []
    /// Plain diagonal position per dot, 0 (bottom-left) ... 1 (top-right) — for the sealed shimmer.
    private var diagonal: [Double] = []
    /// Arrival of every matched dot, sorted — the counter counts the dots the wave has lit.
    private var matchedArrivals: [Double] = []
    private var settled: [Bool]
    private var lastP: [CGFloat]
    private var cell: CGFloat { side / CGFloat(Self.n) }
    var baseScale: CGFloat = 0.8

    init(side: CGFloat, start: [ColorContestRGB], end: [ColorContestRGB], matched: [Bool]) {
        self.side = side
        self.start = start
        self.end = end
        self.matched = matched
        settled = Array(repeating: false, count: start.count)
        lastP = Array(repeating: -1, count: start.count)
        super.init()
        let n = Self.n
        var rng = SeededRandom(raw: 0xD07)
        for i in 0..<(n * n) {
            let col = i % n, row = i / n
            let d = Double(col + (n - 1 - row)) / Double(2 * (n - 1))
            // The swept AREA eases out (1 - (1 - t)^2): the front races across the bottom-left, then slows
            // into the top-right corner — so a counter synced to the lit dots counts fast, then settles.
            let area = d <= 0.5 ? 2 * d * d : 1 - 2 * (1 - d) * (1 - d)
            arrival.append(max(0, min(1, 1 - (1 - area).squareRoot() + rng.jitter(0.02))))
            diagonal.append(d)
            let s = SKSpriteNode(texture: ColorContestArt.dot)
            s.colorBlendFactor = 1
            s.color = start[i].ui
            s.position = CGPoint(x: (CGFloat(col) + 0.5) * cell - side / 2, y: (CGFloat(n - 1 - row) + 0.5) * cell - side / 2)
            s.size = CGSize(width: cell, height: cell)
            s.setScale(baseScale)
            addChild(s)
            dots.append(s)
        }
        matchedArrivals = dots.indices.filter { i in i < matched.count && matched[i] }.map { arrival[$0] }.sorted()
    }

    /// Matched dots lit by the wave at `w` (a dot counts once its pop is well under way).
    func litCount(at w: Double, transition: Double) -> Int {
        let edge = w - transition * 0.3
        var lo = 0, hi = matchedArrivals.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if matchedArrivals[mid] <= edge { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    required init?(coder aDecoder: NSCoder) { fatalError() }

    /// Dots overlap into a mosaic at `k` > 1 (the photo "dissolving" into dots), 1 = resting dots.
    func setMosaic(_ k: CGFloat) {
        for s in dots { s.setScale(baseScale * k) }
    }

    /// `w` = wave time in units of the wave duration (0 = start, 1 = front reached the top-right corner),
    /// `transition` = how long a dot takes to change, in the same units.
    func setWave(_ w: Double, transition: Double) {
        for i in dots.indices where !settled[i] {
            let p = CGFloat(max(0, min(1, (w - arrival[i]) / transition)))
            if p == lastP[i] { continue }
            lastP[i] = p
            let s = dots[i]
            if matched[i] {
                let k = Motion.spring(p, damping: 0.45, frequency: 1.6)
                s.color = start[i].mix(end[i], min(1, p * 1.6)).ui
                s.setScale(baseScale * (1 + 0.16 * k))
            } else {
                // Desaturate + shrink, with a small swell as the front passes (the "wave").
                let e = 1 - (1 - p) * (1 - p)
                s.color = start[i].mix(end[i], e).ui
                s.setScale(baseScale * (1 - 0.26 * e + 0.12 * sin(.pi * p)))
                s.alpha = 1 - 0.18 * e
            }
            if p >= 1 { settled[i] = true }
        }
    }

    /// Jump to the end state (no wave).
    func finish() { setWave(10, transition: 0.1) }

    /// Uniform sealed look with a soft shimmer band at `w` (0...1.4); reveals nothing about the photo.
    func shimmer(_ w: Double) {
        for i in dots.indices {
            let band = max(0, 1 - abs(w - diagonal[i]) / 0.12)
            dots[i].alpha = 0.22 + 0.5 * CGFloat(band)
            dots[i].setScale(baseScale * (0.62 + 0.25 * CGFloat(band)))
        }
    }
}
