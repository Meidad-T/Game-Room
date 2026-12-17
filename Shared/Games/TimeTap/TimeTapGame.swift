import UIKit

/// Registration for TimeTap. Being an `NSObject` + `GamePlugin` is all it takes to appear in the picker.
final class TimeTapGame: NSObject, GamePlugin {
    typealias Rules = TimeTapRules

    static let supportsDaylight = true

    static let descriptor = GameDescriptor(
        id: "time-tap", name: "TimeTap", tagline: "Stop the clock at exactly the target time. Closest wins.",
        category: .time, rulesVersion: 3, accent: 0xB066F5, sortKey: 20, revealsScoresInBubble: true)

    static func makeStage() -> GameStage<TimeTapRules> { TimeTapStage() }

    /// The red button on a dusk tile, with a stopwatch dial of tick marks behind it (gold tick at 12).
    static func drawIcon(in ctx: CGContext, rect: CGRect) {
        let w = rect.width
        GameArt.duskTile(ctx, rect)
        let c = CGPoint(x: rect.midX, y: rect.minY + w * 0.5)
        // Dial ticks (upper part shows above the button).
        let r = w * 0.36
        for i in 0..<12 {
            let a = CGFloat(i) / 12 * 2 * .pi
            let major = i == 0
            let len = major ? w * 0.075 : w * 0.04
            let dx = sin(a), dy = -cos(a)
            ctx.setStrokeColor((major ? Theme.Dusk.gold : UIColor(white: 1, alpha: 0.38)).cgColor)
            ctx.setLineWidth(major ? max(1.5, w * 0.03) : max(1, w * 0.018))
            ctx.setLineCap(.round)
            ctx.move(to: CGPoint(x: c.x + dx * r, y: c.y + dy * r))
            ctx.addLine(to: CGPoint(x: c.x + dx * (r - len), y: c.y + dy * (r - len)))
            ctx.strokePath()
        }
        let pw = w * 0.66
        let plate = CGRect(x: rect.midX - pw / 2, y: rect.minY + w * 0.54, width: pw, height: pw * TimeTapArt.tilt + pw * 0.075)
        TimeTapArt.drawButton(ctx, plate: plate, capHeight: pw * 0.17)
    }
}
