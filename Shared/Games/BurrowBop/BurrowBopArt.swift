import UIKit
import SpriteKit

/// Burrow Bop drawing: the arcade cabinet, the screen's meadow, burrows, moles, mallet, 7-segment digits.
/// RENDERING ONLY (no rules). All art is CoreGraphics, UIKit coordinates (origin top-left), cached as textures.
/// Look: docs/DESIGN.md — flat planes for depth (lighter faces toward the light, darker sides), one soft shade per
/// round object, no gloss, no outlines.
enum BurrowBopArt {
    struct Pal {
        let wallTop, wallLow, floor, floorEdge, bulb: UIColor
        let cabSide, cabFront, cabFrontDark, trim, planeTop, planeSide, planeBottom: UIColor
        let marquee, marqueeEdge, marqueeText, bezel, bezelEdge: UIColor
        let deck, deckShade, deckFront, coinDoor, coinLight: UIColor
        let skyTop, skyLow, farHill, nearHill, grassTop, grassLow: UIColor
        let dirt, dirtLight, holeInk, holeWall: UIColor
        let panel, panelLabel, timeDigit, warnDigit, scoreDigit: UIColor
        let fur, furShade, muzzle, nose, eye, cheek, tooth: UIColor
        let gold, goldShade, goldMuzzle, decoy, decoyShade, decoyMuzzle, cap, capShade, pom, zz: UIColor
        let quill, quillShade, quillLine, hogFace, bomb, bombShade, bombCap, fuse, flame, flameCore, puff: UIColor
        let malletHead, malletShade, malletCap, handle, handleShade: UIColor
        let text, textDim, card, cardEdge: UIColor

        static let dusk = Pal(
            wallTop: UIColor(hex: 0x14122C), wallLow: UIColor(hex: 0x2C2552), floor: UIColor(hex: 0x141128),
            floorEdge: UIColor(hex: 0x231E42), bulb: Theme.Dusk.glow,
            cabSide: UIColor(hex: 0x3A1C3B), cabFront: UIColor(hex: 0x5E2F58), cabFrontDark: UIColor(hex: 0x4B2548),
            trim: UIColor(hex: 0xD99A3A), planeTop: UIColor(hex: 0x1D0F22), planeSide: UIColor(hex: 0x2F1731),
            planeBottom: UIColor(hex: 0x74416B),
            marquee: UIColor(hex: 0xFFE2A6), marqueeEdge: UIColor(hex: 0xF2B43A), marqueeText: UIColor(hex: 0x561C46),
            bezel: UIColor(hex: 0x131124), bezelEdge: UIColor(hex: 0x231F3D),
            deck: UIColor(hex: 0x7D4673), deckShade: UIColor(hex: 0x6C3B64), deckFront: UIColor(hex: 0x3E1E3C),
            coinDoor: UIColor(hex: 0x2E1731), coinLight: UIColor(hex: 0xFF8A5B),
            skyTop: UIColor(hex: 0x1A1940), skyLow: UIColor(hex: 0x4D3B70), farHill: UIColor(hex: 0x342E5E),
            nearHill: UIColor(hex: 0x27304F), grassTop: UIColor(hex: 0x31604B), grassLow: UIColor(hex: 0x264E3E),
            dirt: UIColor(hex: 0x6A4A3E), dirtLight: UIColor(hex: 0x86624F), holeInk: UIColor(hex: 0x130C17),
            holeWall: UIColor(hex: 0x2A1A22),
            panel: UIColor(hex: 0x0A0916), panelLabel: UIColor(hex: 0xFFC46B, alpha: 0.6),
            timeDigit: UIColor(hex: 0xFFC46B), warnDigit: UIColor(hex: 0xFF6F86), scoreDigit: UIColor(hex: 0x7FE0C2),
            fur: UIColor(hex: 0xB28A72), furShade: UIColor(hex: 0x97715D), muzzle: UIColor(hex: 0xF2D6BC),
            nose: UIColor(hex: 0xE8707F), eye: UIColor(hex: 0x24161E), cheek: UIColor(hex: 0xFF8FA0, alpha: 0.45),
            tooth: UIColor(hex: 0xFFFBF2),
            gold: UIColor(hex: 0xFFC94F), goldShade: UIColor(hex: 0xE8A63A), goldMuzzle: UIColor(hex: 0xFFEDBD),
            decoy: UIColor(hex: 0x9C95C6), decoyShade: UIColor(hex: 0x837CB1), decoyMuzzle: UIColor(hex: 0xDCD7F0),
            cap: UIColor(hex: 0x5A67D8), capShade: UIColor(hex: 0x4855C0), pom: UIColor(hex: 0xF5F2FF),
            zz: UIColor(white: 1, alpha: 0.75),
            quill: UIColor(hex: 0x6E5A73), quillShade: UIColor(hex: 0x5A4862), quillLine: UIColor(hex: 0x4A3A52),
            hogFace: UIColor(hex: 0xEDCFA8),
            bomb: UIColor(hex: 0x474C80), bombShade: UIColor(hex: 0x363A69), bombCap: UIColor(hex: 0xA9A6CC),
            fuse: UIColor(hex: 0xD9B48A), flame: UIColor(hex: 0xFF8A5B), flameCore: UIColor(hex: 0xFFE7A0),
            puff: UIColor(hex: 0xFFE2B8),
            malletHead: UIColor(hex: 0xF0705A), malletShade: UIColor(hex: 0xD55A43), malletCap: UIColor(hex: 0xFFE3D0),
            handle: UIColor(hex: 0xCC9A63), handleShade: UIColor(hex: 0xAD7D4B),
            text: .white, textDim: UIColor(white: 1, alpha: 0.7), card: UIColor(hex: 0x0E0D1F, alpha: 0.78),
            cardEdge: UIColor(white: 1, alpha: 0.12))

        static let day = Pal(
            wallTop: UIColor(hex: 0xCFE6F6), wallLow: UIColor(hex: 0xF6EFE6), floor: UIColor(hex: 0xE4CBA6),
            floorEdge: UIColor(hex: 0xD6B88F), bulb: UIColor(hex: 0xFFB020),
            cabSide: UIColor(hex: 0xC24E6E), cabFront: UIColor(hex: 0xEC7C99), cabFrontDark: UIColor(hex: 0xDA6787),
            trim: UIColor(hex: 0xFFB020), planeTop: UIColor(hex: 0x7A2C47), planeSide: UIColor(hex: 0xA53D5D),
            planeBottom: UIColor(hex: 0xF7A6BA),
            marquee: UIColor(hex: 0xFFF3CF), marqueeEdge: UIColor(hex: 0xFFC24D), marqueeText: UIColor(hex: 0xB0305C),
            bezel: UIColor(hex: 0x29233F), bezelEdge: UIColor(hex: 0x3A3355),
            deck: UIColor(hex: 0xF49CB2), deckShade: UIColor(hex: 0xE88AA2), deckFront: UIColor(hex: 0xC24E6E),
            coinDoor: UIColor(hex: 0xB4405F), coinLight: UIColor(hex: 0xFF7A3D),
            skyTop: UIColor(hex: 0x8DC8F0), skyLow: UIColor(hex: 0xDCF0FB), farHill: UIColor(hex: 0xB6D6E4),
            nearHill: UIColor(hex: 0x8CC29A), grassTop: UIColor(hex: 0x92CD88), grassLow: UIColor(hex: 0x77B870),
            dirt: UIColor(hex: 0xA77B5C), dirtLight: UIColor(hex: 0xC29674), holeInk: UIColor(hex: 0x2A1A1D),
            holeWall: UIColor(hex: 0x4A3029),
            panel: UIColor(hex: 0x15121F), panelLabel: UIColor(hex: 0xFFC14D, alpha: 0.65),
            timeDigit: UIColor(hex: 0xFFC14D), warnDigit: UIColor(hex: 0xFF5A74), scoreDigit: UIColor(hex: 0x5FE3B0),
            fur: UIColor(hex: 0xAC8166), furShade: UIColor(hex: 0x916953), muzzle: UIColor(hex: 0xF7DEC6),
            nose: UIColor(hex: 0xE5606F), eye: UIColor(hex: 0x24161E), cheek: UIColor(hex: 0xFF7F92, alpha: 0.45),
            tooth: UIColor(hex: 0xFFFFFF),
            gold: UIColor(hex: 0xFFC43D), goldShade: UIColor(hex: 0xEB9F25), goldMuzzle: UIColor(hex: 0xFFEDB8),
            decoy: UIColor(hex: 0x9F98CB), decoyShade: UIColor(hex: 0x857EB6), decoyMuzzle: UIColor(hex: 0xE2DEF4),
            cap: UIColor(hex: 0x5A67D8), capShade: UIColor(hex: 0x4855C0), pom: UIColor(hex: 0xFFFFFF),
            zz: UIColor(hex: 0x1C1C1E, alpha: 0.55),
            quill: UIColor(hex: 0x7A6577), quillShade: UIColor(hex: 0x66525F), quillLine: UIColor(hex: 0x54424F),
            hogFace: UIColor(hex: 0xF3D7B2),
            bomb: UIColor(hex: 0x3F4470), bombShade: UIColor(hex: 0x30345C), bombCap: UIColor(hex: 0xB2AFD2),
            fuse: UIColor(hex: 0xC89A68), flame: UIColor(hex: 0xFF7A3D), flameCore: UIColor(hex: 0xFFE08A),
            puff: UIColor(hex: 0xFFF1D6),
            malletHead: UIColor(hex: 0xF0624A), malletShade: UIColor(hex: 0xD24B34), malletCap: UIColor(hex: 0xFFE3D0),
            handle: UIColor(hex: 0xD4A36C), handleShade: UIColor(hex: 0xB48552),
            text: UIColor(hex: 0x1C1C1E), textDim: UIColor(hex: 0x1C1C1E, alpha: 0.62),
            card: UIColor(white: 1, alpha: 0.86), cardEdge: UIColor(white: 0, alpha: 0.08))
    }

