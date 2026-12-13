import UIKit
import SpriteKit

// Rendering only (any math allowed here): camera + flat "dusk & calm" art for Cup Pong.

/// First-person pinhole camera from behind the thrower, looking down the table at the target rack.
struct CupPongCamera {
    typealias P = CupPongPhysics
    static let eye = Vec3(0, 1.4, -1.2)
    static let lookAt = Vec3(0, 0, 2.0)
    /// Rack rim line on screen (fraction of the area height) and rack width (fraction of the area width).
    static let rackAt: CGFloat = 0.56
    static let rackWidth: CGFloat = 0.44
    /// Rendering cheat: rim ellipses are drawn at least this round (height / width) so cups read as cups.
    static let minRimAspect: CGFloat = 0.3

    var focal: CGFloat = 2000
    var cx: CGFloat = 195
    var cy: CGFloat = 400

    private static let fwd: Vec3 = (lookAt - eye).normalized
    private static let up: Vec3 = Vec3(0, fwd.z, -fwd.y)

    /// Camera-space coordinates (x right, y up, z depth).
    static func cam(_ p: Vec3) -> Vec3 {
        let d = p - eye
        return Vec3(d.x, d.dot(up), d.dot(fwd))
    }

    func project(_ p: Vec3) -> CGPoint {
        let c = Self.cam(p)
        let z = CGFloat(max(0.05, c.z))
        return CGPoint(x: cx + focal * CGFloat(c.x) / z, y: cy + focal * CGFloat(c.y) / z)
    }

    /// Points per meter at `p`.
    func scale(_ p: Vec3) -> CGFloat { focal / CGFloat(max(0.05, Self.cam(p).z)) }

    /// Fits the scene into `area`: rack at `rackAt`, rack `rackWidth` wide, the throw's apex below the top.
    static func fit(_ area: CGRect) -> CupPongCamera {
        var c = CupPongCamera()
        let rim = cam(Vec3(0, P.cupHeight, P.rackMidZ))
        let rackN = rim.y / rim.z
        // Apex of a middle-of-the-rack throw (normalized).
        let v = P.launchVelocity(toward: 0, P.rackMidZ + P.rowSpacing)
        var apexN = -1e9
        var t = 0.0
        while t < 1.2 {
            let p = Vec3(0, P.release.y + v.y * t - P.gravity * t * t / 2, v.z * t)
            let q = cam(p)
            apexN = max(apexN, q.y / q.z)
            t += 0.01
        }
        let fW = area.width * rackWidth * CGFloat(rim.z) / CGFloat(2 * P.cupSpacing + 2 * P.cupTopRadius)
        let room = area.height * (1 - rackAt) - 14
        let fH = room / CGFloat(max(0.01, apexN - rackN))
        c.focal = max(200, min(fW, fH))
        c.cx = area.midX
        c.cy = area.minY + area.height * rackAt - c.focal * CGFloat(rackN)
        return c
    }
}

enum CupPongArt {
    typealias P = CupPongPhysics

    // Palette (flat, restrained).
    static let cupRed = UIColor(hex: 0xE2474B)
    static let cupShade = UIColor(hex: 0xBE3540)
    static let rimWhite = UIColor(hex: 0xF4EFE8)
    static let mouth = UIColor(hex: 0x3B1222)
    static let mouthLow = UIColor(hex: 0x5A1A2A)
    static let ballWhite = UIColor(hex: 0xF7F3EC)
    static let tableTop = UIColor(hex: 0x1F4B48)
    static let tableFar = UIColor(hex: 0x2A5C57)
    static let tableLine = UIColor(white: 1, alpha: 0.55)
    static let liquid = Theme.Dusk.glow

    // MARK: Backdrop (sky, lights, trees, lawn, table)

