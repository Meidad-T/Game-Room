import UIKit
import SpriteKit

// RENDERING ONLY. Nothing in this file affects outcomes, so it may use any math (Foundation sin/cos/exp...).

/// The view from behind the shooter: a pinhole camera plus a small "look into the ring" warp around the rim
/// (a true camera at rim height sees the ring edge-on; casual games show it as a readable ellipse).
/// Everything near the hoop (rim, net, ball) goes through the same `project`, so the ball still visibly
/// passes through the ring exactly where the simulation says.
struct HoopsCamera {
    typealias P = HoopsPhysics
    static let eyeY = 3.0
    static let eyeZ = -3.2
    /// Rim ellipse height / width on screen.
    static let rimAspect: CGFloat = 0.25

    var focal: CGFloat = 900
    var cx: CGFloat = 195
    var horizon: CGFloat = 400
    var warpK: CGFloat = 0

    /// Fits the scene into `area`: release point at 15% (raised if needed so the resting ball's bottom clears
    /// `area.minY + ballClearance`), rim at 64% of the height, board <= 86% of the width.
    static func fit(_ area: CGRect, ballClearance: CGFloat = 0) -> HoopsCamera {
        var release: CGFloat = 0.15
        var c = fit(area, releaseAt: release)
        for _ in 0..<4 {
            let bottom = c.projectBall(P.release).y - c.scale(P.release.z) * CGFloat(P.ballRadius)
            let need = area.minY + ballClearance - bottom
            guard need > 0.5 else { break }
            release = min(0.3, release + need / max(1, area.height))
            c = fit(area, releaseAt: release)
        }
        return c
    }

    private static func fit(_ area: CGRect, releaseAt release: CGFloat) -> HoopsCamera {
        var c = HoopsCamera()
        let relT = (lift(P.release.y - P.ballRadius) + P.ballRadius - eyeY) / (P.release.z - eyeZ)
        let rimT = (P.rimHeight - eyeY) / (P.rimZ - eyeZ)
        let fH = area.height * (0.64 - release) / CGFloat(rimT - relT)
        let fW = area.width * 0.86 * CGFloat(P.boardZ - eyeZ) / CGFloat(2 * P.boardHalfWidth)
        c.focal = max(50, min(fH, fW))
        c.cx = area.midX
        c.horizon = area.minY + area.height * 0.64 - c.focal * CGFloat(rimT)
        // Warp strength so the ring reads as an ellipse of `rimAspect`.
        let r = P.rimRadius
        let s = c.scale(P.rimZ)
        let back = c.flat(Vec3(0, P.rimHeight, P.rimZ + r)).y, front = c.flat(Vec3(0, P.rimHeight, P.rimZ - r)).y
        let want = rimAspect * CGFloat(2 * r) * s
        c.warpK = (want - (back - front)) / CGFloat(2 * r * warpZ(r))
        return c
    }

    func depth(_ z: Double) -> CGFloat { CGFloat(max(0.45, z - Self.eyeZ)) }
    func scale(_ z: Double) -> CGFloat { focal / depth(z) }

    private static func warpZ(_ dz: Double) -> Double { let a = dz / 0.36, a2 = a * a; return exp(-(a2 * a2 * a2)) }
    private static func warpY(_ dy: Double) -> Double { let b = dy / 0.45, b2 = b * b; return exp(-(b2 * b2)) }

    func warp(_ p: Vec3) -> CGFloat {
        let dz = p.z - P.rimZ
        return warpK * CGFloat(dz * Self.warpZ(dz) * Self.warpY(p.y - P.rimHeight))
    }

    // Below `liftTop` heights are smoothly squashed (factor `liftK`) so the floor sits higher on screen and a
    // made ball does not drop all the way to the bottom. Identity at rim/board/net heights.
    static let liftTop = 2.45, liftWidth = 0.7, liftK = 0.5

    static func lift(_ y: Double) -> Double {
        let d = liftTop - y
        guard d > 0 else { return y }
        let ramp = d < liftWidth ? d * d / (2 * liftWidth) : d - liftWidth / 2
        return y + (1 - liftK) * ramp
    }

    private func raw(_ x: Double, _ y: Double, _ z: Double) -> CGPoint {
        let s = scale(z)
        return CGPoint(x: cx + s * CGFloat(x), y: horizon + s * CGFloat(y - Self.eyeY))
    }

    /// Pinhole (with the low-height squash), for flat things like the board and the floor.
    func flat(_ p: Vec3) -> CGPoint { raw(p.x, Self.lift(p.y), p.z) }

    func project(_ p: Vec3) -> CGPoint {
        var q = flat(p)
        q.y += warp(p)
        return q
    }

    /// Ball center: lifted by its bottom point so a ball on the floor touches the (squashed) floor.
    func projectBall(_ p: Vec3) -> CGPoint {
        let r = P.ballRadius
        var q = raw(p.x, Self.lift(p.y - r) + r, p.z)
        q.y += warp(p)
        return q
    }

    func pt(_ x: Double, _ y: Double, _ z: Double) -> CGPoint { project(Vec3(x, y, z)) }
}

