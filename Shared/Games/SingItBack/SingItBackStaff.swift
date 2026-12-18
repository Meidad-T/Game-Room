import SpriteKit
import UIKit

/// The karaoke-for-robots staff: a glass card where each note of the phrase is a rounded syllable bubble, placed left to
/// right in time and up / down by pitch (higher = higher), plus a playhead and a sung pitch line drawn over them.
///
/// Time -> x is piecewise linear over the note onsets: every note gets at least the room its word needs, the rest
/// is proportional to time, so long notes look long and an 8-note phrase still fits an iPhone SE.
final class SingItBackStaffNode: SKNode {
    let size: CGSize
    private let card = SKSpriteNode()
    private let grid = SKNode()
    private let connectors = SKNode()
    private let bubbleLayer = SKNode()
    private let markLayer = SKNode()
    private let glow = SKShapeNode()
    private let line = SKShapeNode()
    private let playhead = SKSpriteNode()
    private let headDot = SKSpriteNode()
    private(set) var phrase: SingItBackPhrase?
    private(set) var bubbles: [SKSpriteNode] = []
    private var bubbleHome: [CGPoint] = []
    private var knots: [(ms: Double, x: CGFloat)] = []
    private var slope: CGFloat = 0.05
    private var lowTenths = 600, highTenths = 600
    private var perTenth: CGFloat = 1
    private var midY: CGFloat = 0
    private(set) var bubbleHeight: CGFloat = 30
    private let inner: CGRect

    init(size: CGSize) {
        self.size = size
        inner = CGRect(x: -size.width / 2 + 14, y: -size.height / 2 + 10, width: size.width - 28, height: size.height - 20)
        super.init()
        card.texture = SingItBackArt.cardTexture(size, radius: 20, strong: false)
        card.size = size
        addChild(card)
        grid.zPosition = 1
        addChild(grid)
        connectors.zPosition = 2
        addChild(connectors)
        bubbleLayer.zPosition = 3
        addChild(bubbleLayer)
        markLayer.zPosition = 4
        addChild(markLayer)
        for (n, w, a) in [(glow, 8.0, 0.14), (line, 2.6, 0.85)] as [(SKShapeNode, CGFloat, CGFloat)] {
            n.strokeColor = SingItBackArt.lineColor.withAlphaComponent(a)
            n.lineWidth = w
            n.lineCap = .round
            n.lineJoin = .round
            n.fillColor = .clear
            n.isAntialiased = true
            n.zPosition = 6
            addChild(n)
        }
        glow.zPosition = 5
        playhead.color = SingItBackArt.accent
        playhead.size = CGSize(width: 2, height: inner.height + 6)
        playhead.zPosition = 7
        playhead.alpha = 0
        addChild(playhead)
        headDot.texture = SingItBackArt.dot(10)
        headDot.size = CGSize(width: 10, height: 10)
        headDot.color = SingItBackArt.accent
        headDot.colorBlendFactor = 1
        headDot.position = CGPoint(x: 0, y: inner.height / 2 + 3)
        playhead.addChild(headDot)
    }

    required init?(coder: NSCoder) { fatalError() }

    // MARK: Layout of a phrase

