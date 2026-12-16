import SpriteKit
import UIKit

/// TimeTap art, all drawn in code (docs/DESIGN.md: flat layers, one soft shade per round object, no gloss blobs).
enum TimeTapArt {
    // MARK: Palette

    static let red = UIColor(hex: 0xF5333F)
    static let redCrescent = UIColor(hex: 0xFF6B6E)
    static let redSideLight = UIColor(hex: 0xC81F30)
    static let redSideDark = UIColor(hex: 0x8C1222)
    static let redLabel = UIColor(hex: 0xC41A2B)
    /// Digit colors on the dark display: the TARGET is marquee gold (`amber`), the running clock a cool white, so the
    /// two numbers never read as the same thing.
    static let amber = UIColor(hex: 0xFFC25A)
    static let clock = UIColor(hex: 0xF2F4FF)
    static let go = UIColor(hex: 0x7FE3AE)
    static let early = UIColor(hex: 0x7CC6FF)
    static let late = UIColor(hex: 0xFF8A6B)
    static let perfect = UIColor(hex: 0xFFD27A)

    static var plateTop: UIColor { Theme.pick(UIColor(hex: 0x3A374F), UIColor(hex: 0x575470)) }
    static var plateTopDark: UIColor { Theme.pick(UIColor(hex: 0x2A283B), UIColor(hex: 0x45425C)) }
    static var plateSide: UIColor { Theme.pick(UIColor(hex: 0x1C1A2A), UIColor(hex: 0x353349)) }
    static var bezel: UIColor { Theme.pick(UIColor(hex: 0x4A4763), UIColor(hex: 0x6C6989)) }
    static var well: UIColor { Theme.pick(UIColor(hex: 0x100E19), UIColor(hex: 0x24222F)) }

    /// Ellipse height / width of round things seen at the button's 3/4 angle.
    static let tilt: CGFloat = 0.46

    // MARK: Button pieces (UIKit coordinates, y down)

    /// The graphite base: side band, top face (one soft shade), raised bezel ring and the dark well.
    /// `rect` = full texture; the top-face ellipse is `width x width*tilt` at the top, the side band below it.
    static func drawPlate(_ ctx: CGContext, rect: CGRect, capDiameter d: CGFloat) {
        let w = rect.width
        let eh = w * tilt
        let thick = rect.height - eh
        let top = CGRect(x: rect.minX, y: rect.minY, width: w, height: eh)
        // Side band = bottom ellipse + the rect between the two ellipse centers.
        ctx.setFillColor(plateSide.cgColor)
        ctx.fillEllipse(in: top.offsetBy(dx: 0, dy: thick))
        ctx.fill(CGRect(x: top.minX, y: top.midY, width: w, height: thick))
        // Top face, one soft shade (light upper-left -> darker lower-right).
        ctx.saveGState()
        ctx.addEllipse(in: top)
        ctx.clip()
        GameArt.linearGradient(ctx, in: top, colors: [plateTop, plateTopDark],
                               start: CGPoint(x: top.minX + w * 0.2, y: top.minY), end: CGPoint(x: top.maxX, y: top.maxY))
        ctx.restoreGState()
        let c = CGPoint(x: top.midX, y: top.midY)
        // Bezel ring (a raised flat ring) and the well the cap sits in.
        let bz = d * 1.24
        ctx.setFillColor(bezel.cgColor)
        ctx.fillEllipse(in: CGRect(x: c.x - bz / 2, y: c.y - bz * tilt / 2 - w * 0.012, width: bz, height: bz * tilt))
        let wd = d * 1.07
        ctx.setFillColor(well.cgColor)
        ctx.fillEllipse(in: CGRect(x: c.x - wd / 2, y: c.y - wd * tilt / 2, width: wd, height: wd * tilt))
    }

    /// The cap's side band, a horizontal two-tone shade (texture is stretched vertically, so only x varies).
    static func drawCapSide(_ ctx: CGContext, rect: CGRect) {
        GameArt.linearGradient(ctx, in: rect, colors: [redSideLight, redSideLight, redSideDark],
                               locations: [0, 0.35, 1],
                               start: CGPoint(x: rect.minX, y: rect.midY), end: CGPoint(x: rect.maxX, y: rect.midY))
    }

    /// Bottom ellipse of the cap side (same shade as the band).
    static func drawCapBottom(_ ctx: CGContext, rect: CGRect) {
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        drawCapSide(ctx, rect: rect)
        ctx.restoreGState()
    }

