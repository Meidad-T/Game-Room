import UIKit
import SpriteKit

/// Toasts, the color picker (glass card with 4 big color buttons) and the winner banner with standings.
extension PileUpStage {
    // MARK: Toasts

    func enqueueToast(_ text: String) {
        guard !text.isEmpty else { return }
        toastQueue.append(text)
        if toastQueue.count > 3 { toastQueue.removeFirst(toastQueue.count - 3) }
        if !toastShowing { showNextToast() }
    }

    private func showNextToast() {
        guard !toastQueue.isEmpty, let L = layout else { toastShowing = false; return }
        toastShowing = true
        let text = toastQueue.removeFirst()
        let p = PileUpArt.pal
        let t = PileUpArt.pill(text, height: 30, fill: p.glass, textColor: p.text, weight: .semibold, key: "toast")
        let node = SKSpriteNode(texture: t, size: t.size())
        let maxW = L.area.width - 24
        if node.size.width > maxW { node.setScale(maxW / node.size.width) }
        let s = node.xScale
        node.position = CGPoint(x: L.area.midX, y: L.toastY)
        node.zPosition = 20
        node.alpha = 0
        uiLayer.addChild(node)
        let hold: TimeInterval = demo != nil ? 600 : toastQueue.isEmpty ? 1.8 : 1.0
        node.run(.sequence([.group([.fadeIn(withDuration: 0.18),
                                    .sequence([.scale(to: s * 0.9, duration: 0), Motion.springScale(to: s, duration: 0.4)])]),
                            .wait(forDuration: hold), .fadeOut(withDuration: 0.22), .removeFromParent(),
                            .run { [weak self] in self?.showNextToast() }]))
    }

    // MARK: Color picker

    /// `card` = a wild from my hand (one play move with the color); nil = the color for a drawn wild (pickColor).
    func openPicker(card: Int?, cancellable: Bool, s: PileUpState) {
        closePicker()
        guard let L = layout else { return }
        pickerCard = card
        pickerCancellable = cancellable
        let p = PileUpArt.pal
        let root = SKNode()
        root.zPosition = 100
        let scrim = SKSpriteNode(color: UIColor(white: 0, alpha: Theme.isDay ? 0.14 : 0.36), size: size)
        scrim.anchorPoint = .zero
        scrim.zPosition = 0
        root.addChild(scrim)
        let w = min(L.area.width - 28, 344)
        let bd = min(68, (w - 40) / 4 - 12)
        let h = bd + (cancellable ? 128 : 104)
        let glass = SKSpriteNode(texture: Self.panel(CGSize(width: w, height: h)))
        glass.name = "pickerGlass"
        glass.zPosition = 1
        glass.position = CGPoint(x: L.area.midX, y: min(L.center.y + 8, L.arcBottom - h / 2))
        root.addChild(glass)
        let kind = (card ?? s.pick).flatMap { PileUpCards.card($0)?.kind }
        let title = SKLabelNode()
        title.attributedText = NSAttributedString(string: "Pick a color", attributes: [
            .font: UIFont.systemFont(ofSize: 18, weight: .bold), .foregroundColor: p.text])
        title.verticalAlignmentMode = .center
        title.position = CGPoint(x: 0, y: h / 2 - 28)
        title.zPosition = max(title.zPosition, 1)
        glass.addChild(title)
        let sub: String
        switch kind {
        case .dump?: sub = card == nil ? "You drew a Dump · then dump that color" : "Then dump every card of that color"
        case .wildDraw?: sub = card == nil ? "You drew a +8" : s.stack > 0 ? "Adds 8 to the stack" : "Starts a +8 stack"
        default: sub = card == nil ? "You drew a Wild" : "Everyone plays to this color"
        }
        let subtitle = SKLabelNode()
        subtitle.attributedText = NSAttributedString(string: sub, attributes: [
            .font: UIFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: p.textDim])
        subtitle.verticalAlignmentMode = .center
        subtitle.position = CGPoint(x: 0, y: h / 2 - 50)
        subtitle.zPosition = max(subtitle.zPosition, 1)
        glass.addChild(subtitle)
        let spacing = (w - 32) / 4
        let by = h / 2 - 66 - bd / 2
        for c in 0..<4 {
            let b = SKSpriteNode(texture: PileUpArt.colorButton(c, diameter: bd))
            b.name = "pick\(c)"
            b.position = CGPoint(x: -w / 2 + 16 + spacing * (CGFloat(c) + 0.5), y: by)
            b.zPosition = max(b.zPosition, 1)
            glass.addChild(b)
            let l = SKLabelNode()
            l.attributedText = NSAttributedString(string: PileUpArt.colorNames[c], attributes: [
                .font: UIFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: p.textDim])
            l.verticalAlignmentMode = .center
            l.position = CGPoint(x: b.position.x, y: by - bd / 2 - 11)
            l.zPosition = max(l.zPosition, 1)
            glass.addChild(l)
        }
        if cancellable {
            let cancel = SKLabelNode()
            cancel.attributedText = NSAttributedString(string: "Cancel", attributes: [
                .font: UIFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: p.textDim])
            cancel.verticalAlignmentMode = .center
            cancel.name = "pickCancel"
            cancel.position = CGPoint(x: 0, y: -h / 2 + 20)
            cancel.zPosition = max(cancel.zPosition, 1)
            glass.addChild(cancel)
        }
        root.alpha = 0
        uiLayer.addChild(root)
        root.run(.fadeIn(withDuration: 0.16))
        if !UIAccessibility.isReduceMotionEnabled {
            glass.setScale(0.92)
            glass.run(Motion.springScale(to: 1, duration: 0.45, damping: 0.7))
        }
        picker = root
    }

