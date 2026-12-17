import UIKit

/// Registration for Burrow Bop (discovered automatically — nothing else references this class).
final class BurrowBopGame: NSObject, GamePlugin {
    typealias Rules = BurrowBopRules

    static let supportsDaylight = true

    static let descriptor = GameDescriptor(
        id: "burrow-bop", name: "Burrow Bop", tagline: "Bop the moles, dodge the bombs. Fast round, then Frenzy.",
        category: .arcade, rulesVersion: 2, accent: 0xF2B43A, sortKey: 20, revealsScoresInBubble: true)

    static func makeStage() -> GameStage<BurrowBopRules> { BurrowBopStage() }

    /// A mole peeking out of its burrow on the dusk tile, a warm marquee glow behind it.
    static func drawIcon(in ctx: CGContext, rect: CGRect) {
        GameArt.duskTile(ctx, rect)
        let w = rect.width
        FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: rect.minY + w * 0.42), radius: w * 0.5,
                     color: UIColor(hex: 0xF2B43A), strength: 0.30)
        let pal = BurrowBopArt.Pal.dusk
        // Burrow mound + opening.
        let cy = rect.minY + w * 0.74
        let mound = CGRect(x: rect.midX - w * 0.38, y: cy - w * 0.12, width: w * 0.76, height: w * 0.26)
        ctx.setFillColor(pal.dirt.cgColor)
        ctx.fillEllipse(in: mound)
        let opening = CGRect(x: rect.midX - w * 0.27, y: cy - w * 0.085, width: w * 0.54, height: w * 0.16)
        ctx.setFillColor(pal.holeInk.cgColor)
        ctx.fillEllipse(in: opening)
        // Mole: body clipped above the opening's front edge.
        let mw = w * 0.4, mh = w * 0.46
        let body = CGRect(x: rect.midX - mw / 2, y: cy - mh + w * 0.02, width: mw, height: mh)
        ctx.saveGState()
        ctx.addPath(BurrowBopArt.aboveRim(opening: opening, top: rect.minY, minX: rect.minX, maxX: rect.maxX))
        ctx.clip()
        BurrowBopArt.drawMole(ctx, body: body, kind: .normal, bopped: false, pal: pal, detail: true)
        ctx.restoreGState()
        // Front lip (the near half of the mound ring), a touch lighter.
        ctx.saveGState()
        ctx.clip(to: CGRect(x: mound.minX, y: opening.midY, width: mound.width, height: mound.maxY - opening.midY))
        let ring = CGMutablePath()
        ring.addEllipse(in: mound)
        ring.addEllipse(in: opening)
        ctx.addPath(ring)
        ctx.setFillColor(pal.dirtLight.cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
        BurrowBopArt.sparkle(ctx, center: CGPoint(x: rect.minX + w * 0.77, y: rect.minY + w * 0.25), radius: w * 0.07,
                             color: UIColor(hex: 0xFFD27A))
        BurrowBopArt.sparkle(ctx, center: CGPoint(x: rect.minX + w * 0.86, y: rect.minY + w * 0.39), radius: w * 0.035,
                             color: UIColor(hex: 0xFFD27A))
    }
}
