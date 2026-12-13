import UIKit
import SpriteKit

extension Theme {
    /// "Dusk & calm" palette — see docs/DESIGN.md. Use these instead of ad-hoc colors.
    public enum Dusk {
        public static let skyTop = UIColor(hex: 0x12122A)
        public static let skyMid = UIColor(hex: 0x2A2452)
        public static let skyLow = UIColor(hex: 0x5B4677)
        public static let horizon = UIColor(hex: 0xE8957A)
        public static let glow = UIColor(hex: 0xFFC9A1)
        public static let farHill = UIColor(hex: 0x3A3463)
        public static let midHill = UIColor(hex: 0x2B2752)
        public static let nearHill = UIColor(hex: 0x1C1A38)
        public static let forest = UIColor(hex: 0x234A4C)
        public static let grass = UIColor(hex: 0x355C47)
        public static let mist = UIColor(hex: 0x9C93C9, alpha: 0.3)
        public static let ink = UIColor(hex: 0x0E0D1F)
        public static let coral = UIColor(hex: 0xFF8A6B)
        public static let sky = UIColor(hex: 0x7CC6FF)
        public static let mint = UIColor(hex: 0x7FE0C2)
        public static let gold = UIColor(hex: 0xFFD27A)
        public static let rose = UIColor(hex: 0xFF6F86)
    }

    /// SF Pro (default design) — use for UI text in the new look. `font(_:_:)` stays rounded for legacy callers.
    public static func pro(_ size: CGFloat, _ weight: UIFont.Weight = .semibold) -> UIFont {
        UIFont.systemFont(ofSize: size, weight: weight)
    }

    /// Monospaced digits (scores, counters, timers).
    public static func digits(_ size: CGFloat, _ weight: UIFont.Weight = .bold) -> UIFont {
        UIFont.monospacedDigitSystemFont(ofSize: size, weight: weight)
    }

    /// SF Mono (hex codes, technical values).
    public static func mono(_ size: CGFloat, _ weight: UIFont.Weight = .semibold) -> UIFont {
        UIFont.monospacedSystemFont(ofSize: size, weight: weight)
    }

    /// Small uppercase tracked label text.
    public static func label(_ text: String, size: CGFloat = 12, color: UIColor = UIColor(white: 1, alpha: 0.7)) -> NSAttributedString {
        NSAttributedString(string: text.uppercased(), attributes: [
            .font: pro(size, .semibold), .kern: size * 0.14, .foregroundColor: color,
        ])
    }
}

