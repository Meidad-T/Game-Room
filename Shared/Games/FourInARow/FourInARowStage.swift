import SpriteKit

/// Rendering + input for Four in a Row: a flat board standing in a dusk meadow, fireflies drifting by.
/// Art only — the rules live in `FourInARowRules` (see docs/DESIGN.md for the look).
///
/// DEBUG launch flag (Lab): `-fourHover <column>` shows the hover disc over that column through the same
/// path a finger uses, so the touch preview can be screenshotted.
final class FourInARowStage: GameStage<FourInARowRules> {
    typealias R = FourInARowRules

    private let background = SKSpriteNode()
    private let fireflies = SKNode()
    private let backPlate = SKSpriteNode()
    private let discLayer = SKNode()
    private let boardNode = SKSpriteNode()
    private let columnGlow = SKSpriteNode()
    private let hover = SKSpriteNode()
    private let winLayer = SKNode()
    private let hint = SKLabelNode()
    private var cell: CGFloat = 40
    private var origin = CGPoint.zero   // bottom-left of the grid area
    private var discs: [Int: SKSpriteNode] = [:]
    private var hoverColumn: Int?

    // Look constants.
    private static let boardColor = UIColor(hex: 0x4B4FAE)
    private static let boardShade = UIColor(hex: 0x3B3D94)
    private static let discScale: CGFloat = 0.8
    /// Gap kept between `panelZone` and the board's bottom edge when there's room (pt).
    private static let panelClearance: CGFloat = 40

    override func setUp() {
        backgroundColor = Theme.P.skyTop
        addChild(background)
        background.zPosition = -10
        fireflies.zPosition = -5
        addChild(fireflies)
        backPlate.zPosition = 0
        addChild(backPlate)
        discLayer.zPosition = 1
        addChild(discLayer)
        boardNode.zPosition = 2
        addChild(boardNode)
        columnGlow.zPosition = 2.5
        columnGlow.alpha = 0
        addChild(columnGlow)
        hover.zPosition = 3
        hover.alpha = 0
        addChild(hover)
        winLayer.zPosition = 4
        addChild(winLayer)
        hint.fontName = Theme.skFontName(.semibold)
        hint.fontSize = 15
        hint.fontColor = UIColor(white: 1, alpha: 0.7)
        hint.verticalAlignmentMode = .center
        hint.zPosition = 5
        addChild(hint)
    }

    override func layoutStage() {
        let area = playArea
        // Board above the panel zone, with room for the hover disc + hint on top.
        let bottom = area.minY + Self.panelZone
        let usable = area.maxY - bottom
        // Floor of 14 pt: transient tiny layouts (Messages resizing the view) must never yield a zero/negative cell.
        cell = max(14, floor(min((area.width - 32) / CGFloat(R.columns), (usable - 70) / (CGFloat(R.rows) + 1.6))))
        let gridW = cell * CGFloat(R.columns), gridH = cell * CGFloat(R.rows)
        let pad = cell * 0.24
        let boardSize = CGSize(width: gridW + pad * 2, height: gridH + pad * 2)
        // Spare height (after the hover-disc room above the grid) goes first below the board: the Send / result
        // card is ~30 pt taller than `panelZone`, and the board's feet should stay clear of it. The rest is
        // split, a little more above (sky + tree line).
        let free = usable - gridH - cell * 1.6
        let below = free <= Self.panelClearance ? max(8, free) : Self.panelClearance + (free - Self.panelClearance) * 0.35
        origin = CGPoint(x: area.midX - gridW / 2, y: bottom + below)
        let center = CGPoint(x: origin.x + gridW / 2, y: origin.y + gridH / 2)

        // The meadow recedes behind the board: its horizon (tree line) sits just above the board's top edge,
        // and the board's feet stand in the grass below its bottom edge.
        let boardBottom = origin.y - pad
        let boardTop = origin.y + gridH + pad
        let meadowTop = boardTop + cell * 0.5
        background.texture = sceneTexture(meadowTop: meadowTop, boardRect: CGRect(x: center.x - boardSize.width / 2,
                                                                                  y: boardBottom, width: boardSize.width,
                                                                                  height: boardSize.height))
        background.size = size
        background.position = CGPoint(x: size.width / 2, y: size.height / 2)

        boardNode.texture = boardTexture(size: boardSize, pad: pad)
        boardNode.size = boardSize
        boardNode.position = center
        backPlate.texture = backPlateTexture(size: boardSize)
        backPlate.size = boardSize
        backPlate.position = center
        let colSize = CGSize(width: cell, height: gridH + pad)
        columnGlow.texture = GameArt.texture("four-colglow-\(Int(cell))", size: colSize) { ctx, rect in
            ctx.addPath(UIBezierPath(roundedRect: rect.insetBy(dx: rect.width * 0.04, dy: 0), cornerRadius: rect.width * 0.5).cgPath)
            ctx.setFillColor(UIColor(white: 1, alpha: 0.07).cgColor)
            ctx.fillPath()
        }
        columnGlow.size = colSize
        hover.size = CGSize(width: cell * Self.discScale, height: cell * Self.discScale)
        // Hint lives in the meadow under the board (the Send card covers this zone only after the turn).
        hint.position = CGPoint(x: area.midX, y: max(area.minY + 16, boardBottom - cell * 1.05))
        layoutFireflies(meadowTop: meadowTop, boardBottom: boardBottom, boardTop: boardTop)
        if let s = shownState { show(s) }
        #if DEBUG
        if let c = Int(UserDefaults.standard.string(forKey: "fourHover") ?? "") {
            run(.wait(forDuration: 0.3)) { [weak self] in self?.showHover(column: c, seat: self?.localSeat ?? 0) }
        }
        #endif
    }

