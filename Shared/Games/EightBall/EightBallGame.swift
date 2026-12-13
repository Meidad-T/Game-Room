import UIKit

/// Registration for 8 Ball.
final class EightBallGame: NSObject, GamePlugin {
    typealias Rules = EightBallRules

    static let descriptor = GameDescriptor(
        id: "eight-ball", name: "8 Ball", tagline: "Sink your group, then call the 8.",
        category: .sports, rulesVersion: 1, accent: 0x226C5D, sortKey: 30)

    static func makeStage() -> GameStage<EightBallRules> { EightBallStage() }

    /// Icon: a flat 8 ball resting in a pool of warm lamp light on a dusk tile, a cue ball and a slim cue.
    static func drawIcon(in ctx: CGContext, rect: CGRect) {
        let w = rect.width, h = rect.height
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * w, y: rect.minY + y * h) }
        let D = Theme.Dusk.self
        ctx.saveGState()
        ctx.clip(to: rect)
        // Dusk tile + the lamp's warm pool behind the 8.
        FlatArt.sky(ctx, rect, top: D.skyTop, mid: D.skyMid, low: UIColor(hex: 0x3A3063))
        FlatArt.glow(ctx, center: P(0.56, 0.36), radius: w * 0.6, color: D.glow, strength: 0.38)
        // Teal felt as the ground plane, brighter where the lamp lands.
        let felt = UIBezierPath()
        felt.move(to: P(0, 0.67))
        felt.addQuadCurve(to: P(1, 0.62), controlPoint: P(0.5, 0.59))
        felt.addLine(to: P(1, 1)); felt.addLine(to: P(0, 1)); felt.close()
        ctx.saveGState()
        ctx.addPath(felt.cgPath)
        ctx.clip()
        ctx.setFillColor(EightBallStageArt.feltDark.cgColor)
        ctx.fill(rect)
        GameArt.radialGradient(ctx, center: P(0.56, 0.7), radius: w * 0.55,
                               colors: [EightBallStageArt.feltLight, EightBallStageArt.feltColor, EightBallStageArt.feltDark],
                               locations: [0, 0.5, 1])
        ctx.restoreGState()

        let c8 = P(0.57, 0.46), r8 = w * 0.25
        let cueBall = P(0.25, 0.79), rC = w * 0.085
        // Soft contact shadows on the felt.
        ctx.setFillColor(UIColor(white: 0, alpha: 0.3).cgColor)
        ctx.fillEllipse(in: CGRect(x: c8.x - r8 * 0.85, y: c8.y + r8 * 0.86, width: r8 * 1.8, height: r8 * 0.3))
        ctx.fillEllipse(in: CGRect(x: cueBall.x - rC * 0.8, y: cueBall.y + rC * 0.78, width: rC * 1.8, height: rC * 0.4))
        // Slim cue from the bottom-left corner toward the cue ball.
        ctx.saveGState()
        let ang = atan2(c8.y - cueBall.y, c8.x - cueBall.x)
        ctx.translateBy(x: cueBall.x, y: cueBall.y)
        ctx.rotate(by: ang)
        let t = max(1.5, h * 0.034), gapC = rC * 1.45
        let stick = CGRect(x: -w * 0.9, y: -t / 2, width: w * 0.9 - gapC, height: t)
        ctx.addPath(UIBezierPath(roundedRect: stick, cornerRadius: t / 2).cgPath)
        ctx.clip()
        ctx.setFillColor(UIColor(hex: 0xE6D5B5).cgColor)
        ctx.fill(stick)
        ctx.setFillColor(EightBallStageArt.wood.cgColor)
        ctx.fill(CGRect(x: stick.minX, y: stick.minY, width: stick.width * 0.45, height: t))
        ctx.setFillColor(D.glow.cgColor)
        ctx.fill(CGRect(x: stick.minX + stick.width * 0.45, y: stick.minY, width: max(1, w * 0.012), height: t))
        ctx.setFillColor(UIColor(hex: 0x5E7FA8).cgColor)
        ctx.fill(CGRect(x: stick.maxX - w * 0.018, y: stick.minY, width: w * 0.018, height: t))
        ctx.restoreGState()
        // Balls.
        EightBallArt.drawBall(ctx, number: 0, center: cueBall, radius: rC)
        EightBallArt.drawEightHero(ctx, center: c8, radius: r8)
        ctx.restoreGState()
    }
}

