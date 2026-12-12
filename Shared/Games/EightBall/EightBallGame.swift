import UIKit

/// Registration for 8 Ball.
final class EightBallGame: NSObject, GamePlugin {
    typealias Rules = EightBallRules

    static let descriptor = GameDescriptor(
        id: "eight-ball", name: "8 Ball", tagline: "Sink your group, then call the 8.",
        category: .sports, rulesVersion: 1, accent: 0x18A058, sortKey: 30)

    static func makeStage() -> GameStage<EightBallRules> { EightBallStage() }

    static func drawIcon(in ctx: CGContext, rect: CGRect) {
        let w = rect.width, h = rect.height
        // Felt with a soft spotlight.
        GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0x23C46E), UIColor(hex: 0x0E7A40)],
                               start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.minX, y: rect.maxY))
        ctx.saveGState()
        ctx.clip(to: rect)
        GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX, y: rect.midY - h * 0.05), radius: w * 0.75,
                               colors: [UIColor(white: 1, alpha: 0.22), UIColor(white: 1, alpha: 0)])
        ctx.restoreGState()
        // Pocket in the corner.
        ctx.setFillColor(UIColor(hex: 0x06301A).cgColor)
        ctx.fillEllipse(in: CGRect(x: rect.maxX - w * 0.26, y: rect.minY - w * 0.06, width: w * 0.32, height: w * 0.32))
        // Cue stick across the bottom-left.
        ctx.saveGState()
        ctx.translateBy(x: rect.minX + w * 0.12, y: rect.minY + h * 0.92)
        ctx.rotate(by: -0.62)
        let stick = CGRect(x: 0, y: -h * 0.035, width: w * 0.62, height: h * 0.07)
        ctx.addPath(UIBezierPath(roundedRect: stick, cornerRadius: h * 0.035).cgPath)
        ctx.clip()
        GameArt.linearGradient(ctx, in: stick, colors: [UIColor(hex: 0x5A2E12), UIColor(hex: 0xE8B46A), UIColor(hex: 0xF3D9A8)],
                               locations: [0, 0.75, 1], start: CGPoint(x: stick.minX, y: 0), end: CGPoint(x: stick.maxX, y: 0))
        ctx.setFillColor(UIColor(hex: 0x2F8CFF).cgColor)
        ctx.fill(CGRect(x: stick.maxX - w * 0.05, y: stick.minY, width: w * 0.05, height: stick.height))
        ctx.restoreGState()
        // Shadows + balls: a stripe behind, the 8 in front.
        let r8 = w * 0.25, rS = w * 0.17
        let c8 = CGPoint(x: rect.minX + w * 0.56, y: rect.minY + h * 0.47)
        let cS = CGPoint(x: rect.minX + w * 0.28, y: rect.minY + h * 0.3)
        ctx.setFillColor(UIColor(white: 0, alpha: 0.28).cgColor)
        ctx.fillEllipse(in: CGRect(x: c8.x - r8 * 0.92, y: c8.y - r8 * 0.6, width: r8 * 2.1, height: r8 * 2.1))
        ctx.fillEllipse(in: CGRect(x: cS.x - rS * 0.92, y: cS.y - rS * 0.6, width: rS * 2.1, height: rS * 2.1))
        EightBallArt.drawBall(ctx, number: 11, center: cS, radius: rS)
        EightBallArt.drawBall(ctx, number: 8, center: c8, radius: r8)
    }
}

/// Shared ball art (icon + stage).
enum EightBallArt {
    static let colors: [UInt32] = [0xFFFDF4, 0xFFC21A, 0x2F6BFF, 0xF03C3C, 0x8E44E8, 0xFF8A1F, 0x18B060, 0xA3243B,
                                   0x1B1B22, 0xFFC21A, 0x2F6BFF, 0xF03C3C, 0x8E44E8, 0xFF8A1F, 0x18B060, 0xA3243B]

    static func color(_ n: Int) -> UIColor { UIColor(hex: colors[max(0, min(15, n))]) }

    /// A glossy pool ball seen from above (stripe band + number disc). UIKit coordinates.
    static func drawBall(_ ctx: CGContext, number n: Int, center c: CGPoint, radius r: CGFloat) {
        let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        let base = n >= 9 ? UIColor(hex: 0xFFFDF4) : color(n)
        GameArt.sphere(ctx, center: c, radius: r, color: base, gloss: 0)
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        if n >= 9 {
            let band = CGRect(x: rect.minX, y: c.y - r * 0.56, width: rect.width, height: r * 1.12)
            ctx.saveGState()
            ctx.clip(to: band)
            GameArt.sphere(ctx, center: c, radius: r, color: color(n), gloss: 0)
            ctx.restoreGState()
        }
        if n > 0 {
            let dr = r * 0.48
            ctx.setFillColor(UIColor(hex: 0xFFFDF4).cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - dr, y: c.y - dr, width: dr * 2, height: dr * 2))
            GameArt.drawText("\(n)", font: Theme.font(dr * (n >= 10 ? 1.05 : 1.25), .heavy), color: UIColor(hex: 0x1B1B22),
                             center: CGPoint(x: c.x, y: c.y + dr * 0.02), in: ctx, shadow: false)
        }
        // Rim shade + glossy highlight on top of everything.
        GameArt.radialGradient(ctx, center: c, radius: r, colors: [UIColor(white: 0, alpha: 0), UIColor(white: 0, alpha: 0),
                                                                     UIColor(white: 0, alpha: 0.35)], locations: [0, 0.72, 1])
        GameArt.radialGradient(ctx, center: CGPoint(x: c.x - r * 0.36, y: c.y - r * 0.4), radius: r * 0.45,
                               colors: [UIColor(white: 1, alpha: 0.85), UIColor(white: 1, alpha: 0)])
        ctx.restoreGState()
    }
}
