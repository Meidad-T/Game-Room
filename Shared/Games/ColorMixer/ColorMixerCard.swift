import SpriteKit
import UIKit

/// The paper comparison card: the target chip on the left half, "your mix" painted by the brush on the right half so the
/// two colors TOUCH at the seam (x = 0), each with a caption and its hex code (SF Mono) underneath.
final class ColorMixerCardNode: SKNode {
    let size: CGSize
    private let paperSprite = SKSpriteNode()
    private let chipCrop = SKCropNode()
    private let chipMask = SKSpriteNode(color: .white, size: CGSize(width: 1, height: 1))
    private let chip = SKSpriteNode()
    private let strokeCrop = SKCropNode()
    private let strokeMask = SKSpriteNode(color: .white, size: CGSize(width: 1, height: 1))
    private let strokeSprite = SKSpriteNode()
    private let placeholder = SKSpriteNode()
    private let placeholderLabel = SKLabelNode()
    private let leftCaption = SKLabelNode(), leftHex = SKLabelNode()
    private let rightCaption = SKLabelNode(), rightHex = SKLabelNode()

    let pad: CGFloat = 12
    let labelH: CGFloat = 30
    /// The swatch row (both halves), card coordinates.
    let swatch: CGRect
    var seamX: CGFloat { 0 }
    var strokeWidth: CGFloat { swatch.maxX - seamX }

