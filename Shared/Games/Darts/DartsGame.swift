import UIKit

/// Registration for Darts (301).
final class DartsGame: NSObject, GamePlugin {
    typealias Rules = DartsRules

    static let descriptor = GameDescriptor(
        id: "darts", name: "Darts", tagline: "Race from 301 to exactly zero. Steady hand, perfect release.",
        category: .sports, rulesVersion: 1, accent: 0xE33B4E, sortKey: 20)

    static func makeStage() -> GameStage<DartsRules> { DartsStage() }

    static func drawIcon(in ctx: CGContext, rect: CGRect) {
        let accent = UIColor(hex: 0xE33B4E)
        let w = rect.width
        // Warm red backdrop with a spotlight behind the board.
        GameArt.linearGradient(ctx, in: rect, colors: [accent.shade(0.15), accent.shade(-0.5)],
                               start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.maxX, y: rect.maxY))
        let c = CGPoint(x: rect.midX - w * 0.04, y: rect.midY + w * 0.05)
        ctx.saveGState()
        ctx.setBlendMode(.screen)
        GameArt.radialGradient(ctx, center: CGPoint(x: c.x, y: c.y - w * 0.1), radius: w * 0.62,
                               colors: [UIColor(hex: 0xFFB070, alpha: 0.55), UIColor(hex: 0xFF7050, alpha: 0)])
        ctx.restoreGState()
        // Board: dark band + chrome rim, then the beds (no numbers: too small at icon size).
        let R = w * 0.33
        let band = R * 1.17
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: w * 0.025), blur: w * 0.06, color: UIColor(white: 0, alpha: 0.55).cgColor)
        ctx.setFillColor(UIColor(hex: 0x161314).cgColor)
        ctx.fillEllipse(in: CGRect(x: c.x - band, y: c.y - band, width: band * 2, height: band * 2))
        ctx.restoreGState()
        ctx.setStrokeColor(UIColor(white: 0.75, alpha: 0.9).cgColor)
        ctx.setLineWidth(max(1, w * 0.018))
        ctx.strokeEllipse(in: CGRect(x: c.x - band, y: c.y - band, width: band * 2, height: band * 2).insetBy(dx: w * 0.009, dy: w * 0.009))
        DartsArt.drawBoard(ctx, center: c, radius: R, numbers: false, wires: true, detail: w > 100)
        // Number-band ticks so it still reads as a dartboard.
        ctx.setFillColor(UIColor(white: 1, alpha: 0.9).cgColor)
        for i in 0..<20 {
            let a = CGFloat(i) * .pi / 10 - .pi / 2
            let r = (R + band) / 2, d = max(1, w * 0.016)
            ctx.fillEllipse(in: CGRect(x: c.x + cos(a) * r - d / 2, y: c.y + sin(a) * r - d / 2, width: d, height: d))
        }
        // A big dart in the bull, flights toward the top-right.
        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: -.pi * 0.76)
        ctx.setShadow(offset: CGSize(width: -w * 0.03, height: w * 0.02), blur: w * 0.04, color: UIColor(white: 0, alpha: 0.5).cgColor)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        DartsArt.drawDart(ctx, rect: CGRect(x: -w * 0.13, y: 0, width: w * 0.26, height: w * 0.6),
                          color: UIColor(hex: 0xFFC83D))
        ctx.endTransparencyLayer()
        ctx.restoreGState()
        // Impact sparkle.
        ctx.setFillColor(UIColor(white: 1, alpha: 0.95).cgColor)
        let s = w * 0.05
        let sp = CGPoint(x: c.x - w * 0.09, y: c.y + w * 0.08)
        let star = UIBezierPath()
        star.move(to: CGPoint(x: sp.x, y: sp.y - s))
        star.addQuadCurve(to: CGPoint(x: sp.x + s, y: sp.y), controlPoint: sp)
        star.addQuadCurve(to: CGPoint(x: sp.x, y: sp.y + s), controlPoint: sp)
        star.addQuadCurve(to: CGPoint(x: sp.x - s, y: sp.y), controlPoint: sp)
        star.addQuadCurve(to: CGPoint(x: sp.x, y: sp.y - s), controlPoint: sp)
        ctx.addPath(star.cgPath)
        ctx.fillPath()
    }
}