    /// Bright red top face with ONE soft lighter crescent and an optional subtle "TAP".
    static func drawCapTop(_ ctx: CGContext, rect: CGRect, label: Bool) {
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        ctx.setFillColor(red.cgColor)
        ctx.fill(rect)
        // Crescent on the upper-left rim: the face minus a copy nudged down-right.
        ctx.addEllipse(in: rect)
        ctx.addEllipse(in: rect.insetBy(dx: rect.width * 0.03, dy: rect.height * 0.03)
                        .offsetBy(dx: rect.width * 0.05, dy: rect.height * 0.11))
        ctx.setFillColor(redCrescent.withAlphaComponent(0.8).cgColor)
        ctx.fillPath(using: .evenOdd)
        ctx.restoreGState()
        guard label else { return }
        ctx.saveGState()
        ctx.translateBy(x: rect.midX, y: rect.midY + rect.height * 0.04)
        ctx.scaleBy(x: 1, y: tilt * 1.5)
        let font = UIFont.systemFont(ofSize: rect.width * 0.2, weight: .heavy).rounded
        let s = NSAttributedString(string: "TAP", attributes: [.font: font, .foregroundColor: redLabel,
                                                                .kern: rect.width * 0.012])
        let sz = s.size()
        UIGraphicsPushContext(ctx)
        s.draw(at: CGPoint(x: -sz.width / 2, y: -sz.height / 2))
        UIGraphicsPopContext()
        ctx.restoreGState()
    }

    /// Soft contact shadow under the plate.
    static func drawContactShadow(_ ctx: CGContext, rect: CGRect) {
        ctx.saveGState()
        ctx.translateBy(x: rect.midX, y: rect.midY)
        ctx.scaleBy(x: 1, y: rect.height / rect.width)
        GameArt.radialGradient(ctx, center: .zero, radius: rect.width / 2,
                               colors: [UIColor(white: 0, alpha: Theme.pick(0.5, 0.2)),
                                        UIColor(white: 0, alpha: Theme.pick(0.28, 0.1)), UIColor(white: 0, alpha: 0)],
                               locations: [0, 0.6, 1])
        ctx.restoreGState()
    }

    /// The whole button in one pass (icon). `rect` is the plate's bounding box incl. side band; the cap rises above it.
    static func drawButton(_ ctx: CGContext, plate rect: CGRect, capHeight: CGFloat) {
        let w = rect.width
        let d = w * 0.64
        drawContactShadow(ctx, rect: rect.insetBy(dx: -w * 0.08, dy: -w * 0.02).offsetBy(dx: 0, dy: w * 0.05))
        drawPlate(ctx, rect: rect, capDiameter: d)
        let c = CGPoint(x: rect.midX, y: rect.minY + w * tilt / 2)
        let cap = CGRect(x: c.x - d / 2, y: c.y - d * tilt / 2, width: d, height: d * tilt)
        drawCapBottom(ctx, rect: cap)
        drawCapSide(ctx, rect: CGRect(x: cap.minX, y: cap.midY - capHeight, width: d, height: capHeight))
        drawCapTop(ctx, rect: cap.offsetBy(dx: 0, dy: -capHeight), label: false)
    }

    // MARK: Scene