    init(size s: CGSize) {
        size = CGSize(width: s.width.rounded(), height: s.height.rounded())
        let top = size.height / 2 - pad - 6
        let bottom = -size.height / 2 + pad + labelH
        swatch = CGRect(x: -size.width / 2 + pad, y: bottom, width: size.width - 2 * pad, height: top - bottom)
        super.init()
        let m = ColorMixerArt.cardShadowMargin
        paperSprite.texture = ColorMixerArt.card(size: size)
        paperSprite.size = CGSize(width: size.width + 2 * m, height: size.height + 2 * m)
        paperSprite.zPosition = 0
        addChild(paperSprite)

        let chipSize = CGSize(width: (swatch.width / 2 + 1).rounded(.up), height: swatch.height.rounded())
        chip.texture = ColorMixerArt.chip(size: chipSize)
        chip.size = chipSize
        chip.anchorPoint = CGPoint(x: 0, y: 0.5)
        chip.colorBlendFactor = 1
        chip.position = CGPoint(x: swatch.minX, y: swatch.midY)
        chipMask.anchorPoint = CGPoint(x: 0, y: 0.5)
        chipMask.size = CGSize(width: chipSize.width + 2, height: chipSize.height + 4)
        chipMask.position = CGPoint(x: swatch.minX - 1, y: swatch.midY)
        chipCrop.maskNode = chipMask
        chipCrop.addChild(chip)
        chipCrop.zPosition = 2
        addChild(chipCrop)

        let strokeSize = CGSize(width: strokeWidth.rounded(), height: swatch.height.rounded())
        strokeSprite.texture = ColorMixerArt.stroke(size: strokeSize)
        strokeSprite.size = strokeSize
        strokeSprite.anchorPoint = CGPoint(x: 0, y: 0.5)
        strokeSprite.colorBlendFactor = 1
        strokeSprite.position = CGPoint(x: seamX, y: swatch.midY)
        strokeMask.anchorPoint = CGPoint(x: 0, y: 0.5)
        strokeMask.size = CGSize(width: strokeSize.width + 2, height: strokeSize.height + 4)
        strokeMask.position = CGPoint(x: seamX, y: swatch.midY)
        strokeCrop.maskNode = strokeMask
        strokeCrop.addChild(strokeSprite)
        strokeCrop.zPosition = 3
        addChild(strokeCrop)

        let phSize = CGSize(width: (strokeWidth - 2).rounded(), height: swatch.height.rounded())
        placeholder.texture = ColorMixerArt.placeholder(size: phSize)
        placeholder.size = phSize
        placeholder.anchorPoint = CGPoint(x: 0, y: 0.5)
        placeholder.position = CGPoint(x: seamX + 2, y: swatch.midY)
        placeholder.zPosition = 1
        addChild(placeholder)
        placeholderLabel.verticalAlignmentMode = .center
        placeholderLabel.horizontalAlignmentMode = .center
        placeholderLabel.position = CGPoint(x: seamX + strokeWidth / 2, y: swatch.midY)
        placeholderLabel.zPosition = 1
        addChild(placeholderLabel)

        let capY = swatch.minY - 10, hexY = swatch.minY - 23
        for (l, x, y) in [(leftCaption, swatch.minX + 1, capY), (leftHex, swatch.minX + 1, hexY),
                          (rightCaption, seamX + 6, capY), (rightHex, seamX + 6, hexY)] {
            l.horizontalAlignmentMode = .left
            l.verticalAlignmentMode = .center
            l.position = CGPoint(x: x, y: y)
            l.zPosition = 4
            addChild(l)
        }
        setStroke(0)
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func caption(_ s: String) -> NSAttributedString {
        NSAttributedString(string: s.uppercased(), attributes: [
            .font: Theme.pro(9, .semibold), .kern: 1.3, .foregroundColor: ColorMixerArt.paperInk.withAlphaComponent(0.5)])
    }

    private static func hex(_ s: String, faint: Bool = false) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [
            .font: Theme.mono(13, .medium), .kern: 0.4,
            .foregroundColor: ColorMixerArt.paperInk.withAlphaComponent(faint ? 0.25 : 0.88)])
    }

    // MARK: Target (left)

    func setTarget(_ c: ColorMixerColor, caption: String, animated: Bool) {
        chip.color = ColorMixerArt.ui(c)
        leftCaption.attributedText = Self.caption(caption)
        leftHex.attributedText = Self.hex(c.hex)
        chipMask.removeAllActions()
        if animated {
            // Painted in left -> right like a roller.
            chipMask.xScale = 0.001
            leftHex.alpha = 0
            chipMask.run(.customAction(withDuration: 0.38) { n, t in
                let k = CGFloat(t / 0.38)
                n.xScale = max(0.001, 1 - (1 - k) * (1 - k) * (1 - k))
            })
            leftHex.run(.sequence([.wait(forDuration: 0.3), .fadeIn(withDuration: 0.2)]))
        } else {
            chipMask.xScale = 1
            leftHex.alpha = 1
        }
    }

    // MARK: Mix (right)

    func clearMix(caption: String, placeholderText: String = "your mix") {
        strokeMask.removeAllActions()
        setStroke(0)
        placeholder.alpha = 1
        placeholderLabel.alpha = 1
        placeholderLabel.attributedText = NSAttributedString(string: placeholderText, attributes: [
            .font: Theme.pro(13, .medium), .foregroundColor: ColorMixerArt.paperInk.withAlphaComponent(0.32)])
        rightCaption.attributedText = Self.caption(caption)
        rightHex.attributedText = Self.hex("#······", faint: true)
    }

    func setMix(_ c: ColorMixerColor, caption: String) {
        beginStroke(c, caption: caption)
        setStroke(1)
        finishStroke(c)
    }

    /// Prepares the stroke (tinted, hidden); drive it with `setStroke(_:)`.
    func beginStroke(_ c: ColorMixerColor, caption: String? = nil) {
        strokeSprite.color = ColorMixerArt.ui(c)
        if let caption { rightCaption.attributedText = Self.caption(caption) }
        setStroke(0)
        placeholderLabel.run(.fadeOut(withDuration: 0.15))
    }

    /// Reveal 0...1 of the stroke from the seam rightward.
    func setStroke(_ p: CGFloat) {
        strokeMask.xScale = max(0.001, min(1, p))
        placeholder.alpha = p > 0.98 ? 0 : 1
    }

    func finishStroke(_ c: ColorMixerColor) {
        placeholder.alpha = 0
        placeholderLabel.alpha = 0
        rightHex.attributedText = Self.hex(c.hex)
        rightHex.alpha = 0
        rightHex.run(.fadeIn(withDuration: 0.2))
    }

    /// The brush tip for stroke progress `p` (card coordinates).
    func strokePoint(_ p: CGFloat) -> CGPoint {
        CGPoint(x: seamX + 3 + (strokeWidth - 10) * p, y: swatch.midY + swatch.height * 0.12 * sin(p * .pi * 1.4))
    }

    /// Point just right of the seam, where the stroke starts.
    var seamPoint: CGPoint { CGPoint(x: seamX, y: swatch.midY) }
}

/// The round score: a thin ring that fills as the number counts up (ease-out), and a verdict line.
final class ColorMixerScoreRing: SKNode {
    let radius: CGFloat
    private let disc = SKShapeNode()
    private let track = SKShapeNode()
    private let progress = SKShapeNode()
    private let number = SKLabelNode()
    private let caption = SKLabelNode()
    private let verdict = SKLabelNode()
    private(set) var color: UIColor = .white

