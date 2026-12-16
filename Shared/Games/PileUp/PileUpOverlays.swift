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
        node.zPosition = 5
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
        root.zPosition = 60
        let scrim = SKSpriteNode(color: UIColor(white: 0, alpha: Theme.isDay ? 0.14 : 0.36), size: size)
        scrim.anchorPoint = .zero
        root.addChild(scrim)
        let w = min(L.area.width - 28, 344)
        let bd = min(68, (w - 40) / 4 - 12)
        let h = bd + (cancellable ? 128 : 104)
        let glass = SKSpriteNode(texture: PileUpArt.glassCard(size: CGSize(width: w, height: h), radius: 26))
        glass.name = "pickerGlass"
        glass.position = CGPoint(x: L.area.midX, y: min(L.center.y + 8, L.arcBottom - h / 2))
        root.addChild(glass)
        let kind = (card ?? s.pick).flatMap { PileUpCards.card($0)?.kind }
        let title = SKLabelNode()
        title.attributedText = NSAttributedString(string: "Pick a color", attributes: [
            .font: UIFont.systemFont(ofSize: 18, weight: .bold), .foregroundColor: p.text])
        title.verticalAlignmentMode = .center
        title.position = CGPoint(x: 0, y: h / 2 - 28)
        glass.addChild(title)
        let sub: String
        switch kind {
        case .dump?: sub = "Then play every card you hold in it"
        case .wildDraw?: sub = s.stack > 0 ? "+8 on the stack · next color" : "+8 for the next player · next color"
        default: sub = card == nil ? "You drew a Wild" : "Everyone follows this color"
        }
        let subtitle = SKLabelNode()
        subtitle.attributedText = NSAttributedString(string: sub, attributes: [
            .font: UIFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: p.textDim])
        subtitle.verticalAlignmentMode = .center
        subtitle.position = CGPoint(x: 0, y: h / 2 - 50)
        glass.addChild(subtitle)
        let spacing = (w - 32) / 4
        let by = h / 2 - 66 - bd / 2
        for c in 0..<4 {
            let b = SKSpriteNode(texture: PileUpArt.colorButton(c, diameter: bd))
            b.name = "pick\(c)"
            b.position = CGPoint(x: -w / 2 + 16 + spacing * (CGFloat(c) + 0.5), y: by)
            glass.addChild(b)
            let l = SKLabelNode()
            l.attributedText = NSAttributedString(string: PileUpArt.colorNames[c], attributes: [
                .font: UIFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: p.textDim])
            l.verticalAlignmentMode = .center
            l.position = CGPoint(x: b.position.x, y: by - bd / 2 - 11)
            glass.addChild(l)
        }
        if cancellable {
            let cancel = SKLabelNode()
            cancel.attributedText = NSAttributedString(string: "Cancel", attributes: [
                .font: UIFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: p.textDim])
            cancel.verticalAlignmentMode = .center
            cancel.name = "pickCancel"
            cancel.position = CGPoint(x: 0, y: -h / 2 + 20)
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
        let lo = L.area.minY + GameStage<PileUpRules>.panelZone + 12, hi = L.arcBottom + 6
        let bw = min(L.area.width - 32, 330)
        var rowH: CGFloat = 26
        let head: CGFloat = 104
        if head + rowH * CGFloat(s.seats) + 14 > hi - lo { rowH = max(19, (hi - lo - head - 14) / CGFloat(s.seats)) }
        let bh = head + rowH * CGFloat(s.seats) + 14
        let root = SKNode()
        root.zPosition = 40
        root.position = CGPoint(x: L.area.midX, y: max(lo + bh / 2, (lo + hi) / 2))
        let glass = SKSpriteNode(texture: PileUpArt.glassCard(size: CGSize(width: bw, height: bh), radius: 26))
        root.addChild(glass)
        let top = bh / 2
        // Winner chip.
        let d: CGFloat = 50
        let ring = SKSpriteNode(texture: PileUpArt.chipRing(diameter: d, color: p.gold, active: true))
        ring.size = CGSize(width: PileUpArt.chipTextureSide(d), height: PileUpArt.chipTextureSide(d))
        ring.position = CGPoint(x: 0, y: top - 34)
        root.addChild(ring)
        if let t = avatarTexture(w, d * 0.84) {
            let a = SKSpriteNode(texture: t, size: CGSize(width: d * 0.84, height: d * 0.84))
            a.position = ring.position
            a.zPosition = 1
            root.addChild(a)
        } else {
            let l = SKLabelNode(fontNamed: Theme.skFontName(.bold))
            l.text = String(name(w).prefix(1)).uppercased()
            l.fontSize = 20
            l.fontColor = color(for: w)
            l.verticalAlignmentMode = .center
            l.position = ring.position
            l.zPosition = 1
            root.addChild(l)
        }
        let title = SKLabelNode()
        title.attributedText = NSAttributedString(string: w == localSeat ? "You won!" : "\(name(w)) won", attributes: [
            .font: UIFont.systemFont(ofSize: 22, weight: .heavy), .foregroundColor: p.text])
        title.verticalAlignmentMode = .center
        title.position = CGPoint(x: 0, y: top - 74)
        root.addChild(title)
        let sub = SKLabelNode()
        sub.attributedText = NSAttributedString(string: s.hands[w].isEmpty ? "Out of cards" : "Last player standing", attributes: [
            .font: UIFont.systemFont(ofSize: 12, weight: .semibold), .foregroundColor: p.textDim])
        sub.verticalAlignmentMode = .center
        sub.position = CGPoint(x: 0, y: top - 93)
        root.addChild(sub)
        let fs: CGFloat = rowH < 23 ? 13 : 14
        for (i, seat) in order.enumerated() {
            let y = top - head - rowH * (CGFloat(i) + 0.5)
            let dot = SKShapeNode(circleOfRadius: 4)
            dot.fillColor = color(for: seat)
            dot.lineWidth = 0
            dot.position = CGPoint(x: -bw / 2 + 24, y: y)
            root.addChild(dot)
            let n = SKLabelNode()
            n.attributedText = NSAttributedString(string: PileUpSeatChip.truncate(name(seat), width: bw * 0.55, size: fs), attributes: [
                .font: UIFont.systemFont(ofSize: fs, weight: seat == w ? .bold : .semibold), .foregroundColor: p.text])
            n.horizontalAlignmentMode = .left
            n.verticalAlignmentMode = .center
            n.position = CGPoint(x: -bw / 2 + 36, y: y)
            root.addChild(n)
            let score = seat == w ? "Out!" : s.removed[seat] ? "Removed" : s.hands[seat].count == 1 ? "1 card" : "\(s.hands[seat].count) cards"
            let r = SKLabelNode()
            r.attributedText = NSAttributedString(string: score, attributes: [
                .font: UIFont.monospacedDigitSystemFont(ofSize: fs, weight: .semibold),
                .foregroundColor: seat == w ? p.gold : p.textDim])
            r.horizontalAlignmentMode = .right
            r.verticalAlignmentMode = .center
            r.position = CGPoint(x: bw / 2 - 20, y: y)
            root.addChild(r)
        }
        uiLayer.addChild(root)
        banner = root
        if animated { root.alpha = 0; root.run(Motion.popIn(duration: 0.5)) }
    }
}
