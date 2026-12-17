import UIKit

/// Registration for Darts (301).
final class DartsGame: NSObject, GamePlugin {
    typealias Rules = DartsRules

    static let descriptor = GameDescriptor(
        id: "darts", name: "Darts", tagline: "Race from 301 to exactly zero. Flick to throw.",
        category: .classic, rulesVersion: 2, accent: 0xE33B4E, sortKey: 20)

    static func makeStage() -> GameStage<DartsRules> { DartsStage() }

    /// Flat icon: dusk tile under a warm lamp glow, a matte board (rose / teal rings, thin spider) and one slim
    /// gold-flighted dart in the bull. No gloss, one soft shadow.
    static func drawIcon(in ctx: CGContext, rect: CGRect) {
        let w = rect.width
        FlatArt.sky(ctx, rect)
        ctx.saveGState()
        ctx.clip(to: rect)
        FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: rect.minY + w * 0.08), radius: w * 0.95, color: Theme.Dusk.glow,
                     strength: 0.32)
        ctx.restoreGState()

        let c = CGPoint(x: rect.minX + w * 0.44, y: rect.minY + w * 0.56)
        let R = w * 0.28
        let band = R * 1.24
        // Number band (flat), a soft shadow under it, number ticks.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: w * 0.02), blur: w * 0.05, color: Theme.Dusk.ink.withAlphaComponent(0.5).cgColor)
        ctx.setFillColor(DartsArt.band.cgColor)
        ctx.fillEllipse(in: DartsArt.circle(c, band))
        ctx.restoreGState()
        DartsArt.drawBoard(ctx, center: c, radius: R, numbers: false, wires: w > 80, detail: false)
        ctx.setFillColor(UIColor(white: 1, alpha: 0.55).cgColor)
        for i in 0..<20 {
            let a = CGFloat(i) * .pi / 10 - .pi / 2
            let r = (R * 1.02 + band) / 2, d = max(1, w * 0.014)
            ctx.fillEllipse(in: CGRect(x: c.x + cos(a) * r - d / 2, y: c.y + sin(a) * r - d / 2, width: d, height: d))
        }
        // One slim dart in the bull, flights toward the top-right.
        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: -.pi * 0.76)
        ctx.setShadow(offset: CGSize(width: -w * 0.025, height: w * 0.02), blur: w * 0.035,
                      color: Theme.Dusk.ink.withAlphaComponent(0.45).cgColor)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        DartsArt.drawDart(ctx, rect: CGRect(x: -w * 0.15, y: 0, width: w * 0.3, height: w * 0.52), color: Theme.Dusk.gold)
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }
}
