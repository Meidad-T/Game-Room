import UIKit

/// Registration for Hoops. Being an `NSObject` + `GamePlugin` is all it takes to appear in the picker.
final class HoopsGame: NSObject, GamePlugin {
    typealias Rules = HoopsRules

    static let descriptor = GameDescriptor(
        id: "hoops", name: "Hoops", tagline: "Flick the ball, sink the most shots.",
        category: .sports, rulesVersion: 1, accent: 0xFF7A1A, sortKey: 10)

    static func makeStage() -> GameStage<HoopsRules> { HoopsStage() }

    static func drawIcon(in ctx: CGContext, rect: CGRect) {
        let w = rect.width, h = rect.height
        // Arena-orange background with a soft spotlight.
        GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0xFF9A3D), UIColor(hex: 0xE2540C)],
                               start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.minX, y: rect.maxY))
        ctx.saveGState()
        ctx.clip(to: rect)
        GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX, y: rect.minY + h * 0.18), radius: w * 0.62,
                               colors: [UIColor(white: 1, alpha: 0.35), UIColor(white: 1, alpha: 0)])
        ctx.restoreGState()

        // Court floor band with a free-throw arc.
        let floorTop = rect.minY + h * 0.74
        GameArt.linearGradient(ctx, in: CGRect(x: rect.minX, y: floorTop, width: w, height: rect.maxY - floorTop),
                               colors: [UIColor(hex: 0xC8641E), UIColor(hex: 0x8E3A0B)],
                               start: CGPoint(x: 0, y: floorTop), end: CGPoint(x: 0, y: rect.maxY))
        ctx.setStrokeColor(UIColor(white: 1, alpha: 0.75).cgColor)
        ctx.setLineWidth(w * 0.025)
        ctx.strokeEllipse(in: CGRect(x: rect.midX - w * 0.34, y: floorTop + h * 0.06, width: w * 0.68, height: h * 0.3))

        // Backboard.
        let board = CGRect(x: rect.minX + w * 0.14, y: rect.minY + h * 0.12, width: w * 0.72, height: h * 0.4)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: h * 0.02), blur: h * 0.04, color: UIColor(white: 0, alpha: 0.3).cgColor)
        ctx.addPath(UIBezierPath(roundedRect: board, cornerRadius: w * 0.05).cgPath)
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillPath()
        ctx.restoreGState()
        ctx.addPath(UIBezierPath(roundedRect: board.insetBy(dx: w * 0.025, dy: w * 0.025), cornerRadius: w * 0.03).cgPath)
        ctx.setStrokeColor(UIColor(hex: 0xC7D3E6).cgColor)
        ctx.setLineWidth(w * 0.012)
        ctx.strokePath()
        let square = CGRect(x: rect.midX - w * 0.12, y: board.maxY - h * 0.2, width: w * 0.24, height: h * 0.16)
        ctx.setStrokeColor(UIColor(hex: 0xF0421C).cgColor)
        ctx.setLineWidth(w * 0.03)
        ctx.stroke(square)

        // Net (drawn before the front rim).
        let rimY = board.maxY - h * 0.03
        let rimW = w * 0.42, rimH = h * 0.085
        let rim = CGRect(x: rect.midX - rimW / 2, y: rimY - rimH / 2, width: rimW, height: rimH)
        let netBottom = rimY + h * 0.24
        ctx.setStrokeColor(UIColor(white: 1, alpha: 0.95).cgColor)
        ctx.setLineWidth(w * 0.014)
        ctx.setLineCap(.round)
        for i in 0...6 {
            let f = CGFloat(i) / 6
            let top = CGPoint(x: rim.minX + rimW * f, y: rimY)
            let bottom = CGPoint(x: rect.midX + (f - 0.5) * rimW * 0.55, y: netBottom)
            ctx.move(to: top); ctx.addLine(to: bottom)
        }
        for k in 1...2 {
            let t = CGFloat(k) / 3
            let y = rimY + (netBottom - rimY) * t
            let half = rimW / 2 * (1 - 0.45 * t)
            ctx.move(to: CGPoint(x: rect.midX - half, y: y))
            ctx.addLine(to: CGPoint(x: rect.midX + half, y: y))
        }
        ctx.strokePath()

        // Back half of the rim, then the ball, then the front half over it.
        ctx.setStrokeColor(UIColor(hex: 0xC2410A).cgColor)
        ctx.setLineWidth(w * 0.03)
        ctx.strokeEllipse(in: rim)

        let ballR = w * 0.21
        let ball = CGPoint(x: rect.midX + w * 0.02, y: rimY - ballR * 0.55)
        drawBall(ctx, center: ball, radius: ballR)

        let front = UIBezierPath()
        front.addArc(withCenter: .zero, radius: 1, startAngle: 0, endAngle: .pi, clockwise: true)
        var t = CGAffineTransform(translationX: rim.midX, y: rim.midY).scaledBy(x: rimW / 2, y: rimH / 2)
        if let p = front.cgPath.copy(using: &t) {
            ctx.setStrokeColor(UIColor(hex: 0xFF5A12).cgColor)
            ctx.setLineWidth(w * 0.038)
            ctx.addPath(p)
            ctx.strokePath()
            ctx.setStrokeColor(UIColor(hex: 0xFFB072).cgColor)
            ctx.setLineWidth(w * 0.01)
            ctx.addPath(p)
            ctx.strokePath()
        }

        // Motion streaks.
        ctx.setStrokeColor(UIColor(white: 1, alpha: 0.55).cgColor)
        ctx.setLineWidth(w * 0.022)
        for (dx, len) in [(-0.17, 0.12), (-0.05, 0.17), (0.07, 0.11)] as [(CGFloat, CGFloat)] {
            let x = ball.x + dx * w
            ctx.move(to: CGPoint(x: x, y: ball.y + ballR * 1.15))
            ctx.addLine(to: CGPoint(x: x, y: ball.y + ballR * 1.15 + len * h))
        }
        ctx.strokePath()
    }

    /// A basketball with seams (UIKit orientation, light from the top-left). Shared with the stage.
    static func drawBall(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat, rotation: CGFloat = 0.35) {
        GameArt.sphere(ctx, center: c, radius: r, color: UIColor(hex: 0xF26A1B), gloss: 0.45)
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
        ctx.clip()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: rotation)
        ctx.setStrokeColor(UIColor(hex: 0x3A1606, alpha: 0.85).cgColor)
        ctx.setLineWidth(r * 0.07)
        ctx.move(to: CGPoint(x: -r, y: 0)); ctx.addLine(to: CGPoint(x: r, y: 0))
        ctx.move(to: CGPoint(x: 0, y: -r)); ctx.addLine(to: CGPoint(x: 0, y: r))
        ctx.addArc(center: CGPoint(x: -r * 1.25, y: 0), radius: r * 0.95, startAngle: -.pi / 2.6, endAngle: .pi / 2.6, clockwise: false)
        ctx.move(to: CGPoint(x: r * 1.25 + r * 0.95 * cos(.pi - .pi / 2.6), y: r * 0.95 * sin(.pi - .pi / 2.6)))
        ctx.addArc(center: CGPoint(x: r * 1.25, y: 0), radius: r * 0.95, startAngle: .pi - .pi / 2.6, endAngle: .pi + .pi / 2.6, clockwise: false)
        ctx.strokePath()
        ctx.restoreGState()
        // Rim light.
        ctx.setStrokeColor(UIColor(white: 0, alpha: 0.25).cgColor)
        ctx.setLineWidth(r * 0.05)
        ctx.strokeEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2).insetBy(dx: r * 0.025, dy: r * 0.025))
    }
}