    /// Stage backdrop: violet wall with soft curtain folds, a spotlight beam onto the button and its pool on the floor.
    static func backdrop(size: CGSize, floorY: CGFloat, spot: CGPoint, spotWidth: CGFloat) -> SKTexture {
        let key = "timetap-bg-\(Int(floorY))-\(Int(spot.x))-\(Int(spot.y))-\(Int(spotWidth))"
        return GameArt.texture(key, size: size, scale: 1) { ctx, rect in
            let day = Theme.isDay
            let fy = rect.height - floorY    // UIKit y of the floor line
            let sy = rect.height - spot.y
            // Wall.
            let wall = CGRect(x: 0, y: 0, width: rect.width, height: fy)
            let wallColors = day ? [UIColor(hex: 0xCFC4F2), UIColor(hex: 0xE6DEFA), UIColor(hex: 0xF5F0FC)]
                                 : [UIColor(hex: 0x15122C), UIColor(hex: 0x261E4A), UIColor(hex: 0x3B2A5E)]
            GameArt.linearGradient(ctx, in: wall, colors: wallColors, locations: [0, 0.6, 1],
                                   start: .zero, end: CGPoint(x: 0, y: fy))
            // Curtain folds at both sides: flat vertical bands, farther = paler.
            let fold = rect.width * 0.06
            let curtain = day ? UIColor(hex: 0xF2A9B8) : UIColor(hex: 0x4A1F4F)
            let curtainDeep = day ? UIColor(hex: 0xE58FA3) : UIColor(hex: 0x3A1840)
            for side in [0, 1] {
                for k in 0..<3 {
                    let x = side == 0 ? CGFloat(k) * fold : rect.width - CGFloat(k + 1) * fold
                    ctx.setFillColor((k % 2 == 0 ? curtainDeep : curtain).withAlphaComponent(0.9 - CGFloat(k) * 0.22).cgColor)
                    let path = UIBezierPath(roundedRect: CGRect(x: x, y: -20, width: fold, height: fy + 20),
                                            byRoundingCorners: [.bottomLeft, .bottomRight],
                                            cornerRadii: CGSize(width: fold / 2, height: fold / 2))
                    ctx.addPath(path.cgPath)
                    ctx.fillPath()
                }
            }
            // Warm glow low on the wall (the one light source).
            ctx.saveGState()
            ctx.clip(to: wall)
            FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: fy), radius: rect.width * 0.75,
                         color: day ? Theme.Day.horizon : Theme.Dusk.horizon, strength: day ? 0.4 : 0.22)
            ctx.restoreGState()
            // Floor (stage): a flat plane, darker toward the viewer, with a thin warm stage edge.
            let floor = CGRect(x: 0, y: fy, width: rect.width, height: rect.height - fy)
            GameArt.linearGradient(ctx, in: floor,
                                   colors: day ? [UIColor(hex: 0xE9DDEB), UIColor(hex: 0xD6C7DF)]
                                               : [UIColor(hex: 0x2A2148), UIColor(hex: 0x14112A)],
                                   start: CGPoint(x: 0, y: fy), end: CGPoint(x: 0, y: rect.height))
            ctx.setFillColor((day ? UIColor(white: 1, alpha: 0.7) : Theme.Dusk.glow.withAlphaComponent(0.16)).cgColor)
            ctx.fill(CGRect(x: 0, y: fy, width: rect.width, height: 1.5))
            // Spotlight beam from above + its pool on the floor.
            ctx.saveGState()
            let top = CGFloat(0)
            ctx.move(to: CGPoint(x: spot.x - spotWidth * 0.18, y: top))
            ctx.addLine(to: CGPoint(x: spot.x + spotWidth * 0.18, y: top))
            ctx.addLine(to: CGPoint(x: spot.x + spotWidth * 0.62, y: sy))
            ctx.addLine(to: CGPoint(x: spot.x - spotWidth * 0.62, y: sy))
            ctx.closePath()
            ctx.clip()
            GameArt.linearGradient(ctx, in: rect,
                                   colors: [UIColor(white: 1, alpha: 0), UIColor(white: 1, alpha: day ? 0.18 : 0.06)],
                                   start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: sy))
            ctx.restoreGState()
            ctx.saveGState()
            ctx.translateBy(x: spot.x, y: sy)
            ctx.scaleBy(x: 1, y: 0.32)
            GameArt.radialGradient(ctx, center: .zero, radius: spotWidth * 0.75,
                                   colors: [(day ? UIColor.white : Theme.Dusk.glow).withAlphaComponent(day ? 0.55 : 0.2),
                                            (day ? UIColor.white : Theme.Dusk.glow).withAlphaComponent(0)])
            ctx.restoreGState()
            if !day {
                FlatArt.stars(ctx, CGRect(x: rect.width * 0.2, y: 0, width: rect.width * 0.6, height: fy),
                              count: 14, seed: 41, maxY: fy * 0.35)
            }
        }
    }
}

private extension UIFont {
    var rounded: UIFont {
        guard let d = fontDescriptor.withDesign(.rounded) else { return self }
        return UIFont(descriptor: d, size: pointSize)
    }
}

// MARK: - The button

/// The big red arcade push button (3/4 view), built from flat layers so the cap can travel.
/// Node origin = center of the plate's top face.
final class TimeTapButtonNode: SKNode {
    let width: CGFloat
    let capDiameter: CGFloat
    let restHeight: CGFloat
    private let shadow = SKSpriteNode()
    private let plate = SKSpriteNode()
    private let capBottom = SKSpriteNode()
    private let capSide = SKSpriteNode()
    private let capTop = SKSpriteNode()
    private let cap = SKNode()
    private let halo = SKSpriteNode()
    /// 0 = up, 1 = fully down.
    private(set) var depth: CGFloat = 0

