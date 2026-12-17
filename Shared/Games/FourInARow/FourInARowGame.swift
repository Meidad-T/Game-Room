import UIKit

/// Registration for Four in a Row. Being an `NSObject` + `GamePlugin` is all it takes to appear in
/// the picker — nothing else in the app references this class.
final class FourInARowGame: NSObject, GamePlugin {
    typealias Rules = FourInARowRules

    static let supportsDaylight = true

    static let descriptor = GameDescriptor(
        id: "four-in-a-row", name: "Four in a Row", tagline: "Line up four discs before your friend does.",
        category: .classic, rulesVersion: 1, accent: 0x7C7FE8, sortKey: 10)

    static func makeStage() -> GameStage<FourInARowRules> { FourInARowStage() }

    /// Flat disc with a subtle inner ring (shared by the stage and the icon). UIKit coordinates.
    static func drawDisc(_ ctx: CGContext, rect: CGRect, color: UIColor) {
        let r = rect.width / 2
        ctx.setFillColor(color.cgColor)
        ctx.fillEllipse(in: rect)
        // Inner face a touch deeper + a thin ring: reads as a disc without any gloss.
        ctx.setFillColor(color.shade(-0.06).cgColor)
        ctx.fillEllipse(in: rect.insetBy(dx: r * 0.3, dy: r * 0.3))
        ctx.setStrokeColor(color.shade(-0.18).cgColor)
        ctx.setLineWidth(max(0.8, r * 0.09))
        ctx.strokeEllipse(in: rect.insetBy(dx: r * 0.3, dy: r * 0.3))
    }

    /// Dusk tile, a flat periwinkle board with a coral diagonal of four.
    static func drawIcon(in ctx: CGContext, rect: CGRect) {
        let w = rect.width
        GameArt.duskTile(ctx, rect)
        // Board slab.
        let n = 4
        let bw = w * 0.7
        let cell = bw / (CGFloat(n) + 0.5)
        let board = CGRect(x: rect.midX - bw / 2, y: rect.minY + w * 0.17, width: bw, height: bw)
        // Feet + soft ground shadow.
        ctx.setFillColor(UIColor(white: 0, alpha: 0.22).cgColor)
        ctx.fillEllipse(in: CGRect(x: board.minX, y: board.maxY + w * 0.03, width: bw, height: w * 0.05))
        ctx.setFillColor(UIColor(hex: 0x2F3070).cgColor)
        for fx in [board.minX + cell * 0.55, board.maxX - cell * 0.55] {
            ctx.move(to: CGPoint(x: fx - cell * 0.14, y: board.maxY - 1))
            ctx.addLine(to: CGPoint(x: fx + cell * 0.14, y: board.maxY - 1))
            ctx.addLine(to: CGPoint(x: fx + cell * 0.28, y: board.maxY + w * 0.055))
            ctx.addLine(to: CGPoint(x: fx - cell * 0.28, y: board.maxY + w * 0.055))
            ctx.closePath()
            ctx.fillPath()
        }
        let slab = UIBezierPath(roundedRect: board, cornerRadius: cell * 0.42)
        ctx.saveGState()
        ctx.addPath(slab.cgPath)
        ctx.clip()
        GameArt.linearGradient(ctx, in: board, colors: [UIColor(hex: 0x5154AA), UIColor(hex: 0x3D3F8C)],
                               start: CGPoint(x: 0, y: board.minY), end: CGPoint(x: 0, y: board.maxY))
        ctx.restoreGState()
        // 4x4 holes: a coral diagonal (the winning line) and a few sky discs.
        let pattern = [[0, -1, 1, -1],
                       [1, 0, -1, -1],
                       [1, -1, 0, -1],
                       [0, 1, 1, 0]]
        let pad = cell * 0.25
        for r in 0..<n {
            for c in 0..<n {
                let center = CGPoint(x: board.minX + pad + cell * (CGFloat(c) + 0.5), y: board.minY + pad + cell * (CGFloat(r) + 0.5))
                let rad = cell * 0.37
                let disc = CGRect(x: center.x - rad, y: center.y - rad, width: rad * 2, height: rad * 2)
                switch pattern[r][c] {
                case 0: drawDisc(ctx, rect: disc, color: Theme.Dusk.coral)
                case 1: drawDisc(ctx, rect: disc, color: Theme.Dusk.sky)
                default:
                    ctx.setFillColor(UIColor(hex: 0x23214A).cgColor)
                    ctx.fillEllipse(in: disc)
                }
            }
        }
    }
}