    func setPhrase(_ p: SingItBackPhrase) {
        phrase = p
        bubbleLayer.removeAllChildren()
        connectors.removeAllChildren()
        markLayer.removeAllChildren()
        grid.removeAllChildren()
        bubbles = []
        bubbleHome = []
        clearLine()
        let n = p.notes.count
        guard n > 0 else { return }
        bubbleHeight = max(24, min(34, inner.height * 0.2))
        let words = p.words
        // Word widths at a font that lets the minimum widths fit.
        var font = min(17, bubbleHeight * 0.52)
        func textW(_ s: String, _ f: CGFloat) -> CGFloat {
            NSAttributedString(string: s, attributes: [.font: SingItBackArt.rounded(f, .heavy)]).size().width
        }
        var minW: [CGFloat] = []
        for _ in 0..<4 {
            minW = words.map { textW($0, font) * 0.84 + 12 }
            let need = minW.reduce(0, +) + CGFloat(n) * 3
            if need <= inner.width * 0.96 || font <= 10 { break }
            font = max(10, font * inner.width * 0.96 / need)
        }
        // Slots: a note's slot runs to the next onset (its own length for the last note).
        let gaps: [Double] = (0..<n).map { i in Double(i + 1 < n ? p.onsetMs(i + 1) - p.onsetMs(i) : p.lengthMs(i)) }
        func total(_ k: CGFloat) -> CGFloat { (0..<n).reduce(0) { $0 + max(minW[$1] + 3, k * CGFloat(gaps[$1])) } }
        var lo: CGFloat = 0, hi: CGFloat = 1
        while total(hi) < inner.width && hi < 100 { hi *= 2 }
        for _ in 0..<40 {
            let mid = (lo + hi) / 2
            if total(mid) > inner.width { hi = mid } else { lo = mid }
        }
        let k = lo
        slope = max(0.01, k)
        var x = inner.minX + max(0, (inner.width - total(k)) / 2)
        knots = []
        var slotX: [CGFloat] = []
        for i in 0..<n {
            knots.append((Double(p.onsetMs(i)), x))
            slotX.append(x)
            x += max(minW[i] + 3, k * CGFloat(gaps[i]))
        }
        knots.append((Double(p.onsetMs(n - 1) + p.lengthMs(n - 1)), x))

        // Pitch -> y (at most 1.5 pt per tenth = 15 pt per semitone; the range fills the card).
        let pitches = (0..<n).map { p.pitchTenths($0) }
        lowTenths = pitches.min() ?? 600
        highTenths = pitches.max() ?? 600
        let span = CGFloat(max(1, highTenths - lowTenths))
        perTenth = min(1.5, (inner.height - bubbleHeight - 6) / span)
        midY = inner.midY

        // Faint grid every 2 semitones over the phrase range.
        var t = lowTenths
        while t <= highTenths {
            let g = SKSpriteNode(color: Theme.pick(UIColor(white: 1, alpha: 0.06), UIColor(white: 0, alpha: 0.05)),
                                 size: CGSize(width: inner.width, height: 1))
            g.position = CGPoint(x: inner.midX, y: y(tenths: Double(t)))
            grid.addChild(g)
            t += 20
        }

        for i in 0..<n {
            let note = p.notes[i]
            let slot = max(minW[i] + 3, k * CGFloat(gaps[i]))
            let w = min(slot - 3, max(minW[i], k * CGFloat(p.lengthMs(i))))
            let size = CGSize(width: w.rounded(), height: bubbleHeight.rounded())
            let b = SKSpriteNode(texture: SingItBackArt.bubbleTexture(word: words[i], size: size, vowel: note.vowel,
                                                                      fontSize: font.rounded(), layer: .fill))
            b.size = size
            // The word floats above the sung line (z 6): bubble layer 3 + 3.5.
            let word = SKSpriteNode(texture: SingItBackArt.bubbleTexture(word: words[i], size: size, vowel: note.vowel,
                                                                         fontSize: font.rounded(), layer: .word))
            word.size = size
            word.zPosition = 3.5
            b.addChild(word)
            let home = CGPoint(x: slotX[i] + w / 2, y: y(tenths: Double(pitches[i])))
            b.position = home
            bubbleLayer.addChild(b)
            bubbles.append(b)
            bubbleHome.append(home)
            if note.slide, i > 0 {
                // A glide into this note: a soft ribbon from the previous bubble.
                let a = CGPoint(x: bubbleHome[i - 1].x + bubbles[i - 1].size.width / 2 - 4, y: bubbleHome[i - 1].y)
                let c = CGPoint(x: home.x - w / 2 + 4, y: home.y)
                let path = CGMutablePath()
                path.move(to: a)
                path.addCurve(to: c, control1: CGPoint(x: (a.x + c.x) / 2, y: a.y), control2: CGPoint(x: (a.x + c.x) / 2, y: c.y))
                let s = SKShapeNode(path: path)
                s.strokeColor = SingItBackArt.vowelColor(note.vowel).withAlphaComponent(0.55)
                s.lineWidth = 4
                s.lineCap = .round
                connectors.addChild(s)
            }
        }
    }

    // MARK: Mapping

    func x(ms: Double) -> CGFloat {
        guard let first = knots.first, let last = knots.last else { return 0 }
        if ms <= first.ms { return first.x - CGFloat(first.ms - ms) * slope }
        if ms >= last.ms { return last.x + CGFloat(ms - last.ms) * slope }
        for j in 1..<knots.count where ms <= knots[j].ms {
            let a = knots[j - 1], b = knots[j]
            let f = CGFloat((ms - a.ms) / max(1, b.ms - a.ms))
            return a.x + (b.x - a.x) * f
        }
        return last.x
    }

    func y(tenths: Double) -> CGFloat {
        let mid = Double(lowTenths + highTenths) / 2
        let v = midY + CGFloat(tenths - mid) * perTenth
        return max(inner.minY + 3, min(inner.maxY - 3, v))
    }

    /// Target pitch (tenths) of the note sounding at `ms` (the nearest note outside them).
    func targetTenths(at ms: Double) -> Double? {
        guard let p = phrase, !p.notes.isEmpty else { return nil }
        var best = 0
        for i in p.notes.indices where Double(p.onsetMs(i)) <= ms { best = i }
        return Double(p.pitchTenths(best))
    }