/// Code-drawn art for Hoops (CoreGraphics -> cached SKTextures), "Dusk & calm" style (docs/DESIGN.md).
enum HoopsArt {
    typealias P = HoopsPhysics

    static let swishGold = Theme.Dusk.gold
    static let makeGreen = Theme.Dusk.mint

    /// Stable cache-key text for a color (UIColor.hashValue is not guaranteed to identify the RGBA value).
    static func colorKey(_ c: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return [r, g, b, a].map { String(Int(($0 * 255).rounded())) }.joined(separator: ".")
    }

    /// A sprite texture covering `box` (scene coordinates) + a converter from scene points to texture points.
    static func sprite(_ key: String, box: CGRect, scale: CGFloat = 0,
                       _ draw: (CGContext, (CGPoint) -> CGPoint) -> Void) -> SKTexture {
        let b = box.integral
        return GameArt.texture(key, size: b.size, scale: scale) { ctx, _ in
            draw(ctx) { CGPoint(x: $0.x - b.minX, y: b.maxY - $0.y) }
        }
    }

    static func polygon(_ ctx: CGContext, _ pts: [CGPoint]) {
        guard let f = pts.first else { return }
        ctx.move(to: f)
        for p in pts.dropFirst() { ctx.addLine(to: p) }
        ctx.closePath()
    }

    /// Tiny deterministic generator for decoration layouts (so textures are stable between launches).
    struct Noise {
        var s: UInt64
        mutating func next() -> Double {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return Double((s >> 11) & 0xFFFFF) / Double(0xFFFFF)
        }
    }

    // MARK: Background (outdoor court at dusk, static)

    /// Chain-link fence behind the court (decor), and the far end of the court surface.
    static let fenceZ = 10.0
    static let fenceHeight = 3.3
    static let baselineZ = P.boardZ + 1.2
    static let keyHalf = 1.25
    /// Free-throw line (stylized: far enough forward that the key ends on screen and the court shows under the ball).
    static let freeThrowZ = 2.65
    /// The two warm court lights (decor): x = ±lampX, behind the fence, lamp head at lampY.
    static let lampX = 2.35, lampZ = 12.5, lampY = 5.6

    static let courtFar = UIColor(hex: 0x355A63)
    static let courtNear = UIColor(hex: 0x1D3A41)
    static let keyColor = UIColor(hex: 0x2E5F63)
    static let poleColor = UIColor(hex: 0x3A3B60)
    static let treeColor = UIColor(hex: 0x22344A)

