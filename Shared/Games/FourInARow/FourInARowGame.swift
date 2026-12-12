import UIKit

/// Registration for Four in a Row. Being an `NSObject` + `GamePlugin` is all it takes to appear in
/// the picker — nothing else in the app references this class.
final class FourInARowGame: NSObject, GamePlugin {
    typealias Rules = FourInARowRules

    static let descriptor = GameDescriptor(
        id: "four-in-a-row", name: "Four in a Row", tagline: "Line up four discs before your friend does.",
        category: .board, rulesVersion: 1, accent: 0x2F6BFF, sortKey: 10)

    static func makeStage() -> GameStage<FourInARowRules> { FourInARowStage() }

    static func drawIcon(in ctx: CGContext, rect: CGRect) {
        let w = rect.width
        GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0x4F8BFF), UIColor(hex: 0x1D3FCC)],
                               start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: rect.height))
        // 3x3 holes with discs forming a diagonal.
        let pad = w * 0.16, cell = (w - pad * 2) / 3
        let pattern = [[1, -1, 0], [0, 1, -1], [0, 0, 1]]
        for r in 0..<3 {
            for c in 0..<3 {
                let center = CGPoint(x: rect.minX + pad + cell * (CGFloat(c) + 0.5), y: rect.minY + pad + cell * (CGFloat(r) + 0.5))
                let rad = cell * 0.38
                let v = pattern[r][c]
                if v < 0 {
                    ctx.setFillColor(UIColor(hex: 0x0E2280).cgColor)
                    ctx.fillEllipse(in: CGRect(x: center.x - rad, y: center.y - rad, width: rad * 2, height: rad * 2))
                } else {
                    GameArt.sphere(ctx, center: center, radius: rad, color: v == 1 ? UIColor(hex: 0xFFC83D) : UIColor(hex: 0xFF4D5E), gloss: 0.5)
                }
            }
        }
    }
}