/// Shared ball art (icon + stage): flat balls with ONE soft shade, clean number discs, stripe bands.
enum EightBallArt {
    static let colors: [UInt32] = [0xF4EFE4, 0xF2B93B, 0x3B6BD6, 0xE0493F, 0x7A57D1, 0xF07D35, 0x2FA36B, 0x9E2F45,
                                   0x1C1B24, 0xF2B93B, 0x3B6BD6, 0xE0493F, 0x7A57D1, 0xF07D35, 0x2FA36B, 0x9E2F45]

    static let ivory = UIColor(hex: 0xF4EFE4)
    static let ink = UIColor(hex: 0x1B1A24)

    static func color(_ n: Int) -> UIColor { UIColor(hex: colors[max(0, min(15, n))]) }

    /// A flat pool ball seen from above (stripe band + number disc), one soft shade. UIKit coordinates.
    static func drawBall(_ ctx: CGContext, number n: Int, center c: CGPoint, radius r: CGFloat) {
        let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        ctx.setFillColor((n >= 9 ? ivory : color(n)).cgColor)
        ctx.fill(rect)
        if n >= 9 {
            ctx.setFillColor(color(n).cgColor)
            ctx.fill(CGRect(x: rect.minX, y: c.y - r * 0.56, width: rect.width, height: r * 1.12))
        }
        if n > 0 {
            let dr = r * 0.5
            ctx.setFillColor(ivory.cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - dr, y: c.y - dr, width: dr * 2, height: dr * 2))
            GameArt.drawText("\(n)", font: Theme.pro(dr * (n >= 10 ? 1.0 : 1.2), .bold), color: ink,
                             center: CGPoint(x: c.x, y: c.y + dr * 0.02), in: ctx, shadow: false)
        }
        // One soft shade: a darker crescent toward the lower right.
        shadeCrescent(ctx, rect: rect, alpha: n == 8 ? 0.35 : 0.16)
        ctx.restoreGState()
    }

    /// Shadow-side crescent (lower right) inside `rect` (call with the ball clipped).
    static func shadeCrescent(_ ctx: CGContext, rect: CGRect, alpha: CGFloat) {
        let r = rect.width / 2
        ctx.setFillColor(UIColor(white: 0, alpha: alpha).cgColor)
        ctx.addEllipse(in: rect)
        ctx.addEllipse(in: rect.offsetBy(dx: -r * 0.24, dy: -r * 0.24).insetBy(dx: -r * 0.04, dy: -r * 0.04))
        ctx.fillPath(using: .evenOdd)
    }

    /// The icon's big flat 8 with its number disc turned slightly toward the light.
    static func drawEightHero(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat) {
        let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        ctx.setFillColor(UIColor(hex: 0x2A2833).cgColor)
        ctx.fill(rect)
        ctx.saveGState()
        let dc = CGPoint(x: c.x - r * 0.12, y: c.y - r * 0.1)
        ctx.translateBy(x: dc.x, y: dc.y)
        ctx.rotate(by: -0.6)
        ctx.scaleBy(x: 0.9, y: 1)
        let dr = r * 0.48
        ctx.setFillColor(ivory.cgColor)
        ctx.fillEllipse(in: CGRect(x: -dr, y: -dr, width: dr * 2, height: dr * 2))
        ctx.rotate(by: 0.6)
        GameArt.drawText("8", font: Theme.pro(dr * 1.3, .bold), color: ink, center: CGPoint(x: 0, y: dr * 0.02),
                         in: ctx, shadow: false)
        ctx.restoreGState()
        shadeCrescent(ctx, rect: rect, alpha: 0.42)
        ctx.restoreGState()
    }
}
