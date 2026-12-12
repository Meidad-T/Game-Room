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
        GameArt.linearGradient(ctx, in: rect, colors: [accent.shade(0.2), accent.shade(-0.45)],
                               start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.maxX, y: rect.maxY))
        let w = rect.width
        let c = CGPoint(x: rect.midX - w * 0.04, y: rect.midY + w * 0.04)
        let R = w * 0.30
        DartsArt.drawBoard(ctx, center: c, radius: R, numbers: true, wires: w > 60)
        // A dart stuck in the treble 20, flights toward the top-right.
        let tip = CGPoint(x: c.x, y: c.y - R * 0.6)
        ctx.saveGState()
        ctx.translateBy(x: tip.x, y: tip.y)
        ctx.rotate(by: -.pi * 0.82)
        DartsArt.drawDart(ctx, rect: CGRect(x: -w * 0.11, y: 0, width: w * 0.22, height: w * 0.5),
                          color: UIColor(hex: 0xFFC83D))
        ctx.restoreGState()
    }
}