    /// Index of the note sounding at `ms`, nil in rests / outside the phrase.
    func noteIndex(at ms: Double) -> Int? {
        guard let p = phrase else { return nil }
        return p.notes.indices.first { Double(p.onsetMs($0)) <= ms && ms < Double(p.onsetMs($0) + p.lengthMs($0)) }
    }

    // MARK: Animation

    func popIn(stagger: TimeInterval, reduceMotion: Bool, each: ((Int) -> Void)? = nil) {
        for (i, b) in bubbles.enumerated() {
            b.removeAllActions()
            b.alpha = 0
            b.setScale(reduceMotion ? 1 : 0.4)
            b.run(.sequence([.wait(forDuration: stagger * Double(i)), .run { each?(i) },
                             reduceMotion ? .fadeIn(withDuration: 0.25) : Motion.popIn(duration: 0.45)]))
        }
        connectors.alpha = 0
        connectors.run(.sequence([.wait(forDuration: stagger * Double(bubbles.count)), .fadeIn(withDuration: 0.3)]))
    }

    func showAll() {
        for (i, b) in bubbles.enumerated() {
            b.removeAllActions()
            b.alpha = 1
            b.setScale(1)
            b.position = bubbleHome[i]
        }
        connectors.alpha = 1
    }

    /// A hop in time with the music.
    func bounce(_ i: Int) {
        guard bubbles.indices.contains(i) else { return }
        let b = bubbles[i], home = bubbleHome[i]
        b.removeAction(forKey: "bounce")
        b.position = home
        b.setScale(1)
        let up = SKAction.moveTo(y: home.y + bubbleHeight * 0.28, duration: 0.09)
        up.timingMode = .easeOut
        b.run(.group([.sequence([up, Motion.springMove(to: home, duration: 0.45, damping: 0.5)]),
                      .sequence([.scale(to: 1.1, duration: 0.09), Motion.springScale(to: 1, duration: 0.4, damping: 0.5)])]),
              withKey: "bounce")
    }

    func setPlayhead(ms: Double?) {
        guard let ms else { playhead.alpha = 0; return }
        playhead.alpha = 1
        playhead.position = CGPoint(x: max(inner.minX - 6, min(inner.maxX + 6, x(ms: ms))), y: inner.midY)
    }

    // MARK: The sung line

    func clearLine() {
        line.path = nil
        glow.path = nil
    }

    /// Draws a pitch line: points in phrase ms + tenths already in the phrase key (nil = silent: a gap).
    func setLine(_ points: [(ms: Double, tenths: Double?)], color: UIColor = SingItBackArt.lineColor) {
        let path = CGMutablePath()
        var pen = false
        var lastT: Double?
        for pt in points {
            guard let t = pt.tenths else { pen = false; lastT = nil; continue }
            let p = CGPoint(x: x(ms: pt.ms), y: y(tenths: t))
            guard p.x >= inner.minX - 4, p.x <= inner.maxX + 4 else { pen = false; continue }
            if pen, let l = lastT, abs(l - t) < 70 { path.addLine(to: p) } else { path.move(to: p); path.addLine(to: CGPoint(x: p.x + 0.5, y: p.y)) }
            pen = true
            lastT = t
        }
        line.strokeColor = color.withAlphaComponent(0.85)
        glow.strokeColor = color.withAlphaComponent(0.14)
        line.path = path
        glow.path = path
    }

    /// After scoring: a small dot under each bubble (mint = nailed, gold = close, rose = missed); missed bubbles dim.
    func showResults(_ notes: [SingItBackScore.NoteResult], animated: Bool) {
        markLayer.removeAllChildren()
        for (i, r) in notes.enumerated() where bubbles.indices.contains(i) {
            let pts = (2 * r.pitch + r.rhythm + r.words) / 4
            let color = r.sung < 0 ? SingItBackArt.bad : (pts >= 750 ? SingItBackArt.good : (pts >= 400 ? Theme.P.gold : SingItBackArt.bad))
            let d = SKSpriteNode(texture: SingItBackArt.dot(10))
            d.size = CGSize(width: 7, height: 7)
            d.color = color
            d.colorBlendFactor = 1
            d.position = CGPoint(x: bubbleHome[i].x, y: bubbleHome[i].y - bubbleHeight / 2 - 7)
            markLayer.addChild(d)
            if r.sung < 0 { bubbles[i].run(.fadeAlpha(to: 0.45, duration: animated ? 0.3 : 0)) }
            if animated {
                d.setScale(0)
                d.run(.sequence([.wait(forDuration: 0.06 * Double(i)), Motion.springScale(to: 1, duration: 0.35, damping: 0.55)]))
            }
        }
    }

    func clearResults() {
        markLayer.removeAllChildren()
        for b in bubbles { b.alpha = 1 }
    }
}
