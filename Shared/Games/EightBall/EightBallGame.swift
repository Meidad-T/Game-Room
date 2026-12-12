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
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * w, y: rect.minY + y * h) }
        // Felt with a spotlight and a fine cloth speckle.
        ctx.saveGState()
        ctx.clip(to: rect)
        GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0x1FB866), UIColor(hex: 0x0B6E3A)],
                               start: P(0, 0), end: P(0, 1))
        GameArt.radialGradient(ctx, center: P(0.45, 0.55), radius: w * 0.7,
                               colors: [UIColor(white: 1, alpha: 0.2), UIColor(white: 1, alpha: 0)])
        var seed: UInt64 = 0x8BA11
        func rnd() -> CGFloat { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((seed >> 33) % 10_000) / 10_000 }
        for _ in 0..<Int(w * h / 10) {
            ctx.setFillColor(UIColor(white: rnd() < 0.5 ? 1 : 0, alpha: 0.05).cgColor)
            ctx.fill(CGRect(x: rect.minX + rnd() * w, y: rect.minY + rnd() * h, width: max(0.5, w / 180), height: max(0.5, w / 180)))
        }
        // Wooden corner rail (top-right) with the pocket.
        let railT = w * 0.16
        let rail = CGMutablePath()
        rail.move(to: P(0.42, 0)); rail.addLine(to: P(1, 0)); rail.addLine(to: P(1, 0.58))
        rail.addLine(to: CGPoint(x: rect.maxX - railT, y: rect.minY + h * 0.58))
        rail.addLine(to: CGPoint(x: rect.maxX - railT, y: rect.minY + railT))
        rail.addLine(to: CGPoint(x: rect.minX + w * 0.42, y: rect.minY + railT))
        rail.closeSubpath()
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: -w * 0.01, height: w * 0.02), blur: w * 0.04, color: UIColor(white: 0, alpha: 0.5).cgColor)
        ctx.addPath(rail)
        ctx.setFillColor(UIColor(hex: 0x6B3014).cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addPath(rail)
        ctx.clip()
        GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0xA35628), UIColor(hex: 0x5A260D)], start: P(0.5, 0), end: P(1, 0.6))
        ctx.setStrokeColor(UIColor(hex: 0x2E1206, alpha: 0.25).cgColor)
        ctx.setLineWidth(max(0.5, w / 120))
        for i in 0..<9 {
            let o = CGFloat(i) * railT / 9
            ctx.move(to: P(0.42, 0)); ctx.move(to: CGPoint(x: rect.minX + w * 0.42, y: rect.minY + o))
            ctx.addLine(to: CGPoint(x: rect.maxX - o, y: rect.minY + o)); ctx.addLine(to: CGPoint(x: rect.maxX - o, y: rect.minY + h * 0.58))
        }
        ctx.strokePath()
        ctx.restoreGState()
        // Rubber cushion lip along the rail.
        ctx.setStrokeColor(UIColor(hex: 0x0A5A31).cgColor)
        ctx.setLineWidth(w * 0.03)
        ctx.move(to: CGPoint(x: rect.minX + w * 0.42, y: rect.minY + railT + w * 0.015))
        ctx.addLine(to: CGPoint(x: rect.maxX - railT - w * 0.015, y: rect.minY + railT + w * 0.015))
        ctx.addLine(to: CGPoint(x: rect.maxX - railT - w * 0.015, y: rect.minY + h * 0.58))
        ctx.strokePath()
        // Diamonds.
        ctx.setFillColor(UIColor(hex: 0xF7EBD0).cgColor)
        for d in [P(0.6, 0.08), CGPoint(x: rect.maxX - w * 0.08, y: rect.minY + h * 0.4)] {
            let k = w * 0.022
            let dp = CGMutablePath()
            dp.move(to: CGPoint(x: d.x, y: d.y - k)); dp.addLine(to: CGPoint(x: d.x + k * 0.7, y: d.y))
            dp.addLine(to: CGPoint(x: d.x, y: d.y + k)); dp.addLine(to: CGPoint(x: d.x - k * 0.7, y: d.y)); dp.closeSubpath()
            ctx.addPath(dp); ctx.fillPath()
        }
        // Pocket: leather cup + hole.
        let pc = CGPoint(x: rect.maxX - w * 0.19, y: rect.minY + h * 0.19), pr = w * 0.115
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: pc.x - pr * 1.18, y: pc.y - pr * 1.18, width: pr * 2.36, height: pr * 2.36))
        ctx.clip()
        GameArt.radialGradient(ctx, center: pc, radius: pr * 1.18, colors: [UIColor(hex: 0x3A2416), UIColor(hex: 0x1A0F08)])
        ctx.restoreGState()
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: pc.x - pr, y: pc.y - pr, width: pr * 2, height: pr * 2))
        ctx.clip()
        GameArt.radialGradient(ctx, center: CGPoint(x: pc.x + pr * 0.25, y: pc.y - pr * 0.25), radius: pr * 1.1,
                               colors: [UIColor.black, UIColor(hex: 0x0B0705), UIColor(hex: 0x2A1A10)], locations: [0, 0.6, 1])
        ctx.restoreGState()

        // Cue stick from the bottom-left toward the cue ball.
        let cueBall = P(0.27, 0.75), rC = w * 0.105
        let c8 = P(0.5, 0.5), r8 = w * 0.225
        ctx.saveGState()
        let ang = atan2(c8.y - cueBall.y, c8.x - cueBall.x)
        ctx.translateBy(x: cueBall.x, y: cueBall.y)
        ctx.rotate(by: ang)
        let stick = CGRect(x: -w * 0.95, y: -h * 0.032, width: w * 0.95 - rC * 1.35, height: h * 0.064)
        ctx.setShadow(offset: CGSize(width: w * 0.02, height: w * 0.03), blur: w * 0.03, color: UIColor(white: 0, alpha: 0.4).cgColor)
        ctx.addPath(UIBezierPath(roundedRect: stick, cornerRadius: h * 0.03).cgPath)
        ctx.setFillColor(UIColor(hex: 0xE8C48E).cgColor)
        ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.addPath(UIBezierPath(roundedRect: stick, cornerRadius: h * 0.03).cgPath)
        ctx.clip()
        GameArt.linearGradient(ctx, in: stick, colors: [UIColor(hex: 0x3B1A0C), UIColor(hex: 0x5A2D14), UIColor(hex: 0xF2EAD8),
                                                        UIColor(hex: 0xE8C48E), UIColor(hex: 0xF6DFB4)],
                               locations: [0, 0.38, 0.4, 0.42, 1], start: CGPoint(x: stick.minX, y: 0), end: CGPoint(x: stick.maxX, y: 0))
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fill(CGRect(x: stick.maxX - w * 0.05, y: stick.minY, width: w * 0.03, height: stick.height))
        ctx.setFillColor(UIColor(hex: 0x2F8CFF).cgColor)
        ctx.fill(CGRect(x: stick.maxX - w * 0.02, y: stick.minY, width: w * 0.02, height: stick.height))
        GameArt.linearGradient(ctx, in: stick, colors: [UIColor(white: 1, alpha: 0.45), UIColor(white: 1, alpha: 0), UIColor(white: 0, alpha: 0.35)],
                               locations: [0, 0.45, 1], start: CGPoint(x: 0, y: stick.minY), end: CGPoint(x: 0, y: stick.maxY))
        ctx.restoreGState()

        // Ball shadows.
        ctx.setFillColor(UIColor(white: 0, alpha: 0.3).cgColor)
        ctx.fillEllipse(in: CGRect(x: c8.x - r8 * 0.85, y: c8.y - r8 * 0.7, width: r8 * 2.05, height: r8 * 2.05))
        ctx.fillEllipse(in: CGRect(x: cueBall.x - rC * 0.85, y: cueBall.y - rC * 0.7, width: rC * 2.05, height: rC * 2.05))
        // Dotted path from the 8 to the pocket.
        let to = CGPoint(x: pc.x - c8.x, y: pc.y - c8.y)
        let tl = hypot(to.x, to.y)
        ctx.setFillColor(UIColor(white: 1, alpha: 0.75).cgColor)
        for i in 0..<3 {
            let k = (r8 * 1.25 + CGFloat(i) * w * 0.055) / tl
            guard k < 0.8 else { break }
            let d = CGPoint(x: c8.x + to.x * k, y: c8.y + to.y * k), dr = w * 0.014
            ctx.fillEllipse(in: CGRect(x: d.x - dr, y: d.y - dr, width: dr * 2, height: dr * 2))
        }
        EightBallArt.drawBall(ctx, number: 0, center: cueBall, radius: rC)
        EightBallArt.drawEightHero(ctx, center: c8, radius: r8)
        ctx.restoreGState()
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

    /// A big glossy 8 with its number disc tilted toward the light (icon art).
    static func drawEightHero(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat) {
        let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        GameArt.sphere(ctx, center: c, radius: r, color: UIColor(hex: 0x23232C), gloss: 0)
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        // Tilted number disc: offset up-left, squashed along the tilt.
        ctx.saveGState()
        let dc = CGPoint(x: c.x - r * 0.16, y: c.y - r * 0.12)
        ctx.translateBy(x: dc.x, y: dc.y)
        ctx.rotate(by: -0.65)
        ctx.scaleBy(x: 0.86, y: 1)
        let dr = r * 0.5
        ctx.setFillColor(UIColor(hex: 0xFFFBF0).cgColor)
        ctx.fillEllipse(in: CGRect(x: -dr, y: -dr, width: dr * 2, height: dr * 2))
        ctx.rotate(by: 0.65 * 0.6)
        GameArt.drawText("8", font: Theme.font(dr * 1.45, .black), color: UIColor(hex: 0x15151B), center: CGPoint(x: 0, y: dr * 0.02),
                         in: ctx, shadow: false)
        ctx.restoreGState()
        GameArt.radialGradient(ctx, center: c, radius: r, colors: [UIColor(white: 0, alpha: 0), UIColor(white: 0, alpha: 0),
                                                                     UIColor(white: 0, alpha: 0.45)], locations: [0, 0.7, 1])
        GameArt.radialGradient(ctx, center: CGPoint(x: c.x - r * 0.38, y: c.y - r * 0.42), radius: r * 0.5,
                               colors: [UIColor(white: 1, alpha: 0.9), UIColor(white: 1, alpha: 0)])
        // Rim light from the felt.
        ctx.setStrokeColor(UIColor(hex: 0x5BE39A, alpha: 0.35).cgColor)
        ctx.setLineWidth(r * 0.08)
        ctx.addArc(center: c, radius: r * 0.96, startAngle: 0.3, endAngle: 1.9, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()
    }
}