/// Flat illustration helpers for "Dusk & calm" scenes (CoreGraphics, UIKit coordinates: origin top-left).
/// Rendering only — free to use any math/randomness. Pass a fixed `seed` so a scene looks the same every launch.
public enum FlatArt {
    /// Vertical sky gradient (top -> mid -> low).
    public static func sky(_ ctx: CGContext, _ rect: CGRect, top: UIColor = Theme.Dusk.skyTop,
                           mid: UIColor = Theme.Dusk.skyMid, low: UIColor = Theme.Dusk.skyLow) {
        GameArt.linearGradient(ctx, in: rect, colors: [top, mid, low], locations: [0, 0.55, 1],
                               start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY))
    }

    /// Soft radial glow (sunset, lamp light). `strength` = center alpha.
    public static func glow(_ ctx: CGContext, center: CGPoint, radius: CGFloat, color: UIColor = Theme.Dusk.horizon,
                            strength: CGFloat = 0.55) {
        ctx.saveGState()
        GameArt.radialGradient(ctx, center: center, radius: radius,
                               colors: [color.withAlphaComponent(strength), color.withAlphaComponent(strength * 0.35),
                                        color.withAlphaComponent(0)], locations: [0, 0.45, 1])
        ctx.restoreGState()
    }

    /// Scattered stars in the upper part of `rect` (small dots, a few brighter).
    public static func stars(_ ctx: CGContext, _ rect: CGRect, count: Int, seed: UInt64, maxY: CGFloat? = nil) {
        var rng = SeededRandom(raw: seed, stream: 11)
        let bottom = maxY ?? rect.minY + rect.height * 0.55
        for _ in 0..<count {
            let x = rect.minX + CGFloat(rng.unit()) * rect.width
            let y = rect.minY + CGFloat(rng.unit() * rng.unit()) * (bottom - rect.minY)
            let r = CGFloat(0.5 + rng.unit() * (rng.chance(0.1) ? 1.4 : 0.7))
            ctx.setFillColor(UIColor(white: 1, alpha: CGFloat(0.25 + rng.unit() * 0.55)).cgColor)
            ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
    }

    /// A rolling hill layer filling from a wavy top edge (around `baseline`) to the bottom of `rect`.
    public static func hills(_ ctx: CGContext, _ rect: CGRect, baseline: CGFloat, amplitude: CGFloat, color: UIColor,
                             seed: UInt64, bumps: Int = 3) {
        var rng = SeededRandom(raw: seed, stream: 21)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        let n = max(2, bumps * 2)
        var pts: [CGPoint] = []
        for i in 0...n {
            let x = rect.minX + rect.width * CGFloat(i) / CGFloat(n)
            let y = baseline - amplitude * CGFloat(0.35 + 0.65 * rng.unit()) * (i % 2 == 0 ? 1 : 0.45)
            pts.append(CGPoint(x: x, y: y))
        }
        path.addLine(to: pts[0])
        for i in 1..<pts.count {
            let a = pts[i - 1], b = pts[i]
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            path.addQuadCurve(to: mid, controlPoint: a)
            if i == pts.count - 1 { path.addQuadCurve(to: b, controlPoint: mid) }
        }
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.close()
        ctx.addPath(path.cgPath)
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
    }

    /// A row of tree silhouettes (mix of pines and round trees) standing on `baseline`.
    public static func trees(_ ctx: CGContext, _ rect: CGRect, baseline: CGFloat, height: CGFloat, color: UIColor,
                             seed: UInt64, density: CGFloat = 1) {
        var rng = SeededRandom(raw: seed, stream: 31)
        var x = rect.minX - height * 0.3
        ctx.setFillColor(color.cgColor)
        while x < rect.maxX + height * 0.3 {
            let h = height * CGFloat(0.55 + 0.45 * rng.unit())
            let w = h * CGFloat(0.38 + 0.2 * rng.unit())
            if rng.chance(0.6) {
                // Pine: stacked triangles.
                let tiers = 3
                for t in 0..<tiers {
                    let ty = baseline - h * CGFloat(t) / CGFloat(tiers + 1) * 0.9
                    let tw = w * (1 - CGFloat(t) * 0.22)
                    ctx.move(to: CGPoint(x: x - tw / 2, y: ty))
                    ctx.addLine(to: CGPoint(x: x + tw / 2, y: ty))
                    ctx.addLine(to: CGPoint(x: x, y: ty - h * 0.5))
                    ctx.closePath()
                }
                // addRect, not fill(rect): CGContext.fill(_:) clears the current path (the crown would vanish).
                ctx.addRect(CGRect(x: x - w * 0.05, y: baseline - h * 0.12, width: w * 0.1, height: h * 0.12))
            } else {
                // Round tree: blob on a trunk.
                let r = w * 0.55
                ctx.addEllipse(in: CGRect(x: x - r, y: baseline - h * 0.95, width: r * 2, height: r * 2.1))
                ctx.addEllipse(in: CGRect(x: x - r * 1.25, y: baseline - h * 0.62, width: r * 1.3, height: r * 1.3))
                ctx.addEllipse(in: CGRect(x: x - r * 0.05, y: baseline - h * 0.66, width: r * 1.3, height: r * 1.3))
                ctx.addRect(CGRect(x: x - w * 0.06, y: baseline - h * 0.3, width: w * 0.12, height: h * 0.3))
            }
            ctx.fillPath()
            x += w * CGFloat(0.55 + 0.6 * rng.unit()) / max(0.3, density)
        }
        ctx.fill(CGRect(x: rect.minX, y: baseline - 1, width: rect.width, height: rect.maxY - baseline + 1))
    }

    /// City skyline silhouette standing on `baseline` (a few lit windows in `windowColor`).
    public static func skyline(_ ctx: CGContext, _ rect: CGRect, baseline: CGFloat, height: CGFloat, color: UIColor,
                               windowColor: UIColor? = Theme.Dusk.glow, seed: UInt64) {
        var rng = SeededRandom(raw: seed, stream: 41)
        var x = rect.minX
        while x < rect.maxX {
            let w = height * CGFloat(0.18 + 0.3 * rng.unit())
            let h = height * CGFloat(0.35 + 0.65 * rng.unit())
            ctx.setFillColor(color.cgColor)
            ctx.fill(CGRect(x: x, y: baseline - h, width: w, height: h + 1))
            if let wc = windowColor {
                let s = max(1.5, w * 0.08)
                var wy = baseline - h + s * 2
                while wy < baseline - s * 2 {
                    var wx = x + s * 1.5
                    while wx < x + w - s * 2 {
                        if rng.chance(0.12) {
                            ctx.setFillColor(wc.withAlphaComponent(CGFloat(0.35 + 0.5 * rng.unit())).cgColor)
                            ctx.fill(CGRect(x: wx, y: wy, width: s, height: s * 1.3))
                        }
                        wx += s * 2.4
                    }
                    wy += s * 2.6
                }
            }
            x += w + CGFloat(rng.unit()) * height * 0.04
        }
    }

    /// A drooping string of warm lights between two points.
    public static func stringLights(_ ctx: CGContext, from a: CGPoint, to b: CGPoint, sag: CGFloat, bulbs: Int,
                                    wire: UIColor = Theme.Dusk.ink, bulb: UIColor = Theme.Dusk.glow, bulbRadius: CGFloat = 3) {
        let c = CGPoint(x: (a.x + b.x) / 2, y: max(a.y, b.y) + sag)
        ctx.setStrokeColor(wire.withAlphaComponent(0.8).cgColor)
        ctx.setLineWidth(1)
        ctx.move(to: a)
        ctx.addQuadCurve(to: b, control: c)
        ctx.strokePath()
        for i in 1..<bulbs {
            let t = CGFloat(i) / CGFloat(bulbs)
            let u = 1 - t
            let p = CGPoint(x: u * u * a.x + 2 * u * t * c.x + t * t * b.x, y: u * u * a.y + 2 * u * t * c.y + t * t * b.y)
            glow(ctx, center: p, radius: bulbRadius * 5, color: bulb, strength: 0.35)
            ctx.setFillColor(bulb.cgColor)
            ctx.fillEllipse(in: CGRect(x: p.x - bulbRadius, y: p.y - bulbRadius * 0.6, width: bulbRadius * 2, height: bulbRadius * 2))
        }
    }

    /// Flat round object with ONE soft shade (no gloss): light upper-left, darker lower-right.
    public static func flatBall(_ ctx: CGContext, center: CGPoint, radius: CGFloat, color: UIColor, shade: CGFloat = 0.22) {
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        ctx.setFillColor(color.cgColor)
        ctx.fill(rect)
        // Shadow crescent.
        ctx.setFillColor(color.shade(-shade).cgColor)
        ctx.addEllipse(in: rect)
        ctx.addEllipse(in: rect.offsetBy(dx: -radius * 0.28, dy: -radius * 0.28).insetBy(dx: radius * 0.02, dy: radius * 0.02))
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
    }

    /// A full dusk backdrop texture: sky, glow, stars, far hills, tree line. Convenience for simple scenes.
    public static func duskBackdrop(size: CGSize, seed: UInt64, horizonY: CGFloat = 0.62, stars count: Int = 60) -> SKTexture {
        GameArt.texture("dusk-\(seed)-\(horizonY)-\(count)", size: size) { ctx, rect in
            sky(ctx, rect)
            let hy = rect.height * horizonY
            glow(ctx, center: CGPoint(x: rect.midX, y: hy), radius: rect.width * 0.9, color: Theme.Dusk.horizon, strength: 0.42)
            stars(ctx, rect, count: count, seed: seed, maxY: hy * 0.8)
            hills(ctx, rect, baseline: hy, amplitude: rect.height * 0.06, color: Theme.Dusk.farHill, seed: seed, bumps: 3)
            trees(ctx, rect, baseline: hy + rect.height * 0.05, height: rect.height * 0.09, color: Theme.Dusk.midHill, seed: seed &+ 1)
            hills(ctx, rect, baseline: hy + rect.height * 0.1, amplitude: rect.height * 0.03, color: Theme.Dusk.nearHill, seed: seed &+ 2, bumps: 2)
        }
    }
}