    init(width w: CGFloat) {
        width = w
        capDiameter = w * 0.64
        restHeight = w * 0.19
        super.init()
        let t = TimeTapArt.tilt
        let thick = w * 0.075
        let plateSize = CGSize(width: w, height: w * t + thick)
        let d = capDiameter
        shadow.texture = GameArt.texture("timetap-shadow", size: CGSize(width: w * 1.3, height: w * 0.62)) { ctx, r in
            TimeTapArt.drawContactShadow(ctx, rect: r)
        }
        shadow.size = CGSize(width: w * 1.3, height: w * 0.62)
        shadow.position = CGPoint(x: 0, y: -thick - w * 0.02)
        shadow.zPosition = 0
        addChild(shadow)
        plate.texture = GameArt.texture("timetap-plate", size: plateSize) { ctx, r in
            TimeTapArt.drawPlate(ctx, rect: r, capDiameter: d)
        }
        plate.size = plateSize
        plate.anchorPoint = CGPoint(x: 0.5, y: 1 - (w * t / 2) / plateSize.height)
        plate.zPosition = 1
        addChild(plate)
        halo.texture = GameArt.texture("timetap-halo", size: CGSize(width: 200, height: 200 * t)) { ctx, r in
            ctx.setStrokeColor(UIColor.white.cgColor)
            ctx.setLineWidth(5)
            ctx.strokeEllipse(in: r.insetBy(dx: 4, dy: 4))
        }
        halo.size = CGSize(width: d * 1.1, height: d * 1.1 * t)
        halo.zPosition = 2
        halo.alpha = 0
        addChild(halo)
        cap.zPosition = 3
        addChild(cap)
        let ellipse = CGSize(width: d, height: d * t)
        capBottom.texture = GameArt.texture("timetap-capbottom", size: ellipse) { ctx, r in TimeTapArt.drawCapBottom(ctx, rect: r) }
        capBottom.size = ellipse
        capBottom.zPosition = 0
        cap.addChild(capBottom)
        capSide.texture = GameArt.texture("timetap-capside", size: CGSize(width: d, height: 8)) { ctx, r in
            TimeTapArt.drawCapSide(ctx, rect: r)
        }
        capSide.anchorPoint = CGPoint(x: 0.5, y: 0)
        capSide.zPosition = 1
        cap.addChild(capSide)
        capTop.texture = GameArt.texture("timetap-captop", size: ellipse) { ctx, r in
            TimeTapArt.drawCapTop(ctx, rect: r, label: true)
        }
        capTop.size = ellipse
        capTop.zPosition = 2
        cap.addChild(capTop)
        setDepth(0)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setDepth(_ v: CGFloat) {
        depth = v
        let h = max(1, restHeight * (1 - 0.78 * v))
        capSide.size = CGSize(width: capDiameter, height: h)
        capTop.position = CGPoint(x: 0, y: h)
    }

    /// Visual bounds in the parent's space (plate + cap at rest), for hit tests.
    var visualFrame: CGRect {
        let h = width * TimeTapArt.tilt
        return CGRect(x: position.x - width / 2, y: position.y - h / 2 - width * 0.075,
                      width: width, height: h + width * 0.075 + restHeight + capDiameter * TimeTapArt.tilt / 2)
    }

    /// Press: the cap travels down fast and squashes, then springs back up.
    func press() {
        cap.removeAction(forKey: "press")
        let downT: CGFloat = 0.06
        let down = SKAction.customAction(withDuration: TimeInterval(downT)) { [weak self] _, t in
            let u = min(1, t / downT)
            self?.setDepth(u)
            self?.cap.xScale = 1 + 0.045 * u
            self?.cap.yScale = 1 - 0.03 * u
        }
        let upT: CGFloat = 0.55
        let up = SKAction.customAction(withDuration: TimeInterval(upT)) { [weak self] _, t in
            let u = min(1, t / upT)
            let s = Motion.spring(u, damping: 0.45, frequency: 2.6)
            self?.setDepth(1 - s)
            self?.cap.xScale = 1 + 0.045 * (1 - s)
            self?.cap.yScale = 1 - 0.03 * (1 - s)
        }
        cap.run(.sequence([down, .wait(forDuration: 0.05), up, .run { [weak self] in
            self?.setDepth(0); self?.cap.setScale(1)
        }]), withKey: "press")
        ripple()
    }

    /// A flat ring rippling out over the plate.
    func ripple(alpha: CGFloat = 0.55) {
        let r = SKSpriteNode(texture: halo.texture)
        r.size = halo.size
        r.zPosition = 2
        r.alpha = alpha
        r.color = Theme.pick(UIColor(hex: 0xFFD9D2), UIColor.white)
        r.colorBlendFactor = 1
        addChild(r)
        let grow = SKAction.scale(to: 1.75, duration: 0.55)
        grow.timingMode = .easeOut
        r.run(.sequence([.group([grow, .fadeOut(withDuration: 0.55)]), .removeFromParent()]))
    }

    /// Gentle "tap me" pulse while the round waits to start.
    func setInviting(_ on: Bool) {
        removeAction(forKey: "invite")
        guard on else { return }
        run(.repeatForever(.sequence([.run { [weak self] in self?.ripple(alpha: 0.28) }, .wait(forDuration: 1.7)])),
            withKey: "invite")
    }

    /// A small nudge (tapped during the countdown).
    func wobble() {
        cap.removeAction(forKey: "wobble")
        cap.run(.sequence([.moveBy(x: -3, y: 0, duration: 0.04), .moveBy(x: 6, y: 0, duration: 0.07),
                           .moveBy(x: -5, y: 0, duration: 0.06), .moveBy(x: 2, y: 0, duration: 0.05)]), withKey: "wobble")
    }
}

// MARK: - Seven-segment digits

/// A row of glowing 7-segment digits with ghost (unlit) segments, plus a fixed decimal point. Own tiny renderer.
final class TimeTapSevenSeg: SKNode {
    private static let map: [Character: [Int]] = [
        "0": [0, 1, 2, 3, 4, 5], "1": [1, 2], "2": [0, 1, 6, 4, 3], "3": [0, 1, 6, 2, 3], "4": [5, 6, 1, 2],
        "5": [0, 5, 6, 2, 3], "6": [0, 5, 6, 4, 2, 3], "7": [0, 1, 2], "8": [0, 1, 2, 3, 4, 5, 6],
        "9": [0, 1, 2, 3, 5, 6], "-": [6], " ": []]
    let slots: Int
    let height: CGFloat
    let digitWidth: CGFloat
    let gap: CGFloat
    private var segs: [[SKSpriteNode]] = []
    private let dot = SKSpriteNode()
    private let dotAfter: Int?
    private(set) var totalWidth: CGFloat = 0
    var litColor: UIColor = TimeTapArt.amber { didSet { recolor() } }
    /// Hide the ghost segments of blank leading slots (the target: "9.83" stays clean and centered).
    var hidesBlankLead = false { didSet { recolor() } }
    private var lit: [[Bool]] = []