    /// A near-opaque glass panel (readable over the busy table): dusk ink / daylight white, hairline edge, soft shade.
    static func panel(_ size: CGSize, radius: CGFloat = 26) -> SKTexture {
        let pad: CGFloat = 18
        let full = CGSize(width: size.width + pad * 2, height: size.height + pad * 2)
        return GameArt.texture("pileup-panel-\(Int(radius))", size: full) { ctx, rect in
            let r = rect.insetBy(dx: pad, dy: pad)
            let path = UIBezierPath(roundedRect: r, cornerRadius: radius).cgPath
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 18,
                          color: UIColor(white: 0, alpha: Theme.isDay ? 0.14 : 0.45).cgColor)
            ctx.addPath(path)
            ctx.setFillColor((Theme.isDay ? UIColor(white: 1, alpha: 0.97) : UIColor(hex: 0x1D1A3C, alpha: 0.96)).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.addPath(path)
            ctx.setStrokeColor(PileUpArt.pal.glassEdge.cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }

    func closePicker() {
        guard let p = picker else { return }
        picker = nil
        pickerCard = nil
        p.run(.sequence([.fadeOut(withDuration: 0.12), .removeFromParent()]))
    }

    func pickerTap(_ p: CGPoint) {
        guard let root = picker, let glass = root.childNode(withName: "pickerGlass") else { return }
        let names = nodes(at: p).compactMap(\.name)
        if let n = names.first(where: { $0.hasPrefix("pick") && $0.count == 5 }), let c = Int(n.dropFirst(4)) {
            hapticSelection()
            let card = pickerCard
            closePicker()
            guard demo == nil else { return }
            if let id = card { submit(.play(id, color: c)) } else { submit(.pickColor(c)) }
            return
        }
        if pickerCancellable && (names.contains("pickCancel") || !glass.frame.contains(p)) { closePicker() }
    }

    // MARK: Winner banner + standings

    func renderBanner(_ s: PileUpState, animated: Bool) {
        guard let w = s.winner, let L = layout else {
            banner?.removeFromParent()
            banner = nil
            bannerKey = ""
            centerLayer.alpha = 1
            return
        }
        let key = "\(w)|\(s.actions)|\(s.seats)"
        guard key != bannerKey else { return }
        bannerKey = key
        banner?.removeFromParent()
        centerLayer.alpha = 0.25
        let p = PileUpArt.pal
        let order = (0..<s.seats).sorted { a, b in
            func rank(_ x: Seat) -> (Int, Int, Int) { (x == w ? 0 : s.removed[x] ? 2 : 1, s.hands[x].count, x) }
            return rank(a) < rank(b)
        }
        // The host's result card (title, a wrapped score line, buttons) covers the bottom: keep the banner above it.
        let reserve: CGFloat = s.seats <= 3 ? 215 : s.seats <= 5 ? 240 : 262
        let lo = L.area.minY + reserve, hi = L.arcBottom + 6
        let cols = s.seats >= 5 ? 2 : 1
        let rows = (s.seats + cols - 1) / cols
        let bw = min(L.area.width - 24, cols == 2 ? 356 : 330)
        var rowH: CGFloat = 26
        let head: CGFloat = 104
        if head + rowH * CGFloat(rows) + 14 > hi - lo { rowH = max(19, (hi - lo - head - 14) / CGFloat(rows)) }
        let bh = head + rowH * CGFloat(rows) + 14
        let root = SKNode()
        root.zPosition = 40
        root.position = CGPoint(x: L.area.midX, y: min(hi + 10 - bh / 2, max(lo + bh / 2, (lo + hi) / 2)))
        let glass = SKSpriteNode(texture: Self.panel(CGSize(width: bw, height: bh)))
        root.addChild(glass)
        let top = bh / 2
        // Winner chip.
        let d: CGFloat = 50
        let ring = SKSpriteNode(texture: PileUpArt.chipRing(diameter: d, color: p.gold, active: true))
        ring.size = CGSize(width: PileUpArt.chipTextureSide(d), height: PileUpArt.chipTextureSide(d))
        ring.position = CGPoint(x: 0, y: top - 34)
        ring.zPosition += 2
        root.addChild(ring)
        if let t = avatarTexture(w, d * 0.84) {
            let a = SKSpriteNode(texture: t, size: CGSize(width: d * 0.84, height: d * 0.84))
            a.position = ring.position
            a.zPosition = 1
            a.zPosition += 2
            root.addChild(a)
        } else {
            let l = SKLabelNode(fontNamed: Theme.skFontName(.bold))
            l.text = String(name(w).prefix(1)).uppercased()
            l.fontSize = 20
            l.fontColor = color(for: w)
            l.verticalAlignmentMode = .center
            l.position = ring.position
            l.zPosition = 1
            l.zPosition += 2
            root.addChild(l)
        }
        let title = SKLabelNode()
        title.attributedText = NSAttributedString(string: w == localSeat ? "You won!" : "\(name(w)) won", attributes: [
            .font: UIFont.systemFont(ofSize: 22, weight: .heavy), .foregroundColor: p.text])
        title.verticalAlignmentMode = .center
        title.position = CGPoint(x: 0, y: top - 74)
        title.zPosition += 2
        root.addChild(title)
        let sub = SKLabelNode()
        sub.attributedText = NSAttributedString(string: s.hands[w].isEmpty ? "Out of cards"
                                                       : s.activeSeats.count == 1 ? "Last player standing"
                                                       : "Fewest cards after \(PileUpEngine.maxActions) plays", attributes: [
            .font: UIFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: p.textDim])
        sub.verticalAlignmentMode = .center
        sub.position = CGPoint(x: 0, y: top - 93)
        sub.zPosition += 2
        root.addChild(sub)
        let fs: CGFloat = rowH < 23 || cols == 2 ? 13 : 14
        let cw = bw / CGFloat(cols)
        for (i, seat) in order.enumerated() {
            // Column-major: ranks read down the first column, then the second.
            let x0 = -bw / 2 + CGFloat(i / rows) * cw
            let y = top - head - rowH * (CGFloat(i % rows) + 0.5)
            let dot = SKShapeNode(circleOfRadius: 4)
            dot.fillColor = color(for: seat)
            dot.lineWidth = 0
            dot.position = CGPoint(x: x0 + (cols == 2 ? 18 : 24), y: y)
            dot.zPosition += 2
            root.addChild(dot)
            let n = SKLabelNode()
            n.attributedText = NSAttributedString(string: PileUpSeatChip.truncate(name(seat), width: cw * (cols == 2 ? 0.5 : 0.55), size: fs), attributes: [
                .font: UIFont.systemFont(ofSize: fs, weight: seat == w ? .bold : .semibold), .foregroundColor: p.text])
            n.horizontalAlignmentMode = .left
            n.verticalAlignmentMode = .center
            n.position = CGPoint(x: x0 + (cols == 2 ? 29 : 36), y: y)
            n.zPosition += 2
            root.addChild(n)
            let score = seat == w ? "Out!" : s.removed[seat] ? "Removed" : s.hands[seat].count == 1 ? "1 card" : "\(s.hands[seat].count) cards"
            let r = SKLabelNode()
            r.attributedText = NSAttributedString(string: score, attributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: fs, weight: .semibold),
                .foregroundColor: seat == w ? p.gold : p.textDim])
            r.horizontalAlignmentMode = .right
            r.verticalAlignmentMode = .center
            r.position = CGPoint(x: x0 + cw - (cols == 2 ? 14 : 20), y: y)
            r.zPosition += 2
            root.addChild(r)
        }
        uiLayer.addChild(root)
        banner = root
        if animated { root.alpha = 0; root.run(Motion.popIn(duration: 0.5)) }
    }
}
