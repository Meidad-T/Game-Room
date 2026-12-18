import UIKit

/// Registration for Sing It Back. Being an `NSObject` + `GamePlugin` is all it takes to appear in the picker.
final class SingItBackGame: NSObject, GamePlugin {
    typealias Rules = SingItBackRules

    static let supportsDaylight = true

    static let descriptor = GameDescriptor(
        id: "sing-it-back", name: "Sing It Back",
        tagline: "The robot choir sings a silly tune. Sing it back: pitch, rhythm and words.",
        category: .music, rulesVersion: 1, accent: 0xFF6FB1, sortKey: 20, revealsScoresInBubble: true)

    static func makeStage() -> GameStage<SingItBackRules> { SingItBackStage() }

    /// Three syllable bubbles climbing like notes ("boo", "la", "beep" colors), a sung pitch line weaving over them.
    static func drawIcon(in ctx: CGContext, rect: CGRect) {
        GameArt.duskTile(ctx, rect)
        let w = rect.width
        let bubbles: [(CGFloat, CGFloat, SingItBackVowel)] = [(0.27, 0.66, .oo), (0.5, 0.5, .ah), (0.73, 0.32, .ee)]
        let bw = w * 0.3, bh = w * 0.18
        for (x, y, v) in bubbles {
            let r = CGRect(x: rect.minX + w * x - bw / 2, y: rect.minY + w * y - bh / 2, width: bw, height: bh)
            SingItBackArt.drawBubble(ctx, r, color: Theme.withMode(.dusk) { SingItBackArt.vowelColor(v) })
        }
        // The sung line: a little scoop into each note, wobbling over the bubbles.
        let line = UIBezierPath()
        line.move(to: CGPoint(x: rect.minX + w * 0.1, y: rect.minY + w * 0.74))
        line.addCurve(to: CGPoint(x: rect.minX + w * 0.4, y: rect.minY + w * 0.6),
                      controlPoint1: CGPoint(x: rect.minX + w * 0.22, y: rect.minY + w * 0.62),
                      controlPoint2: CGPoint(x: rect.minX + w * 0.3, y: rect.minY + w * 0.7))
        line.addCurve(to: CGPoint(x: rect.minX + w * 0.62, y: rect.minY + w * 0.43),
                      controlPoint1: CGPoint(x: rect.minX + w * 0.5, y: rect.minY + w * 0.44),
                      controlPoint2: CGPoint(x: rect.minX + w * 0.54, y: rect.minY + w * 0.52))
        line.addCurve(to: CGPoint(x: rect.minX + w * 0.92, y: rect.minY + w * 0.22),
                      controlPoint1: CGPoint(x: rect.minX + w * 0.72, y: rect.minY + w * 0.26),
                      controlPoint2: CGPoint(x: rect.minX + w * 0.8, y: rect.minY + w * 0.34))
        ctx.saveGState()
        ctx.addPath(line.cgPath)
        ctx.setStrokeColor(UIColor.white.cgColor)
        ctx.setLineWidth(max(1.5, w * 0.04))
        ctx.setLineCap(.round)
        ctx.strokePath()
        ctx.restoreGState()
        // Playhead dot at the end of the line.
        let d = w * 0.075
        ctx.setFillColor(UIColor.white.cgColor)
        ctx.fillEllipse(in: CGRect(x: rect.minX + w * 0.92 - d / 2, y: rect.minY + w * 0.22 - d / 2, width: d, height: d))
    }
}