    // MARK: State

    override func show(_ state: R.State) {
        discLayer.removeAllChildren()
        winLayer.removeAllChildren()
        discs = [:]
        for (i, seat) in state.cells.enumerated() where seat >= 0 {
            let d = makeDisc(seat)
            d.position = point(row: i / R.columns, col: i % R.columns)
            discLayer.addChild(d)
            discs[i] = d
        }
        if let line = state.line, let first = line.first { highlight(line, seat: state.cells[first], animated: false) }
        updateHint()
    }

    override func animate(_ move: R.Move, by seat: Seat, from before: R.State, to after: R.State,
                          isReplay: Bool, completion: @escaping () -> Void) {
        guard let row = R.landingRow(before, move.c) else { show(after); completion(); return }
        hideHover()
        hint.run(.fadeAlpha(to: 0, duration: 0.15))
        let d = makeDisc(seat)
        let target = point(row: row, col: move.c)
        let start = CGPoint(x: target.x, y: origin.y + cell * CGFloat(R.rows) + cell * 0.9)
        d.position = start
        d.alpha = 0
        discLayer.addChild(d)
        discs[row * R.columns + move.c] = d

        // Gravity fall (accelerating), then a soft spring settle.
        let distance = start.y - target.y
        let g = cell * 70   // pt/s², scaled with the board so small phones feel the same
        let fallTime = TimeInterval(max(0.12, sqrt(2 * distance / g)))
        let fall = SKAction.customAction(withDuration: fallTime) { node, t in
            let k = min(1, t / CGFloat(fallTime))
            node.position.y = start.y - distance * k * k
        }
        let bounce = cell * 0.11
        let settle = SKAction.customAction(withDuration: 0.42) { node, t in
            let u = t / 0.42
            node.position.y = target.y + bounce * exp(-5.5 * u) * abs(sin(u * .pi * 2.2))
        }
        playSound(.whoosh, at: start, volume: 0.3, pitch: 1.4)   // the disc slips into the slot
        d.run(.sequence([.fadeIn(withDuration: 0.06), fall,
                         .run { [weak self] in
                             self?.haptic(.medium)
                             // The drop: a wooden clack, deeper the further it fell (low rows ring lower).
                             self?.playSound(.bonk, at: target, volume: 0.85, pitch: 1.25 - 0.06 * Float(R.rows - 1 - row))
                             self?.playSound(.chipClink, at: target, volume: 0.3, pitch: 0.75)
                         },
                         settle, .move(to: target, duration: 0)])) { [weak self] in
            guard let self else { return }
            if let line = after.line {
                self.highlight(line, seat: seat, animated: true)
                self.haptic(.heavy)
                self.playSound(.sparkle)
                self.run(.wait(forDuration: 0.9), completion: completion)
            } else {
                self.updateHint()
                completion()
            }
        }
    }

