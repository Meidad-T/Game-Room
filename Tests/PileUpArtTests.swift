import XCTest
import SpriteKit
@testable import GameRoomLab

/// Pile Up art kit: every face renders at the right size in both looks; contact sheets for review go to
/// re/shots/pileup_art_*.png (cards, icon, Dump fill filmstrip, chrome + a mock table).
final class PileUpArtTests: XCTestCase {
    private let looks: [ThemeMode] = [.dusk, .daylight]

    private func save(_ img: UIImage, _ name: String) {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("re/shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? img.pngData()?.write(to: dir.appendingPathComponent(name))
    }

    private func cardImage(_ face: PileUpFace?, width: CGFloat) -> UIImage {
        GameArt.image(size: PileUpArt.cardSize(width), scale: 2) { ctx, rect in
            if let face { PileUpArt.drawFace(ctx, rect, face) } else { PileUpArt.drawBack(ctx, rect) }
        }
    }

    func testDeckFacesAreDistinctAndComplete() {
        let faces = PileUpFace.allPrinted
        XCTAssertEqual(faces.count, 63)
        XCTAssertEqual(Set(faces.map(\.key)).count, faces.count, "texture keys must be unique")
        XCTAssertEqual(PileUpArt.cardSize(60), CGSize(width: 60, height: 85))
        for p in [PileUpArt.Pal.dusk, PileUpArt.Pal.day] {
            XCTAssertEqual(p.card.count, 4); XCTAssertEqual(p.tint.count, 4); XCTAssertEqual(p.deep.count, 4)
        }
    }

    @MainActor func testCardContactSheet() {
        let w: CGFloat = 64, gap: CGFloat = 10, size = PileUpArt.cardSize(w)
        let extras: [PileUpFace?] = [.wild(chosen: nil), .wild(chosen: 0), .wildDraw(chosen: nil), .wildDraw(chosen: 3),
                                     .dump(filled: nil), .dump(filled: 0), .dump(filled: 1), .dump(filled: 2), .dump(filled: 3), nil]
        let cols = 15, rows = 5
        let half = CGSize(width: CGFloat(cols) * (size.width + gap) + gap, height: CGFloat(rows) * (size.height + gap) + gap)
        let sheet = GameArt.image(size: CGSize(width: half.width, height: half.height * 2), scale: 2) { ctx, _ in
            for (li, look) in looks.enumerated() {
                Theme.withMode(look) {
                    let area = CGRect(x: 0, y: CGFloat(li) * half.height, width: half.width, height: half.height)
                    ctx.saveGState()
                    ctx.translateBy(x: 0, y: area.minY)
                    PileUpArt.drawTable(ctx, CGRect(origin: .zero, size: half),
                                        felt: CGRect(x: -half.width * 0.1, y: -half.height * 0.3, width: half.width * 1.2, height: half.height * 1.6))
                    ctx.restoreGState()
                    var faces: [PileUpFace?] = PileUpFace.allPrinted.prefix(60).map { $0 }
                    faces += extras
                    for (i, f) in faces.enumerated() {
                        let img = cardImage(f, width: w)
                        XCTAssertEqual(img.size, size)
                        let tex = f.map { PileUpArt.face($0, width: w) } ?? PileUpArt.back(width: w)
                        XCTAssertEqual(tex.size(), size)
                        let o = CGPoint(x: gap + CGFloat(i % cols) * (size.width + gap),
                                        y: area.minY + gap + CGFloat(i / cols) * (size.height + gap))
                        img.draw(at: o)
                    }
                }
            }
        }
        save(sheet, "pileup_art_cards.png")
    }

    @MainActor func testIconReadsAtSmallSizes() {
        let sides: [CGFloat] = [180, 72, 60]
        let sheet = GameArt.image(size: CGSize(width: 180 + 72 + 60 + 48, height: 204), scale: 2) { ctx, rect in
            ctx.setFillColor(UIColor(white: 0.08, alpha: 1).cgColor)
            ctx.fill(rect)
            var x: CGFloat = 12
            for s in sides {
                let img = GameArt.image(size: CGSize(width: s, height: s)) { c, r in
                    c.addPath(UIBezierPath(roundedRect: r, cornerRadius: s * 0.23).cgPath)
                    c.clip()
                    PileUpIcon.drawIcon(in: c, rect: r)
                }
                XCTAssertEqual(img.size, CGSize(width: s, height: s))
                img.draw(at: CGPoint(x: x, y: 12))
                x += s + 12
            }
        }
        save(sheet, "pileup_art_icon.png")
    }

    @MainActor func testDumpFillFilmstrip() {
        let w: CGFloat = 90, size = PileUpArt.cardSize(w), gap: CGFloat = 14
        let steps: [Double] = [0, 0.25, 0.5, 0.75, 1]
        let rows: [(ThemeMode, Int)] = [(.dusk, 0), (.dusk, 3), (.daylight, 1), (.daylight, 2)]
        let sheet = GameArt.image(size: CGSize(width: CGFloat(steps.count) * (size.width + gap) + gap,
                                               height: CGFloat(rows.count) * (size.height + gap) + gap), scale: 2) { ctx, rect in
            for (ri, row) in rows.enumerated() {
                Theme.withMode(row.0) {
                    let band = CGRect(x: 0, y: CGFloat(ri) * (size.height + gap), width: rect.width, height: size.height + gap * 2)
                    ctx.setFillColor(PileUpArt.pal.feltCenter.cgColor)
                    ctx.fill(band)
                    for (si, st) in steps.enumerated() {
                        let r = CGRect(x: gap + CGFloat(si) * (size.width + gap), y: gap + CGFloat(ri) * (size.height + gap),
                                       width: size.width, height: size.height)
                        PileUpDumpFill.drawFrame(ctx, rect: r, color: row.1, at: st * PileUpDumpFill.duration)
                    }
                }
            }
        }
        XCTAssertGreaterThan(sheet.size.width, 0)
        // The timeline: liquid starts empty, is full by 62 %, shimmer/sparkles only after the fill passes half.
        XCTAssertEqual(PileUpDumpFill.pose(at: 0).progress, 0, accuracy: 1e-6)
        XCTAssertEqual(PileUpDumpFill.pose(at: PileUpDumpFill.duration * 0.62).progress, 1, accuracy: 1e-6)
        XCTAssertNil(PileUpDumpFill.pose(at: 0.2).shimmer)
        XCTAssertNotNil(PileUpDumpFill.pose(at: PileUpDumpFill.duration * 0.7).shimmer)
        // Node smoke test: the overlay poses and the fill ends on the filled face.
        let card = PileUpCardNode(face: .dump(filled: nil), width: w)
        let fill = PileUpDumpFill(cardWidth: w, color: 2)
        card.body.addChild(fill)
        fill.setPose(progress: 0.5, phase: 1, shimmer: 0.5)
        XCTAssertEqual(fill.cardSize, size)
        save(sheet, "pileup_art_dumpfill.png")
        // Real SpriteKit frames (if this host can render offscreen): grey, mid-fill, shimmer, dimmed, lifted, back.
        if let sk = renderNodes(width: w) { save(sk, "pileup_art_sknodes.png") }
    }

    /// Renders PileUpCardNode states with an offscreen SKView (nil if the test host can't render).
    @MainActor private func renderNodes(width w: CGFloat) -> UIImage? {
        let size = PileUpArt.cardSize(w), gap: CGFloat = 24
        let states = 6
        let sceneSize = CGSize(width: CGFloat(states) * (size.width + gap) + gap, height: size.height * 1.5 + gap * 2)
        let view = SKView(frame: CGRect(origin: .zero, size: sceneSize))
        let scene = SKScene(size: sceneSize)
        scene.backgroundColor = Theme.withMode(.dusk) { PileUpArt.pal.feltCenter }
        view.presentScene(scene)
        return Theme.withMode(.dusk) {
            for i in 0..<states {
                let card = PileUpCardNode(face: i < 3 ? .dump(filled: nil) : .number(7, color: 3), faceUp: i != 5, width: w)
                card.position = CGPoint(x: gap + size.width / 2 + CGFloat(i) * (size.width + gap), y: sceneSize.height / 2 - size.height * 0.1)
                scene.addChild(card)
                if i == 1 || i == 2 {
                    let f = PileUpDumpFill(cardWidth: w, color: i == 1 ? 1 : 2)
                    card.body.addChild(f)
                    let p = PileUpDumpFill.pose(at: PileUpDumpFill.duration * (i == 1 ? 0.3 : 0.7))
                    f.setPose(progress: p.progress, phase: p.phase, shimmer: p.shimmer)
                }
                if i == 3 { card.setDimmed(true, animated: false) }
                if i == 4 { card.setLifted(true, animated: false) }
            }
            guard let tex = view.texture(from: scene) else { return nil }
            let cg = tex.cgImage()
            return UIImage(cgImage: cg)
        }
    }

    @MainActor func testChromeAndTableSheet() {
        let phone = CGSize(width: 390, height: 844), gap: CGFloat = 16
        let sheet = GameArt.image(size: CGSize(width: phone.width * 2 + gap * 3, height: phone.height + gap * 2), scale: 2) { ctx, rect in
            ctx.setFillColor(UIColor(white: 0.5, alpha: 1).cgColor)
            ctx.fill(rect)
            for (li, look) in looks.enumerated() {
                Theme.withMode(look) {
                    ctx.saveGState()
                    let o = CGPoint(x: gap + CGFloat(li) * (phone.width + gap), y: gap)
                    ctx.translateBy(x: o.x, y: o.y)
                    ctx.clip(to: CGRect(origin: .zero, size: phone))
                    mockTable(ctx, phone)
                    ctx.restoreGState()
                }
            }
        }
        save(sheet, "pileup_art_chrome.png")
    }

    /// A static mock of the table layout using the kit's textures (for review only; the stage owns real layout).
    private func mockTable(_ ctx: CGContext, _ size: CGSize) {
        let felt = PileUpArt.defaultFelt(size)
        PileUpArt.drawTable(ctx, CGRect(origin: .zero, size: size), felt: felt)
        func draw(_ t: SKTexture, center c: CGPoint, scale: CGFloat = 1) {
            let img = UIImage(cgImage: t.cgImage())
            let s = CGSize(width: t.size().width * scale, height: t.size().height * scale)
            XCTAssertGreaterThan(s.width, 0)
            img.draw(in: CGRect(x: c.x - s.width / 2, y: c.y - s.height / 2, width: s.width, height: s.height))
        }
        func text(_ s: String, _ c: CGPoint, _ size: CGFloat, _ color: UIColor) {
            GameArt.drawText(s, font: Theme.pro(size, .semibold), color: color, center: c, in: ctx, shadow: false)
        }
        // Opponents on an arc along the felt's top edge.
        let names = ["Dana", "Sam", "Lee", "Ari", "Noa"]
        let d: CGFloat = 46
        for (i, n) in names.enumerated() {
            let a = CGFloat.pi * (0.82 - 0.64 * CGFloat(i) / CGFloat(names.count - 1))
            let c = CGPoint(x: size.width / 2 + cos(a) * size.width * 0.42, y: felt.minY + 40 - sin(a) * 52)
            let col = Theme.seatColor(i + 1)
            draw(PileUpArt.chipRing(diameter: d, color: col, active: i == 1), center: c)
            ctx.setFillColor(col.withAlphaComponent(0.5).cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - d * 0.36, y: c.y - d * 0.36, width: d * 0.72, height: d * 0.72))
            if i == 1 {
                let arc = PileUpArt.timerArc(radius: d * 0.6, fraction: 0.62)
                var t = CGAffineTransform(translationX: c.x, y: c.y).scaledBy(x: 1, y: -1)
                ctx.addPath(arc.copy(using: &t)!)
                ctx.setStrokeColor(PileUpArt.timerColor(0.62).cgColor)
                ctx.setLineWidth(3.5)
                ctx.setLineCap(.round)
                ctx.strokePath()
            }
            text(n, CGPoint(x: c.x, y: c.y + d * 0.72), 12, PileUpArt.pal.textDim)
            draw(PileUpArt.countBadge([5, 3, 1, 7, 2][i], height: 20), center: CGPoint(x: c.x + d * 0.42, y: c.y - d * 0.36))
            if i == 2 { draw(PileUpArt.lastCardBadge(height: 16), center: CGPoint(x: c.x, y: c.y + d * 1.08)) }
            if i == 3 { draw(PileUpArt.strikeDots(2, dot: 5), center: CGPoint(x: c.x, y: c.y + d * 1.02)) }
            if i == 4 { draw(PileUpArt.removedBadge(height: 16), center: CGPoint(x: c.x, y: c.y + d * 1.08)) }
        }
        // Center: zone, direction arrows, draw pile, discard pile with a color ring and the stack badge.
        let zc = CGPoint(x: felt.midX, y: felt.midY)
        draw(PileUpArt.directionArrows(radius: PileUpArt.zoneRadius(size) * 0.88, lineWidth: 4), center: zc)
        let cw: CGFloat = 78, cs = PileUpArt.cardSize(cw)
        let deck = CGPoint(x: zc.x - cw * 0.72, y: zc.y)
        for k in 0..<3 {
            draw(PileUpArt.shadow(width: cw), center: CGPoint(x: deck.x, y: deck.y + 3 - CGFloat(k) * 2))
            draw(PileUpArt.back(width: cw), center: CGPoint(x: deck.x, y: deck.y - CGFloat(k) * 2))
        }
        let pile = CGPoint(x: zc.x + cw * 0.72, y: zc.y)
        draw(PileUpArt.colorRing(2, radius: cs.height * 0.6, lineWidth: 3), center: pile)
        for (k, f) in [PileUpFace.number(3, color: 1), .skip(color: 2), .draw(4, color: 2)].enumerated() {
            ctx.saveGState()
            ctx.translateBy(x: pile.x, y: pile.y)
            ctx.rotate(by: [-0.2, 0.14, 0.03][k])
            draw(PileUpArt.shadow(width: cw), center: CGPoint(x: 0, y: 3))
            draw(PileUpArt.face(f, width: cw), center: .zero)
            ctx.restoreGState()
        }
        draw(PileUpArt.stackBadge(12, height: 30), center: CGPoint(x: pile.x + cw * 0.5, y: pile.y - cs.height * 0.55))
        // Hand fan at the bottom: a 25 s bar, the Done capsule, playable cards lifted, others dimmed.
        let hand: [(PileUpFace, Bool)] = [(.number(2, color: 0), false), (.draw(2, color: 3), true), (.number(9, color: 2), false),
                                         (.reverse(color: 1), false), (.wildDraw(chosen: nil), true), (.dump(filled: nil), false),
                                         (.draw(6, color: 0), true)]
        let hw: CGFloat = 74, hs = PileUpArt.cardSize(hw)
        let baseY = size.height - hs.height * 0.62
        let barY = baseY - hs.height * 0.8
        var bar = CGAffineTransform(translationX: size.width / 2, y: barY).scaledBy(x: 1, y: -1)
        ctx.addPath(PileUpArt.timerBar(width: size.width * 0.6, height: 5, fraction: 1).copy(using: &bar)!)
        ctx.setFillColor(PileUpArt.pal.textDim.withAlphaComponent(0.15).cgColor)
        ctx.fillPath()
        ctx.addPath(PileUpArt.timerBar(width: size.width * 0.6, height: 5, fraction: 0.7).copy(using: &bar)!)
        ctx.setFillColor(PileUpArt.timerColor(0.7).cgColor)
        ctx.fillPath()
        draw(PileUpArt.doneCapsule(height: 36), center: CGPoint(x: size.width / 2, y: barY - 34))
        for (i, h) in hand.enumerated() {
            let k = CGFloat(i) - CGFloat(hand.count - 1) / 2
            ctx.saveGState()
            ctx.translateBy(x: size.width / 2 + k * hw * 0.62, y: baseY + abs(k) * abs(k) * 2.2 - (h.1 ? hs.height * 0.12 : 0))
            ctx.rotate(by: k * 0.07)
            draw(PileUpArt.shadow(width: hw), center: CGPoint(x: 0, y: 3))
            draw(PileUpArt.face(h.0, width: hw), center: .zero)
            if !h.1 {
                ctx.addPath(PileUpArt.cardPath(CGRect(x: -hs.width / 2, y: -hs.height / 2, width: hs.width, height: hs.height)))
                ctx.setFillColor(PileUpArt.pal.dim.withAlphaComponent(PileUpArt.pal.dimAmount).cgColor)
                ctx.fillPath()
            }
            ctx.restoreGState()
        }
        // Color picker (glass card with 4 big buttons), shown floating over the left side for review.
        let gs = CGSize(width: 250, height: 84)
        let gc = CGPoint(x: size.width / 2, y: zc.y + 178)
        draw(PileUpArt.glassCard(size: gs, radius: 26), center: gc)
        for c in 0..<4 {
            draw(PileUpArt.colorButton(c, diameter: 50), center: CGPoint(x: gc.x + (CGFloat(c) - 1.5) * 58, y: gc.y))
        }
    }
}
