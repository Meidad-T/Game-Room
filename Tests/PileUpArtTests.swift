import XCTest
import SpriteKit
@testable import GameRoomLab

/// Pile Up art kit + table geometry: every face renders at the right size in both looks, the layout keeps seats, piles
/// and the hand apart for 2–8 seats on a big phone and an SE in Messages; contact sheets for review go to
/// re/shots/pileup_art_*.png (cards, icon, Dump fill filmstrip, a mock table drawn from the real layout).
final class PileUpArtTests: XCTestCase {
    private let looks: [ThemeMode] = [.dusk, .daylight]

    private func save(_ img: UIImage, _ name: String) {
        let dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("re/shots", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? img.pngData()?.write(to: dir.appendingPathComponent(name))
    }

    private func cardImage(_ face: PileUpFace?, width: CGFloat, grey: Bool = false) -> UIImage {
        GameArt.image(size: PileUpArt.cardSize(width), scale: 2) { ctx, rect in
            if let face { PileUpArt.drawFace(ctx, rect, face, grey: grey) } else { PileUpArt.drawBack(ctx, rect) }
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
        XCTAssertEqual(PileUpArt.chipTextureSize(40).width, 40 + PileUpArt.chipPad(40) * 2)
        XCTAssertNotNil(PileUpArt.noiseTile)
    }

    /// Seats on the rail, piles in the middle, the hand in rows below them: nothing overlaps or leaves the screen.
    func testTableLayoutFitsEverySeatCount() {
        let screens: [(CGSize, CGRect)] = [
            (CGSize(width: 402, height: 874), CGRect(x: 0, y: 34, width: 402, height: 874 - 34 - 62)),   // iPhone 17 Pro
            (CGSize(width: 375, height: 667), CGRect(x: 0, y: 0, width: 375, height: 667 - 70)),         // SE in Messages
        ]
        for (size, area) in screens {
            for seats in 2...8 {
                let L = PileUpTableLayout(size: size, area: area, seats: seats, me: 0)
                XCTAssertEqual(L.others.count, seats - 1)
                XCTAssertEqual(L.others.first, 1, "the next seat sits on my left")
                let plates = L.others.compactMap { L.seatGeo[$0]?.plate }
                XCTAssertEqual(plates.count, seats - 1)
                for (i, p) in plates.enumerated() {
                    XCTAssertGreaterThanOrEqual(p.x - L.plateD / 2, 0, "\(seats) seats: plate \(i) off the left edge")
                    XCTAssertLessThanOrEqual(p.x + L.plateD / 2, size.width, "\(seats) seats: plate \(i) off the right edge")
                    XCTAssertLessThanOrEqual(p.y + L.plateD / 2, area.maxY, "\(seats) seats: plate \(i) under the top inset")
                    let besidePiles = p.y - L.plateD / 2 < L.center.y + L.pileH / 2
                    if besidePiles {
                        let x0 = L.deck.x - L.pileW / 2, x1 = L.stackBase.x + L.chipD / 2
                        XCTAssertTrue(p.x + L.plateD / 2 < x0 || p.x - L.plateD / 2 > x1, "\(seats) seats: plate \(i) over the piles")
                    }
                    for q in plates[(i + 1)...] {
                        XCTAssertGreaterThanOrEqual(hypot(p.x - q.x, p.y - q.y), L.plateD + 4, "\(seats) seats: plates overlap")
                    }
                }
                // Center bigger than my cards, my cards bigger than theirs.
                XCTAssertGreaterThan(L.pileW, L.handW)
                XCTAssertGreaterThan(L.handW, L.fanW * 2)
                XCTAssertGreaterThan(L.promptY, L.timerY)
                XCTAssertLessThan(L.promptY + 8, L.center.y - L.pileH / 2)
                // The hand: one row for a normal hand, rows (never wider than the screen) for a big one, below the prompt.
                for n in [7, 12, 18, 27, 40] {
                    let h = L.hand(n)
                    XCTAssertEqual(h.points.count, n)
                    if n <= 7 { XCTAssertEqual(h.rows, 1, "\(seats) seats, \(n) cards") }
                    if n >= 27 { XCTAssertGreaterThanOrEqual(h.rows, 3) }
                    let w = L.handW * h.scale, ht = L.handH * h.scale
                    for p in h.points {
                        XCTAssertGreaterThanOrEqual(p.x - w / 2, area.minX - 0.5)
                        XCTAssertLessThanOrEqual(p.x + w / 2, area.maxX + 0.5)
                        XCTAssertLessThanOrEqual(p.y + ht / 2 + ht * 0.12, L.handTopLimit + 1, "\(seats) seats, \(n) cards: hand under the prompt")
                        XCTAssertGreaterThanOrEqual(p.y - ht / 2, area.minY)
                    }
                    if n <= 27 && size.width > 400 { XCTAssertEqual(h.scale, 1, accuracy: 0.001, "\(n) cards stay full size") }
                }
                // The arrow path is a closed, non-empty shape for any sweep.
                XCTAssertFalse(L.arrowPath(tail: 0.2, head: -1.2, width: 5).isEmpty)
                XCTAssertTrue(L.arrowPath(tail: 1, head: 1, width: 5).isEmpty)
            }
        }
    }

    @MainActor func testCardContactSheet() {
        let w: CGFloat = 64, gap: CGFloat = 10, size = PileUpArt.cardSize(w)
        let extras: [PileUpFace?] = [.wild(chosen: nil), .wild(chosen: 0), .wildDraw(chosen: nil), .wildDraw(chosen: 3),
                                     .dump(filled: nil), .dump(filled: 0), .dump(filled: 1), .dump(filled: 2), .dump(filled: 3), nil]
        let greys: [PileUpFace] = [.number(7, color: 0), .skip(color: 1), .draw(2, color: 2), .number(4, color: 3), .wild(chosen: nil)]
        let cols = 15, rows = 6
        let half = CGSize(width: CGFloat(cols) * (size.width + gap) + gap, height: CGFloat(rows) * (size.height + gap) + gap)
        let sheet = GameArt.image(size: CGSize(width: half.width, height: half.height * 2), scale: 2) { ctx, _ in
            for (li, look) in looks.enumerated() {
                Theme.withMode(look) {
                    let area = CGRect(x: 0, y: CGFloat(li) * half.height, width: half.width, height: half.height)
                    let spec = PileUpArt.TableSpec(outer: area.insetBy(dx: -60, dy: -60), radius: 40, rail: 18,
                                                   lamp: CGPoint(x: area.midX, y: area.midY))
                    ctx.saveGState()
                    ctx.clip(to: area)
                    PileUpArt.drawFelt(ctx, spec: spec)
                    ctx.restoreGState()
                    var faces: [(PileUpFace?, Bool)] = PileUpFace.allPrinted.prefix(60).map { ($0, false) }
                    faces += extras.map { ($0, false) }
                    faces += greys.map { ($0, true) }
                    for (i, f) in faces.enumerated() {
                        let img = cardImage(f.0, width: w, grey: f.1)
                        XCTAssertEqual(img.size, size)
                        let tex = f.0.map { PileUpArt.face($0, width: w, grey: f.1) } ?? PileUpArt.back(width: w)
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
                    ctx.setFillColor(PileUpArt.pal.feltMid.cgColor)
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
        // Real SpriteKit frames (if this host can render offscreen): grey, mid-fill, shimmer, dimmed, lifted, greyed, back.
        if let sk = renderNodes(width: w) { save(sk, "pileup_art_sknodes.png") }
    }

    /// Renders PileUpCardNode states with an offscreen SKView (nil if the test host can't render).
    @MainActor private func renderNodes(width w: CGFloat) -> UIImage? {
        let size = PileUpArt.cardSize(w), gap: CGFloat = 24
        let states = 7
        let sceneSize = CGSize(width: CGFloat(states) * (size.width + gap) + gap, height: size.height * 1.5 + gap * 2)
        let view = SKView(frame: CGRect(origin: .zero, size: sceneSize))
        let scene = SKScene(size: sceneSize)
        scene.backgroundColor = Theme.withMode(.dusk) { PileUpArt.pal.feltMid }
        view.presentScene(scene)
        return Theme.withMode(.dusk) {
            for i in 0..<states {
                let card = PileUpCardNode(face: i < 3 ? .dump(filled: nil) : .number(7, color: 3), faceUp: i != 6, width: w)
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
                if i == 5 { card.setGreyed(true, animated: false); XCTAssertTrue(card.isGreyed) }
            }
            guard let tex = view.texture(from: scene) else { return nil }
            return UIImage(cgImage: tex.cgImage())
        }
    }

    @MainActor func testChromeAndTableSheet() {
        let phone = CGSize(width: 402, height: 874), gap: CGFloat = 16
        let sheet = GameArt.image(size: CGSize(width: phone.width * 2 + gap * 3, height: phone.height + gap * 2), scale: 2) { ctx, rect in
            ctx.setFillColor(UIColor(white: 0.5, alpha: 1).cgColor)
            ctx.fill(rect)
            for (li, look) in looks.enumerated() {
                Theme.withMode(look) {
                    ctx.saveGState()
                    ctx.translateBy(x: gap + CGFloat(li) * (phone.width + gap), y: gap)
                    ctx.clip(to: CGRect(origin: .zero, size: phone))
                    mockTable(ctx, phone, seats: li == 0 ? 6 : 4)
                    ctx.restoreGState()
                }
            }
        }
        save(sheet, "pileup_art_chrome.png")
    }

    /// A static mock of the table drawn from the real layout with the kit's textures (for review; the stage owns
    /// the live nodes): seat plates + fans, deck, discard, color chip, stack tower, the turn arrow and a hand in rows.
    private func mockTable(_ ctx: CGContext, _ size: CGSize, seats: Int) {
        let area = CGRect(x: 0, y: 34, width: size.width, height: size.height - 34 - 62)
        let L = PileUpTableLayout(size: size, area: area, seats: seats, me: 0)
        PileUpArt.drawTable(ctx, CGRect(origin: .zero, size: size), spec: L.table)
        func ui(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: size.height - p.y) }
        func draw(_ t: SKTexture, at p: CGPoint, rotation: CGFloat = 0, scale: CGFloat = 1) {
            let img = UIImage(cgImage: t.cgImage())
            let s = CGSize(width: t.size().width * scale, height: t.size().height * scale)
            XCTAssertGreaterThan(s.width, 0)
            ctx.saveGState()
            let c = ui(p)
            ctx.translateBy(x: c.x, y: c.y)
            ctx.rotate(by: -rotation)
            img.draw(in: CGRect(x: -s.width / 2, y: -s.height / 2, width: s.width, height: s.height))
            ctx.restoreGState()
        }
        func text(_ s: String, _ p: CGPoint, _ size: CGFloat, _ color: UIColor) {
            GameArt.drawText(s, font: Theme.pro(size, .semibold), color: color, center: ui(p), in: ctx, shadow: true)
        }
        let p = PileUpArt.pal
        let counts = [5, 1, 9, 3, 13, 2, 7]
        for (i, seat) in L.others.enumerated() {
            guard let g = L.seatGeo[seat] else { continue }
            let n = counts[i % counts.count]
            let chip = PileUpSeatChip(seat: seat, geo: g, diameter: L.plateD, fanW: L.fanW, fanH: L.fanH)
            for k in 0..<min(n, 12) {
                let slot = chip.fanSlot(k, of: n)
                let local = CGPoint(x: slot.p.x * cos(g.facing) - slot.p.y * sin(g.facing),
                                    y: slot.p.x * sin(g.facing) + slot.p.y * cos(g.facing))
                draw(PileUpArt.back(width: L.fanW), at: CGPoint(x: g.plate.x + local.x, y: g.plate.y + local.y),
                     rotation: g.facing + slot.rot)
            }
            draw(PileUpArt.plate(diameter: L.plateD, rim: i == 1 ? p.lamp : p.plateRim), at: g.plate)
            ctx.setFillColor(Theme.seatColor(seat).withAlphaComponent(0.7).cgColor)
            let a = PileUpArt.plateAvatar(L.plateD), c = ui(g.plate)
            ctx.fillEllipse(in: CGRect(x: c.x - a / 2, y: c.y - a / 2, width: a, height: a))
            text("Player \(seat + 1)", CGPoint(x: g.plate.x + g.nameOffset.x, y: g.plate.y + g.nameOffset.y), 11, p.textDim)
        }
        // Center: deck block, discard, chips.
        draw(PileUpArt.deckEdges(width: L.pileW, layers: 4), at: CGPoint(x: L.deck.x, y: L.deck.y - 2 * PileUpArt.deckStep(L.pileW)))
        draw(PileUpArt.back(width: L.pileW), at: L.deck)
        for (k, f) in [PileUpFace.number(3, color: 1), .skip(color: 2), .wildDraw(chosen: 3)].enumerated() {
            let pose = PileUpLook.pilePose(k * 31 + 5, depth: 2 - k)
            draw(PileUpArt.shadow(width: L.pileW), at: CGPoint(x: L.discard.x + pose.dx, y: L.discard.y + pose.dy - 3), rotation: pose.rot)
            draw(PileUpArt.face(f, width: L.pileW), at: CGPoint(x: L.discard.x + pose.dx, y: L.discard.y + pose.dy), rotation: pose.rot)
        }
        let t = PileUpArt.chipThickness(L.chipD)
        draw(PileUpArt.chip(PileUpArt.color(3), diameter: L.chipD, glyph: 3), at: CGPoint(x: L.colorChip.x, y: L.colorChip.y - t / 2))
        for k in 0..<4 {
            draw(PileUpArt.chip(p.stack, diameter: L.chipD, shadow: k == 0),
                 at: CGPoint(x: L.stackBase.x, y: L.stackBase.y + CGFloat(k) * t - t / 2))
        }
        text("+8", CGPoint(x: L.stackBase.x, y: L.stackBase.y - L.chipD / 2 - t - 9), 16, .white)
        // The turn arrow resting at seat 2.
        let head = L.trackAngle(L.others[min(1, L.others.count - 1)], me: 0)
        var flip = CGAffineTransform(translationX: 0, y: size.height).scaledBy(x: 1, y: -1)
        if let path = L.arrowPath(tail: head + 0.5, head: head, width: 14).copy(using: &flip) {
            ctx.addPath(path); ctx.setFillColor(p.lamp.withAlphaComponent(0.14).cgColor); ctx.fillPath()
        }
        if let path = L.arrowPath(tail: head + 0.5, head: head, width: 5).copy(using: &flip) {
            ctx.addPath(path); ctx.setFillColor(p.lamp.withAlphaComponent(0.72).cgColor); ctx.fillPath()
        }
        text("Player 3's turn", CGPoint(x: L.area.midX, y: L.promptY), 14, p.textDim)
        // Hand: 12 cards in two rows.
        let hand: [PileUpFace] = [.number(2, color: 0), .number(5, color: 0), .skip(color: 0), .number(1, color: 1), .number(7, color: 1),
                                  .draw(2, color: 1), .number(0, color: 2), .number(9, color: 2), .reverse(color: 2),
                                  .number(4, color: 3), .draw(4, color: 3), .wild(chosen: nil)]
        let slots = L.hand(hand.count)
        for (i, f) in hand.enumerated() {
            draw(PileUpArt.shadow(width: L.handW), at: CGPoint(x: slots.points[i].x, y: slots.points[i].y - 3), rotation: slots.rotations[i])
            draw(PileUpArt.face(f, width: L.handW), at: slots.points[i], rotation: slots.rotations[i], scale: slots.scale)
        }
        draw(PileUpArt.pointer(width: 28, color: p.pillFill), at: CGPoint(x: L.deck.x, y: L.deck.y + L.pileH / 2 + 22))
        draw(PileUpArt.doneCapsule(height: 34), at: CGPoint(x: L.area.midX, y: L.doneY))
    }
}