    static func background(size: CGSize, cam: CupPongCamera, key: String) -> SKTexture {
        GameArt.texture("cup-bg-\(key)", size: size) { ctx, rect in
            let H = rect.height, W = rect.width
            // UIKit y (top-left origin) from scene y.
            func uy(_ y: CGFloat) -> CGFloat { H - y }
            func up(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: H - p.y) }

            let farL = cam.project(Vec3(-P.tableHalfWidth, 0, P.tableLength))
            let farR = cam.project(Vec3(P.tableHalfWidth, 0, P.tableLength))
            let lawnTop = farL.y + H * 0.075       // scene y of the lawn's far edge (tree line)

            // Sky + one warm glow low behind the trees.
            FlatArt.sky(ctx, rect)
            let horizonY = lawnTop + H * 0.05
            FlatArt.glow(ctx, center: CGPoint(x: W * 0.5, y: uy(horizonY)), radius: W * 1.05,
                         color: Theme.Dusk.horizon, strength: 0.55)
            FlatArt.stars(ctx, rect, count: 70, seed: 0xC0B, maxY: uy(horizonY + H * 0.2))
            // Far hills, a misty tree line, then the darker near trees framing the yard (farther = lighter, bluer).
            FlatArt.hills(ctx, rect, baseline: uy(horizonY), amplitude: H * 0.035, color: Theme.Dusk.farHill,
                          seed: 0xC1, bumps: 3)
            treeLine(ctx, rect, baseline: uy(lawnTop + H * 0.004), height: H * 0.085, color: Theme.Dusk.midHill, seed: 0xC2,
                     spacing: 0.55)
            ctx.setFillColor(Theme.Dusk.mist.withAlphaComponent(0.12).cgColor)
            ctx.fill(CGRect(x: 0, y: uy(lawnTop + H * 0.09), width: W, height: H * 0.09))
            treeLine(ctx, CGRect(x: -W * 0.12, y: 0, width: W * 0.36, height: H), baseline: uy(lawnTop - H * 0.01),
                     height: H * 0.26, color: Theme.Dusk.nearHill, seed: 0xC3, spacing: 0.5)
            treeLine(ctx, CGRect(x: W * 0.78, y: 0, width: W * 0.36, height: H), baseline: uy(lawnTop - H * 0.01),
                     height: H * 0.24, color: Theme.Dusk.nearHill, seed: 0xC4, spacing: 0.5)
            // Low picket fence along the back of the yard.
            ctx.setFillColor(Theme.Dusk.nearHill.withAlphaComponent(0.85).cgColor)
            let fenceH = H * 0.022, picket = max(2, W * 0.006)
            ctx.fill(CGRect(x: 0, y: uy(lawnTop + fenceH * 0.7), width: W, height: max(1, fenceH * 0.12)))
            var fx: CGFloat = 0
            while fx < W {
                ctx.fill(CGRect(x: fx, y: uy(lawnTop + fenceH), width: picket, height: fenceH))
                fx += picket * 3.2
            }

            // Lawn (cool and dark so the lit table reads first).
            let lawn = CGRect(x: 0, y: uy(lawnTop), width: W, height: lawnTop)
            GameArt.linearGradient(ctx, in: lawn, colors: [UIColor(hex: 0x1E3436), UIColor(hex: 0x15232B), UIColor(hex: 0x0F1722)],
                                   locations: [0, 0.4, 1], start: CGPoint(x: 0, y: lawn.minY), end: CGPoint(x: 0, y: lawn.maxY))
            ctx.saveGState()
            ctx.addRect(lawn)
            ctx.clip()
            FlatArt.glow(ctx, center: CGPoint(x: W * 0.5, y: lawn.minY + H * 0.02), radius: W * 0.75,
                         color: Theme.Dusk.glow, strength: 0.1)
            ctx.restoreGState()

            // String lights (the one warm light source), strung between the near trees.
            let l1a = CGPoint(x: W * 0.04, y: uy(lawnTop + H * 0.2)), l1b = CGPoint(x: W * 0.97, y: uy(lawnTop + H * 0.19))
            FlatArt.stringLights(ctx, from: l1a, to: l1b, sag: H * 0.05, bulbs: 12, bulbRadius: max(2.2, W * 0.0068))
            let l2a = CGPoint(x: W * 0.05, y: uy(lawnTop + H * 0.27)), l2b = CGPoint(x: W * 0.95, y: uy(lawnTop + H * 0.31))
            ctx.saveGState()
            ctx.setAlpha(0.75)
            FlatArt.stringLights(ctx, from: l2a, to: l2b, sag: H * 0.07, bulbs: 10, bulbRadius: max(1.8, W * 0.0055))
            ctx.restoreGState()

            // Table: legs + soft shadow on the lawn, then the top.
            let legH = H * 0.16
            ctx.setFillColor(Theme.Dusk.ink.withAlphaComponent(0.55).cgColor)
            ctx.fillEllipse(in: CGRect(x: farL.x - W * 0.08, y: uy(farL.y) + legH * 0.75, width: farR.x - farL.x + W * 0.16,
                                       height: legH * 0.5))
            ctx.setFillColor(Theme.Dusk.ink.cgColor)
            let legW = max(3, (farR.x - farL.x) * 0.025)
            for (p, dx) in [(farL, legW * 1.5), (farR, -legW * 2.5)] {
                ctx.fill(CGRect(x: p.x + dx, y: uy(p.y), width: legW, height: legH))
            }
            // Table top polygon (near end may be far below the screen: clip to the scene).
            let nearZ = 0.0
            let corners = [Vec3(-P.tableHalfWidth, 0, P.tableLength), Vec3(P.tableHalfWidth, 0, P.tableLength),
                           Vec3(P.tableHalfWidth, 0, nearZ), Vec3(-P.tableHalfWidth, 0, nearZ)].map { up(cam.project($0)) }
            let top = UIBezierPath()
            top.move(to: corners[0])
            for c in corners.dropFirst() { top.addLine(to: c) }
            top.close()
            // Apron (table edge thickness) as a slightly darker band under the far edge.
            let apron = UIBezierPath()
            apron.move(to: corners[0])
            apron.addLine(to: corners[1])
            apron.addLine(to: CGPoint(x: corners[1].x, y: corners[1].y + max(3, H * 0.008)))
            apron.addLine(to: CGPoint(x: corners[0].x, y: corners[0].y + max(3, H * 0.008)))
            apron.close()
            ctx.addPath(apron.cgPath)
            ctx.setFillColor(UIColor(hex: 0x10241F).cgColor)
            ctx.fillPath()
            ctx.saveGState()
            ctx.addPath(top.cgPath)
            ctx.clip()
            GameArt.linearGradient(ctx, in: rect, colors: [tableFar, tableTop, UIColor(hex: 0x173B39)], locations: [0, 0.45, 1],
                                   start: CGPoint(x: 0, y: corners[0].y), end: CGPoint(x: 0, y: H))
            // Warm pool of string-light light on the far half.
            FlatArt.glow(ctx, center: up(cam.project(Vec3(0, 0, P.rackMidZ - 0.15))), radius: W * 0.55,
                         color: Theme.Dusk.glow, strength: 0.14)
            // Lines: white side lines, the long center line, the mid-table line.
            func line(_ a: Vec3, _ b: Vec3, width: Double, alpha: CGFloat) {
                // Draw as a thin quad on the table (perspective-correct width).
                let n = Vec3(width / 2, 0, 0)
                let along = (b - a).normalized
                let side = abs(along.x) > 0.5 ? Vec3(0, 0, width / 2) : n
                let pts = [a - side, b - side, b + side, a + side].map { up(cam.project($0)) }
                let path = UIBezierPath()
                path.move(to: pts[0])
                for p in pts.dropFirst() { path.addLine(to: p) }
                path.close()
                ctx.addPath(path.cgPath)
                ctx.setFillColor(UIColor(white: 1, alpha: alpha).cgColor)
                ctx.fillPath()
            }
            let e = P.tableHalfWidth - 0.012
            line(Vec3(-e, 0, 0), Vec3(-e, 0, P.tableLength - 0.012), width: 0.014, alpha: 0.5)
            line(Vec3(e, 0, 0), Vec3(e, 0, P.tableLength - 0.012), width: 0.014, alpha: 0.5)
            line(Vec3(-e, 0, P.tableLength - 0.012), Vec3(e, 0, P.tableLength - 0.012), width: 0.014, alpha: 0.5)
            line(Vec3(0, 0, 0), Vec3(0, 0, P.tableLength - 0.03), width: 0.006, alpha: 0.16)
            ctx.restoreGState()
        }
    }

    /// Tree silhouettes standing on `baseline` (UIKit coords): round backyard trees and a few pines, each shape
    /// filled on its own (flat, one color).
    static func treeLine(_ ctx: CGContext, _ rect: CGRect, baseline: CGFloat, height: CGFloat, color: UIColor, seed: UInt64,
                         spacing: CGFloat) {
        var rng = SeededRandom(raw: seed, stream: 71)
        ctx.setFillColor(color.cgColor)
        var x = rect.minX
        while x < rect.maxX {
            let h = height * CGFloat(0.6 + 0.4 * rng.unit())
            if rng.chance(0.35) {
                // Pine: three overlapping tiers on a short trunk (a calmer silhouette than one big triangle).
                let w = h * 0.42
                ctx.fill(CGRect(x: x - w * 0.045, y: baseline - h * 0.12, width: w * 0.09, height: h * 0.12))
                let tiers: [(base: CGFloat, top: CGFloat, half: CGFloat)] = [(0.08, 0.58, 0.5), (0.33, 0.8, 0.39),
                                                                             (0.56, 1.0, 0.27)]
                for t in tiers {
                    ctx.move(to: CGPoint(x: x - w * t.half, y: baseline - h * t.base))
                    ctx.addLine(to: CGPoint(x: x + w * t.half, y: baseline - h * t.base))
                    ctx.addLine(to: CGPoint(x: x, y: baseline - h * t.top))
                    ctx.closePath()
                    ctx.fillPath()
                }
                x += w * spacing * CGFloat(1 + rng.unit())
            } else {
                // Round tree: a few overlapping crowns on a short trunk.
                let r = h * CGFloat(0.26 + 0.06 * rng.unit())
                ctx.fill(CGRect(x: x - r * 0.12, y: baseline - h * 0.45, width: r * 0.24, height: h * 0.45))
                let crowns: [(CGFloat, CGFloat, CGFloat)] = [(0, -h + r, 1), (-r * 0.7, -h * 0.55, 0.78), (r * 0.72, -h * 0.58, 0.8),
                                                             (0, -h * 0.5, 0.9)]
                for (dx, dy, k) in crowns {
                    let rr = r * k
                    ctx.fillEllipse(in: CGRect(x: x + dx - rr, y: baseline + dy - rr, width: rr * 2, height: rr * 2))
                }
                x += r * 2 * spacing * CGFloat(1.1 + 0.8 * rng.unit())
            }
        }
        ctx.fill(CGRect(x: rect.minX, y: baseline - 1, width: rect.width, height: 2))
    }

    // MARK: Cups

    struct CupGeometry: Equatable {
        var radius: CGFloat      // rim radius (pt)
        var height: CGFloat      // rim center -> bottom center (pt)
        var aspect: CGFloat      // rim ellipse height / width
        var bottomRadius: CGFloat
        var key: String { "\(Int(radius * 4))-\(Int(height * 4))-\(Int(aspect * 100))" }
    }

    static func cupGeometry(cam: CupPongCamera, spot: CupPongCupSpot) -> CupGeometry {
        let top = cam.project(Vec3(spot.x, P.cupHeight, spot.z))
        let bottom = cam.project(Vec3(spot.x, 0, spot.z))
        let back = cam.project(Vec3(spot.x, P.cupHeight, spot.z + P.cupTopRadius))
        let front = cam.project(Vec3(spot.x, P.cupHeight, spot.z - P.cupTopRadius))
        let s = cam.scale(Vec3(spot.x, P.cupHeight, spot.z))
        let r = s * CGFloat(P.cupTopRadius)
        let aspect = max(CupPongCamera.minRimAspect, (back.y - front.y) / (2 * r))
        return CupGeometry(radius: r, height: top.y - bottom.y, aspect: aspect,
                           bottomRadius: cam.scale(Vec3(spot.x, 0, spot.z)) * CGFloat(P.cupBottomRadius))
    }

    /// Canvas for a cup texture, with the rim center at `anchor` (fractions, SpriteKit: y up).
    static func cupCanvas(_ g: CupGeometry) -> (size: CGSize, rimCenter: CGPoint) {
        let pad: CGFloat = 2
        let e = g.radius * g.aspect
        let w = ceil(g.radius * 2 + pad * 2)
        let h = ceil(e + g.height + g.bottomRadius * g.aspect + pad * 2)
        return (CGSize(width: w, height: h), CGPoint(x: w / 2, y: pad + e))   // UIKit coords
    }

    static func anchor(_ g: CupGeometry) -> CGPoint {
        let c = cupCanvas(g)
        return CGPoint(x: 0.5, y: 1 - c.rimCenter.y / c.size.height)
    }

    /// The cup's mouth: white rim ring + dark interior. Drawn BEHIND the ball.
    static func cupMouth(_ g: CupGeometry) -> SKTexture {
        let c = cupCanvas(g)
        return GameArt.texture("cup-mouth-\(g.key)", size: c.size) { ctx, _ in
            let r = g.radius, e = r * g.aspect, o = c.rimCenter
            let band = max(1.5, r * 0.1)
            ctx.setFillColor(rimWhite.cgColor)
            ctx.fillEllipse(in: CGRect(x: o.x - r, y: o.y - e, width: r * 2, height: e * 2))
            let ir = r - band, ie = e - band * g.aspect * 1.1
            let inner = CGRect(x: o.x - ir, y: o.y - ie, width: ir * 2, height: ie * 2)
            ctx.setFillColor(mouth.cgColor)
            ctx.fillEllipse(in: inner)
            // Lit back inner wall (one soft tone, no gloss).
            ctx.saveGState()
            ctx.addEllipse(in: inner)
            ctx.clip()
            ctx.setFillColor(mouthLow.cgColor)
            ctx.fillEllipse(in: CGRect(x: o.x - ir * 1.1, y: o.y - ie * 1.9, width: ir * 2.2, height: ie * 2.1))
            ctx.restoreGState()
        }
    }

    /// The cup's body + front half of the rim band. Drawn IN FRONT of a ball that dropped in.
    static func cupBody(_ g: CupGeometry) -> SKTexture {
        let c = cupCanvas(g)
        return GameArt.texture("cup-body-\(g.key)", size: c.size) { ctx, _ in
            let r = g.radius, e = r * g.aspect, o = c.rimCenter
            let rb = g.bottomRadius, eb = rb * g.aspect
            let by = o.y + g.height
            // Top edge = the rim's front arc (lower half of the ellipse on screen); bottom = the base ellipse's front.
            let k: CGFloat = 0.5523
            let bodyPath = CGMutablePath()
            bodyPath.move(to: CGPoint(x: o.x - r, y: o.y))
            bodyPath.addCurve(to: CGPoint(x: o.x, y: o.y + e), control1: CGPoint(x: o.x - r, y: o.y + e * k),
                              control2: CGPoint(x: o.x - r * k, y: o.y + e))
            bodyPath.addCurve(to: CGPoint(x: o.x + r, y: o.y), control1: CGPoint(x: o.x + r * k, y: o.y + e),
                              control2: CGPoint(x: o.x + r, y: o.y + e * k))
            bodyPath.addLine(to: CGPoint(x: o.x + rb, y: by))
            bodyPath.addCurve(to: CGPoint(x: o.x, y: by + eb), control1: CGPoint(x: o.x + rb, y: by + eb * k),
                              control2: CGPoint(x: o.x + rb * k, y: by + eb))
            bodyPath.addCurve(to: CGPoint(x: o.x - rb, y: by), control1: CGPoint(x: o.x - rb * k, y: by + eb),
                              control2: CGPoint(x: o.x - rb, y: by + eb * k))
            bodyPath.closeSubpath()
            ctx.addPath(bodyPath)
            ctx.setFillColor(cupRed.cgColor)
            ctx.fillPath()
            // Two-tone: the right side in shade (light from the string lights, upper-left).
            ctx.saveGState()
            ctx.addPath(bodyPath)
            ctx.clip()
            let shade = CGMutablePath()
            shade.move(to: CGPoint(x: o.x + r * 0.38, y: o.y - e))
            shade.addLine(to: CGPoint(x: o.x + r * 1.2, y: o.y - e))
            shade.addLine(to: CGPoint(x: o.x + rb * 1.2, y: by + eb * 2))
            shade.addLine(to: CGPoint(x: o.x + rb * 0.3, y: by + eb * 2))
            shade.closeSubpath()
            ctx.addPath(shade)
            ctx.setFillColor(cupShade.cgColor)
            ctx.fillPath()
            // White rim band (front half), following the rim.
            let band = max(1.6, g.height * 0.1)
            let bandPath = CGMutablePath()
            bandPath.addEllipse(in: CGRect(x: o.x - r - 1, y: o.y - e + band, width: r * 2 + 2, height: e * 2))
            ctx.addPath(bandPath)
            ctx.addRect(CGRect(x: o.x - r - 1, y: o.y, width: r * 2 + 2, height: band))
            ctx.setFillColor(rimWhite.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            // Re-draw the rim's front edge crisply (white) on top.
            ctx.setStrokeColor(rimWhite.cgColor)
            ctx.setLineWidth(max(1, r * 0.06))
            let edge = CGMutablePath()
            edge.move(to: CGPoint(x: o.x - r, y: o.y))
            edge.addCurve(to: CGPoint(x: o.x, y: o.y + e), control1: CGPoint(x: o.x - r, y: o.y + e * k),
                          control2: CGPoint(x: o.x - r * k, y: o.y + e))
            edge.addCurve(to: CGPoint(x: o.x + r, y: o.y), control1: CGPoint(x: o.x + r * k, y: o.y + e),
                          control2: CGPoint(x: o.x + r, y: o.y + e * k))
            ctx.addPath(edge)
            ctx.strokePath()
        }
    }

    // MARK: Ball, shadow, pips, fx

    static func ball(side: CGFloat) -> SKTexture {
        let s = max(8, ceil(side))
        return GameArt.texture("cup-ball", size: CGSize(width: s, height: s)) { ctx, rect in
            FlatArt.flatBall(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2 - 0.5,
                             color: ballWhite, shade: 0.14)
        }
    }

    static func shadow() -> SKTexture {
        GameArt.texture("cup-shadow", size: CGSize(width: 64, height: 32)) { ctx, rect in
            GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.height / 2,
                                   colors: [UIColor(white: 0, alpha: 0.55), UIColor(white: 0, alpha: 0)])
        }
    }

    /// A firefly: a tiny warm core in a soft halo (idle ambience over the lawn).
    static func firefly() -> SKTexture {
        GameArt.texture("cup-firefly", size: CGSize(width: 24, height: 24)) { ctx, rect in
            GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                                   colors: [Theme.Dusk.gold.withAlphaComponent(0.95), Theme.Dusk.gold.withAlphaComponent(0.25),
                                            Theme.Dusk.gold.withAlphaComponent(0)], locations: [0, 0.22, 1])
        }
    }

    enum Pip { case ready, made, miss, empty }

    static func pip(_ kind: Pip) -> SKTexture {
        GameArt.texture("cup-pip-\(kind)", size: CGSize(width: 24, height: 24)) { ctx, rect in
            let c = CGPoint(x: rect.midX, y: rect.midY)
            switch kind {
            case .ready:
                FlatArt.flatBall(ctx, center: c, radius: 7, color: ballWhite, shade: 0.14)
            case .made:
                ctx.setFillColor(Theme.Dusk.mint.cgColor)
                ctx.fillEllipse(in: CGRect(x: c.x - 7, y: c.y - 7, width: 14, height: 14))
                ctx.setStrokeColor(Theme.Dusk.ink.cgColor)
                ctx.setLineWidth(2)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                ctx.move(to: CGPoint(x: c.x - 3.2, y: c.y + 0.2))
                ctx.addLine(to: CGPoint(x: c.x - 0.8, y: c.y + 2.6))
                ctx.addLine(to: CGPoint(x: c.x + 3.4, y: c.y - 2.4))
                ctx.strokePath()
            case .miss:
                ctx.setStrokeColor(UIColor(white: 1, alpha: 0.35).cgColor)
                ctx.setLineWidth(1.5)
                ctx.strokeEllipse(in: CGRect(x: c.x - 6, y: c.y - 6, width: 12, height: 12))
            case .empty:
                ctx.setFillColor(UIColor(white: 1, alpha: 0.18).cgColor)
                ctx.fillEllipse(in: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8))
            }
        }
    }

    /// Glass tray behind the pips (SpriteKit approximation: ink @ 55% + hairline).
    static func tray(size: CGSize) -> SKTexture {
        GameArt.texture("cup-tray", size: size) { ctx, rect in
            let path = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: rect.height / 2)
            ctx.addPath(path.cgPath)
            ctx.setFillColor(Theme.Dusk.ink.withAlphaComponent(0.55).cgColor)
            ctx.fillPath()
            ctx.addPath(path.cgPath)
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.12).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }
}