    override func inputEnabledChanged() { updateHint() }

    private func updateHint() {
        let on = isInputEnabled
        if on { hint.text = "Tap a column to drop your disc" }
        hint.removeAllActions()
        hint.run(.fadeAlpha(to: on ? 1 : 0, duration: 0.25))
    }

    /// Calm glowing outline around the winning discs + a small burst; the other discs dim.
    private func highlight(_ line: [Int], seat: Seat, animated: Bool) {
        winLayer.removeAllChildren()
        let pts = line.map { point(row: $0 / R.columns, col: $0 % R.columns) }
        guard let first = pts.first else { return }
        // Endpoints = the two farthest-apart cells of the line.
        var a = first, b = first, best: CGFloat = 0
        for p in pts { for q in pts { let d = hypot(p.x - q.x, p.y - q.y); if d > best { best = d; a = p; b = q } } }
        let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
        let thickness = cell * 0.98
        let length = best + thickness
        let rect = CGRect(x: -length / 2, y: -thickness / 2, width: length, height: thickness)
        let outline = SKShapeNode(path: UIBezierPath(roundedRect: rect, cornerRadius: thickness / 2).cgPath)
        outline.strokeColor = UIColor(white: 1, alpha: 0.92)
        outline.lineWidth = 2.5
        outline.glowWidth = 5
        outline.fillColor = UIColor(white: 1, alpha: 0.04)
        outline.position = mid
        outline.zRotation = atan2(b.y - a.y, b.x - a.x)
        winLayer.addChild(outline)

        let winners = Set(line)
        for (i, d) in discs where !winners.contains(i) {
            if animated { d.run(.fadeAlpha(to: 0.6, duration: 0.5)) } else { d.alpha = 0.6 }
        }
        let breathe = SKAction.repeatForever(.sequence([.fadeAlpha(to: 0.65, duration: 1.3), .fadeAlpha(to: 1, duration: 1.3)]))
        if animated {
            outline.alpha = 0
            outline.setScale(0.94)
            outline.run(.sequence([.group([.fadeIn(withDuration: 0.3), Motion.springScale(to: 1, duration: 0.6, damping: 0.6)]),
                                   breathe]))
            Motion.burst(at: mid, in: winLayer, colors: [color(for: seat), Theme.P.gold, Theme.pick(Theme.Dusk.glow, Theme.Day.sky)],
                         count: 28, radius: cell * 2.2, dotSize: 3.2, zPosition: 1)
            for i in line {
                discs[i]?.run(.sequence([Motion.springScale(to: 1.08, duration: 0.25, damping: 1),
                                         Motion.springScale(to: 1, duration: 0.5, damping: 0.55)]))
            }
        } else {
            outline.run(breathe)
        }
    }

    // MARK: Input

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { track(touches) }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { track(touches) }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isInputEnabled, let t = touches.first, let c = column(at: t.location(in: self)) else { hideHover(); return }
        hideHover()
        submit(R.Move(c: c))
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { hideHover() }

    private func track(_ touches: Set<UITouch>) {
        guard isInputEnabled, let seat = localSeat, let t = touches.first, let c = column(at: t.location(in: self)) else { return }
        showHover(column: c, seat: seat)
    }

    /// Preview disc over a column (fingers and the `-fourHover` debug flag both land here).
    private func showHover(column c: Int, seat: Seat) {
        guard (0..<R.columns).contains(c) else { return }
        let x = origin.x + cell * (CGFloat(c) + 0.5)
        let y = origin.y + cell * CGFloat(R.rows) + cell * 0.72
        hover.texture = discTexture(seat)
        columnGlow.position = CGPoint(x: x, y: origin.y + cell * CGFloat(R.rows) / 2 + cell * 0.12)
        if hoverColumn == nil {
            hover.removeAllActions()
            hover.position = CGPoint(x: x, y: y)
            hover.setScale(0.8)
            hover.run(.group([.fadeAlpha(to: 0.95, duration: 0.12), Motion.springScale(to: 1, duration: 0.4, damping: 0.6)]))
            playSound(.pop, at: CGPoint(x: x, y: y), volume: 0.35)
            columnGlow.removeAllActions()
            columnGlow.run(.fadeAlpha(to: 1, duration: 0.15))
        } else if hoverColumn != c {
            hover.removeAction(forKey: "slide")
            hover.run(Motion.springMove(to: CGPoint(x: x, y: y), duration: 0.35, damping: 0.8), withKey: "slide")
            haptic(.light)
            playSound(.tick, at: CGPoint(x: x, y: y), volume: 0.3, pitch: 1.3)
        }
        hoverColumn = c
    }