    static var pal: Pal { Theme.isDay ? .day : .dusk }

    // MARK: Shared shapes

    /// Region above the near edge of a burrow opening: everything above its center line plus the lower half
    /// of the ellipse (one closed path, so clipping with it never depends on winding).
    static func aboveRim(opening o: CGRect, top: CGFloat, minX: CGFloat, maxX: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: minX, y: o.midY))
        p.addLine(to: CGPoint(x: minX, y: top))
        p.addLine(to: CGPoint(x: maxX, y: top))
        p.addLine(to: CGPoint(x: maxX, y: o.midY))
        p.addLine(to: CGPoint(x: o.maxX, y: o.midY))
        let t = CGAffineTransform(translationX: o.midX, y: o.midY).scaledBy(x: o.width / 2, y: o.height / 2)
        p.addArc(center: .zero, radius: 1, startAngle: 0, endAngle: .pi, clockwise: false, transform: t)
        p.addLine(to: CGPoint(x: minX, y: o.midY))
        p.closeSubpath()
        return p
    }

    /// Four-point sparkle.
    static func sparkle(_ ctx: CGContext, center c: CGPoint, radius r: CGFloat, color: UIColor) {
        let p = CGMutablePath()
        let k = r * 0.28
        p.move(to: CGPoint(x: c.x, y: c.y - r))
        p.addQuadCurve(to: CGPoint(x: c.x + r, y: c.y), control: CGPoint(x: c.x + k, y: c.y - k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y + r), control: CGPoint(x: c.x + k, y: c.y + k))
        p.addQuadCurve(to: CGPoint(x: c.x - r, y: c.y), control: CGPoint(x: c.x - k, y: c.y + k))
        p.addQuadCurve(to: CGPoint(x: c.x, y: c.y - r), control: CGPoint(x: c.x - k, y: c.y - k))
        ctx.addPath(p)
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
    }

    /// Stable texture-key fragment for a color.
    static func ck(_ c: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return "\(Int(r * 255)),\(Int(g * 255)),\(Int(b * 255)),\(Int(a * 100))"
    }

    private static func fillPoly(_ ctx: CGContext, _ pts: [CGPoint], _ color: UIColor) {
        guard let f = pts.first else { return }
        ctx.move(to: f)
        for p in pts.dropFirst() { ctx.addLine(to: p) }
        ctx.closePath()
        ctx.setFillColor(color.cgColor)
        ctx.fillPath()
    }

    // MARK: Mole

    /// Body rect = the rounded fur shape; the nightcap / sparkle reach up to 0.5 * width above it and 0.42 * width
    /// to the right, so leave room.
    static func drawMole(_ ctx: CGContext, body r: CGRect, kind: BurrowBopRules.Kind, bopped: Bool, pal: Pal,
                         detail: Bool = true) {
        if kind == .hedgehog { drawHedgehog(ctx, body: r, bopped: bopped, pal: pal, detail: detail); return }
        if kind == .bomb { drawBomb(ctx, body: r, bopped: bopped, pal: pal); return }
        let w = r.width, h = r.height
        let (fur, shade, muzzle): (UIColor, UIColor, UIColor)
        switch kind {
        case .gold: (fur, shade, muzzle) = (pal.gold, pal.goldShade, pal.goldMuzzle)
        case .decoy: (fur, shade, muzzle) = (pal.decoy, pal.decoyShade, pal.decoyMuzzle)
        default: (fur, shade, muzzle) = (pal.fur, pal.furShade, pal.muzzle)
        }
        let body = UIBezierPath(roundedRect: r, byRoundingCorners: [.topLeft, .topRight],
                                cornerRadii: CGSize(width: w / 2, height: w / 2)).cgPath
        ctx.saveGState()
        ctx.addPath(body)
        ctx.clip()
        ctx.setFillColor(fur.cgColor)
        ctx.fill(r)
        // One soft side shade (light from the upper left).
        ctx.setFillColor(shade.cgColor)
        ctx.fillEllipse(in: CGRect(x: r.midX + w * 0.16, y: r.minY - h * 0.25, width: w * 0.95, height: h * 1.7))
        // Belly.
        ctx.setFillColor(muzzle.withAlphaComponent(0.45).cgColor)
        ctx.fillEllipse(in: CGRect(x: r.midX - w * 0.3, y: r.minY + h * 0.62, width: w * 0.6, height: h * 0.6))
        ctx.restoreGState()

        let eyeY = r.minY + h * 0.27
        let muzzleRect = CGRect(x: r.midX - w * 0.29, y: r.minY + h * 0.34, width: w * 0.58, height: w * 0.4)
        // Cheeks.
        if detail {
            ctx.setFillColor(pal.cheek.cgColor)
            for s in [-1.0, 1.0] as [CGFloat] {
                ctx.fillEllipse(in: CGRect(x: r.midX + s * w * 0.31 - w * 0.08, y: r.minY + h * 0.39, width: w * 0.16, height: w * 0.1))
            }
        }
        ctx.setFillColor(muzzle.cgColor)
        ctx.fillEllipse(in: muzzleRect)
        // Teeth (not on the sleepy one).
        if kind != .decoy {
            ctx.setFillColor(pal.tooth.cgColor)
            let tw = w * 0.075, th = w * 0.1, ty = muzzleRect.midY + w * 0.01
            for s in [-1.0, 1.0] as [CGFloat] {
                let x = r.midX + (s < 0 ? -tw - w * 0.008 : w * 0.008)
                ctx.addPath(UIBezierPath(roundedRect: CGRect(x: x, y: ty, width: tw, height: th), cornerRadius: tw * 0.35).cgPath)
                ctx.fillPath()
            }
        }
        // Nose.
        ctx.setFillColor(pal.nose.cgColor)
        ctx.fillEllipse(in: CGRect(x: r.midX - w * 0.1, y: muzzleRect.minY - w * 0.035, width: w * 0.2, height: w * 0.135))
        // Eyes.
        ctx.setStrokeColor(pal.eye.cgColor)
        ctx.setFillColor(pal.eye.cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        let ex = w * 0.19
        if bopped {
            ctx.setLineWidth(max(1, w * 0.05))
            let s = w * 0.065
            for (side, dir) in [(-1.0, 1.0), (1.0, -1.0)] as [(CGFloat, CGFloat)] {
                let cx = r.midX + side * ex
                ctx.move(to: CGPoint(x: cx - dir * s, y: eyeY - s))
                ctx.addLine(to: CGPoint(x: cx + dir * s, y: eyeY))
                ctx.addLine(to: CGPoint(x: cx - dir * s, y: eyeY + s))
                ctx.strokePath()
            }
        } else if kind == .decoy {
            ctx.setLineWidth(max(1, w * 0.045))
            for side in [-1.0, 1.0] as [CGFloat] {
                let cx = r.midX + side * ex
                ctx.move(to: CGPoint(x: cx - w * 0.07, y: eyeY))
                ctx.addQuadCurve(to: CGPoint(x: cx + w * 0.07, y: eyeY), control: CGPoint(x: cx, y: eyeY + w * 0.07))
                ctx.strokePath()
            }
        } else {
            let er = w * 0.06
            for side in [-1.0, 1.0] as [CGFloat] {
                ctx.fillEllipse(in: CGRect(x: r.midX + side * ex - er, y: eyeY - er, width: er * 2, height: er * 2.1))
            }
        }

        switch kind {
        case .gold:
            sparkle(ctx, center: CGPoint(x: r.maxX + w * 0.1, y: r.minY + w * 0.06), radius: w * 0.16, color: pal.pom)
            sparkle(ctx, center: CGPoint(x: r.maxX + w * 0.3, y: r.minY + w * 0.3), radius: w * 0.07, color: pal.pom)
        case .decoy:
            drawNightcap(ctx, head: r, pal: pal)
            if detail && !bopped {
                let f = UIFont.systemFont(ofSize: w * 0.24, weight: .bold)
                GameArt.drawText("z", font: f, color: pal.zz, center: CGPoint(x: r.minX - w * 0.06, y: r.minY + w * 0.02),
                                 in: ctx, shadow: false)
                GameArt.drawText("z", font: f.withSize(w * 0.17), color: pal.zz,
                                 center: CGPoint(x: r.minX - w * 0.2, y: r.minY - w * 0.16), in: ctx, shadow: false)
            }
        default:
            break
        }
    }

    /// Dot eyes (or squeezed > < when bopped), shared by the hedgehog.
    private static func drawEyes(_ ctx: CGContext, cx: CGFloat, y: CGFloat, spread ex: CGFloat, w: CGFloat, bopped: Bool,
                                 pal: Pal) {
        ctx.setStrokeColor(pal.eye.cgColor)
        ctx.setFillColor(pal.eye.cgColor)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        if bopped {
            ctx.setLineWidth(max(1, w * 0.05))
            let s = w * 0.065
            for (side, dir) in [(-1.0, 1.0), (1.0, -1.0)] as [(CGFloat, CGFloat)] {
                let x = cx + side * ex
                ctx.move(to: CGPoint(x: x - dir * s, y: y - s))
                ctx.addLine(to: CGPoint(x: x + dir * s, y: y))
                ctx.addLine(to: CGPoint(x: x - dir * s, y: y + s))
                ctx.strokePath()
            }
        } else {
            let er = w * 0.058
            for side in [-1.0, 1.0] as [CGFloat] {
                ctx.fillEllipse(in: CGRect(x: cx + side * ex - er, y: y - er, width: er * 2, height: er * 2.1))
            }
        }
    }

    /// Thorny hedgehog (-3): a crown of flat quills around a cream face, a pointed snout and grumpy little brows.
    private static func drawHedgehog(_ ctx: CGContext, body r: CGRect, bopped: Bool, pal: Pal, detail: Bool) {
        let w = r.width, h = r.height
        let c = CGPoint(x: r.midX, y: r.minY + w * 0.52)
        // Quills: a zigzag dome (top half-circle + the two sides), spikes pointing outward.
        let quills = CGMutablePath()
        let spikes = 11
        let ro = w * 0.64, ri = w * 0.47
        quills.move(to: CGPoint(x: r.minX - w * 0.02, y: r.maxY))
        // Left side: two spikes on the way up.
        for i in 0..<2 {
            let y = r.maxY - h * (0.14 + CGFloat(i) * 0.17)
            quills.addLine(to: CGPoint(x: r.minX - w * 0.17, y: y - h * 0.04))
            quills.addLine(to: CGPoint(x: r.minX - w * 0.02, y: y - h * 0.1))
        }
        for i in 0...(spikes * 2) {
            let a = CGFloat.pi + CGFloat.pi * CGFloat(i) / CGFloat(spikes * 2)
            let rad = i % 2 == 1 ? ro : ri
            quills.addLine(to: CGPoint(x: c.x + cos(a) * rad * 1.02, y: c.y + sin(a) * rad * 0.98))
        }
        for i in (0..<2).reversed() {
            let y = r.maxY - h * (0.14 + CGFloat(i) * 0.17)
            quills.addLine(to: CGPoint(x: r.maxX + w * 0.17, y: y - h * 0.04))
            quills.addLine(to: CGPoint(x: r.maxX + w * 0.02, y: y + h * 0.04))
        }
        quills.addLine(to: CGPoint(x: r.maxX + w * 0.02, y: r.maxY))
        quills.closeSubpath()
        ctx.saveGState()
        ctx.addPath(quills)
        ctx.clip()
        ctx.setFillColor(pal.quill.cgColor)
        ctx.fill(quills.boundingBox)
        ctx.setFillColor(pal.quillShade.cgColor)
        ctx.fillEllipse(in: CGRect(x: r.midX + w * 0.2, y: r.minY - h * 0.35, width: w * 1.1, height: h * 1.8))
        ctx.restoreGState()
        // A few inner quill strokes.
        if detail {
            ctx.setStrokeColor(pal.quillLine.cgColor)
            ctx.setLineWidth(max(1, w * 0.035))
            ctx.setLineCap(.round)
            for a in [-2.45, -1.95, -1.2, -0.7] as [CGFloat] {
                let p0 = CGPoint(x: c.x + cos(a) * w * 0.34, y: c.y + sin(a) * w * 0.34)
                let p1 = CGPoint(x: c.x + cos(a) * w * 0.5, y: c.y + sin(a) * w * 0.5)
                ctx.move(to: p0)
                ctx.addLine(to: p1)
                ctx.strokePath()
            }
        }
        // Face.
        let face = CGRect(x: r.minX + w * 0.15, y: r.minY + h * 0.2, width: w * 0.7, height: h * 0.9)
        ctx.addPath(UIBezierPath(roundedRect: face, byRoundingCorners: [.topLeft, .topRight],
                                 cornerRadii: CGSize(width: face.width / 2, height: face.width / 2)).cgPath)
        ctx.setFillColor(pal.hogFace.cgColor)
        ctx.fillPath()
        let eyeY = r.minY + h * 0.37
        if detail {
            ctx.setFillColor(pal.cheek.cgColor)
            for s in [-1.0, 1.0] as [CGFloat] {
                ctx.fillEllipse(in: CGRect(x: r.midX + s * w * 0.21 - w * 0.07, y: eyeY + w * 0.1, width: w * 0.14, height: w * 0.09))
            }
        }
        // Snout: a short rounded point with a dark nose tip.
        let snout = CGMutablePath()
        let sy = eyeY + w * 0.1
        snout.move(to: CGPoint(x: r.midX - w * 0.13, y: sy))
        snout.addQuadCurve(to: CGPoint(x: r.midX, y: sy + w * 0.26), control: CGPoint(x: r.midX - w * 0.12, y: sy + w * 0.2))
        snout.addQuadCurve(to: CGPoint(x: r.midX + w * 0.13, y: sy), control: CGPoint(x: r.midX + w * 0.12, y: sy + w * 0.2))
        snout.closeSubpath()
        ctx.addPath(snout)
        ctx.setFillColor(pal.hogFace.shade(0.08).cgColor)
        ctx.fillPath()
        ctx.setFillColor(pal.eye.cgColor)
        ctx.fillEllipse(in: CGRect(x: r.midX - w * 0.065, y: sy + w * 0.2, width: w * 0.13, height: w * 0.1))
        drawEyes(ctx, cx: r.midX, y: eyeY, spread: w * 0.15, w: w, bopped: bopped, pal: pal)
        // Grumpy brows (it doesn't want to be bopped).
        if !bopped {
            ctx.setStrokeColor(pal.quillLine.cgColor)
            ctx.setLineWidth(max(1, w * 0.04))
            for s in [-1.0, 1.0] as [CGFloat] {
                ctx.move(to: CGPoint(x: r.midX + s * w * 0.23, y: eyeY - w * 0.13))
                ctx.addLine(to: CGPoint(x: r.midX + s * w * 0.09, y: eyeY - w * 0.08))
                ctx.strokePath()
            }
        }
    }

    /// Fuse tip of the bomb, relative to the body rect's top center (UIKit y-down), in body widths.
    static let fuseTip = CGPoint(x: 0.3, y: -0.3)

    /// Round flat bomb (-5): one soft shade, a little cap, a curled fuse with a spark (the burrow twinkles a sprite on
    /// it). Bopped = the fuse burnt down to a stub and a sooty smudge.
    private static func drawBomb(_ ctx: CGContext, body r: CGRect, bopped: Bool, pal: Pal) {
        let w = r.width, h = r.height
        let d = w * 1.0
        let ball = CGRect(x: r.midX - d / 2, y: r.minY + h * 0.12, width: d, height: d)
        ctx.saveGState()
        ctx.addEllipse(in: ball)
        ctx.clip()
        ctx.setFillColor(pal.bomb.cgColor)
        ctx.fill(ball)
        ctx.setFillColor(pal.bombShade.cgColor)
        ctx.fillEllipse(in: CGRect(x: ball.minX + d * 0.3, y: ball.minY + d * 0.12, width: d * 1.0, height: d * 1.1))
        if bopped {
            ctx.setFillColor(UIColor(white: 0, alpha: 0.25).cgColor)
            ctx.fillEllipse(in: CGRect(x: ball.minX + d * 0.12, y: ball.minY + d * 0.1, width: d * 0.6, height: d * 0.45))
        }
        ctx.restoreGState()
        // Cap.
        let capW = w * 0.32, capH = w * 0.15
        let cap = CGRect(x: r.midX - capW / 2, y: ball.minY - capH * 0.55, width: capW, height: capH)
        ctx.addPath(UIBezierPath(roundedRect: cap, cornerRadius: capH * 0.3).cgPath)
        ctx.setFillColor(pal.bombCap.cgColor)
        ctx.fillPath()
        ctx.setFillColor(pal.bombCap.shade(-0.14).cgColor)
        ctx.fill(CGRect(x: cap.midX + capW * 0.18, y: cap.minY + 1, width: capW * 0.24, height: capH - 2))
        // Fuse.
        ctx.setStrokeColor(pal.fuse.cgColor)
        ctx.setLineWidth(max(1.2, w * 0.065))
        ctx.setLineCap(.round)
        let start = CGPoint(x: r.midX, y: cap.minY + 1)
        let tip = CGPoint(x: r.midX + w * fuseTip.x, y: r.minY + w * fuseTip.y)
        ctx.move(to: start)
        if bopped {
            ctx.addLine(to: CGPoint(x: start.x + w * 0.03, y: start.y - w * 0.07))
        } else {
            ctx.addQuadCurve(to: tip, control: CGPoint(x: r.midX + w * 0.02, y: r.minY - w * 0.28))
        }
        ctx.strokePath()
        guard !bopped else { return }
        // Flame at the tip (the sprite spark twinkles over it).
        let fr = w * 0.1
        ctx.setFillColor(pal.flame.cgColor)
        ctx.fillEllipse(in: CGRect(x: tip.x - fr, y: tip.y - fr * 1.2, width: fr * 2, height: fr * 2.1))
        ctx.setFillColor(pal.flameCore.cgColor)
        ctx.fillEllipse(in: CGRect(x: tip.x - fr * 0.5, y: tip.y - fr * 0.5, width: fr, height: fr))
    }

    /// A flat explosion puff: overlapping cream / coral discs (scaled and faded by the stage).
    static func puff(_ d: CGFloat) -> SKTexture {
        let p = pal
        return GameArt.texture("burrow-puff-\(Int(d))", size: CGSize(width: d, height: d)) { ctx, rect in
            let u = rect.width
            ctx.setFillColor(p.flame.cgColor)
            for (x, y, s) in [(0.5, 0.5, 0.62), (0.3, 0.42, 0.42), (0.7, 0.4, 0.44), (0.38, 0.7, 0.4), (0.66, 0.68, 0.4)]
                as [(CGFloat, CGFloat, CGFloat)] {
                ctx.fillEllipse(in: CGRect(x: u * (x - s / 2), y: u * (y - s / 2), width: u * s, height: u * s))
            }
            ctx.setFillColor(p.puff.cgColor)
            for (x, y, s) in [(0.5, 0.52, 0.44), (0.36, 0.45, 0.26), (0.63, 0.44, 0.28)] as [(CGFloat, CGFloat, CGFloat)] {
                ctx.fillEllipse(in: CGRect(x: u * (x - s / 2), y: u * (y - s / 2), width: u * s, height: u * s))
            }
        }
    }

    private static func drawNightcap(_ ctx: CGContext, head r: CGRect, pal: Pal) {
        let w = r.width
        let bandY = r.minY + w * 0.3
        let left = CGPoint(x: r.minX + w * 0.05, y: bandY)
        let right = CGPoint(x: r.maxX - w * 0.05, y: bandY)
        let tip = CGPoint(x: r.maxX + w * 0.3, y: r.minY + w * 0.12)
        let cap = CGMutablePath()
        cap.move(to: left)
        cap.addCurve(to: CGPoint(x: r.midX + w * 0.12, y: r.minY - w * 0.36),
                     control1: CGPoint(x: r.minX + w * 0.02, y: r.minY - w * 0.05),
                     control2: CGPoint(x: r.midX - w * 0.18, y: r.minY - w * 0.36))
        cap.addCurve(to: tip, control1: CGPoint(x: r.maxX + w * 0.06, y: r.minY - w * 0.36),
                     control2: CGPoint(x: r.maxX + w * 0.26, y: r.minY - w * 0.12))
        cap.addCurve(to: right, control1: CGPoint(x: r.maxX + w * 0.16, y: r.minY - w * 0.02),
                     control2: CGPoint(x: r.maxX + w * 0.0, y: r.minY + w * 0.02))
        cap.closeSubpath()
        ctx.saveGState()
        ctx.addPath(cap)
        ctx.clip()
        ctx.setFillColor(pal.cap.cgColor)
        ctx.fill(cap.boundingBox)
        ctx.setFillColor(pal.capShade.cgColor)
        ctx.fillEllipse(in: CGRect(x: r.midX + w * 0.12, y: r.minY - w * 0.2, width: w, height: w * 0.8))
        ctx.restoreGState()
        // Cuff + pom-pom.
        ctx.setFillColor(pal.pom.cgColor)
        ctx.addPath(UIBezierPath(roundedRect: CGRect(x: r.minX - w * 0.01, y: bandY - w * 0.07, width: w * 1.02, height: w * 0.15),
                                 cornerRadius: w * 0.075).cgPath)
        ctx.fillPath()
        let pr = w * 0.11
        ctx.fillEllipse(in: CGRect(x: tip.x - pr, y: tip.y - pr * 0.6, width: pr * 2, height: pr * 2))
    }

    /// Mole sprite geometry for a burrow opening `w` wide: body size and the full texture size (headroom for the cap).
    static func moleBody(_ w: CGFloat) -> CGSize {
        let mw = (w * 0.7).rounded()
        return CGSize(width: mw, height: (mw * 1.18).rounded())
    }

    static func moleTextureSize(_ w: CGFloat) -> CGSize {
        let b = moleBody(w)
        return CGSize(width: (b.width * 1.9).rounded(), height: (b.height + b.width * 0.52).rounded())
    }

    /// Anchor (0.5, 0): the texture bottom is the body bottom.
    static func mole(_ w: CGFloat, kind: BurrowBopRules.Kind, bopped: Bool) -> SKTexture {
        let size = moleTextureSize(w), b = moleBody(w)
        return GameArt.texture("burrow-mole-\(kind.rawValue)-\(bopped)", size: size) { ctx, rect in
            let body = CGRect(x: (rect.width - b.width) / 2, y: rect.height - b.height, width: b.width, height: b.height)
            drawMole(ctx, body: body, kind: kind, bopped: bopped, pal: pal)
        }
    }

    /// Two little paws resting on the burrow's near rim.
    static func paws(_ w: CGFloat, kind: BurrowBopRules.Kind) -> SKTexture {
        let size = CGSize(width: (w * 0.62).rounded(), height: (w * 0.14).rounded())
        return GameArt.texture("burrow-paws-\(kind.rawValue)", size: size) { ctx, rect in
            let p = pal
            let fur = kind == .gold ? p.gold : kind == .decoy ? p.decoy : kind == .hedgehog ? p.hogFace.shade(-0.06) : p.fur
            let pw = rect.width * 0.3
            for x in [rect.minX + rect.width * 0.08, rect.maxX - rect.width * 0.08 - pw] {
                let paw = CGRect(x: x, y: rect.minY, width: pw, height: rect.height)
                ctx.setFillColor(fur.cgColor)
                ctx.fillEllipse(in: paw)
                ctx.setFillColor(fur.shade(-0.12).cgColor)
                for i in 0..<2 {
                    let tx = paw.minX + paw.width * (0.36 + CGFloat(i) * 0.28)
                    ctx.fillEllipse(in: CGRect(x: tx - 0.8, y: paw.minY + paw.height * 0.15, width: 1.6, height: paw.height * 0.4))
                }
            }
        }
    }

    // MARK: Burrows

    /// Opening ellipse of a burrow `w` wide, in a texture of `burrowSize(w)` (UIKit coords).
    static func burrowSize(_ w: CGFloat) -> CGSize { CGSize(width: (w * 1.4).rounded(), height: (w * 0.62).rounded()) }

    static func openingRect(_ w: CGFloat, in rect: CGRect) -> CGRect {
        let oh = w * 0.34
        return CGRect(x: rect.midX - w / 2, y: rect.midY - oh / 2 - w * 0.03, width: w, height: oh)
    }

    private static func moundRect(_ w: CGFloat, in rect: CGRect) -> CGRect {
        CGRect(x: rect.midX - w * 0.64, y: rect.midY - w * 0.25, width: w * 1.28, height: w * 0.5)
    }

    /// Behind the mole: the dirt mound and the dark opening (with its far inner wall).
    static func burrowBack(_ w: CGFloat) -> SKTexture {
        GameArt.texture("burrow-back", size: burrowSize(w)) { ctx, rect in
            let p = pal
            let mound = moundRect(w, in: rect)
            ctx.setFillColor(UIColor(white: 0, alpha: Theme.isDay ? 0.1 : 0.22).cgColor)
            ctx.fillEllipse(in: mound.offsetBy(dx: 0, dy: w * 0.05))
            ctx.setFillColor(p.dirt.cgColor)
            ctx.fillEllipse(in: mound)
            let o = openingRect(w, in: rect)
            ctx.setFillColor(p.holeWall.cgColor)
            ctx.fillEllipse(in: o)
            ctx.setFillColor(p.holeInk.cgColor)
            ctx.fillEllipse(in: CGRect(x: o.minX + w * 0.03, y: o.minY + o.height * 0.3, width: o.width - w * 0.06, height: o.height * 0.7))
        }
    }

    /// In front of the mole: the near half of the mound ring.
    static func burrowFront(_ w: CGFloat) -> SKTexture {
        GameArt.texture("burrow-front", size: burrowSize(w)) { ctx, rect in
            let p = pal
            let mound = moundRect(w, in: rect)
            let o = openingRect(w, in: rect)
            ctx.saveGState()
            ctx.clip(to: CGRect(x: rect.minX, y: o.midY, width: rect.width, height: rect.maxY - o.midY))
            let ring = CGMutablePath()
            ring.addEllipse(in: mound)
            ring.addEllipse(in: o)
            ctx.addPath(ring)
            ctx.setFillColor(p.dirtLight.cgColor)
            ctx.fillPath(using: .evenOdd)
            ctx.restoreGState()
            // Two grass tufts on the mound.
            ctx.setFillColor(p.grassTop.shade(Theme.isDay ? -0.08 : 0.08).cgColor)
            for (x, s) in [(mound.minX + w * 0.12, 1.0), (mound.maxX - w * 0.16, -1.0)] as [(CGFloat, CGFloat)] {
                let y = mound.midY + w * 0.12
                ctx.move(to: CGPoint(x: x - w * 0.04, y: y))
                ctx.addLine(to: CGPoint(x: x - w * 0.02 * s, y: y - w * 0.1))
                ctx.addLine(to: CGPoint(x: x + w * 0.005, y: y - w * 0.02))
                ctx.addLine(to: CGPoint(x: x + w * 0.03 * s, y: y - w * 0.08))
                ctx.addLine(to: CGPoint(x: x + w * 0.04, y: y))
                ctx.closePath()
                ctx.fillPath()
            }
        }
    }

    /// Crop mask for the mole of a burrow `w` wide: `size` tall region above the near rim (anchor = opening center).
    static func burrowMask(_ w: CGFloat, size: CGSize) -> SKTexture {
        GameArt.texture("burrow-mask", size: size, scale: 2) { ctx, rect in
            let oh = w * 0.34
            // The opening center sits `oh` above the bottom of the mask texture.
            let o = CGRect(x: rect.midX - w / 2, y: rect.maxY - oh * 1.5, width: w, height: oh)
            ctx.addPath(aboveRim(opening: o, top: rect.minY, minX: rect.minX, maxX: rect.maxX))
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillPath()
        }
    }

    // MARK: Mallet, effects

    /// Mallet with the handle end at the bottom center (rotate around it). Head on top.
    static func mallet(_ len: CGFloat) -> SKTexture {
        let size = CGSize(width: (len * 0.62).rounded(), height: len.rounded())
        return GameArt.texture("burrow-mallet", size: size) { ctx, rect in
            let p = pal
            let hw = rect.width * 0.16
            let handle = CGRect(x: rect.midX - hw / 2, y: rect.height * 0.3, width: hw, height: rect.height * 0.7)
            ctx.addPath(UIBezierPath(roundedRect: handle, cornerRadius: hw / 2).cgPath)
            ctx.setFillColor(p.handle.cgColor)
            ctx.fillPath()
            ctx.setFillColor(p.handleShade.cgColor)
            ctx.fill(CGRect(x: handle.midX, y: handle.minY, width: hw / 2, height: handle.height - hw / 2))
            let head = CGRect(x: rect.minX + 1, y: rect.minY + 1, width: rect.width - 2, height: rect.height * 0.34)
            ctx.saveGState()
            ctx.addPath(UIBezierPath(roundedRect: head, cornerRadius: head.height * 0.3).cgPath)
            ctx.clip()
            ctx.setFillColor(p.malletHead.cgColor)
            ctx.fill(head)
            ctx.setFillColor(p.malletShade.cgColor)
            ctx.fill(CGRect(x: head.minX, y: head.midY + head.height * 0.12, width: head.width, height: head.height))
            ctx.setFillColor(p.malletCap.cgColor)
            ctx.fill(CGRect(x: head.minX, y: head.minY, width: head.width * 0.14, height: head.height))
            ctx.fill(CGRect(x: head.maxX - head.width * 0.14, y: head.minY, width: head.width * 0.14, height: head.height))
            ctx.restoreGState()
        }
    }

    static func star(_ r: CGFloat, color: UIColor) -> SKTexture {
        GameArt.texture("burrow-star-\(ck(color))", size: CGSize(width: r * 2, height: r * 2)) { ctx, rect in
            sparkle(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: r * 0.95, color: color)
        }
    }

    // MARK: 7-segment digits

    /// Segments a...g lit for a character ("0"-"9", "-", " " = all unlit).
    private static func segments(_ c: Character) -> [Bool] {
        let m: [Character: String] = ["0": "abcdef", "1": "bc", "2": "abged", "3": "abgcd", "4": "fgbc", "5": "afgcd",
                                      "6": "afgedc", "7": "abc", "8": "abcdefg", "9": "abcdfg", "-": "g"]
        let lit = m[c] ?? ""
        return "abcdefg".map { lit.contains($0) }
    }

    /// Width of one digit cell for digits `h` tall (incl. spacing).
    static func digitWidth(_ h: CGFloat) -> CGFloat { (h * 0.62).rounded() }

    /// One 7-segment digit: lit segments glow, unlit ones stay faintly visible (like a real display).
    static func digit(_ c: Character, height h: CGFloat, color: UIColor) -> SKTexture {
        let pad = (h * 0.18).rounded()
        let size = CGSize(width: digitWidth(h) + pad * 2, height: h + pad * 2)
        let key = "burrow-seg-\(c)-\(Int(h))-\(ck(color))"
        return GameArt.texture(key, size: size) { ctx, rect in
            let on = segments(c)
            let w = h * 0.5, t = h * 0.12
            let x0 = pad + (digitWidth(h) - w) / 2 + h * 0.04, y0 = pad
            let skew: CGFloat = 0.1   // slight italic, like an arcade display
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x0 + x + (h - y) * skew, y: y0 + y) }
            func hseg(_ y: CGFloat) -> [CGPoint] {
                let g = t * 0.15
                return [pt(g + t * 0.5, y - t / 2), pt(w - g - t * 0.5, y - t / 2), pt(w - g, y),
                        pt(w - g - t * 0.5, y + t / 2), pt(g + t * 0.5, y + t / 2), pt(g, y)]
            }
            func vseg(_ x: CGFloat, _ y1: CGFloat, _ y2: CGFloat) -> [CGPoint] {
                let g = t * 0.15
                return [pt(x, y1 + g), pt(x + t / 2, y1 + g + t * 0.5), pt(x + t / 2, y2 - g - t * 0.5), pt(x, y2 - g),
                        pt(x - t / 2, y2 - g - t * 0.5), pt(x - t / 2, y1 + g + t * 0.5)]
            }
            let mid = h / 2
            let segs: [[CGPoint]] = [
                hseg(t / 2), vseg(w - t / 2, t / 2, mid), vseg(w - t / 2, mid, h - t / 2), hseg(h - t / 2),
                vseg(t / 2, mid, h - t / 2), vseg(t / 2, t / 2, mid), hseg(mid)
            ]
            for (i, s) in segs.enumerated() where !on[i] {
                fillPoly(ctx, s, color.withAlphaComponent(0.09))
            }
            ctx.saveGState()
            ctx.setShadow(offset: .zero, blur: t * 1.6, color: color.withAlphaComponent(0.85).cgColor)
            for (i, s) in segs.enumerated() where on[i] { fillPoly(ctx, s, color) }
            ctx.restoreGState()
            for (i, s) in segs.enumerated() where on[i] { fillPoly(ctx, s, color.shade(0.25)) }
            _ = rect
        }
    }

    // MARK: Panels, cards, buttons

    static func inset(_ size: CGSize, radius: CGFloat) -> SKTexture {
        GameArt.texture("burrow-inset-\(Int(radius))", size: size) { ctx, rect in
            let p = pal
            let path = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: radius).cgPath
            ctx.addPath(path)
            ctx.setFillColor(p.panel.cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(UIColor(white: 1, alpha: 0.08).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }

    /// Overlay card inside the screen (dark glass in Dusk, light glass in Daylight).
    static func card(_ size: CGSize) -> SKTexture {
        GameArt.texture("burrow-card", size: size) { ctx, rect in
            let p = pal
            let path = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 16).cgPath
            ctx.addPath(path)
            ctx.setFillColor(p.card.cgColor)
            ctx.fillPath()
            ctx.addPath(path)
            ctx.setStrokeColor(p.cardEdge.cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }

    /// The big START button on the control deck, seen on the slanted deck (an ellipse with its side band).
    static func startButton(_ size: CGSize, lit: Bool) -> SKTexture {
        GameArt.texture("burrow-start-\(lit)", size: size) { ctx, rect in
            let p = pal
            let top = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height * 0.78)
            let base = top.offsetBy(dx: 0, dy: rect.height * 0.2)
            let color = lit ? p.marqueeEdge : p.marqueeEdge.shade(Theme.isDay ? -0.12 : -0.3)
            ctx.setFillColor(p.deckFront.withAlphaComponent(0.6).cgColor)
            ctx.fillEllipse(in: base.insetBy(dx: -2, dy: -1).offsetBy(dx: 0, dy: 1))
            ctx.setFillColor(color.shade(-0.25).cgColor)
            ctx.fillEllipse(in: base)
            ctx.fill(CGRect(x: top.minX, y: top.midY, width: top.width, height: base.midY - top.midY))
            ctx.setFillColor(color.cgColor)
            ctx.fillEllipse(in: top)
            let f = UIFont.systemFont(ofSize: top.height * 0.36, weight: .heavy)
            let attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: p.marqueeText, .kern: top.height * 0.04]
            let s = NSAttributedString(string: "START", attributes: attrs)
            let ss = s.size()
            UIGraphicsPushContext(ctx)
            s.draw(at: CGPoint(x: top.midX - ss.width / 2, y: top.midY - ss.height / 2))
            UIGraphicsPopContext()
        }
    }

    // MARK: Cabinet

    /// Cabinet parts in the cabinet texture's own UIKit coordinates.
    struct CabinetGeo: Hashable {
        var size: CGSize
        var side: CGFloat
        var marquee: CGRect
        var opening: CGRect
        var bezel: CGRect
        var screen: CGRect
        var deckTop: CGFloat
        var deckBottom: CGFloat
        var lipBottom: CGFloat
        var key: String {
            func r(_ c: CGRect) -> String { "\(Int(c.minX)),\(Int(c.minY)),\(Int(c.width)),\(Int(c.height))" }
            return "\(Int(size.width))x\(Int(size.height))-\(Int(side))-\(r(marquee))-\(r(opening))-\(r(bezel))-\(r(screen))-" +
                "\(Int(deckTop))-\(Int(deckBottom))-\(Int(lipBottom))"
        }
    }

    static func cabinet(_ g: CabinetGeo) -> SKTexture {
        GameArt.texture("burrow-cab-\(g.key)", size: g.size) { ctx, rect in
            let p = pal
            let W = rect.width, H = rect.height, s = g.side
            let deckOut = s * 0.75   // the deck juts out over the side panels toward the viewer
            // Side panels (darker faces), full height, softly rounded tops, a thin warm T-molding on the outer edge.
            for x in [0, W - s] {
                let panel = UIBezierPath(roundedRect: CGRect(x: x, y: 0, width: s, height: H), byRoundingCorners: x == 0 ? [.topLeft] : [.topRight],
                                         cornerRadii: CGSize(width: s, height: s)).cgPath
                ctx.addPath(panel)
                ctx.setFillColor(p.cabSide.cgColor)
                ctx.fillPath()
                ctx.setFillColor(p.trim.withAlphaComponent(Theme.isDay ? 0.9 : 0.55).cgColor)
                ctx.fill(CGRect(x: x == 0 ? 0 : W - 2, y: s, width: 2, height: H - s))
            }
            // Front face.
            let face = CGRect(x: s, y: s * 0.5, width: W - 2 * s, height: H - s * 0.5)
            ctx.setFillColor(p.cabFront.cgColor)
            ctx.fill(face)
            // Marquee housing: the sign sits in a darker frame; its underside shows as a dark strip.
            let frame = g.marquee.insetBy(dx: -5, dy: -5)
            ctx.addPath(UIBezierPath(roundedRect: frame, cornerRadius: 9).cgPath)
            ctx.setFillColor(p.cabFrontDark.cgColor)
            ctx.fillPath()
            ctx.setFillColor(p.planeTop.withAlphaComponent(0.85).cgColor)
            ctx.fill(CGRect(x: s, y: frame.maxY, width: W - 2 * s, height: 5))
            // Screen recess: four flat planes from the opening down to the bezel (top darkest, sill lightest).
            let o = g.opening, b = g.bezel
            fillPoly(ctx, [CGPoint(x: o.minX, y: o.minY), CGPoint(x: o.maxX, y: o.minY), CGPoint(x: b.maxX, y: b.minY),
                           CGPoint(x: b.minX, y: b.minY)], p.planeTop)
            fillPoly(ctx, [CGPoint(x: o.minX, y: o.minY), CGPoint(x: b.minX, y: b.minY), CGPoint(x: b.minX, y: b.maxY),
                           CGPoint(x: o.minX, y: o.maxY)], p.planeSide)
            fillPoly(ctx, [CGPoint(x: o.maxX, y: o.minY), CGPoint(x: o.maxX, y: o.maxY), CGPoint(x: b.maxX, y: b.maxY),
                           CGPoint(x: b.maxX, y: b.minY)], p.planeSide.shade(Theme.isDay ? -0.06 : -0.12))
            fillPoly(ctx, [CGPoint(x: o.minX, y: o.maxY), CGPoint(x: b.minX, y: b.maxY), CGPoint(x: b.maxX, y: b.maxY),
                           CGPoint(x: o.maxX, y: o.maxY)], p.planeBottom)
            // Bezel + a hairline around the glass.
            ctx.addPath(UIBezierPath(roundedRect: b, cornerRadius: 10).cgPath)
            ctx.setFillColor(p.bezel.cgColor)
            ctx.fillPath()
            ctx.addPath(UIBezierPath(roundedRect: g.screen.insetBy(dx: -1.5, dy: -1.5), cornerRadius: 9).cgPath)
            ctx.setStrokeColor(p.bezelEdge.cgColor)
            ctx.setLineWidth(1.5)
            ctx.strokePath()
            // Control deck: a lit slanted plane, wider toward the viewer.
            let dT = g.deckTop, dB = g.deckBottom
            fillPoly(ctx, [CGPoint(x: s, y: dT), CGPoint(x: W - s, y: dT), CGPoint(x: W - s + deckOut, y: dB),
                           CGPoint(x: s - deckOut, y: dB)], p.deck)
            fillPoly(ctx, [CGPoint(x: s, y: dT), CGPoint(x: W - s, y: dT), CGPoint(x: W - s + deckOut * 0.15, y: dT + 4),
                           CGPoint(x: s - deckOut * 0.15, y: dT + 4)], p.deckShade)
            // Front lip of the deck.
            ctx.setFillColor(p.deckFront.cgColor)
            ctx.fill(CGRect(x: s - deckOut, y: dB, width: W - 2 * (s - deckOut), height: g.lipBottom - dB))
            // Joystick (left) and two buttons (right), flat, seen on the slanted deck.
            let dh = dB - dT
            let jc = CGPoint(x: s + (W - 2 * s) * 0.16, y: dT + dh * 0.58)
            let jr = min(dh * 0.34, W * 0.06)
            ctx.setFillColor(p.deckFront.withAlphaComponent(0.55).cgColor)
            ctx.fillEllipse(in: CGRect(x: jc.x - jr, y: jc.y - jr * 0.5, width: jr * 2, height: jr))
            ctx.setFillColor(p.bezel.cgColor)
            ctx.fill(CGRect(x: jc.x - jr * 0.12, y: jc.y - jr * 1.15, width: jr * 0.24, height: jr * 1.15))
            FlatArt.flatBall(ctx, center: CGPoint(x: jc.x, y: jc.y - jr * 1.25), radius: jr * 0.42, color: p.malletHead, shade: 0.18)
            let bcol = [p.scoreDigit, p.cap]
            for i in 0..<2 {
                let bc = CGPoint(x: W - s - (W - 2 * s) * (0.11 + CGFloat(i) * 0.1), y: dT + dh * (0.5 + CGFloat(i) * 0.06))
                let br = jr * 0.5
                ctx.setFillColor(bcol[i].shade(-0.3).cgColor)
                ctx.fillEllipse(in: CGRect(x: bc.x - br, y: bc.y - br * 0.55 + br * 0.3, width: br * 2, height: br * 1.1))
                ctx.setFillColor(bcol[i].cgColor)
                ctx.fillEllipse(in: CGRect(x: bc.x - br, y: bc.y - br * 0.55, width: br * 2, height: br * 1.1))
            }
            // Lower body (recessed a touch: darker), coin door with two warm coin-slot lights, kick plate.
            let baseTop = g.lipBottom
            ctx.setFillColor(p.cabFrontDark.cgColor)
            ctx.fill(CGRect(x: s, y: baseTop, width: W - 2 * s, height: H - baseTop))
            ctx.setFillColor(p.planeTop.withAlphaComponent(0.5).cgColor)
            ctx.fill(CGRect(x: s, y: baseTop, width: W - 2 * s, height: 4))
            let room = H - baseTop
            if room > 30 {
                let dw = min(W * 0.3, 120), dh2 = min(room - 18, 74)
                let door = CGRect(x: W / 2 - dw / 2, y: baseTop + min(16, room * 0.2), width: dw, height: dh2)
                ctx.addPath(UIBezierPath(roundedRect: door, cornerRadius: 6).cgPath)
                ctx.setFillColor(p.coinDoor.cgColor)
                ctx.fillPath()
                for i in 0..<2 {
                    let cxp = door.minX + door.width * (0.3 + CGFloat(i) * 0.4)
                    let slot = CGRect(x: cxp - 3, y: door.minY + min(10, door.height * 0.18), width: 6, height: min(16, door.height * 0.35))
                    FlatArt.glow(ctx, center: CGPoint(x: slot.midX, y: slot.midY), radius: 14, color: p.coinLight, strength: Theme.isDay ? 0.25 : 0.4)
                    ctx.addPath(UIBezierPath(roundedRect: slot, cornerRadius: 3).cgPath)
                    ctx.setFillColor(p.coinLight.cgColor)
                    ctx.fillPath()
                }
            }
            ctx.setFillColor(p.cabSide.cgColor)
            ctx.fill(CGRect(x: s, y: H - 8, width: W - 2 * s, height: 8))
        }
    }

    /// The lit marquee sign: warm panel, a row of small bulbs, the name in heavy slanted SF Pro.
    static func marquee(_ size: CGSize) -> SKTexture {
        GameArt.texture("burrow-marquee", size: size) { ctx, rect in
            let p = pal
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 7).cgPath
            ctx.saveGState()
            ctx.addPath(path)
            ctx.clip()
            GameArt.linearGradient(ctx, in: rect, colors: [p.marquee, p.marquee.shade(-0.05), p.marqueeEdge.shade(0.35)],
                                   locations: [0, 0.6, 1], start: CGPoint(x: 0, y: rect.minY), end: CGPoint(x: 0, y: rect.maxY))
            FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width * 0.5, color: .white, strength: 0.35)
            ctx.restoreGState()
            // Bulbs along the top and bottom edge.
            let n = max(6, Int(rect.width / 22))
            for row in [rect.minY + 5, rect.maxY - 5] {
                for i in 0..<n {
                    let x = rect.minX + 10 + (rect.width - 20) * CGFloat(i) / CGFloat(n - 1)
                    ctx.setFillColor(p.marqueeEdge.cgColor)
                    ctx.fillEllipse(in: CGRect(x: x - 2, y: row - 2, width: 4, height: 4))
                }
            }
            // Wordmark.
            let fs = min(rect.height * 0.46, rect.width * 0.105)
            let f = UIFont.systemFont(ofSize: fs, weight: .black)
            let attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: p.marqueeText, .kern: fs * 0.08]
            let s = NSAttributedString(string: "BURROW BOP", attributes: attrs)
            let ss = s.size()
            ctx.saveGState()
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.concatenate(CGAffineTransform(a: 1, b: 0, c: -0.14, d: 1, tx: 0, ty: 0))
            UIGraphicsPushContext(ctx)
            s.draw(at: CGPoint(x: -ss.width / 2, y: -ss.height / 2))
            UIGraphicsPopContext()
            ctx.restoreGState()
        }
    }

    // MARK: Screen content

    /// The screen: a tiny dusk (or sunny) meadow under a dark display bar `barH` tall. Faint scanlines + vignette.
    static func screen(_ size: CGSize, barH: CGFloat) -> SKTexture {
        GameArt.texture("burrow-screen-\(Int(barH))", size: size) { ctx, rect in
            let p = pal
            ctx.saveGState()
            ctx.addPath(UIBezierPath(roundedRect: rect, cornerRadius: 8).cgPath)
            ctx.clip()
            let field = CGRect(x: 0, y: barH, width: rect.width, height: rect.height - barH)
            let horizon = field.minY + field.height * 0.17
            FlatArt.sky(ctx, CGRect(x: 0, y: field.minY, width: rect.width, height: horizon - field.minY + 20),
                        top: p.skyTop, mid: p.skyTop.shade(Theme.isDay ? 0.1 : 0.05), low: p.skyLow)
            if Theme.isDay {
                GameArt.cloud(ctx, CGRect(x: rect.width * 0.62, y: field.minY + 6, width: rect.width * 0.24, height: 16), alpha: 0.85)
            } else {
                FlatArt.stars(ctx, CGRect(x: 0, y: field.minY, width: rect.width, height: horizon - field.minY), count: 14,
                              seed: 0xB0B, maxY: horizon - 10)
                FlatArt.glow(ctx, center: CGPoint(x: rect.width * 0.5, y: horizon + 6), radius: rect.width * 0.45,
                             color: Theme.Dusk.horizon, strength: 0.28)
            }
            FlatArt.hills(ctx, rect, baseline: horizon + 4, amplitude: 9, color: p.farHill, seed: 21)
            FlatArt.hills(ctx, rect, baseline: horizon + 12, amplitude: 6, color: p.nearHill, seed: 5)
            let grass = CGRect(x: 0, y: horizon + 10, width: rect.width, height: rect.maxY - horizon - 10)
            GameArt.linearGradient(ctx, in: grass, colors: [p.grassTop, p.grassLow],
                                   start: CGPoint(x: 0, y: grass.minY), end: CGPoint(x: 0, y: grass.maxY))
            // Mowed lanes, wider toward the viewer.
            ctx.setFillColor(UIColor(white: 1, alpha: Theme.isDay ? 0.07 : 0.035).cgColor)
            var y = grass.minY + 8
            var bandH: CGFloat = 8
            var on = true
            while y < grass.maxY {
                if on { ctx.fill(CGRect(x: 0, y: y, width: rect.width, height: bandH)) }
                y += bandH
                bandH *= 1.28
                on.toggle()
            }
            // Display bar.
            ctx.setFillColor(p.panel.withAlphaComponent(0.92).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: rect.width, height: barH))
            ctx.setFillColor(UIColor(white: 1, alpha: 0.06).cgColor)
            ctx.fill(CGRect(x: 0, y: barH - 1, width: rect.width, height: 1))
            // Scanlines + soft vignette = "it's a screen".
            ctx.setFillColor(UIColor(white: 0, alpha: Theme.isDay ? 0.025 : 0.05).cgColor)
            var sy: CGFloat = 0
            while sy < rect.height { ctx.fill(CGRect(x: 0, y: sy, width: rect.width, height: 1)); sy += 3 }
            GameArt.radialGradient(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: max(rect.width, rect.height) * 0.75,
                                   colors: [UIColor(white: 0, alpha: 0), UIColor(white: 0, alpha: 0), UIColor(white: 0, alpha: Theme.isDay ? 0.12 : 0.3)],
                                   locations: [0, 0.6, 1])
            ctx.restoreGState()
        }
    }

    // MARK: Room

    /// The room behind the cabinet: Dusk = a dim arcade wall with warm string lights and the marquee's glow;
    /// Daylight = a pastel game room with bunting. `cab` = cabinet rect in UIKit coordinates of this texture;
    /// `wallTop` = UIKit y where the free wall starts (below the status bar + score HUD) — decorations stay below it.
    static func room(_ size: CGSize, cab: CGRect, marquee: CGRect, wallTop: CGFloat) -> SKTexture {
        let key = "burrow-room-\(Int(cab.minX)),\(Int(cab.minY)),\(Int(cab.width)),\(Int(cab.height))-\(Int(marquee.midY))-\(Int(wallTop))"
        return GameArt.texture(key, size: size) { ctx, rect in
            let p = pal
            let floorY = cab.maxY - min(26, cab.height * 0.05)
            GameArt.linearGradient(ctx, in: CGRect(x: 0, y: 0, width: rect.width, height: floorY), colors: [p.wallTop, p.wallLow],
                                   start: .zero, end: CGPoint(x: 0, y: floorY))
            // Wainscot: a calm lower wall band.
            let wain = floorY - min(120, rect.height * 0.16)
            ctx.setFillColor((Theme.isDay ? UIColor(hex: 0xBFE0D2) : UIColor(hex: 0x231E44)).cgColor)
            ctx.fill(CGRect(x: 0, y: wain, width: rect.width, height: floorY - wain))
            ctx.setFillColor((Theme.isDay ? UIColor(hex: 0xA9D3C1) : UIColor(hex: 0x2E2754)).cgColor)
            ctx.fill(CGRect(x: 0, y: wain, width: rect.width, height: 3))
            // Floor.
            GameArt.linearGradient(ctx, in: CGRect(x: 0, y: floorY, width: rect.width, height: rect.height - floorY),
                                   colors: [p.floorEdge, p.floor], start: CGPoint(x: 0, y: floorY), end: CGPoint(x: 0, y: rect.height))
            // Marquee light spilling on the wall + a soft pool on the floor.
            FlatArt.glow(ctx, center: CGPoint(x: marquee.midX, y: marquee.midY), radius: max(cab.width * 0.85, 220),
                         color: Theme.isDay ? UIColor(hex: 0xFFE2C4) : UIColor(hex: 0xFFC98A), strength: Theme.isDay ? 0.4 : 0.22)
            ctx.setFillColor(UIColor(white: 0, alpha: Theme.isDay ? 0.12 : 0.35).cgColor)
            ctx.fillEllipse(in: CGRect(x: cab.minX - 14, y: cab.maxY - 12, width: cab.width + 28, height: 22))
            let topRoom = cab.minY
            if Theme.isDay {
                // Pastel bunting across the wall (only if there is wall above the cabinet).
                if topRoom - wallTop > 56 {
                    let colors = [UIColor(hex: 0xFF9AA8), UIColor(hex: 0xFFD27A), UIColor(hex: 0x8FD3C1), UIColor(hex: 0x9DBBF5)]
                    let y0 = wallTop + min((topRoom - wallTop) * 0.3, 40)
                    let n = max(6, Int(rect.width / 34))
                    ctx.setStrokeColor(UIColor(hex: 0x1C1C1E, alpha: 0.25).cgColor)
                    ctx.setLineWidth(1)
                    ctx.move(to: CGPoint(x: -4, y: y0))
                    ctx.addQuadCurve(to: CGPoint(x: rect.width + 4, y: y0), control: CGPoint(x: rect.width / 2, y: y0 + 26))
                    ctx.strokePath()
                    for i in 0..<n {
                        let t = (CGFloat(i) + 0.5) / CGFloat(n)
                        let x = rect.width * t
                        let yy = y0 + 52 * t * (1 - t)
                        fillPoly(ctx, [CGPoint(x: x - 9, y: yy), CGPoint(x: x + 9, y: yy), CGPoint(x: x, y: yy + 15)], colors[i % colors.count])
                    }
                }
            } else {
                if topRoom - wallTop > 48 {
                    let y0 = wallTop + min((topRoom - wallTop) * 0.28, 36)
                    FlatArt.stringLights(ctx, from: CGPoint(x: -6, y: y0), to: CGPoint(x: rect.width + 6, y: y0), sag: 22,
                                         bulbs: max(7, Int(rect.width / 40)), wire: UIColor(hex: 0x0B0A18), bulb: p.bulb, bulbRadius: 2.6)
                }
            }
        }
    }
}
