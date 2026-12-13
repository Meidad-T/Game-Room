import UIKit

/// Registration for Hoops. Being an `NSObject` + `GamePlugin` is all it takes to appear in the picker.
final class HoopsGame: NSObject, GamePlugin {
    typealias Rules = HoopsRules

    static let descriptor = GameDescriptor(
        id: "hoops", name: "Hoops", tagline: "Flick the ball, sink the most shots.",
        category: .sports, rulesVersion: 3, accent: 0xFF7A1A, sortKey: 10)

    static func makeStage() -> GameStage<HoopsRules> { HoopsStage() }

    /// Flat icon: dusk tile, white glass board, orange rim + thin net, a flat ball dropping in.
    static func drawIcon(in ctx: CGContext, rect: CGRect) {
        let w = rect.width, h = rect.height
        FlatArt.sky(ctx, rect)
        ctx.saveGState()
        ctx.clip(to: rect)
        FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: rect.maxY), radius: w * 0.85, color: Theme.Dusk.horizon, strength: 0.55)
        ctx.restoreGState()

        // Backboard: white frame, faint panel, thin target square.
        let board = CGRect(x: rect.minX + w * 0.15, y: rect.minY + h * 0.15, width: w * 0.7, height: h * 0.4)
        let frame = w * 0.035
        let inner = board.insetBy(dx: frame / 2, dy: frame / 2)
        ctx.addPath(UIBezierPath(roundedRect: inner, cornerRadius: w * 0.03).cgPath)
        ctx.setFillColor(UIColor(white: 1, alpha: 0.14).cgColor)
        ctx.fillPath()
        ctx.addPath(UIBezierPath(roundedRect: inner, cornerRadius: w * 0.03).cgPath)
        ctx.setStrokeColor(HoopsArt.boardWhite.cgColor)
        ctx.setLineWidth(frame)
        ctx.strokePath()
        let square = CGRect(x: rect.midX - w * 0.12, y: board.maxY - h * 0.19, width: w * 0.24, height: h * 0.14)
        ctx.setStrokeColor(HoopsArt.boardWhite.cgColor)
        ctx.setLineWidth(w * 0.022)
        ctx.stroke(square)

        // Net (thin white lines), back rim, ball, front rim.
        let rimY = board.maxY - h * 0.045
        let rimW = w * 0.4, rimH = h * 0.09
        let rim = CGRect(x: rect.midX - rimW / 2, y: rimY - rimH / 2, width: rimW, height: rimH)
        let netBottom = rimY + h * 0.22
        ctx.setStrokeColor(UIColor(white: 1, alpha: 0.9).cgColor)
        ctx.setLineWidth(w * 0.011)
        ctx.setLineCap(.round)
        for i in 0...6 {
            let f = CGFloat(i) / 6
            ctx.move(to: CGPoint(x: rim.minX + rimW * f, y: rimY))
            ctx.addLine(to: CGPoint(x: rect.midX + (f - 0.5) * rimW * 0.55, y: netBottom))
        }
        for k in 1...2 {
            let t = CGFloat(k) / 3
            let y = rimY + (netBottom - rimY) * t
            let half = rimW / 2 * (1 - 0.45 * t)
            ctx.move(to: CGPoint(x: rect.midX - half, y: y))
            ctx.addLine(to: CGPoint(x: rect.midX + half, y: y))
        }
        ctx.strokePath()
        let back = UIBezierPath(ovalIn: rim)
        ctx.setStrokeColor(HoopsArt.rimBack.cgColor)
        ctx.setLineWidth(w * 0.03)
        ctx.addPath(back.cgPath)
        ctx.strokePath()

        let ballR = w * 0.165
        drawBall(ctx, center: CGPoint(x: rect.midX + w * 0.015, y: rimY - ballR * 0.55), radius: ballR)

        let front = UIBezierPath()
        front.addArc(withCenter: .zero, radius: 1, startAngle: 0, endAngle: .pi, clockwise: true)
        var t = CGAffineTransform(translationX: rim.midX, y: rim.midY).scaledBy(x: rimW / 2, y: rimH / 2)
        if let p = front.cgPath.copy(using: &t) {
            ctx.setStrokeColor(HoopsArt.rimFront.cgColor)
            ctx.setLineWidth(w * 0.036)
            ctx.addPath(p)
            ctx.strokePath()
        }
    }

    /// A flat basketball with seams (UIKit orientation, one soft shade). Same drawing as the stage's ball.
    static func drawBall(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat, rotation: CGFloat = 0.35) {
        HoopsArt.drawBall(ctx, center: c, radius: r, spin: Double(rotation))
    }
}
