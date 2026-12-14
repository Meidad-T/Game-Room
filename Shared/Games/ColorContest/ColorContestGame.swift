import UIKit

/// Registration for Color Contest (discovered automatically — nothing else references this class).
final class ColorContestGame: NSObject, GamePlugin {
    typealias Rules = ColorContestRules

    static let supportsDaylight = true

    static let descriptor = GameDescriptor(
        id: "color-contest", name: "Color Contest", tagline: "Find the color. Fill the frame.",
        category: .party, rulesVersion: 3, accent: 0xF28C28, sortKey: 10)

    static func makeStage() -> GameStage<ColorContestRules> { ColorContestStage() }

    /// Flat dot grid on a dusk tile: the lower-left dots light up in sunset orange (the "wave" moment).
    static func drawIcon(in ctx: CGContext, rect: CGRect) {
        FlatArt.sky(ctx, rect, top: Theme.Dusk.skyTop, mid: Theme.Dusk.skyMid, low: Theme.Dusk.skyLow)
        let accent = UIColor(hex: 0xF28C28)
        FlatArt.glow(ctx, center: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.minY + rect.height * 0.64),
                     radius: rect.width * 0.62, color: accent, strength: 0.38)
        let n = 5
        let pad = rect.width * 0.17
        let step = (rect.width - pad * 2) / CGFloat(n - 1)
        let lit: Set<Int> = [20, 21, 15, 16, 10, 22, 17, 11, 5, 6, 12]
        for row in 0..<n {
            for col in 0..<n {
                let i = row * n + col
                let c = CGPoint(x: rect.minX + pad + CGFloat(col) * step, y: rect.minY + pad + CGFloat(row) * step)
                let on = lit.contains(i)
                let r = step * (on ? 0.36 : 0.22)
                ctx.setFillColor(on ? accent.cgColor : UIColor(white: 1, alpha: 0.28).cgColor)
                ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            }
        }
    }
}