    init(radius r: CGFloat) {
        radius = r
        super.init()
        disc.path = CGPath(ellipseIn: CGRect(x: -r - 10, y: -r - 10, width: 2 * r + 20, height: 2 * r + 20), transform: nil)
        disc.fillColor = Theme.pick(Theme.Dusk.ink.withAlphaComponent(0.6), UIColor(white: 1, alpha: 0.82))
        disc.strokeColor = Theme.pick(UIColor(white: 1, alpha: 0.12), UIColor(white: 0, alpha: 0.07))
        disc.lineWidth = 1
        addChild(disc)
        track.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: 2 * r, height: 2 * r), transform: nil)
        track.strokeColor = Theme.pick(UIColor(white: 1, alpha: 0.12), UIColor(white: 0, alpha: 0.08))
        track.lineWidth = max(4, r * 0.09)
        track.fillColor = .clear
        addChild(track)
        progress.strokeColor = .white
        progress.lineWidth = max(4, r * 0.09)
        progress.lineCap = .round
        progress.fillColor = .clear
        addChild(progress)
        for l in [number, caption, verdict] {
            l.verticalAlignmentMode = .center
            l.horizontalAlignmentMode = .center
            addChild(l)
        }
        number.position = CGPoint(x: 0, y: r * 0.06)
        caption.position = CGPoint(x: 0, y: r * 0.56)
        verdict.position = CGPoint(x: 0, y: -r * 0.5)
        set(0, final: 0, caption: "")
    }

    required init?(coder: NSCoder) { fatalError() }

    static func tint(_ score: Int) -> UIColor {
        switch score {
        case 100: return Theme.isDay ? UIColor(hex: 0xE89A00) : Theme.Dusk.gold
        case 90...99: return Theme.P.mint
        case 70...89: return Theme.P.sky
        default: return Theme.P.textDim
        }
    }

    /// Shows `value` of a round that ends at `final` (the color and verdict follow `final` once reached).
    func set(_ value: Int, final: Int, caption text: String, showVerdict: Bool = false) {
        let v = max(0, min(100, value))
        color = Self.tint(final)
        progress.strokeColor = v >= final ? color : Self.blendToward(Theme.P.text, color, CGFloat(v) / CGFloat(max(1, final)))
        let path = CGMutablePath()
        if v > 0 {
            path.addArc(center: .zero, radius: radius, startAngle: .pi / 2,
                        endAngle: .pi / 2 - 2 * .pi * CGFloat(v) / 100, clockwise: true)
        }
        progress.path = path
        number.attributedText = NSAttributedString(string: "\(v)", attributes: [
            .font: UIFont.monospacedDigitSystemFont(ofSize: radius * 0.66, weight: .heavy),
            .foregroundColor: v >= final && final == 100 ? color : Theme.P.text])
        caption.attributedText = NSAttributedString(string: text.uppercased(), attributes: [
            .font: Theme.pro(max(8.5, radius * 0.13), .bold), .kern: 1.3, .foregroundColor: Theme.P.textFaint])
        verdict.attributedText = NSAttributedString(string: showVerdict ? ColorMixerRules.verdict(final) : " ", attributes: [
            .font: Theme.pro(max(10, radius * 0.17), .semibold),
            .foregroundColor: final < 70 ? Theme.P.textDim : color])
    }

    /// Eased count 0 -> `score` (fast, then slowing near the end).
    func count(to score: Int, caption text: String, duration: TimeInterval, completion: @escaping () -> Void) {
        set(0, final: score, caption: text)
        var last = -1
        run(.sequence([
            .customAction(withDuration: duration) { [weak self] _, el in
                let t = Double(min(1, el / CGFloat(duration)))
                let e = 1 - pow(1 - t, 3.4)
                let v = Int((Double(score) * e).rounded(.down))
                if v != last { last = v; self?.set(v, final: score, caption: text) }
            },
            .run { [weak self] in self?.set(score, final: score, caption: text, showVerdict: true) },
        ]), completion: completion)
    }

    func popNumber() {
        number.removeAllActions()
        number.setScale(1.22)
        number.run(Motion.springScale(to: 1, duration: 0.5, damping: 0.5))
    }

    private static func blendToward(_ a: UIColor, _ b: UIColor, _ k: CGFloat) -> UIColor {
        ColorMixerBucketNode.blend(a, b, max(0, min(1, k)))
    }
}