    init(slots: Int, height h: CGFloat, dotAfter: Int?) {
        self.slots = slots
        height = h
        digitWidth = h * 0.54
        gap = h * 0.2
        self.dotAfter = dotAfter
        super.init()
        let t = h * 0.13
        let hLen = digitWidth - t * 0.4, vLen = h / 2 - t * 0.2
        let pad = ceil(t * 1.1)
        let hTex = Self.segmentTexture(length: hLen, thick: t, pad: pad, vertical: false)
        let vTex = Self.segmentTexture(length: vLen, thick: t, pad: pad, vertical: true)
        let dotW = dotAfter == nil ? 0 : h * 0.26
        totalWidth = CGFloat(slots) * digitWidth + CGFloat(slots - 1) * gap + dotW
        var x = -totalWidth / 2
        for i in 0..<slots {
            let cx = x + digitWidth / 2
            let w2 = digitWidth / 2 - t / 2, h4 = h / 4
            let pos: [(CGPoint, Bool)] = [
                (CGPoint(x: cx, y: h / 2 - t / 2), false), (CGPoint(x: cx + w2, y: h4), true),
                (CGPoint(x: cx + w2, y: -h4), true), (CGPoint(x: cx, y: -h / 2 + t / 2), false),
                (CGPoint(x: cx - w2, y: -h4), true), (CGPoint(x: cx - w2, y: h4), true), (CGPoint(x: cx, y: 0), false)]
            var row: [SKSpriteNode] = []
            for (p, v) in pos {
                let s = SKSpriteNode(texture: v ? vTex : hTex)
                s.size = v ? CGSize(width: t + pad * 2, height: vLen + pad * 2) : CGSize(width: hLen + pad * 2, height: t + pad * 2)
                s.position = p
                s.colorBlendFactor = 1
                addChild(s)
                row.append(s)
            }
            segs.append(row)
            x += digitWidth
            if let d = dotAfter, d == i {
                dot.texture = GameArt.texture("timetap-segdot-\(Int(t * 10))", size: CGSize(width: t + pad * 2, height: t + pad * 2)) { ctx, r in
                    ctx.setShadow(offset: .zero, blur: pad * 0.9, color: UIColor(white: 1, alpha: 0.85).cgColor)
                    ctx.setFillColor(UIColor.white.cgColor)
                    ctx.fillEllipse(in: r.insetBy(dx: pad, dy: pad))
                }
                dot.size = CGSize(width: t + pad * 2, height: t + pad * 2)
                dot.position = CGPoint(x: x + dotW / 2, y: -h / 2 + t / 2)
                dot.colorBlendFactor = 1
                addChild(dot)
                x += dotW
            } else {
                x += gap
            }
        }
        lit = Array(repeating: Array(repeating: false, count: 7), count: slots)
        setText(String(repeating: " ", count: slots))
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func segmentTexture(length: CGFloat, thick t: CGFloat, pad: CGFloat, vertical: Bool) -> SKTexture {
        let size = vertical ? CGSize(width: t + pad * 2, height: length + pad * 2) : CGSize(width: length + pad * 2, height: t + pad * 2)
        return GameArt.texture("timetap-seg-\(vertical)-\(Int(length * 10))-\(Int(t * 10))", size: size) { ctx, r in
            let b = r.insetBy(dx: pad, dy: pad)
            let path = CGMutablePath()
            let e = t / 2
            if vertical {
                path.move(to: CGPoint(x: b.midX, y: b.minY))
                path.addLine(to: CGPoint(x: b.maxX, y: b.minY + e))
                path.addLine(to: CGPoint(x: b.maxX, y: b.maxY - e))
                path.addLine(to: CGPoint(x: b.midX, y: b.maxY))
                path.addLine(to: CGPoint(x: b.minX, y: b.maxY - e))
                path.addLine(to: CGPoint(x: b.minX, y: b.minY + e))
            } else {
                path.move(to: CGPoint(x: b.minX, y: b.midY))
                path.addLine(to: CGPoint(x: b.minX + e, y: b.minY))
                path.addLine(to: CGPoint(x: b.maxX - e, y: b.minY))
                path.addLine(to: CGPoint(x: b.maxX, y: b.midY))
                path.addLine(to: CGPoint(x: b.maxX - e, y: b.maxY))
                path.addLine(to: CGPoint(x: b.minX + e, y: b.maxY))
            }
            path.closeSubpath()
            ctx.setShadow(offset: .zero, blur: pad * 0.9, color: UIColor(white: 1, alpha: 0.7).cgColor)
            ctx.addPath(path)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillPath()
        }
    }

    /// One character per slot (digits, "-", " "); longer strings keep the last `slots` characters.
    func setText(_ text: String) {
        var chars = Array(text.suffix(slots))
        while chars.count < slots { chars.insert(" ", at: 0) }
        for (i, ch) in chars.enumerated() {
            let on = Set(Self.map[ch] ?? [])
            for k in 0..<7 { lit[i][k] = on.contains(k) }
        }
        recolor()
    }

    /// Hundredths -> "12.34" layout (needs 4 slots with the dot after slot 1). nil = all ghost.
    func setHundredths(_ v: Int?) {
        guard let v else { setText(String(repeating: " ", count: slots)); dot.alpha = 0.08; return }
        let c = min(max(v, 0), 9999)
        var s = String(c)
        while s.count < 3 { s = "0" + s }
        setText(s)
    }

    /// "-.--" style placeholder.
    func setDashes() {
        setText(String(repeating: "-", count: max(1, slots - 1)))
    }

    private func recolor() {
        var leading = hidesBlankLead
        for i in 0..<segs.count {
            if leading, lit[i].contains(true) { leading = false }
            for k in 0..<7 {
                let s = segs[i][k]
                s.color = lit[i][k] ? litColor : UIColor.white
                s.alpha = lit[i][k] ? 1 : (leading ? 0 : 0.06)
            }
        }
        dot.color = litColor
        dot.alpha = dotAfter == nil ? 0 : 1
    }
}