    static func background(size: CGSize, cam: HoopsCamera, key: String) -> SKTexture {
        GameArt.texture("hoops-dusk-\(key)", size: size, scale: 2) { ctx, rect in
            let H = rect.height, W = rect.width
            func ui(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: H - p.y) }
            func fp(_ x: Double, _ z: Double) -> CGPoint { ui(cam.flat(Vec3(x, 0, z))) }
            func wp(_ x: Double, _ y: Double, _ z: Double) -> CGPoint { ui(cam.flat(Vec3(x, y, z))) }
            let hy = H - cam.horizon
            let fenceBase = fp(0, fenceZ).y
            let fenceTop = wp(0, fenceHeight, fenceZ).y
            let u = max(20, fenceBase - hy)   // scenery scale (~a quarter of the play area)

            // 1. Sky: gradient down to the horizon, warm glow, a few stars.
            FlatArt.sky(ctx, CGRect(x: 0, y: 0, width: W, height: hy))
            ctx.setFillColor(Theme.Dusk.skyLow.cgColor)
            ctx.fill(CGRect(x: 0, y: hy, width: W, height: H - hy))
            FlatArt.glow(ctx, center: CGPoint(x: W * 0.5, y: hy + u * 0.1), radius: max(W, u * 4) * 0.95,
                         color: Theme.Dusk.horizon, strength: 0.5)
            FlatArt.glow(ctx, center: CGPoint(x: W * 0.5, y: hy + u * 0.1), radius: W * 0.42, color: Theme.Dusk.glow, strength: 0.22)
            FlatArt.stars(ctx, CGRect(x: 0, y: 0, width: W, height: hy), count: 44, seed: 0x484F4F5053, maxY: hy - u * 1.1)

            // 2. Far skyline (lighter, bluer), fading into haze at its base.
            FlatArt.skyline(ctx, rect, baseline: hy + u * 0.08, height: u * 0.55, color: UIColor(hex: 0x3F3A6C),
                            windowColor: Theme.Dusk.glow, seed: 0x5359)
            GameArt.linearGradient(ctx, in: CGRect(x: 0, y: hy - u * 0.7, width: W, height: u * 0.8),
                                   colors: [Theme.Dusk.mist.withAlphaComponent(0), Theme.Dusk.mist.withAlphaComponent(0.5)],
                                   start: CGPoint(x: 0, y: hy - u * 0.7), end: CGPoint(x: 0, y: hy + u * 0.1))

            // 3. Park trees, then the dark ground beyond the fence.
            trees(ctx, rect, baseline: hy + u * 0.34, height: u * 0.62, color: treeColor, seed: 0x7EE5, density: 1.3)
            FlatArt.hills(ctx, rect, baseline: hy + u * 0.52, amplitude: u * 0.06, color: Theme.Dusk.nearHill, seed: 0x6E, bumps: 2)
            GameArt.linearGradient(ctx, in: CGRect(x: 0, y: hy + u * 0.4, width: W, height: fenceBase - hy - u * 0.4),
                                   colors: [Theme.Dusk.mist.withAlphaComponent(0.16), Theme.Dusk.mist.withAlphaComponent(0)],
                                   start: CGPoint(x: 0, y: hy + u * 0.4), end: CGPoint(x: 0, y: fenceBase))

            // 4. Court lights: slim poles behind the fence, warm lamp heads with a soft glow.
            let ls = cam.scale(lampZ)
            for side in [-1.0, 1.0] {
                let base = wp(side * lampX, 0, lampZ), top = wp(side * lampX, lampY, lampZ)
                let pw = max(2, ls * 0.07)
                ctx.setFillColor(poleColor.shade(-0.25).cgColor)
                ctx.fill(CGRect(x: base.x - pw / 2, y: top.y, width: pw, height: base.y - top.y))
                let head = CGPoint(x: top.x - CGFloat(side) * ls * 0.18, y: top.y - ls * 0.06)
                FlatArt.glow(ctx, center: head, radius: ls * 2.2, color: Theme.Dusk.glow, strength: 0.42)
                ctx.setFillColor(poleColor.shade(-0.25).cgColor)
                ctx.fill(CGRect(x: min(top.x, head.x) - pw / 2, y: top.y - pw / 2, width: abs(head.x - top.x) + pw, height: pw))
                let hr = CGRect(x: head.x - ls * 0.32, y: head.y - ls * 0.09, width: ls * 0.64, height: ls * 0.18)
                ctx.addPath(UIBezierPath(roundedRect: hr, cornerRadius: hr.height * 0.4).cgPath)
                ctx.setFillColor(poleColor.cgColor)
                ctx.fillPath()
                let lens = hr.insetBy(dx: hr.width * 0.08, dy: 0).offsetBy(dx: 0, dy: hr.height * 0.45)
                ctx.addPath(UIBezierPath(roundedRect: CGRect(x: lens.minX, y: lens.minY, width: lens.width, height: hr.height * 0.42),
                                         cornerRadius: hr.height * 0.2).cgPath)
                ctx.setFillColor(Theme.Dusk.glow.cgColor)
                ctx.fillPath()
            }

            // 5. Chain-link fence: thin diamond mesh, slim posts, a top rail.
            let fs = cam.scale(fenceZ)
            let fenceRect = CGRect(x: 0, y: fenceTop, width: W, height: fenceBase - fenceTop)
            ctx.saveGState()
            ctx.clip(to: fenceRect)
            GameArt.linearGradient(ctx, in: fenceRect, colors: [UIColor(white: 1, alpha: 0.0), UIColor(white: 1, alpha: 0.04)],
                                   start: CGPoint(x: 0, y: fenceRect.minY), end: CGPoint(x: 0, y: fenceRect.maxY))
            let cell = max(5, fs * 0.16)
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.1).cgColor)
            ctx.setLineWidth(0.6)
            var d = -fenceRect.height
            while d < W + fenceRect.height {
                ctx.move(to: CGPoint(x: d, y: fenceRect.minY)); ctx.addLine(to: CGPoint(x: d + fenceRect.height, y: fenceRect.maxY))
                ctx.move(to: CGPoint(x: d + fenceRect.height, y: fenceRect.minY)); ctx.addLine(to: CGPoint(x: d, y: fenceRect.maxY))
                d += cell
            }
            ctx.strokePath()
            ctx.restoreGState()
            let postW = max(1.5, fs * 0.05)
            ctx.setFillColor(UIColor(hex: 0x4A4772).cgColor)
            var px = -9.0
            while px <= 9.0 {
                let p = fp(px, fenceZ)
                ctx.fill(CGRect(x: p.x - postW / 2, y: fenceTop - postW, width: postW, height: fenceBase - fenceTop + postW))
                px += 2.6
            }
            ctx.fill(CGRect(x: 0, y: fenceTop - postW * 0.9, width: W, height: postW * 0.8))
            ctx.setFillColor(UIColor(white: 1, alpha: 0.16).cgColor)
            ctx.fill(CGRect(x: 0, y: fenceTop - postW * 0.9, width: W, height: 0.6))

            // 6. Court surface: flat, lighter and hazier far away, richer near.
            let floorRect = CGRect(x: 0, y: fenceBase, width: W, height: H - fenceBase)
            GameArt.linearGradient(ctx, in: floorRect, colors: [courtFar, courtNear.shade(0.06), courtNear],
                                   locations: [0, 0.45, 1], start: CGPoint(x: 0, y: fenceBase), end: CGPoint(x: 0, y: H))
            ctx.setFillColor(Theme.Dusk.ink.withAlphaComponent(0.35).cgColor)
            ctx.fill(CGRect(x: 0, y: fenceBase, width: W, height: max(1, fs * 0.03)))

            // The key (lighter teal), baseline -> free-throw line.
            polygon(ctx, [fp(-keyHalf, freeThrowZ), fp(keyHalf, freeThrowZ), fp(keyHalf, baselineZ), fp(-keyHalf, baselineZ)])
            ctx.setFillColor(keyColor.cgColor)
            ctx.fillPath()

            // Warm light pools from the court lights + a soft pool under the hoop.
            for (x, z, r, a) in [(-1.9, 8.4, 2.6, 0.13), (1.9, 8.4, 2.6, 0.13), (0.0, P.rimZ + 0.3, 2.2, 0.08)]
                as [(Double, Double, Double, CGFloat)] {
                let c = fp(x, z)
                let rx = cam.scale(z) * CGFloat(r)
                let ry = max(4, fp(x, z - r).y - c.y)
                ctx.saveGState()
                ctx.translateBy(x: c.x, y: c.y)
                ctx.scaleBy(x: 1, y: ry / rx)
                GameArt.radialGradient(ctx, center: .zero, radius: rx,
                                       colors: [Theme.Dusk.glow.withAlphaComponent(a), Theme.Dusk.glow.withAlphaComponent(0)])
                ctx.restoreGState()
            }

            // Court lines (thin floor quads so they foreshorten correctly).
            let lw = 0.05
            func line(_ x0: Double, _ z0: Double, _ x1: Double, _ z1: Double) {
                let dx = x1 - x0, dz = z1 - z0, l = max(1e-6, (dx * dx + dz * dz).squareRoot())
                let nx = -dz / l * lw / 2, nz = dx / l * lw / 2
                polygon(ctx, [fp(x0 + nx, z0 + nz), fp(x1 + nx, z1 + nz), fp(x1 - nx, z1 - nz), fp(x0 - nx, z0 - nz)])
                ctx.fillPath()
            }
            func arc(radius: Double, cz: Double, steps: Int) {
                var prev: (Double, Double)? = nil
                for i in 0...steps {
                    let a = Double.pi * Double(i) / Double(steps)
                    let pnt = (radius * cos(a), cz - radius * sin(a))
                    if let q = prev { line(q.0, q.1, pnt.0, pnt.1) }
                    prev = pnt
                }
            }
            ctx.setFillColor(UIColor(white: 1, alpha: 0.72).cgColor)
            line(-20, baselineZ, 20, baselineZ)
            line(-keyHalf, freeThrowZ, -keyHalf, baselineZ)
            line(keyHalf, freeThrowZ, keyHalf, baselineZ)
            line(-keyHalf, freeThrowZ, keyHalf, freeThrowZ)
            arc(radius: keyHalf, cz: freeThrowZ, steps: 36)
            ctx.setFillColor(UIColor(white: 1, alpha: 0.4).cgColor)
            arc(radius: 0.8, cz: P.rimZ, steps: 28)

            // Haze over the far court (depth), soft vignette.
            GameArt.linearGradient(ctx, in: CGRect(x: 0, y: fenceBase, width: W, height: u * 0.9),
                                   colors: [Theme.Dusk.mist.withAlphaComponent(0.16), Theme.Dusk.mist.withAlphaComponent(0)],
                                   start: CGPoint(x: 0, y: fenceBase), end: CGPoint(x: 0, y: fenceBase + u * 0.9))
            GameArt.radialGradient(ctx, center: CGPoint(x: W / 2, y: H * 0.5), radius: max(W, H) * 0.78,
                                   colors: [Theme.Dusk.ink.withAlphaComponent(0), Theme.Dusk.ink.withAlphaComponent(0),
                                            Theme.Dusk.ink.withAlphaComponent(0.4)], locations: [0, 0.62, 1])
        }
    }

    /// Tree-line silhouettes (pines + round trees). Same idea as `FlatArt.trees`, but each shape is filled before
    /// its trunk: `CGContext.fill(rect)` clears the current path, so FlatArt's version only shows the trunks.
    static func trees(_ ctx: CGContext, _ rect: CGRect, baseline: CGFloat, height: CGFloat, color: UIColor,
                      seed: UInt64, density: CGFloat = 1) {
        var rng = Noise(s: seed)
        var x = rect.minX - height * 0.3
        ctx.setFillColor(color.cgColor)
        while x < rect.maxX + height * 0.3 {
            let h = height * CGFloat(0.55 + 0.45 * rng.next())
            let w = h * CGFloat(0.38 + 0.2 * rng.next())
            if rng.next() < 0.55 {
                for t in 0..<3 {
                    let ty = baseline - h * CGFloat(t) / 4 * 0.9
                    let tw = w * (1 - CGFloat(t) * 0.22)
                    ctx.move(to: CGPoint(x: x - tw / 2, y: ty))
                    ctx.addLine(to: CGPoint(x: x + tw / 2, y: ty))
                    ctx.addLine(to: CGPoint(x: x, y: ty - h * 0.5))
                    ctx.closePath()
                }
            } else {
                let r = w * 0.55
                ctx.addEllipse(in: CGRect(x: x - r, y: baseline - h * 0.95, width: r * 2, height: r * 2.1))
                ctx.addEllipse(in: CGRect(x: x - r * 1.25, y: baseline - h * 0.62, width: r * 1.3, height: r * 1.3))
                ctx.addEllipse(in: CGRect(x: x - r * 0.05, y: baseline - h * 0.66, width: r * 1.3, height: r * 1.3))
                ctx.addRect(CGRect(x: x - w * 0.06, y: baseline - h * 0.3, width: w * 0.12, height: h * 0.3))
            }
            ctx.fillPath(using: .winding)
            x += w * CGFloat(0.5 + 0.55 * rng.next()) / max(0.3, density)
        }
        // Dense undergrowth: no sky gaps between the trunks.
        ctx.fill(CGRect(x: rect.minX, y: baseline - height * 0.3, width: rect.width, height: rect.maxY - baseline + height * 0.3))
    }

    // MARK: Hoop parts (drawn at hoopX = 0; the stage shifts them)

    /// The board stands on one slim pole behind the baseline (it slides along a floor track on moving rounds).
    static let poleZ = baselineZ + 0.45
    static let poleTop = P.boardBottom + 0.3

    static func supportBox(_ cam: HoopsCamera) -> CGRect {
        let s = cam.scale(poleZ)
        let a = cam.flat(Vec3(-0.35, 0, poleZ)), b = cam.flat(Vec3(0.35, poleTop, poleZ))
        return CGRect(x: a.x, y: a.y - s * 0.08, width: b.x - a.x, height: b.y - a.y + s * 0.08)
    }

    static func support(_ cam: HoopsCamera, key: String) -> SKTexture {
        sprite("hoops-pole-\(key)", box: supportBox(cam)) { ctx, t in
            let s = cam.scale(poleZ)
            let w = max(3, s * 0.1)
            let bottom = t(cam.flat(Vec3(0, 0, poleZ))), top = t(cam.flat(Vec3(0, poleTop, poleZ)))
            // Soft contact shadow + base plate.
            let sh = CGRect(x: bottom.x - w * 2.4, y: bottom.y - w * 0.5, width: w * 4.8, height: w * 1.0)
            ctx.saveGState()
            ctx.translateBy(x: sh.midX, y: sh.midY)
            ctx.scaleBy(x: 1, y: sh.height / sh.width)
            GameArt.radialGradient(ctx, center: .zero, radius: sh.width / 2,
                                   colors: [Theme.Dusk.ink.withAlphaComponent(0.55), Theme.Dusk.ink.withAlphaComponent(0)])
            ctx.restoreGState()
            ctx.addPath(UIBezierPath(roundedRect: CGRect(x: bottom.x - w * 1.1, y: bottom.y - w * 0.5, width: w * 2.2, height: w * 0.55),
                                     cornerRadius: w * 0.2).cgPath)
            ctx.setFillColor(poleColor.shade(-0.2).cgColor)
            ctx.fillPath()
            // Pole: one flat color, the right third a shade darker.
            let r = CGRect(x: bottom.x - w / 2, y: top.y, width: w, height: bottom.y - top.y - w * 0.4)
            ctx.setFillColor(poleColor.cgColor)
            ctx.fill(r)
            ctx.setFillColor(poleColor.shade(-0.22).cgColor)
            ctx.fill(CGRect(x: r.maxX - w * 0.36, y: r.minY, width: w * 0.36, height: r.height))
        }
    }

    /// Floor track the pole slides along (shown on moving-hoop rounds). Static, scene coords.
    static let trackHalf = 1.05

    static func railBox(_ cam: HoopsCamera) -> CGRect {
        let a = cam.flat(Vec3(-trackHalf - 0.2, 0, poleZ - 0.25)), b = cam.flat(Vec3(trackHalf + 0.2, 0, poleZ + 0.25))
        let s = cam.scale(poleZ)
        return CGRect(x: a.x, y: b.y - s * 0.1, width: b.x - a.x, height: a.y - b.y + s * 0.2)
    }

    static func rail(_ cam: HoopsCamera, key: String) -> SKTexture {
        sprite("hoops-track-\(key)", box: railBox(cam)) { ctx, t in
            let s = cam.scale(poleZ)
            let l = t(cam.flat(Vec3(-trackHalf, 0, poleZ))), r = t(cam.flat(Vec3(trackHalf, 0, poleZ)))
            let h = max(2, s * 0.035)
            ctx.addPath(UIBezierPath(roundedRect: CGRect(x: l.x, y: l.y - h / 2, width: r.x - l.x, height: h), cornerRadius: h / 2).cgPath)
            ctx.setFillColor(Theme.Dusk.ink.withAlphaComponent(0.55).cgColor)
            ctx.fillPath()
            GameArt.linearGradient(ctx, in: CGRect(x: l.x, y: l.y - 0.5, width: r.x - l.x, height: 1),
                                   colors: [Theme.Dusk.mint.withAlphaComponent(0), Theme.Dusk.mint.withAlphaComponent(0.55),
                                            Theme.Dusk.mint.withAlphaComponent(0)],
                                   start: CGPoint(x: l.x, y: 0), end: CGPoint(x: r.x, y: 0))
            for p in [l, r] {
                FlatArt.glow(ctx, center: p, radius: h * 4, color: Theme.Dusk.mint, strength: 0.45)
                ctx.setFillColor(Theme.Dusk.mint.cgColor)
                ctx.fillEllipse(in: CGRect(x: p.x - h * 0.7, y: p.y - h * 0.7, width: h * 1.4, height: h * 1.4))
            }
        }
    }

    static func boardRect(_ cam: HoopsCamera) -> CGRect {
        let a = cam.flat(Vec3(-P.boardHalfWidth, P.boardBottom, P.boardZ)), b = cam.flat(Vec3(P.boardHalfWidth, P.boardTop, P.boardZ))
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    static let boardWhite = UIColor(hex: 0xF3F0F8)

    /// Flat glass backboard: white frame, faint panel, thin target square. No gloss, no bevel.
    static func board(_ cam: HoopsCamera, key: String) -> SKTexture {
        let r = boardRect(cam)
        let pad: CGFloat = 10
        return sprite("hoops-board-\(key)", box: r.insetBy(dx: -pad, dy: -pad)) { ctx, t in
            let s = cam.scale(P.boardZ)
            let tl = t(CGPoint(x: r.minX, y: r.maxY))
            let rect = CGRect(x: tl.x, y: tl.y, width: r.width, height: r.height)
            let corner = s * 0.04
            let frame = max(3, s * 0.045)
            let inner = rect.insetBy(dx: frame / 2, dy: frame / 2)
            ctx.addPath(UIBezierPath(roundedRect: inner, cornerRadius: corner).cgPath)
            ctx.setFillColor(UIColor(hex: 0xE6E2F2, alpha: 0.28).cgColor)
            ctx.fillPath()
            ctx.addPath(UIBezierPath(roundedRect: inner, cornerRadius: corner).cgPath)
            ctx.setStrokeColor(boardWhite.cgColor)
            ctx.setLineWidth(frame)
            ctx.strokePath()
            // Target square.
            let a = t(cam.flat(Vec3(-P.targetHalfWidth, P.targetTop, P.boardZ))), b = t(cam.flat(Vec3(P.targetHalfWidth, P.targetBottom, P.boardZ)))
            let sq = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
            ctx.setStrokeColor(boardWhite.withAlphaComponent(0.95).cgColor)
            ctx.setLineWidth(max(2, s * 0.03))
            ctx.stroke(sq)
        }
    }

    /// Rim points (scene coords, hoopX = 0) from angle a0 to a1 (z = rimZ + r·sin a: 0...π = back half).
    static func rimPoints(_ cam: HoopsCamera, _ a0: Double, _ a1: Double, n: Int = 40, radius: Double = P.rimRadius,
                          y: Double = P.rimHeight) -> [CGPoint] {
        (0...n).map { i in
            let a = a0 + (a1 - a0) * Double(i) / Double(n)
            return cam.pt(radius * cos(a), y, P.rimZ + radius * sin(a))
        }
    }

    static func rimBox(_ cam: HoopsCamera) -> CGRect {
        let s = cam.scale(P.rimZ)
        let pts = rimPoints(cam, 0, 2 * .pi) + [cam.flat(Vec3(0, P.rimHeight + 0.04, P.boardZ))]
        let xs = pts.map(\.x), ys = pts.map(\.y)
        let m = max(6, s * 0.06)
        return CGRect(x: xs.min()! - m, y: ys.min()! - m * 1.5, width: xs.max()! - xs.min()! + 2 * m, height: ys.max()! - ys.min()! + 2.5 * m)
    }

    static func tubeWidth(_ cam: HoopsCamera) -> CGFloat { max(3, cam.scale(P.rimZ) * 0.034) }

    static let rimFront = UIColor(hex: 0xF27A3A)
    static let rimBack = UIColor(hex: 0xB9542A)

    /// Flat orange rim, split in a back half (behind the ball/net) and a front half (over them).
    static func rimHalf(front: Bool, cam: HoopsCamera, key: String) -> SKTexture {
        sprite("hoops-rim\(front ? "F" : "B")-dusk-\(key)", box: rimBox(cam)) { ctx, t in
            let tw = tubeWidth(cam)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            if !front {
                // Flat bracket from the back of the ring to the board.
                let b0 = t(cam.pt(-0.07, P.rimHeight, P.rimZ + P.rimRadius)), b1 = t(cam.pt(0.07, P.rimHeight, P.rimZ + P.rimRadius))
                let b2 = t(cam.flat(Vec3(0.1, P.rimHeight + 0.02, P.boardZ))), b3 = t(cam.flat(Vec3(-0.1, P.rimHeight + 0.02, P.boardZ)))
                let b4 = t(cam.flat(Vec3(0.1, P.rimHeight - 0.08, P.boardZ))), b5 = t(cam.flat(Vec3(-0.1, P.rimHeight - 0.08, P.boardZ)))
                ctx.setFillColor(boardWhite.withAlphaComponent(0.85).cgColor)
                polygon(ctx, [b5, b4, b2, b3]); ctx.fillPath()
                ctx.setFillColor(rimBack.cgColor)
                polygon(ctx, [b0, b1, b2, b3]); ctx.fillPath()
                stroke(ctx, rimPoints(cam, 0, .pi).map(t), width: tw, color: rimBack)
            } else {
                stroke(ctx, rimPoints(cam, .pi, 2 * .pi).map(t), width: tw * 1.1, color: rimFront)
            }
        }
    }

    static func stroke(_ ctx: CGContext, _ pts: [CGPoint], width: CGFloat, color: UIColor) {
        guard let f = pts.first else { return }
        ctx.move(to: f)
        for p in pts.dropFirst() { ctx.addLine(to: p) }
        ctx.setStrokeColor(color.cgColor)
        ctx.setLineWidth(width)
        ctx.strokePath()
    }

    // MARK: Ball

    static let ballFrameCount = 24
    static let ballColor = UIColor(hex: 0xEE7C3C)
    static let seamColor = UIColor(hex: 0x4E2412, alpha: 0.72)

    /// Flat ball frames spinning backward about the horizontal screen axis (the shade stays put).
    static func ballFrames() -> [SKTexture] {
        (0..<ballFrameCount).map { i in
            GameArt.texture("hoops-ballflat-\(i)", size: CGSize(width: 100, height: 100), scale: 2.4) { ctx, rect in
                drawBall(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2 - 1,
                         spin: Double(i) / Double(ballFrameCount) * 2 * .pi)
            }
        }
    }

    /// A flat basketball: one soft shade (FlatArt.flatBall) + thin seam lines. UIKit orientation.
    static func drawBall(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat, spin: Double, seams: Bool = true) {
        FlatArt.flatBall(ctx, center: c, radius: r, color: ballColor, shade: 0.2)
        guard seams else { return }
        let circle = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        ctx.saveGState()
        ctx.addEllipse(in: circle)
        ctx.clip()
        // Seams: two great circles + two curved seams, rotated (ball orientation, then backspin about screen x).
        func rot(_ v: (Double, Double, Double)) -> (Double, Double, Double) {
            var (x, y, z) = v
            let az = 0.55, ay = 0.6
            (x, y) = (x * cos(az) - y * sin(az), x * sin(az) + y * cos(az))
            (x, z) = (x * cos(ay) + z * sin(ay), -x * sin(ay) + z * cos(ay))
            (y, z) = (y * cos(spin) - z * sin(spin), y * sin(spin) + z * cos(spin))
            return (x, y, z)
        }
        var curves: [[(Double, Double, Double)]] = []
        let n = 90
        curves.append((0...n).map { let t = Double($0) / Double(n) * 2 * .pi; return (0, cos(t), sin(t)) })
        curves.append((0...n).map { let t = Double($0) / Double(n) * 2 * .pi; return (cos(t), 0, sin(t)) })
        let al = 0.92
        for sgn in [-1.0, 1.0] {
            curves.append((0...n).map { let t = Double($0) / Double(n) * 2 * .pi; return (sgn * cos(al), sin(al) * cos(t), sin(al) * sin(t)) })
        }
        ctx.setStrokeColor(seamColor.cgColor)
        ctx.setLineWidth(max(0.8, r * 0.05))
        ctx.setLineCap(.round)
        for curve in curves {
            var last: (CGPoint, Bool)? = nil
            for v in curve {
                let (x, y, z) = rot(v)
                let p = CGPoint(x: c.x + CGFloat(x) * r, y: c.y - CGFloat(y) * r)
                let vis = z > -0.02
                if let l = last, l.1 && vis { ctx.move(to: l.0); ctx.addLine(to: p) }
                last = (p, vis)
            }
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    // MARK: Small sprites

    static func shadow() -> SKTexture {
        GameArt.texture("hoops-shadow-dusk", size: CGSize(width: 64, height: 64), scale: 1) { ctx, rect in
            GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                                   colors: [Theme.Dusk.ink.withAlphaComponent(0.6), Theme.Dusk.ink.withAlphaComponent(0.3),
                                            Theme.Dusk.ink.withAlphaComponent(0)], locations: [0, 0.5, 1])
        }
    }

    static func glow() -> SKTexture {
        GameArt.texture("hoops-glow", size: CGSize(width: 64, height: 64), scale: 1) { ctx, rect in
            GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                                   colors: [UIColor(white: 1, alpha: 1), UIColor(white: 1, alpha: 0.35), UIColor(white: 1, alpha: 0)],
                                   locations: [0, 0.4, 1])
        }
    }

    static func ring() -> SKTexture {
        GameArt.texture("hoops-ring-thin", size: CGSize(width: 96, height: 96), scale: 2) { ctx, rect in
            ctx.setStrokeColor(UIColor(white: 1, alpha: 1).cgColor)
            ctx.setLineWidth(2.5)
            ctx.strokeEllipse(in: rect.insetBy(dx: 6, dy: 6))
        }
    }

    static func chevron() -> SKTexture {
        GameArt.texture("hoops-chevron-thin", size: CGSize(width: 40, height: 22), scale: 2) { ctx, rect in
            ctx.setStrokeColor(UIColor.white.cgColor)
            ctx.setLineWidth(3.2)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.move(to: CGPoint(x: 8, y: 16)); ctx.addLine(to: CGPoint(x: 20, y: 6)); ctx.addLine(to: CGPoint(x: 32, y: 16))
            ctx.strokePath()
        }
    }

    enum Pip: String { case next, empty, make, swish, miss }
    static let pipSide: CGFloat = 26

    /// Tray dots: flat little balls (waiting), mint (made) / gold (swish) discs with a check, a dim ring (miss).
    static func pip(_ kind: Pip) -> SKTexture {
        GameArt.texture("hoops-pipflat-\(kind.rawValue)", size: CGSize(width: pipSide, height: pipSide), scale: 0) { ctx, rect in
            let c = CGPoint(x: rect.midX, y: rect.midY)
            let r: CGFloat = 8.5
            let disc = CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            switch kind {
            case .empty:
                ctx.setAlpha(0.32)
                drawBall(ctx, center: c, radius: r, spin: 0.4, seams: true)
            case .next:
                drawBall(ctx, center: c, radius: r, spin: 0.4, seams: true)
                ctx.setStrokeColor(UIColor(white: 1, alpha: 0.9).cgColor)
                ctx.setLineWidth(1.5)
                ctx.strokeEllipse(in: disc.insetBy(dx: -3, dy: -3))
            case .make, .swish:
                ctx.setFillColor((kind == .swish ? Theme.Dusk.gold : Theme.Dusk.mint).cgColor)
                ctx.fillEllipse(in: disc)
                ctx.setStrokeColor(Theme.Dusk.ink.withAlphaComponent(0.85).cgColor)
                ctx.setLineWidth(1.8)
                ctx.move(to: CGPoint(x: c.x - 3.6, y: c.y + 0.2)); ctx.addLine(to: CGPoint(x: c.x - 1, y: c.y + 2.8))
                ctx.addLine(to: CGPoint(x: c.x + 3.8, y: c.y - 2.6))
                ctx.strokePath()
            case .miss:
                ctx.setStrokeColor(UIColor(white: 1, alpha: 0.3).cgColor)
                ctx.setLineWidth(1.4)
                ctx.strokeEllipse(in: disc.insetBy(dx: 0.7, dy: 0.7))
                ctx.setStrokeColor(Theme.Dusk.rose.withAlphaComponent(0.85).cgColor)
                ctx.setLineWidth(1.6)
                ctx.move(to: CGPoint(x: c.x - 2.6, y: c.y - 2.6)); ctx.addLine(to: CGPoint(x: c.x + 2.6, y: c.y + 2.6))
                ctx.move(to: CGPoint(x: c.x + 2.6, y: c.y - 2.6)); ctx.addLine(to: CGPoint(x: c.x - 2.6, y: c.y + 2.6))
                ctx.strokePath()
            }
        }
    }

    /// Clean SF Pro text (popups, labels) with a soft 30% shadow for legibility over art.
    static func text(_ string: String, font: UIFont, color: UIColor, kern: CGFloat = 0, shadow: Bool = true) -> SKTexture {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color, .kern: kern]
        let s = NSAttributedString(string: string, attributes: attrs)
        let m = s.size()
        let pad = ceil(font.pointSize * 0.25)
        let box = CGSize(width: ceil(m.width + pad * 2), height: ceil(m.height + pad * 2))
        let k = "hoops-txt-\(string)-\(font.fontName)-\(Int(font.pointSize * 10))-\(colorKey(color))-\(Int(kern * 10))-\(shadow)"
        return GameArt.texture(k, size: box) { ctx, _ in
            UIGraphicsPushContext(ctx)
            if shadow {
                ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: max(2, font.pointSize * 0.12),
                              color: UIColor(white: 0, alpha: 0.3).cgColor)
            }
            s.draw(at: CGPoint(x: pad, y: pad))
            UIGraphicsPopContext()
        }
    }

    /// Frosted-glass chrome approximation for SpriteKit: ink @ 55% + 1 px hairline.
    static func glass(_ size: CGSize, radius: CGFloat, fill: UIColor = Theme.Dusk.ink.withAlphaComponent(0.55),
                      edge: UIColor = UIColor(white: 1, alpha: 0.12)) -> SKTexture {
        GameArt.texture("hoops-glass-\(Int(size.width))x\(Int(size.height))-\(Int(radius))-\(colorKey(fill))-\(colorKey(edge))", size: size) { ctx, rect in
            let r = rect.insetBy(dx: 0.5, dy: 0.5)
            let path = UIBezierPath(roundedRect: r, cornerRadius: min(radius, r.height / 2)).cgPath
            ctx.addPath(path)
            ctx.setFillColor(fill.cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(edge.cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }
}
