import UIKit

/// Pile Up's icon: four fanned cards (coral, gold, mint, sky) with big numerals on the dusk tile. Reads at 60 pt.
/// The GamePlugin calls `PileUpIcon.drawIcon(in:rect:)` from its `drawIcon`.
enum PileUpIcon {
    static func drawIcon(in ctx: CGContext, rect: CGRect) {
        let s = rect.width
        GameArt.duskTile(ctx, rect)
        let cards: [(UIColor, UIColor, UIColor, String)] = [
            (Theme.Dusk.coral, UIColor(hex: 0xFFB4A3), UIColor(hex: 0x7A2116), "2"),
            (Theme.Dusk.gold, UIColor(hex: 0xFFE6B3), UIColor(hex: 0x6E4300), "4"),
            (Theme.Dusk.mint, UIColor(hex: 0xC2F2E3), UIColor(hex: 0x0B5140), "6"),
            (Theme.Dusk.sky, UIColor(hex: 0xC0E3FF), UIColor(hex: 0x0F3B75), "8"),
        ]
        let cw = s * 0.37, ch = cw * 1.42
        let pivot = CGPoint(x: rect.midX, y: rect.minY + s * 1.04)
        let reach = s * 0.6
        for (i, card) in cards.enumerated() {
            let a = (CGFloat(i) - 1.5) * 0.27
            let front = i == cards.count - 1
            ctx.saveGState()
            ctx.translateBy(x: pivot.x, y: pivot.y)
            ctx.rotate(by: a)
            ctx.translateBy(x: 0, y: -reach)
            let r = CGRect(x: -cw / 2, y: -ch / 2, width: cw, height: ch)
            let path = UIBezierPath(roundedRect: r, cornerRadius: cw * 0.15).cgPath
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: s * 0.008, height: -s * 0.012), blur: s * 0.035,
                          color: UIColor(white: 0, alpha: 0.32).cgColor)
            ctx.addPath(path)
            ctx.setFillColor(card.0.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            // The fanned cards show their number in the uncovered left strip; the front card gets the big centered one.
            let side = front ? cw * 0.7 : cw * 0.5
            let inset = front ? CGRect(x: -side / 2, y: -side / 2 - ch * 0.04, width: side, height: side)
                : CGRect(x: r.minX + cw * 0.08, y: r.minY + cw * 0.1, width: side, height: side)
            ctx.addPath(UIBezierPath(roundedRect: inset, cornerRadius: side * 0.26).cgPath)
            ctx.setFillColor(card.1.cgColor)
            ctx.fillPath()
            PileUpArt.numeral(card.3, in: ctx, center: CGPoint(x: inset.midX, y: inset.midY), size: side * 0.8, color: card.2)
            ctx.restoreGState()
        }
    }
}