    private func hideHover() {
        hoverColumn = nil
        hover.removeAllActions()
        hover.run(.fadeAlpha(to: 0, duration: 0.12))
        columnGlow.removeAllActions()
        columnGlow.run(.fadeAlpha(to: 0, duration: 0.15))
    }

    private func column(at p: CGPoint) -> Int? {
        let c = Int(floor((p.x - origin.x) / cell))
        return (0..<R.columns).contains(c) ? c : nil
    }

    // MARK: Ambience

    private func layoutFireflies(meadowTop: CGFloat, boardBottom: CGFloat, boardTop: CGFloat) {
        fireflies.removeAllChildren()
        let day = Theme.isDay
        // Dusk: fireflies. Daylight: a few slow drifting pollen dots (no glow, no stars).
        let tex = GameArt.texture("four-firefly", size: CGSize(width: 24, height: 24)) { ctx, rect in
            let c = CGPoint(x: rect.midX, y: rect.midY)
            if day {
                FlatArt.glow(ctx, center: c, radius: rect.width / 3, color: .white, strength: 0.35)
                ctx.setFillColor(UIColor(white: 1, alpha: 0.9).cgColor)
                ctx.fillEllipse(in: CGRect(x: c.x - 1.4, y: c.y - 1.4, width: 2.8, height: 2.8))
                return
            }
            FlatArt.glow(ctx, center: c, radius: rect.width / 2, color: Theme.Dusk.glow, strength: 0.55)
            ctx.setFillColor(UIColor(hex: 0xFFF1D6).cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - 1.6, y: c.y - 1.6, width: 3.2, height: 3.2))
        }
        // In the grass under the board, along the tree line above it, and a couple at the board's sides.
        for i in 0..<(day ? 8 : 12) {
            let f = SKSpriteNode(texture: tex)
            let s = CGFloat.random(in: 14...22)
            f.size = CGSize(width: s, height: s)
            let p: CGPoint
            switch i % 3 {
            case 0: p = CGPoint(x: size.width * CGFloat.random(in: 0.05...0.95),
                                y: CGFloat.random(in: max(8, playArea.minY)...max(10, boardBottom - cell * 0.4)))
            case 1: p = CGPoint(x: size.width * CGFloat.random(in: 0.05...0.95),
                                y: CGFloat.random(in: meadowTop...meadowTop + cell * 1.6))
            default: p = CGPoint(x: size.width * (i % 2 == 0 ? CGFloat.random(in: 0.01...0.05) : CGFloat.random(in: 0.95...0.99)),
                                 y: CGFloat.random(in: boardBottom...max(boardBottom + 1, boardTop)))
            }
            f.position = p
            f.alpha = 0
            fireflies.addChild(f)
            drift(f, home: f.position, delay: Double.random(in: 0...2.5))
        }
        // A few twinkling stars on top of the painted ones.
        let starTex = GameArt.texture("four-star", size: CGSize(width: 8, height: 8)) { ctx, rect in
            FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2, color: .white, strength: 0.9)
        }
        let skyLow = meadowTop + cell * 2.6
        guard !day, size.height - 20 > skyLow else { return }
        for _ in 0..<7 {
            let s = SKSpriteNode(texture: starTex)
            s.size = CGSize(width: 6, height: 6)
            s.position = CGPoint(x: CGFloat.random(in: 10...max(11, size.width - 10)), y: CGFloat.random(in: skyLow...size.height - 20))
            s.alpha = 0.2
            fireflies.addChild(s)
            let t = Double.random(in: 1.4...2.6)
            s.run(.sequence([.wait(forDuration: Double.random(in: 0...2)),
                             .repeatForever(.sequence([.fadeAlpha(to: 0.85, duration: t), .fadeAlpha(to: 0.15, duration: t)]))]))
        }
    }

    /// Slow wander around `home` with soft fades (rendering-only randomness).
    private func drift(_ f: SKSpriteNode, home: CGPoint, delay: TimeInterval) {
        let step = SKAction.run { [weak self, weak f] in
            guard let self, let f else { return }
            let to = CGPoint(x: home.x + CGFloat.random(in: -34...34), y: home.y + CGFloat.random(in: -22...22))
            let t = Double.random(in: 3.2...5.5)
            let move = SKAction.move(to: to, duration: t)
            move.timingMode = .easeInEaseOut
            let glow = SKAction.sequence([.fadeAlpha(to: CGFloat.random(in: 0.55...0.95), duration: t * 0.4),
                                          .wait(forDuration: t * 0.2),
                                          .fadeAlpha(to: CGFloat.random(in: 0...0.2), duration: t * 0.4)])
            f.run(.group([move, glow])) { [weak self, weak f] in
                guard let self, let f else { return }
                self.drift(f, home: home, delay: 0)
            }
        }
        f.run(.sequence([.wait(forDuration: delay), step]))
    }

    // MARK: Art

    private func point(row: Int, col: Int) -> CGPoint {
        CGPoint(x: origin.x + cell * (CGFloat(col) + 0.5), y: origin.y + cell * (CGFloat(row) + 0.5))
    }

    private func makeDisc(_ seat: Seat) -> SKSpriteNode {
        let d = SKSpriteNode(texture: discTexture(seat))
        d.size = CGSize(width: cell * Self.discScale, height: cell * Self.discScale)
        return d
    }

    private func discTexture(_ seat: Seat) -> SKTexture {
        let color = self.color(for: seat)
        let side = cell * Self.discScale
        return GameArt.texture("four-disc-flat-\(seat)", size: CGSize(width: side, height: side)) { ctx, rect in
            FourInARowGame.drawDisc(ctx, rect: rect, color: color)
        }
    }

    /// Dark translucent panel behind the discs, so empty holes read as holes (scenery faintly visible).
    private func backPlateTexture(size: CGSize) -> SKTexture {
        let cell = self.cell
        return GameArt.texture("four-back-\(Int(cell))", size: size) { ctx, rect in
            ctx.addPath(UIBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 2), cornerRadius: cell * 0.36).cgPath)
            ctx.setFillColor((Theme.isDay ? Theme.Day.ink.withAlphaComponent(0.1) : Theme.Dusk.ink.withAlphaComponent(0.62)).cgColor)
            ctx.fillPath()
        }
    }

    private func boardTexture(size: CGSize, pad: CGFloat) -> SKTexture {
        let cell = self.cell
        return GameArt.texture("four-board-flat-\(Int(cell))", size: size) { ctx, rect in
            let body = UIBezierPath(roundedRect: rect, cornerRadius: cell * 0.38)
            let holes = UIBezierPath()
            let holeR = cell * 0.43
            for r in 0..<R.rows {
                for c in 0..<R.columns {
                    let center = CGPoint(x: pad + cell * (CGFloat(c) + 0.5), y: pad + cell * (CGFloat(r) + 0.5))
                    holes.append(UIBezierPath(ovalIn: CGRect(x: center.x - holeR, y: center.y - holeR,
                                                             width: holeR * 2, height: holeR * 2)))
                }
            }
            let shape = UIBezierPath()
            shape.append(body)
            shape.append(holes)
            ctx.saveGState()
            ctx.addPath(shape.cgPath)
            ctx.clip(using: .evenOdd)
            // One soft shade: slightly lighter at the top (lit by the sky), deeper toward the meadow.
            // Daylight: a clean white slab so coral / blue discs pop on the sunny meadow.
            let day = Theme.isDay
            GameArt.linearGradient(ctx, in: rect, colors: day ? [UIColor.white, UIColor(hex: 0xE8ECF2)] : [Self.boardColor, Self.boardShade],
                                   start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: rect.height))
            // Warm horizon light from the lower right, very faint.
            FlatArt.glow(ctx, center: CGPoint(x: rect.maxX, y: rect.maxY), radius: rect.width * 0.8,
                         color: Theme.P.horizon, strength: 0.12)
            ctx.restoreGState()
            // Hole edges: a thin shadow ring for depth (no bevel).
            ctx.setStrokeColor((day ? Theme.Day.ink.withAlphaComponent(0.12) : Theme.Dusk.ink.withAlphaComponent(0.28)).cgColor)
            ctx.setLineWidth(max(1, cell * 0.035))
            ctx.addPath(holes.cgPath)
            ctx.strokePath()
            // Hairline around the slab.
            ctx.setStrokeColor((day ? UIColor(white: 0, alpha: 0.06) : UIColor(white: 1, alpha: 0.1)).cgColor)
            ctx.setLineWidth(1)
            ctx.addPath(UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: cell * 0.38).cgPath)
            ctx.strokePath()
        }
    }

    /// Dusk meadow: sky, warm glow on the horizon, stars, far hills, mist, tree line, then a meadow that comes
    /// toward the viewer (darker, richer) with the board's feet + soft contact shadow.
    /// `meadowTop` / `boardRect` are in scene coordinates (origin bottom-left).
    private func sceneTexture(meadowTop: CGFloat, boardRect: CGRect) -> SKTexture {
        let size = self.size, cell = self.cell
        let key = "four-scene-\(Int(meadowTop))-\(Int(boardRect.width))-\(Int(boardRect.minY))"
        return GameArt.texture(key, size: size, scale: 2) { ctx, rect in
            let H = rect.height
            let ground = H - meadowTop            // UIKit y of the horizon / tree line
            let bottom = H - boardRect.minY       // UIKit y of the board's bottom edge
            let day = Theme.isDay
            if day {
                // Sunny meadow: pastel sky, warm haze, a few soft clouds, hazy blue far hills, sage, fresh green.
                FlatArt.sky(ctx, rect, top: Theme.Day.skyTop, mid: Theme.Day.skyMid, low: Theme.Day.skyLow)
                let sun = CGPoint(x: rect.midX + rect.width * 0.14, y: ground - cell * 0.6)
                FlatArt.glow(ctx, center: sun, radius: rect.width * 0.9, color: Theme.Day.horizon, strength: 0.42)
                // Clouds low in the sky, just above the far hills (clear of the score bar).
                GameArt.cloud(ctx, CGRect(x: rect.width * 0.08, y: ground - cell * 2.15, width: cell * 2.0, height: cell * 0.62))
                GameArt.cloud(ctx, CGRect(x: rect.width * 0.64, y: ground - cell * 2.55, width: cell * 1.5, height: cell * 0.46), alpha: 0.8)
                FlatArt.hills(ctx, rect, baseline: ground - cell * 0.9, amplitude: cell * 1.5,
                              color: Theme.Day.farHill, seed: 21, bumps: 3)
                GameArt.linearGradient(ctx, in: CGRect(x: 0, y: ground - cell * 1.6, width: rect.width, height: cell * 1.6),
                                       colors: [UIColor(white: 1, alpha: 0), UIColor(white: 1, alpha: 0.35)],
                                       start: CGPoint(x: 0, y: ground - cell * 1.6), end: CGPoint(x: 0, y: ground))
                FlatArt.hills(ctx, rect, baseline: ground - cell * 0.2, amplitude: cell * 0.85,
                              color: Theme.Day.midHill, seed: 33, bumps: 2)
                FlatArt.trees(ctx, rect, baseline: ground + cell * 0.25, height: cell * 1.45,
                              color: Theme.Day.forest, seed: 8, density: 0.75)
                let meadow = CGRect(x: 0, y: ground + cell * 0.2, width: rect.width, height: max(1, H - ground))
                GameArt.linearGradient(ctx, in: meadow, colors: [Theme.Day.grass, Theme.Day.nearHill, UIColor(hex: 0x76B488)],
                                       locations: [0, 0.5, 1], start: CGPoint(x: 0, y: meadow.minY), end: CGPoint(x: 0, y: H))
                FlatArt.hills(ctx, rect, baseline: bottom + cell * 0.9, amplitude: cell * 0.5,
                              color: UIColor(hex: 0x80BC92), seed: 41, bumps: 2)
                FlatArt.hills(ctx, rect, baseline: bottom + cell * 2.6, amplitude: cell * 0.45,
                              color: UIColor(hex: 0x74B387), seed: 47, bumps: 2)
            } else {
                FlatArt.sky(ctx, rect, top: Theme.Dusk.skyTop, mid: Theme.Dusk.skyMid, low: UIColor(hex: 0x6A4E80))
                let sun = CGPoint(x: rect.midX + rect.width * 0.14, y: ground - cell * 0.6)
                FlatArt.glow(ctx, center: sun, radius: rect.width * 1.0, color: Theme.Dusk.horizon, strength: 0.55)
                FlatArt.glow(ctx, center: sun, radius: rect.width * 0.3, color: Theme.Dusk.glow, strength: 0.3)
                FlatArt.stars(ctx, rect, count: 60, seed: 4, maxY: max(rect.minY + 40, ground - cell * 3.2))
                // Far hills (lightest, bluest) -> mist -> mid hills -> tree line.
                FlatArt.hills(ctx, rect, baseline: ground - cell * 0.9, amplitude: cell * 1.5,
                              color: UIColor(hex: 0x54467A), seed: 21, bumps: 3)
                GameArt.linearGradient(ctx, in: CGRect(x: 0, y: ground - cell * 1.6, width: rect.width, height: cell * 1.6),
                                       colors: [Theme.Dusk.mist.withAlphaComponent(0), Theme.Dusk.mist.withAlphaComponent(0.25)],
                                       start: CGPoint(x: 0, y: ground - cell * 1.6), end: CGPoint(x: 0, y: ground))
                FlatArt.hills(ctx, rect, baseline: ground - cell * 0.2, amplitude: cell * 0.85,
                              color: UIColor(hex: 0x3B3566), seed: 33, bumps: 2)
                FlatArt.trees(ctx, rect, baseline: ground + cell * 0.25, height: cell * 1.45,
                              color: UIColor(hex: 0x213A4A), seed: 8, density: 0.75)
                // Meadow: hazy near the horizon, darker toward the viewer, with two gentle rises for depth.
                let meadow = CGRect(x: 0, y: ground + cell * 0.2, width: rect.width, height: max(1, H - ground))
                GameArt.linearGradient(ctx, in: meadow, colors: [UIColor(hex: 0x2B4B4B), UIColor(hex: 0x1A3335), UIColor(hex: 0x14242C)],
                                       locations: [0, 0.45, 1], start: CGPoint(x: 0, y: meadow.minY), end: CGPoint(x: 0, y: H))
                FlatArt.hills(ctx, rect, baseline: bottom + cell * 0.9, amplitude: cell * 0.5,
                              color: UIColor(hex: 0x17292F), seed: 41, bumps: 2)
                FlatArt.hills(ctx, rect, baseline: bottom + cell * 2.6, amplitude: cell * 0.45,
                              color: UIColor(hex: 0x111E26), seed: 47, bumps: 2)
                // Warm light spilling onto the meadow from the horizon glow.
                ctx.saveGState()
                ctx.clip(to: meadow)
                FlatArt.glow(ctx, center: CGPoint(x: sun.x, y: ground + cell * 0.2), radius: rect.width * 0.6,
                             color: Theme.Dusk.horizon, strength: 0.12)
                ctx.restoreGState()
            }

            // Board's feet and contact shadow.
            let bx0 = boardRect.minX, bx1 = boardRect.maxX
            let footY = bottom + cell * 0.42
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: cell * 0.5, color: UIColor(white: 0, alpha: day ? 0.14 : 0.55).cgColor)
            ctx.setFillColor(UIColor(white: 0, alpha: day ? 0.1 : 0.35).cgColor)
            ctx.fillEllipse(in: CGRect(x: bx0 + cell * 0.2, y: footY - cell * 0.12, width: bx1 - bx0 - cell * 0.4, height: cell * 0.3))
            ctx.restoreGState()
            ctx.setFillColor((day ? UIColor(hex: 0xC8CED8) : UIColor(hex: 0x2F3070)).cgColor)
            for fx in [bx0 + cell * 0.55, bx1 - cell * 0.55] {
                let foot = UIBezierPath()
                foot.move(to: CGPoint(x: fx - cell * 0.16, y: bottom - 2))
                foot.addLine(to: CGPoint(x: fx + cell * 0.16, y: bottom - 2))
                foot.addLine(to: CGPoint(x: fx + cell * 0.3, y: footY))
                foot.addLine(to: CGPoint(x: fx - cell * 0.3, y: footY))
                foot.close()
                ctx.addPath(foot.cgPath)
                ctx.fillPath()
            }
        }
    }
}
