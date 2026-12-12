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

/// Code-drawn art for Hoops (CoreGraphics -> cached SKTextures).
enum HoopsArt {
    typealias P = HoopsPhysics

    static let orange = UIColor(hex: 0xFF7A1A)
    static let rimColor = UIColor(hex: 0xFF5212)
    static let paint = UIColor(hex: 0x2457C9)
    static let swishGold = UIColor(hex: 0xFFD23F)
    static let makeGreen = UIColor(hex: 0x3BE37F)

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

    // MARK: Background (arena + floor, static)

    static let wallZ = 11.0
    static let baselineZ = P.boardZ + 1.2
    static let keyHalf = 1.25
    /// Free-throw line (stylized: far enough forward that the key ends on screen and wood shows under the ball).
    static let freeThrowZ = 2.65

    static func background(size: CGSize, cam: HoopsCamera, beamY: CGFloat, key: String) -> SKTexture {
        GameArt.texture("hoops-bg-\(key)", size: size, scale: 2) { ctx, rect in
            let H = rect.height, W = rect.width
            func ui(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: H - p.y) }
            func fp(_ x: Double, _ z: Double) -> CGPoint { ui(cam.flat(Vec3(x, 0, z))) }
            let wallY = fp(0, wallZ).y
            var rng = Noise(s: 0x484F4F5053)

            // 1. Arena backdrop.
            GameArt.linearGradient(ctx, in: rect, colors: [UIColor(hex: 0x05041A), UIColor(hex: 0x15124A), UIColor(hex: 0x2B1E66)],
                                   locations: [0, 0.6, 1], start: .zero, end: CGPoint(x: 0, y: wallY))
            // Upper ring of the arena: a glowing ribbon + lamps.
            let ribbonY = ui(cam.flat(Vec3(0, 10.5, 26))).y
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: ribbonY - 40, width: W, height: 80))
            GameArt.linearGradient(ctx, in: CGRect(x: 0, y: ribbonY - 7, width: W, height: 14),
                                   colors: [UIColor(hex: 0x00E0FF, alpha: 0.0), UIColor(hex: 0x38B6FF, alpha: 0.65), UIColor(hex: 0x00E0FF, alpha: 0)],
                                   start: CGPoint(x: 0, y: ribbonY - 7), end: CGPoint(x: 0, y: ribbonY + 7))
            ctx.restoreGState()
            for i in 0..<9 {
                let x = W * (CGFloat(i) + 0.5) / 9
                let y = ribbonY - 26 + CGFloat(i % 2) * 5
                GameArt.radialGradient(ctx, center: CGPoint(x: x, y: y), radius: 22,
                                       colors: [UIColor(white: 1, alpha: 0.55), UIColor(hex: 0xBFD8FF, alpha: 0.15), UIColor(white: 1, alpha: 0)],
                                       locations: [0, 0.25, 1])
                ctx.setFillColor(UIColor(white: 1, alpha: 0.95).cgColor)
                ctx.fillEllipse(in: CGRect(x: x - 2.5, y: y - 2.5, width: 5, height: 5))
            }

            // 2. Crowd: raked rows of soft heads behind the far wall.
            let rows = 16
            for j in stride(from: rows - 1, through: 0, by: -1) {
                let z = wallZ + 0.85 * Double(j) + 0.6
                let y = 1.25 + 0.55 * Double(j)
                let s = cam.scale(z)
                let rowY = ui(cam.flat(Vec3(0, y, z))).y
                let head = max(1.6, 0.13 * s)
                let step = 0.52 * s
                let dim = CGFloat(j) / CGFloat(rows)
                var x = -step * CGFloat(rng.next())
                // Seat band.
                ctx.setFillColor(UIColor(hex: 0x1A1547, alpha: 1).cgColor)
                ctx.fill(CGRect(x: 0, y: rowY - head * 0.2, width: W, height: 0.6 * s))
                while x < W + step {
                    let hue = CGFloat(rng.next())
                    let skin = [UIColor(hex: 0xE8B48A), UIColor(hex: 0xB97A55), UIColor(hex: 0x7A4B30), UIColor(hex: 0xF2CFA8)][Int(rng.next() * 3.99)]
                    let shirt = UIColor(hue: hue, saturation: 0.55, brightness: 0.75, alpha: 1)
                    let fade = 0.46 - 0.3 * dim
                    let jitter = CGFloat(rng.next() - 0.5) * head * 0.6
                    ctx.setFillColor(shirt.shade(-0.35).withAlphaComponent(fade).cgColor)
                    ctx.addPath(UIBezierPath(roundedRect: CGRect(x: x - head * 1.1, y: rowY - head * 0.9 + jitter, width: head * 2.2, height: head * 2.4),
                                             cornerRadius: head).cgPath)
                    ctx.fillPath()
                    ctx.setFillColor(skin.shade(-0.3).withAlphaComponent(fade).cgColor)
                    ctx.fillEllipse(in: CGRect(x: x - head, y: rowY - head * 2.6 + jitter, width: head * 2, height: head * 2))
                    if rng.next() < 0.012 {   // camera flash / phone screen
                        GameArt.radialGradient(ctx, center: CGPoint(x: x, y: rowY - head * 1.5), radius: head * 2.2,
                                               colors: [UIColor(white: 1, alpha: 0.6), UIColor(white: 1, alpha: 0)])
                    }
                    x += step * CGFloat(0.85 + 0.3 * rng.next())
                }
            }
            // Haze over the crowd (depth).
            let crowdTop = ui(cam.flat(Vec3(0, 1.25 + 0.55 * Double(rows), wallZ + 0.85 * Double(rows)))).y
            GameArt.linearGradient(ctx, in: CGRect(x: 0, y: crowdTop - 30, width: W, height: wallY - crowdTop + 30),
                                   colors: [UIColor(hex: 0x15124A, alpha: 1), UIColor(hex: 0x15124A, alpha: 0.35), UIColor(hex: 0x2B1E66, alpha: 0.1)],
                                   locations: [0, 0.45, 1], start: CGPoint(x: 0, y: crowdTop - 30), end: CGPoint(x: 0, y: wallY))

            // Light beams from the roof down to the court.
            ctx.saveGState()
            ctx.setBlendMode(.screen)
            for (sx, ex) in [(0.08, 0.36), (0.92, 0.64), (0.5, 0.5)] as [(CGFloat, CGFloat)] {
                let top = CGPoint(x: W * sx, y: 0)
                let w0: CGFloat = 14, w1: CGFloat = W * 0.22
                let bottomY = fp(0, P.rimZ).y
                ctx.saveGState()
                polygon(ctx, [CGPoint(x: top.x - w0, y: -10), CGPoint(x: top.x + w0, y: -10),
                              CGPoint(x: W * ex + w1, y: bottomY), CGPoint(x: W * ex - w1, y: bottomY)])
                ctx.clip()
                GameArt.linearGradient(ctx, in: rect, colors: [UIColor(white: 1, alpha: 0.16), UIColor(white: 1, alpha: 0.0)],
                                       start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: bottomY))
                ctx.restoreGState()
            }
            ctx.restoreGState()

            // 3. LED ad board along the far wall.
            let adTop = ui(cam.flat(Vec3(0, 0.95, wallZ))).y
            let adRect = CGRect(x: 0, y: adTop, width: W, height: wallY - adTop)
            GameArt.linearGradient(ctx, in: adRect, colors: [UIColor(hex: 0x0C0A26), UIColor(hex: 0x1D1650)],
                                   start: CGPoint(x: 0, y: adRect.minY), end: CGPoint(x: 0, y: adRect.maxY))
            let adFont = Theme.font(max(8, adRect.height * 0.55), .black)
            func adWords(alpha: CGFloat) {
                let words = ["HOOPS", "GAME ROOM", "SWISH!", "HOOPS", "BUCKETS", "GAME ROOM"]
                var ax: CGFloat = 8
                var wi = 0
                UIGraphicsPushContext(ctx)
                while ax < W {
                    let word = words[wi % words.count]
                    let color = (wi % 2 == 0 ? orange : UIColor(hex: 0x38B6FF)).withAlphaComponent(alpha)
                    let attrs: [NSAttributedString.Key: Any] = [.font: adFont, .foregroundColor: color, .kern: 1.5]
                    let s = NSAttributedString(string: word, attributes: attrs)
                    let sz = s.size()
                    ctx.setShadow(offset: .zero, blur: 6, color: color.cgColor)
                    s.draw(at: CGPoint(x: ax, y: adRect.midY - sz.height / 2))
                    ax += sz.width + adRect.height * 1.4
                    wi += 1
                }
                UIGraphicsPopContext()
            }
            ctx.saveGState()
            ctx.clip(to: adRect)
            adWords(alpha: 1)
            ctx.restoreGState()
            ctx.setFillColor(UIColor(hex: 0x38B6FF, alpha: 0.8).cgColor)
            ctx.fill(CGRect(x: 0, y: adRect.minY - 1, width: W, height: 1.5))

            // 4. Floor (glossy wood in perspective).
            let floorRect = CGRect(x: 0, y: wallY, width: W, height: H - wallY)
            GameArt.linearGradient(ctx, in: floorRect, colors: [UIColor(hex: 0x9A5A2A), UIColor(hex: 0xD28E4E), UIColor(hex: 0xE9A963)],
                                   locations: [0, 0.35, 1], start: CGPoint(x: 0, y: wallY), end: CGPoint(x: 0, y: H))
            ctx.saveGState()
            ctx.clip(to: floorRect)
            // Planks run toward the hoop.
            let plank = 0.3
            var px = -14.0
            var k = 0
            while px < 14 {
                let a = fp(px, -2.4), b = fp(px + plank, -2.4), c = fp(px + plank, wallZ), d = fp(px, wallZ)
                let tint = [UIColor(white: 1, alpha: 0.05), UIColor(white: 0, alpha: 0.05), UIColor(white: 1, alpha: 0.0),
                            UIColor(hex: 0x6B3A12, alpha: 0.07)][k % 4]
                ctx.setFillColor(tint.cgColor)
                polygon(ctx, [a, b, c, d])
                ctx.fillPath()
                ctx.setStrokeColor(UIColor(hex: 0x5A2E0E, alpha: 0.22).cgColor)
                ctx.setLineWidth(0.8)
                ctx.move(to: a); ctx.addLine(to: d); ctx.strokePath()
                // Plank joints.
                var jz = -2.0 + rng.next() * 2
                while jz < wallZ {
                    let j0 = fp(px, jz), j1 = fp(px + plank, jz)
                    ctx.move(to: j0); ctx.addLine(to: j1)
                    jz += 1.6 + rng.next() * 2.2
                }
                ctx.setStrokeColor(UIColor(hex: 0x5A2E0E, alpha: 0.16).cgColor)
                ctx.strokePath()
                px += plank
                k += 1
            }

            // Out of bounds behind the baseline: a glossy dark apron that mirrors the LED board.
            let baseY = fp(0, baselineZ).y
            ctx.saveGState()
            polygon(ctx, [fp(-20, baselineZ), fp(20, baselineZ), fp(20, wallZ), fp(-20, wallZ)])
            ctx.clip()
            GameArt.linearGradient(ctx, in: floorRect, colors: [UIColor(hex: 0x120E3A, alpha: 0.95), UIColor(hex: 0x2A2378, alpha: 0.88)],
                                   start: CGPoint(x: 0, y: wallY), end: CGPoint(x: 0, y: baseY))
            ctx.saveGState()
            ctx.translateBy(x: 0, y: wallY + 1)
            ctx.scaleBy(x: 1, y: -0.55)
            ctx.translateBy(x: 0, y: -wallY)
            adWords(alpha: 0.13)
            ctx.restoreGState()
            GameArt.linearGradient(ctx, in: CGRect(x: 0, y: wallY, width: W, height: baseY - wallY),
                                   colors: [UIColor(hex: 0x120E3A, alpha: 0), UIColor(hex: 0x1E1860, alpha: 0.85)],
                                   start: CGPoint(x: 0, y: wallY), end: CGPoint(x: 0, y: baseY))
            ctx.restoreGState()

            // The paint (key): baseline -> free-throw line, translucent so the grain shows through.
            ctx.saveGState()
            polygon(ctx, [fp(-keyHalf, freeThrowZ), fp(keyHalf, freeThrowZ), fp(keyHalf, baselineZ), fp(-keyHalf, baselineZ)])
            ctx.clip()
            GameArt.linearGradient(ctx, in: floorRect, colors: [paint.shade(-0.3).withAlphaComponent(0.9), paint.withAlphaComponent(0.8)],
                                   start: CGPoint(x: 0, y: baseY), end: CGPoint(x: 0, y: fp(0, freeThrowZ).y))
            ctx.restoreGState()

            // Court lines (thin floor quads so they foreshorten correctly).
            let lw = 0.05
            func line(_ x0: Double, _ z0: Double, _ x1: Double, _ z1: Double) {
                let dx = x1 - x0, dz = z1 - z0, l = max(1e-6, (dx * dx + dz * dz).squareRoot())
                let nx = -dz / l * lw / 2, nz = dx / l * lw / 2
                polygon(ctx, [fp(x0 + nx, z0 + nz), fp(x1 + nx, z1 + nz), fp(x1 - nx, z1 - nz), fp(x0 - nx, z0 - nz)])
                ctx.fillPath()
            }
            ctx.setFillColor(UIColor(white: 1, alpha: 0.9).cgColor)
            line(-20, baselineZ, 20, baselineZ)
            line(-keyHalf, freeThrowZ, -keyHalf, baselineZ)
            line(keyHalf, freeThrowZ, keyHalf, baselineZ)
            for i in 0..<3 {  // lane hash marks
                let z = baselineZ - 1.0 - Double(i) * 0.9
                guard z > freeThrowZ + 0.3 else { continue }
                line(-keyHalf - 0.22, z, -keyHalf, z)
                line(keyHalf, z, keyHalf + 0.22, z)
            }
            // Restricted-area arc under the rim.
            var prev: (Double, Double)? = nil
            for i in 0...28 {
                let a = Double.pi * Double(i) / 28
                let pnt = (0.8 * cos(a), P.rimZ - 0.8 * sin(a))
                if let q = prev { line(q.0, q.1, pnt.0, pnt.1) }
                prev = pnt
            }
            // Free-throw line + the half circle on the shooter's side.
            line(-keyHalf, freeThrowZ, keyHalf, freeThrowZ)
            prev = nil
            for i in 0...36 {
                let a = Double.pi * Double(i) / 36
                let pnt = (keyHalf * cos(a), freeThrowZ - keyHalf * sin(a))
                if let q = prev { line(q.0, q.1, pnt.0, pnt.1) }
                prev = pnt
            }


            // Gloss: spotlight pools + LED glow reflected near the wall.
            ctx.setBlendMode(.screen)
            for (x, z, r, a) in [(0.0, P.rimZ + 0.6, 2.4, 0.22), (-2.8, 3.2, 1.6, 0.12), (2.8, 3.2, 1.6, 0.12), (0.0, 2.0, 1.4, 0.1)]
                as [(Double, Double, Double, CGFloat)] {
                let c = fp(x, z)
                let rx = cam.scale(z) * CGFloat(r)
                let ry = max(4, fp(x, z - r).y - c.y)
                ctx.saveGState()
                ctx.translateBy(x: c.x, y: c.y)
                ctx.scaleBy(x: 1, y: ry / rx)
                GameArt.radialGradient(ctx, center: .zero, radius: rx, colors: [UIColor(white: 1, alpha: a), UIColor(white: 1, alpha: 0)])
                ctx.restoreGState()
            }
            GameArt.linearGradient(ctx, in: CGRect(x: 0, y: wallY, width: W, height: 40),
                                   colors: [UIColor(hex: 0xFF9A3D, alpha: 0.35), UIColor(hex: 0xFF9A3D, alpha: 0)],
                                   start: CGPoint(x: 0, y: wallY), end: CGPoint(x: 0, y: wallY + 40))
            ctx.setBlendMode(.normal)
            ctx.restoreGState()

            // 5. Overhead truss the hoop hangs from.
            truss(ctx, width: W, y: H - beamY)

            // 6. Vignette.
            ctx.saveGState()
            GameArt.radialGradient(ctx, center: CGPoint(x: W / 2, y: H * 0.45), radius: max(W, H) * 0.75,
                                   colors: [UIColor(white: 0, alpha: 0), UIColor(white: 0, alpha: 0), UIColor(white: 0, alpha: 0.45)],
                                   locations: [0, 0.6, 1])
            ctx.restoreGState()
        }
    }

    // MARK: Hoop parts (drawn at hoopX = 0; the stage shifts them)

    /// The hoop hangs from an overhead truss (keeps the floor under the ball clear, and explains the sliding hoop).
    static let strutX = 0.62
    static let poleZ = P.boardZ + 0.12

    /// Struts from the top of the board up to `beamY` (scene y of the overhead truss).
    static func supportBox(_ cam: HoopsCamera, beamY: CGFloat) -> CGRect {
        let a = cam.flat(Vec3(-strutX - 0.2, P.boardTop - 0.1, poleZ)), b = cam.flat(Vec3(strutX + 0.2, P.boardTop, poleZ))
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: max(10, beamY + 14 - a.y))
    }

    static func support(_ cam: HoopsCamera, beamY: CGFloat, key: String) -> SKTexture {
        let box = supportBox(cam, beamY: beamY)
        return sprite("hoops-support-\(key)", box: box) { ctx, t in
            let s = cam.scale(poleZ)
            let w = max(3, s * 0.07)
            for x in [-strutX, strutX] {
                let bottom = t(cam.flat(Vec3(x, P.boardTop - 0.06, poleZ)))
                let top = t(CGPoint(x: cam.flat(Vec3(x, 0, poleZ)).x, y: beamY))
                let r = CGRect(x: bottom.x - w / 2, y: top.y, width: w, height: bottom.y - top.y)
                GameArt.linearGradient(ctx, in: r, colors: [UIColor(hex: 0x2A3044), UIColor(hex: 0xA8B4D0), UIColor(hex: 0x2A3044)],
                                       locations: [0, 0.45, 1], start: CGPoint(x: r.minX, y: 0), end: CGPoint(x: r.maxX, y: 0))
                // Clamp where the strut meets the board.
                ctx.setFillColor(UIColor(hex: 0x1C2033).cgColor)
                ctx.fill(CGRect(x: bottom.x - w, y: bottom.y - w * 1.6, width: w * 2, height: w * 1.6))
                // Trolley on the truss.
                let tr = CGRect(x: top.x - w * 1.8, y: top.y - 2, width: w * 3.6, height: w * 2.2)
                ctx.addPath(UIBezierPath(roundedRect: tr, cornerRadius: w * 0.6).cgPath)
                ctx.setFillColor(UIColor(hex: 0x3B4C8F).cgColor)
                ctx.fillPath()
                ctx.setFillColor(orange.cgColor)
                ctx.fill(CGRect(x: tr.minX, y: tr.maxY - w * 0.5, width: tr.width, height: w * 0.5))
            }
            // Cross brace.
            let l = t(cam.flat(Vec3(-strutX, P.boardTop + 0.55, poleZ))), r = t(cam.flat(Vec3(strutX, P.boardTop + 0.55, poleZ)))
            ctx.setStrokeColor(UIColor(hex: 0x5A6480).cgColor)
            ctx.setLineWidth(max(1.5, w * 0.45))
            ctx.move(to: l); ctx.addLine(to: r)
            ctx.strokePath()
        }
    }

    /// Overhead steel truss across the arena (static), scene y = `beamY`.
    static func truss(_ ctx: CGContext, width W: CGFloat, y: CGFloat) {
        let h: CGFloat = 16
        let r = CGRect(x: -2, y: y - h / 2, width: W + 4, height: h)
        GameArt.linearGradient(ctx, in: r, colors: [UIColor(hex: 0x4A5470), UIColor(hex: 0x1E2236)],
                               start: CGPoint(x: 0, y: r.minY), end: CGPoint(x: 0, y: r.maxY))
        ctx.setStrokeColor(UIColor(hex: 0x8792B0, alpha: 0.9).cgColor)
        ctx.setLineWidth(1.5)
        ctx.stroke(CGRect(x: -2, y: r.minY + 1, width: W + 4, height: h - 2))
        var x: CGFloat = 0
        var up = true
        ctx.move(to: CGPoint(x: 0, y: r.maxY - 1))
        while x < W + 12 {
            x += 12
            ctx.addLine(to: CGPoint(x: x, y: up ? r.minY + 1 : r.maxY - 1))
            up.toggle()
        }
        ctx.strokePath()
    }

    /// Glowing guide lights on the truss for the moving-hoop rounds (scene coords box).
    static func railBox(width W: CGFloat, beamY: CGFloat) -> CGRect { CGRect(x: 0, y: beamY - 12, width: W, height: 24) }

    static func rail(width W: CGFloat, beamY: CGFloat, key: String) -> SKTexture {
        sprite("hoops-rail-\(key)", box: railBox(width: W, beamY: beamY)) { ctx, t in
            let c = t(CGPoint(x: W / 2, y: beamY))
            GameArt.linearGradient(ctx, in: CGRect(x: 0, y: c.y - 2, width: W, height: 4),
                                   colors: [UIColor(hex: 0x38E1FF, alpha: 0.0), UIColor(hex: 0x38E1FF, alpha: 0.95), UIColor(hex: 0x38E1FF, alpha: 0.0)],
                                   locations: [0, 0.5, 1], start: CGPoint(x: 0, y: 0), end: CGPoint(x: W, y: 0))
            ctx.setFillColor(UIColor(hex: 0x9AF3FF).cgColor)
            for side in [-1.0, 1.0] as [CGFloat] {
                for k in 0..<3 {
                    let x = c.x + side * (W * 0.36 + CGFloat(k) * 10)
                    polygon(ctx, [CGPoint(x: x, y: c.y - 7), CGPoint(x: x + side * 7, y: c.y), CGPoint(x: x, y: c.y + 7),
                                  CGPoint(x: x - side * 3, y: c.y + 7), CGPoint(x: x + side * 4, y: c.y), CGPoint(x: x - side * 3, y: c.y - 7)])
                    ctx.fillPath()
                }
            }
        }
    }

    static func boardRect(_ cam: HoopsCamera) -> CGRect {
        let a = cam.flat(Vec3(-P.boardHalfWidth, P.boardBottom, P.boardZ)), b = cam.flat(Vec3(P.boardHalfWidth, P.boardTop, P.boardZ))
        return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
    }

    static func board(_ cam: HoopsCamera, key: String) -> SKTexture {
        let r = boardRect(cam)
        let pad: CGFloat = 10
        return sprite("hoops-board-\(key)", box: r.insetBy(dx: -pad, dy: -pad)) { ctx, t in
            let s = cam.scale(P.boardZ)
            let tl = t(CGPoint(x: r.minX, y: r.maxY))
            let rect = CGRect(x: tl.x, y: tl.y, width: r.width, height: r.height)
            let corner = s * 0.05
            let frame = s * 0.055
            // Shadow + frame.
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 8, color: UIColor(white: 0, alpha: 0.55).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: corner).cgPath)
            ctx.setFillColor(UIColor(hex: 0xE9EEF7).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            ctx.addPath(UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: corner).cgPath)
            ctx.setStrokeColor(UIColor(hex: 0x8C97AE).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
            // Glass.
            let glass = rect.insetBy(dx: frame, dy: frame)
            ctx.saveGState()
            ctx.addPath(UIBezierPath(roundedRect: glass, cornerRadius: corner * 0.5).cgPath)
            ctx.clip()
            ctx.clear(glass)
            GameArt.linearGradient(ctx, in: glass, colors: [UIColor(hex: 0xDDEBFF, alpha: 0.42), UIColor(hex: 0x9FB8E8, alpha: 0.26)],
                                   start: CGPoint(x: 0, y: glass.minY), end: CGPoint(x: 0, y: glass.maxY))
            // Glare streaks.
            ctx.setFillColor(UIColor(white: 1, alpha: 0.16).cgColor)
            for (x0, w) in [(0.08, 0.16), (0.3, 0.05), (0.72, 0.1)] as [(CGFloat, CGFloat)] {
                polygon(ctx, [CGPoint(x: glass.minX + glass.width * x0, y: glass.maxY), CGPoint(x: glass.minX + glass.width * (x0 + w), y: glass.maxY),
                              CGPoint(x: glass.minX + glass.width * (x0 + w + 0.22), y: glass.minY),
                              CGPoint(x: glass.minX + glass.width * (x0 + 0.22), y: glass.minY)])
                ctx.fillPath()
            }
            ctx.restoreGState()
            // Inner frame line.
            ctx.addPath(UIBezierPath(roundedRect: glass, cornerRadius: corner * 0.5).cgPath)
            ctx.setStrokeColor(UIColor(hex: 0xB9C4D8).cgColor)
            ctx.setLineWidth(1.2)
            ctx.strokePath()
            // Target square.
            let a = t(cam.flat(Vec3(-P.targetHalfWidth, P.targetTop, P.boardZ))), b = t(cam.flat(Vec3(P.targetHalfWidth, P.targetBottom, P.boardZ)))
            let sq = CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
            let sw = s * 0.05
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.7).cgColor)
            ctx.setLineWidth(sw + 2)
            ctx.stroke(sq)
            ctx.setStrokeColor(UIColor(hex: 0xF0381A).cgColor)
            ctx.setLineWidth(sw)
            ctx.stroke(sq)
            // Bottom padding (orange).
            let padH = s * 0.065
            let padRect = CGRect(x: rect.minX - 1, y: rect.maxY - padH, width: rect.width + 2, height: padH + 1)
            ctx.saveGState()
            ctx.addPath(UIBezierPath(roundedRect: padRect, cornerRadius: padH * 0.45).cgPath)
            ctx.clip()
            GameArt.linearGradient(ctx, in: padRect, colors: [UIColor(hex: 0xFF9A4D), UIColor(hex: 0xD9480C)],
                                   start: CGPoint(x: 0, y: padRect.minY), end: CGPoint(x: 0, y: padRect.maxY))
            ctx.restoreGState()
            // Top gloss.
            GameArt.linearGradient(ctx, in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: frame),
                                   colors: [UIColor(white: 1, alpha: 0.85), UIColor(white: 1, alpha: 0)],
                                   start: CGPoint(x: 0, y: rect.minY), end: CGPoint(x: 0, y: rect.minY + frame))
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

    static func rimHalf(front: Bool, cam: HoopsCamera, key: String) -> SKTexture {
        sprite("hoops-rim\(front ? "F" : "B")-\(key)", box: rimBox(cam)) { ctx, t in
            let tw = tubeWidth(cam)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            if !front {
                // Bracket from the back of the ring to the board.
                let b0 = t(cam.pt(-0.07, P.rimHeight, P.rimZ + P.rimRadius)), b1 = t(cam.pt(0.07, P.rimHeight, P.rimZ + P.rimRadius))
                let b2 = t(cam.flat(Vec3(0.1, P.rimHeight + 0.03, P.boardZ))), b3 = t(cam.flat(Vec3(-0.1, P.rimHeight + 0.03, P.boardZ)))
                let b4 = t(cam.flat(Vec3(0.1, P.rimHeight - 0.09, P.boardZ))), b5 = t(cam.flat(Vec3(-0.1, P.rimHeight - 0.09, P.boardZ)))
                ctx.setFillColor(UIColor(hex: 0x4A5066).cgColor)
                polygon(ctx, [b5, b4, b2, b3]); ctx.fillPath()
                ctx.setFillColor(UIColor(hex: 0xC23A0A).cgColor)
                polygon(ctx, [b0, b1, b2, b3]); ctx.fillPath()
                let pts = rimPoints(cam, 0, .pi).map(t)
                stroke(ctx, pts, width: tw, color: UIColor(hex: 0xB8360A))
                stroke(ctx, pts.map { CGPoint(x: $0.x, y: $0.y - tw * 0.25) }, width: tw * 0.4, color: UIColor(hex: 0xFF7A3A))
            } else {
                // Net hooks under the front half.
                ctx.setStrokeColor(UIColor(white: 0.95, alpha: 0.9).cgColor)
                ctx.setLineWidth(max(1, tw * 0.3))
                for i in 0..<12 where sin(Double(i) / 12 * 2 * .pi) < 0.05 {
                    let a = Double(i) / 12 * 2 * .pi
                    let p = t(cam.pt(P.rimRadius * cos(a), P.rimHeight, P.rimZ + P.rimRadius * sin(a)))
                    ctx.strokeEllipse(in: CGRect(x: p.x - tw * 0.45, y: p.y, width: tw * 0.9, height: tw * 1.2))
                }
                let pts = rimPoints(cam, .pi, 2 * .pi).map(t)
                stroke(ctx, pts.map { CGPoint(x: $0.x, y: $0.y + tw * 0.3) }, width: tw * 1.15, color: UIColor(hex: 0x8A2405))
                stroke(ctx, pts, width: tw * 1.15, color: rimColor)
                stroke(ctx, pts.map { CGPoint(x: $0.x, y: $0.y - tw * 0.3) }, width: tw * 0.38, color: UIColor(hex: 0xFFC08A))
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

    /// Basketball frames spinning backward about the horizontal screen axis (lighting fixed).
    static func ballFrames() -> [SKTexture] {
        (0..<ballFrameCount).map { i in
            GameArt.texture("hoops-ball3d-\(i)", size: CGSize(width: 100, height: 100), scale: 2.4) { ctx, rect in
                drawBall(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2 - 1.5,
                         spin: Double(i) / Double(ballFrameCount) * 2 * .pi)
            }
        }
    }

    static func drawBall(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat, spin: Double) {
        let circle = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
        ctx.saveGState()
        ctx.addEllipse(in: circle)
        ctx.clip()
        GameArt.radialGradient(ctx, center: c, radius: r,
                               colors: [UIColor(hex: 0xFFA25A), UIColor(hex: 0xF4741F), UIColor(hex: 0xC4490E)],
                               locations: [0, 0.55, 1], focus: CGPoint(x: c.x - r * 0.3, y: c.y - r * 0.35))
        // Pebble grain.
        var rng = Noise(s: 99)
        ctx.setFillColor(UIColor(hex: 0x8A3208, alpha: 0.13).cgColor)
        for _ in 0..<90 {
            let a = rng.next() * 2 * .pi, d = rng.next().squareRoot() * Double(r)
            ctx.fillEllipse(in: CGRect(x: c.x + CGFloat(cos(a) * d), y: c.y + CGFloat(sin(a) * d), width: r * 0.05, height: r * 0.05))
        }
        // Seams: two great circles + two curved seams, rotated (ball orientation, then backspin about screen x).
        func rot(_ v: (Double, Double, Double)) -> (Double, Double, Double) {
            var (x, y, z) = v
            // Fixed tilt so every seam moves as it spins.
            let az = 0.55, ay = 0.6
            (x, y) = (x * cos(az) - y * sin(az), x * sin(az) + y * cos(az))
            (x, z) = (x * cos(ay) + z * sin(ay), -x * sin(ay) + z * cos(ay))
            // Backspin: the face toward the camera moves down the screen.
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
        ctx.setStrokeColor(UIColor(hex: 0x2A1004, alpha: 0.88).cgColor)
        ctx.setLineWidth(r * 0.06)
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
        // Shading + gloss (fixed light from the top-left).
        GameArt.radialGradient(ctx, center: CGPoint(x: c.x - r * 0.15, y: c.y - r * 0.2), radius: r * 1.12,
                               colors: [UIColor(white: 0, alpha: 0), UIColor(white: 0, alpha: 0.05), UIColor(white: 0, alpha: 0.5)],
                               locations: [0, 0.6, 1])
        GameArt.radialGradient(ctx, center: CGPoint(x: c.x - r * 0.38, y: c.y - r * 0.42), radius: r * 0.5,
                               colors: [UIColor(white: 1, alpha: 0.55), UIColor(white: 1, alpha: 0)])
        GameArt.radialGradient(ctx, center: CGPoint(x: c.x + r * 0.45, y: c.y + r * 0.55), radius: r * 0.5,
                               colors: [UIColor(hex: 0xFFB070, alpha: 0.3), UIColor(white: 1, alpha: 0)])
        ctx.restoreGState()
        ctx.setStrokeColor(UIColor(hex: 0x3A1405, alpha: 0.45).cgColor)
        ctx.setLineWidth(max(1, r * 0.035))
        ctx.strokeEllipse(in: circle.insetBy(dx: r * 0.02, dy: r * 0.02))
    }

    // MARK: Small sprites

    static func shadow() -> SKTexture {
        GameArt.texture("hoops-shadow", size: CGSize(width: 64, height: 64), scale: 1) { ctx, rect in
            GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 2,
                                   colors: [UIColor(white: 0, alpha: 0.6), UIColor(white: 0, alpha: 0.35), UIColor(white: 0, alpha: 0)],
                                   locations: [0, 0.5, 1])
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
        GameArt.texture("hoops-ring", size: CGSize(width: 96, height: 96), scale: 2) { ctx, rect in
            ctx.setStrokeColor(UIColor(white: 1, alpha: 1).cgColor)
            ctx.setLineWidth(5)
            ctx.strokeEllipse(in: rect.insetBy(dx: 6, dy: 6))
        }
    }

    static func confetti() -> SKTexture {
        GameArt.texture("hoops-confetti", size: CGSize(width: 8, height: 14), scale: 2) { ctx, rect in
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: 2).cgPath)
            ctx.fillPath()
        }
    }

    static func chevron() -> SKTexture {
        GameArt.texture("hoops-chevron", size: CGSize(width: 40, height: 22), scale: 2) { ctx, rect in
            ctx.setStrokeColor(UIColor.white.cgColor)
            ctx.setLineWidth(6)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.move(to: CGPoint(x: 5, y: 18)); ctx.addLine(to: CGPoint(x: 20, y: 5)); ctx.addLine(to: CGPoint(x: 35, y: 18))
            ctx.strokePath()
        }
    }

    enum Pip: String { case next, empty, make, swish, miss }

    static func pip(_ kind: Pip) -> SKTexture {
        GameArt.texture("hoops-pip-\(kind.rawValue)", size: CGSize(width: 34, height: 34), scale: 0) { ctx, rect in
            let c = CGPoint(x: rect.midX, y: rect.midY)
            let r: CGFloat = 13
            switch kind {
            case .swish:
                GameArt.radialGradient(ctx, center: c, radius: 17, colors: [swishGold.withAlphaComponent(0.9), swishGold.withAlphaComponent(0)])
            default: break
            }
            ctx.saveGState()
            if kind == .empty || kind == .miss { ctx.setAlpha(kind == .empty ? 0.32 : 0.55) }
            drawBall(ctx, center: c, radius: r, spin: 0.4)
            ctx.restoreGState()
            func badge(_ color: UIColor, _ draw: () -> Void) {
                let b = CGRect(x: c.x + 2, y: c.y + 1, width: 14, height: 14)
                ctx.setFillColor(color.cgColor)
                ctx.fillEllipse(in: b)
                ctx.setStrokeColor(UIColor.white.cgColor)
                ctx.setLineWidth(1.6)
                ctx.strokeEllipse(in: b)
                ctx.setLineWidth(2.2)
                ctx.setLineCap(.round)
                ctx.setLineJoin(.round)
                draw()
                ctx.strokePath()
            }
            switch kind {
            case .make, .swish:
                badge(kind == .swish ? UIColor(hex: 0xF0A800) : UIColor(hex: 0x1FBF5F)) {
                    ctx.move(to: CGPoint(x: c.x + 5.5, y: c.y + 8)); ctx.addLine(to: CGPoint(x: c.x + 8.2, y: c.y + 10.8))
                    ctx.addLine(to: CGPoint(x: c.x + 12.8, y: c.y + 5.2))
                }
            case .miss:
                badge(UIColor(hex: 0xE53950)) {
                    ctx.move(to: CGPoint(x: c.x + 6, y: c.y + 5)); ctx.addLine(to: CGPoint(x: c.x + 12, y: c.y + 11))
                    ctx.move(to: CGPoint(x: c.x + 12, y: c.y + 5)); ctx.addLine(to: CGPoint(x: c.x + 6, y: c.y + 11))
                }
            case .next:
                ctx.setStrokeColor(UIColor(white: 1, alpha: 0.95).cgColor)
                ctx.setLineWidth(2)
                ctx.strokeEllipse(in: CGRect(x: c.x - r - 2.5, y: c.y - r - 2.5, width: 2 * r + 5, height: 2 * r + 5))
            case .empty: break
            }
        }
    }

    /// Chunky outlined popup text ("+1", "SWISH!").
    static func popText(_ text: String, size: CGFloat, fill: UIColor, outline: UIColor) -> SKTexture {
        let font = Theme.font(size, .black)
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .kern: size * 0.02]
        let measured = NSAttributedString(string: text, attributes: attrs).size()
        let pad = size * 0.3
        let box = CGSize(width: ceil(measured.width + pad * 2), height: ceil(measured.height + pad * 2))
        return GameArt.texture("hoops-pop-\(text)-\(Int(size))-\(colorKey(fill))-\(colorKey(outline))", size: box) { ctx, rect in
            UIGraphicsPushContext(ctx)
            let origin = CGPoint(x: pad, y: pad)
            // Drop shadow + thick outline.
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: size * 0.08), blur: size * 0.12, color: UIColor(white: 0, alpha: 0.5).cgColor)
            NSAttributedString(string: text, attributes: attrs.merging([.strokeColor: outline, .strokeWidth: 22, .foregroundColor: outline]) { $1 })
                .draw(at: origin)
            ctx.restoreGState()
            NSAttributedString(string: text, attributes: attrs.merging([.foregroundColor: fill]) { $1 }).draw(at: origin)
            // Gloss on the upper half.
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: 0, width: rect.width, height: pad + measured.height * 0.48))
            NSAttributedString(string: text, attributes: attrs.merging([.foregroundColor: UIColor(white: 1, alpha: 0.35)]) { $1 }).draw(at: origin)
            ctx.restoreGState()
            UIGraphicsPopContext()
        }
    }

    /// Rounded translucent pill (pip tray, banners).
    static func pill(_ size: CGSize, color: UIColor, edge: UIColor) -> SKTexture {
        GameArt.texture("hoops-pill-\(Int(size.width))x\(Int(size.height))-\(colorKey(color))-\(colorKey(edge))", size: size) { ctx, rect in
            let r = rect.insetBy(dx: 1.5, dy: 1.5)
            ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: r.height / 2).cgPath)
            ctx.setFillColor(color.cgColor)
            ctx.fillPath()
            ctx.addPath(UIBezierPath(roundedRect: r, cornerRadius: r.height / 2).cgPath)
            ctx.setStrokeColor(edge.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokePath()
        }
    }
}
