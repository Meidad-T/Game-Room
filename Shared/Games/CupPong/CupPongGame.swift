import UIKit

/// Registration for Cup Pong (discovered automatically: NSObject + GamePlugin).
final class CupPongGame: NSObject, GamePlugin {
    typealias Rules = CupPongRules

    static let descriptor = GameDescriptor(
        id: "cup-pong", name: "Cup Pong", tagline: "Flick the ball into your friend's cups. Clear all six to win.",
        category: .sports, rulesVersion: 1, accent: 0xE2474B, sortKey: 25)

    static func makeStage() -> GameStage<CupPongRules> { CupPongStage() }

    /// Flat glyph: one red cup and a white ball on a dusk tile.
    static func drawIcon(in ctx: CGContext, rect: CGRect) {
        let w = rect.width, h = rect.height
        FlatArt.sky(ctx, rect, top: Theme.Dusk.skyTop, mid: Theme.Dusk.skyMid, low: Theme.Dusk.skyLow)
        FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: rect.minY + h * 0.78), radius: w * 0.7,
                     color: Theme.Dusk.horizon, strength: 0.45)
        // Cup.
        let top = rect.minY + h * 0.44, bottom = rect.minY + h * 0.86
        let rt = w * 0.25, rb = w * 0.18, cx = rect.midX
        let rimH = w * 0.12
        let body = UIBezierPath()
        body.move(to: CGPoint(x: cx - rt, y: top))
        body.addLine(to: CGPoint(x: cx + rt, y: top))
        body.addLine(to: CGPoint(x: cx + rb, y: bottom))
        body.addQuadCurve(to: CGPoint(x: cx - rb, y: bottom), controlPoint: CGPoint(x: cx, y: bottom + rimH * 0.35))
        body.close()
        ctx.addPath(body.cgPath)
        ctx.setFillColor(CupPongArt.cupRed.cgColor)
        ctx.fillPath()
        // One soft shade on the right side.
        ctx.saveGState()
        ctx.addPath(body.cgPath)
        ctx.clip()
        ctx.setFillColor(CupPongArt.cupShade.cgColor)
        ctx.fill(CGRect(x: cx + rt * 0.32, y: top, width: rt, height: bottom - top + rimH))
        ctx.restoreGState()
        // White rim band + dark mouth.
        let band = w * 0.045
        ctx.setFillColor(CupPongArt.rimWhite.cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - rt - band * 0.2, y: top - rimH / 2, width: (rt + band * 0.2) * 2, height: rimH))
        ctx.fill(CGRect(x: cx - rt - band * 0.2, y: top, width: (rt + band * 0.2) * 2, height: band))
        ctx.setFillColor(CupPongArt.mouth.cgColor)
        ctx.fillEllipse(in: CGRect(x: cx - rt + band * 0.7, y: top - rimH / 2 + band * 0.5,
                                   width: (rt - band * 0.7) * 2, height: rimH - band))
        // Ball.
        let br = w * 0.095
        FlatArt.flatBall(ctx, center: CGPoint(x: cx + w * 0.06, y: rect.minY + h * 0.22), radius: br,
                         color: CupPongArt.ballWhite, shade: 0.16)
    }
}
