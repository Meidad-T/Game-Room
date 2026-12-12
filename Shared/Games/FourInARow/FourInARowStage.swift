import SpriteKit

/// Rendering + input for Four in a Row.
final class FourInARowStage: GameStage<FourInARowRules> {
    typealias R = FourInARowRules

    private let boardNode = SKSpriteNode()
    private let discLayer = SKNode()
    private let hover = SKSpriteNode()
    private let background = SKSpriteNode()
    private let hint = SKLabelNode()
    private var cell: CGFloat = 40
    private var origin = CGPoint.zero   // bottom-left of the grid area
    private var discs: [Int: SKSpriteNode] = [:]

    override func setUp() {
        addChild(background)
        background.zPosition = -10
        discLayer.zPosition = 1
        addChild(discLayer)
        boardNode.zPosition = 2
        addChild(boardNode)
        hover.zPosition = 3
        hover.alpha = 0
        addChild(hover)
        hint.fontName = Theme.skFontName(.heavy)
        hint.fontSize = 17
        hint.fontColor = UIColor(white: 1, alpha: 0.7)
        hint.zPosition = 4
        addChild(hint)
    }

    override func layoutStage() {
        background.texture = GameArt.roomBackground(size: size)
        background.size = size
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)

        let area = playArea
        // Board above the panel zone, with room for the hover disc + hint on top.
        let bottom = area.minY + Self.panelZone
        let usable = area.maxY - bottom
        cell = floor(min((area.width - 28) / CGFloat(R.columns), (usable - 70) / (CGFloat(R.rows) + 1.6)))
        let gridW = cell * CGFloat(R.columns), gridH = cell * CGFloat(R.rows)
        let pad = cell * 0.22
        let boardSize = CGSize(width: gridW + pad * 2, height: gridH + pad * 2)
        origin = CGPoint(x: area.midX - gridW / 2, y: bottom + max(10, (usable - gridH - cell * 1.6 - 40) / 2))
        boardNode.texture = boardTexture(size: boardSize, pad: pad)
        boardNode.size = boardSize
        boardNode.position = CGPoint(x: origin.x + gridW / 2, y: origin.y + gridH / 2)
        hover.size = CGSize(width: cell * 0.86, height: cell * 0.86)
        hint.position = CGPoint(x: area.midX, y: origin.y + gridH + cell * 1.35)
        if let s = shownState { show(s) }
    }

    // MARK: State

    override func show(_ state: R.State) {
        discLayer.removeAllChildren()
        discs = [:]
        for (i, seat) in state.cells.enumerated() where seat >= 0 {
            let d = makeDisc(seat)
            d.position = point(row: i / R.columns, col: i % R.columns)
            discLayer.addChild(d)
            discs[i] = d
        }
        if let line = state.line { highlight(line) }
        updateHint()
    }

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        guard let row = R.landingRow(before, move.c) else { show(after); completion(); return }
        hover.alpha = 0
        let d = makeDisc(seat)
        let target = point(row: row, col: move.c)
        d.position = CGPoint(x: target.x, y: origin.y + cell * CGFloat(R.rows) + cell * 0.9)
        discLayer.addChild(d)
        discs[row * R.columns + move.c] = d
        let distance = d.position.y - target.y
        let fall = SKAction.move(to: target, duration: Double(0.12 + sqrt(distance / 1800)))
        fall.timingMode = .easeIn
        let bounce = SKAction.sequence([.moveBy(x: 0, y: cell * 0.16, duration: 0.07), .moveBy(x: 0, y: -cell * 0.16, duration: 0.07)])
        bounce.timingMode = .easeOut
        d.run(.sequence([fall, .run { [weak self] in self?.haptic(.medium) }, bounce])) { [weak self] in
            guard let self else { return }
            if let line = after.line {
                self.highlight(line)
                self.run(.wait(forDuration: 0.6), completion: completion)
            } else {
                self.updateHint()
                completion()
            }
        }
    }

    override func inputEnabledChanged() { updateHint() }

    private func updateHint() {
        hint.text = isInputEnabled ? "Tap a column to drop your disc" : ""
    }

    private func highlight(_ line: [Int]) {
        for i in line {
            guard let d = discs[i] else { continue }
            // Above the board (discs sit behind it) and inside the hole.
            let ring = SKShapeNode(circleOfRadius: cell * 0.33)
            ring.strokeColor = .white
            ring.lineWidth = 3.5
            ring.glowWidth = 4
            ring.zPosition = 3
            d.addChild(ring)
            d.run(.repeatForever(.sequence([.scale(to: 1.08, duration: 0.35), .scale(to: 1.0, duration: 0.35)])))
        }
    }

    // MARK: Input

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { track(touches) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { track(touches) }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isInputEnabled, let t = touches.first, let c = column(at: t.location(in: self)) else { hover.alpha = 0; return }
        hover.alpha = 0
        submit(R.Move(c: c))
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { hover.alpha = 0 }

    private func track(_ touches: Set<UITouch>) {
        guard isInputEnabled, let seat = localSeat, let t = touches.first, let c = column(at: t.location(in: self)) else { return }
        hover.texture = discTexture(seat)
        hover.position = CGPoint(x: origin.x + cell * (CGFloat(c) + 0.5), y: origin.y + cell * CGFloat(R.rows) + cell * 0.75)
        hover.alpha = 0.9
    }

    private func column(at p: CGPoint) -> Int? {
        let c = Int(floor((p.x - origin.x) / cell))
        return (0..<R.columns).contains(c) ? c : nil
    }

    // MARK: Art

    private func point(row: Int, col: Int) -> CGPoint {
        CGPoint(x: origin.x + cell * (CGFloat(col) + 0.5), y: origin.y + cell * (CGFloat(row) + 0.5))
    }

    private func makeDisc(_ seat: Seat) -> SKSpriteNode {
        let d = SKSpriteNode(texture: discTexture(seat))
        d.size = CGSize(width: cell * 0.86, height: cell * 0.86)
        return d
    }

    private func discTexture(_ seat: Seat) -> SKTexture {
        let color = self.color(for: seat)
        let side = cell * 0.86
        return GameArt.texture("four-disc-\(seat)", size: CGSize(width: side, height: side)) { ctx, rect in
            let c = CGPoint(x: rect.midX, y: rect.midY), r = rect.width / 2
            GameArt.sphere(ctx, center: c, radius: r, color: color, gloss: 0.35)
            // Embossed inner ring.
            ctx.setStrokeColor(color.shade(-0.3).cgColor)
            ctx.setLineWidth(r * 0.12)
            ctx.strokeEllipse(in: rect.insetBy(dx: r * 0.3, dy: r * 0.3))
            ctx.setStrokeColor(color.shade(0.35).withAlphaComponent(0.6).cgColor)
            ctx.setLineWidth(r * 0.05)
            ctx.strokeEllipse(in: rect.insetBy(dx: r * 0.36, dy: r * 0.36))
        }
    }

    private func boardTexture(size: CGSize, pad: CGFloat) -> SKTexture {
        let cell = self.cell
        return GameArt.texture("four-board-\(Int(cell))", size: size) { ctx, rect in
            let body = UIBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerRadius: cell * 0.35)
            let holes = UIBezierPath()
            for r in 0..<R.rows {
                for c in 0..<R.columns {
                    let center = CGPoint(x: pad + cell * (CGFloat(c) + 0.5), y: pad + cell * (CGFloat(r) + 0.5))
                    holes.append(UIBezierPath(ovalIn: CGRect(x: center.x - cell * 0.41, y: center.y - cell * 0.41,
                                                             width: cell * 0.82, height: cell * 0.82)))
                }
            }
            let shape = UIBezierPath()
            shape.append(body)
            shape.append(holes)
            shape.usesEvenOddFillRule = true
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 10, color: UIColor(white: 0, alpha: 0.5).cgColor)
            ctx.addPath(shape.cgPath)
            ctx.setFillColor(UIColor(hex: 0x3B2FC9).cgColor)
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()
            ctx.saveGState()
            ctx.addPath(shape.cgPath)
            ctx.clip(using: .evenOdd)
            GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0x5A4BF0), UIColor(hex: 0x2A1E9E)],
                                   start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: rect.height))
            ctx.restoreGState()
            // Hole rims.
            ctx.setStrokeColor(UIColor(hex: 0x1B1270).cgColor)
            ctx.setLineWidth(cell * 0.06)
            ctx.addPath(holes.cgPath)
            ctx.strokePath()
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.18).cgColor)
            ctx.setLineWidth(3)
            ctx.addPath(body.cgPath)
            ctx.strokePath()
        }
    }
}
