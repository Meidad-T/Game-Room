import SpriteKit
import UIKit

/// Color Mixer rendering (CoreGraphics -> cached textures). Rendering only: free to use any math.
/// UIKit image coordinates (origin top-left) unless a function says otherwise.
enum ColorMixerArt {
    // MARK: Colors

    static func ui(_ c: ColorMixerColor) -> UIColor {
        UIColor(red: CGFloat(c.r) / 255, green: CGFloat(c.g) / 255, blue: CGFloat(c.b) / 255, alpha: 1)
    }

    static func ui(rgb: Int) -> UIColor { ui(ColorMixerRules.color(rgb: rgb)) }

    static func ui(_ p: ColorMixerPigment) -> UIColor { ui(ColorMixerPaint.pure[p.rawValue]) }

    /// Relative luminance 0...1 (sRGB, rough): picks ink on swatches.
    static func luminance(_ c: ColorMixerColor) -> CGFloat {
        (0.2126 * CGFloat(c.r) + 0.7152 * CGFloat(c.g) + 0.0722 * CGFloat(c.b)) / 255
    }

    /// A lighter / darker tone of a paint for ripples and the stream's soft side.
    static func tone(_ c: UIColor, _ amount: CGFloat) -> UIColor { c.shade(amount) }

    static let paper = UIColor(hex: 0xF8F3EA)
    static let paperInk = UIColor(hex: 0x2B2723)
    static let wood = UIColor(hex: 0xD9B27C)
    static let woodDark = UIColor(hex: 0xB98D58)

    // MARK: Path helpers

    /// Points of an ellipse arc (center/radii in the SAME space as the output), angles in radians, `n` segments.
    static func arc(_ c: CGPoint, _ rx: CGFloat, _ ry: CGFloat, from a0: CGFloat, to a1: CGFloat, n: Int = 36) -> [CGPoint] {
        (0...n).map { i in
            let a = a0 + (a1 - a0) * CGFloat(i) / CGFloat(n)
            return CGPoint(x: c.x + rx * cos(a), y: c.y + ry * sin(a))
        }
    }

    static func add(_ pts: [CGPoint], to path: CGMutablePath, move: Bool = false) {
        guard let f = pts.first else { return }
        if move { path.move(to: f) } else { path.addLine(to: f) }
        for p in pts.dropFirst() { path.addLine(to: p) }
    }

    /// A wobbly closed blob around the origin (radius `r`), for paint puddles. Deterministic per `seed`.
    static func blobPath(radius r: CGFloat, seed: UInt64, wobble: CGFloat = 0.06) -> CGPath {
        var rng = SeededRandom(raw: seed)
        let p1 = CGFloat(rng.unit()) * 6.28, p2 = CGFloat(rng.unit()) * 6.28, p3 = CGFloat(rng.unit()) * 6.28
        let a2 = wobble * CGFloat(0.5 + rng.unit()), a3 = wobble * 0.6 * CGFloat(0.5 + rng.unit())
        let path = CGMutablePath()
        let n = 48
        for i in 0...n {
            let t = CGFloat(i) / CGFloat(n) * 2 * .pi
            let k = 1 + a2 * sin(2 * t + p1) + a3 * sin(3 * t + p2) + wobble * 0.3 * sin(5 * t + p3)
            let p = CGPoint(x: cos(t) * r * k, y: sin(t) * r * k)
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        return path
    }

    // MARK: Studio backdrop

    /// The studio: wall (warm lamp by night, window light by day), a window, flat props on the table, the table.
    /// `tableY` = scene y of the table's back edge; `pool` = scene point of the lamp pool on the table.
    static func studio(size: CGSize, tableY: CGFloat, pool: CGPoint) -> SKTexture {
        let key = "cmix-studio-\(Int(tableY))-\(Int(pool.x))-\(Int(pool.y))"
        return GameArt.texture(key, size: size, scale: 1) { ctx, rect in
            let day = Theme.isDay
            let ty = rect.height - tableY
            let w = rect.width
            // Wall.
            let wall = CGRect(x: 0, y: 0, width: w, height: ty)
            GameArt.linearGradient(ctx, in: wall,
                                   colors: day ? [UIColor(hex: 0xEFE9E1), UIColor(hex: 0xF4EFE8), UIColor(hex: 0xE9E0D3)]
                                               : [UIColor(hex: 0x15122B), UIColor(hex: 0x221B42), UIColor(hex: 0x33264F)],
                                   locations: [0, 0.55, 1], start: .zero, end: CGPoint(x: 0, y: ty))
            ctx.saveGState()
            ctx.clip(to: wall)
            // Window (right, behind the work area).
            let win = CGRect(x: w * 0.66, y: ty * 0.16, width: w * 0.42, height: ty * 0.6)
            let frame = UIBezierPath(roundedRect: win, cornerRadius: 10)
            ctx.addPath(frame.cgPath)
            ctx.setFillColor((day ? UIColor(white: 1, alpha: 0.9) : UIColor(hex: 0x2B2348)).cgColor)
            ctx.fillPath()
            let glass = win.insetBy(dx: 6, dy: 6)
            ctx.saveGState()
            ctx.addPath(UIBezierPath(roundedRect: glass, cornerRadius: 6).cgPath)
            ctx.clip()
            GameArt.linearGradient(ctx, in: glass,
                                   colors: day ? [UIColor(hex: 0x9FD0F5), UIColor(hex: 0xD8EEFB)]
                                               : [UIColor(hex: 0x0D1230), UIColor(hex: 0x1E2150)],
                                   start: CGPoint(x: 0, y: glass.minY), end: CGPoint(x: 0, y: glass.maxY))
            if day {
                GameArt.cloud(ctx, CGRect(x: glass.minX + glass.width * 0.12, y: glass.minY + glass.height * 0.22,
                                          width: glass.width * 0.5, height: glass.width * 0.2), alpha: 0.9)
            } else {
                FlatArt.stars(ctx, glass, count: 9, seed: 0xC01A)
                ctx.setFillColor(Theme.Dusk.glow.withAlphaComponent(0.9).cgColor)
                let m = CGRect(x: glass.minX + glass.width * 0.26, y: glass.minY + glass.height * 0.16, width: 11, height: 11)
                ctx.fillEllipse(in: m)
                ctx.setFillColor(UIColor(hex: 0x0F1433).cgColor)
                ctx.fillEllipse(in: m.offsetBy(dx: 3.5, dy: -2))
            }
            ctx.restoreGState()
            // Mullions.
            ctx.setFillColor((day ? UIColor(white: 1, alpha: 0.9) : UIColor(hex: 0x2B2348)).cgColor)
            ctx.fill(CGRect(x: glass.midX - 2, y: glass.minY, width: 4, height: glass.height))
            ctx.fill(CGRect(x: glass.minX, y: glass.midY - 2, width: glass.width, height: 4))
            // Light: the warm lamp (night) or the window's light falling on the wall (day).
            if day {
                ctx.saveGState()
                let beam = CGMutablePath()
                beam.move(to: CGPoint(x: win.minX, y: win.minY + 10))
                beam.addLine(to: CGPoint(x: win.minX - w * 0.42, y: ty * 0.5))
                beam.addLine(to: CGPoint(x: win.minX - w * 0.3, y: ty))
                beam.addLine(to: CGPoint(x: win.minX, y: win.maxY))
                beam.closeSubpath()
                ctx.addPath(beam)
                ctx.setFillColor(UIColor(white: 1, alpha: 0.32).cgColor)
                ctx.fillPath()
                ctx.restoreGState()
                FlatArt.glow(ctx, center: CGPoint(x: w * 0.8, y: ty * 0.3), radius: w * 0.7, color: Theme.Day.horizon, strength: 0.35)
            } else {
                FlatArt.glow(ctx, center: CGPoint(x: w * 0.16, y: ty * 0.1), radius: w * 0.95, color: Theme.Dusk.glow, strength: 0.2)
                FlatArt.glow(ctx, center: CGPoint(x: w * 0.5, y: ty), radius: w * 0.7, color: Theme.Dusk.horizon, strength: 0.16)
            }
            // Props standing on the table's back edge (flat silhouettes, low contrast): a brush jar left, tins right.
            let prop = day ? UIColor(hex: 0xD8CDBE) : UIColor(hex: 0x2B2349)
            let prop2 = day ? UIColor(hex: 0xCFC2B0) : UIColor(hex: 0x241D3F)
            let jw = w * 0.085, jh = jw * 1.25
            let jx = w * 0.07
            ctx.setFillColor(prop.cgColor)
            for (dx, h, lean) in [(0.25, 2.1, -0.12), (0.5, 2.5, 0.02), (0.72, 1.9, 0.16)] as [(CGFloat, CGFloat, CGFloat)] {
                let bx = jx + jw * dx
                let path = CGMutablePath()
                path.move(to: CGPoint(x: bx - 1.5, y: ty - jh * 0.5))
                path.addLine(to: CGPoint(x: bx + jh * h * lean - 1.5, y: ty - jh * h))
                path.addLine(to: CGPoint(x: bx + jh * h * lean + 1.5, y: ty - jh * h))
                path.addLine(to: CGPoint(x: bx + 1.5, y: ty - jh * 0.5))
                ctx.addPath(path)
                ctx.fillPath()
                ctx.fillEllipse(in: CGRect(x: bx + jh * h * lean - 3, y: ty - jh * h - 7, width: 6, height: 11))
            }
            ctx.setFillColor(prop2.cgColor)
            ctx.addPath(UIBezierPath(roundedRect: CGRect(x: jx, y: ty - jh, width: jw, height: jh + 2), cornerRadius: 4).cgPath)
            ctx.fillPath()
            let tw = w * 0.12
            ctx.setFillColor(prop2.cgColor)
            ctx.addPath(UIBezierPath(roundedRect: CGRect(x: w * 0.8, y: ty - tw * 0.62, width: tw, height: tw * 0.62 + 2), cornerRadius: 3).cgPath)
            ctx.fillPath()
            ctx.setFillColor(prop.cgColor)
            ctx.addPath(UIBezierPath(roundedRect: CGRect(x: w * 0.815, y: ty - tw * 1.1, width: tw * 0.8, height: tw * 0.5), cornerRadius: 3).cgPath)
            ctx.fillPath()
            ctx.restoreGState()
            // Table.
            let table = CGRect(x: 0, y: ty, width: w, height: rect.height - ty)
            GameArt.linearGradient(ctx, in: table,
                                   colors: day ? [UIColor(hex: 0xE6CFAC), UIColor(hex: 0xD7BB93)]
                                               : [UIColor(hex: 0x4A3636), UIColor(hex: 0x2A1F25)],
                                   start: CGPoint(x: 0, y: ty), end: CGPoint(x: 0, y: rect.height))
            ctx.saveGState()
            ctx.clip(to: table)
            // Grain: a few long faint lines.
            var rng = SeededRandom(raw: 0x7AB1E)
            ctx.setStrokeColor((day ? UIColor(hex: 0x9C7A4E, alpha: 0.12) : UIColor(white: 0, alpha: 0.16)).cgColor)
            ctx.setLineWidth(1)
            for _ in 0..<9 {
                let y = ty + CGFloat(rng.unit()) * (rect.height - ty)
                let x0 = CGFloat(rng.unit()) * w * 0.5
                ctx.move(to: CGPoint(x: x0, y: y))
                ctx.addCurve(to: CGPoint(x: x0 + w * 0.6, y: y + 3), control1: CGPoint(x: x0 + w * 0.2, y: y - 3),
                             control2: CGPoint(x: x0 + w * 0.4, y: y + 5))
                ctx.strokePath()
            }
            let py = rect.height - pool.y
            FlatArt.glow(ctx, center: CGPoint(x: pool.x, y: py), radius: w * 0.55,
                         color: day ? UIColor(white: 1, alpha: 1) : Theme.Dusk.glow, strength: day ? 0.28 : 0.16)
            ctx.restoreGState()
            ctx.setFillColor((day ? UIColor(white: 1, alpha: 0.55) : Theme.Dusk.glow.withAlphaComponent(0.14)).cgColor)
            ctx.fill(CGRect(x: 0, y: ty, width: w, height: 1.5))
        }
    }

    // MARK: Bucket

    /// Bucket geometry in NODE coordinates (y up, origin = center of the rim ellipse).
    struct Bucket {
        let w: CGFloat
        let tilt: CGFloat = 0.42
        var rimRX: CGFloat { w / 2 }
        var rimRY: CGFloat { rimRX * tilt }
        var rimT: CGFloat { max(3, w * 0.034) }
        var openRX: CGFloat { rimRX - rimT }
        var openRY: CGFloat { openRX * tilt }
        var bodyH: CGFloat { w * 0.58 }
        var bottomRX: CGFloat { w * 0.42 }
        var bottomRY: CGFloat { bottomRX * tilt * 0.8 }
        var earY: CGFloat { -w * 0.13 }
        var handleTop: CGFloat { rimRY + w * 0.13 }
        var margin: CGFloat { 6 }
        var top: CGFloat { handleTop + w * 0.04 + margin }
        var bottom: CGFloat { bodyH + bottomRY + margin }
        var imageSize: CGSize { CGSize(width: ceil(w + 2 * margin), height: ceil(top + bottom)) }
        var anchor: CGPoint { CGPoint(x: 0.5, y: bottom / (top + bottom)) }
        /// Node -> image coordinates.
        func img(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + imageSize.width / 2, y: top - p.y) }
        func img(_ pts: [CGPoint]) -> [CGPoint] { pts.map { img($0) } }
        /// Visual height from the bottom of the body to the top of the handle.
        var visualHeight: CGFloat { handleTop + bodyH + bottomRY }
    }

    private struct Enamel {
        let light, mid, dark, rim, rimDark, inTop, inBottom, handle, grip, edge: UIColor
        static var current: Enamel {
            Theme.isDay
                ? Enamel(light: UIColor(hex: 0xF1F3F7), mid: UIColor(hex: 0xDADFE8), dark: UIColor(hex: 0xB3BBC9),
                         rim: UIColor(hex: 0xF7F8FA), rimDark: UIColor(hex: 0xC4CAD5), inTop: UIColor(hex: 0x9EA7B6),
                         inBottom: UIColor(hex: 0xC2C9D4), handle: UIColor(hex: 0x8E97A8), grip: UIColor(hex: 0xC9965F),
                         edge: UIColor(white: 0, alpha: 0.12))
                : Enamel(light: UIColor(hex: 0x8792B3), mid: UIColor(hex: 0x66708F), dark: UIColor(hex: 0x3F4764),
                         rim: UIColor(hex: 0xA6B0CC), rimDark: UIColor(hex: 0x6C7695), inTop: UIColor(hex: 0x262B45),
                         inBottom: UIColor(hex: 0x3A4262), handle: UIColor(hex: 0xA9B1C8), grip: UIColor(hex: 0x8A5A3C),
                         edge: UIColor(white: 0, alpha: 0))
        }
    }

    /// Behind the paint: the handle (lying back), the whole rim ring and the inner wall seen through the opening.
    static func bucketBack(_ g: Bucket) -> SKTexture {
        GameArt.texture("cmix-bucket-back-\(Int(g.w))", size: g.imageSize) { ctx, _ in
            let e = Enamel.current
            // Handle: an arc from ear to ear lying toward the back, wooden grip at the top.
            let hc = CGPoint(x: 0, y: g.earY)
            let hpts = g.img(arc(hc, g.rimRX + 2, g.handleTop - g.earY, from: 0, to: .pi))
            let hp = CGMutablePath()
            add(hpts, to: hp, move: true)
            ctx.addPath(hp)
            ctx.setStrokeColor(e.handle.cgColor)
            ctx.setLineWidth(max(2, g.w * 0.022))
            ctx.setLineCap(.round)
            ctx.strokePath()
            let gw = g.w * 0.24, gh = max(5, g.w * 0.055)
            let gc = g.img(CGPoint(x: 0, y: g.handleTop))
            ctx.addPath(UIBezierPath(roundedRect: CGRect(x: gc.x - gw / 2, y: gc.y - gh / 2, width: gw, height: gh),
                                     cornerRadius: gh / 2).cgPath)
            ctx.setFillColor(e.grip.cgColor)
            ctx.fillPath()
            ctx.setFillColor(e.grip.shade(-0.2).cgColor)
            ctx.fill(CGRect(x: gc.x - gw / 2 + gh / 2, y: gc.y + gh * 0.12, width: gw - gh, height: gh * 0.32))
            // Rim ring (outer ellipse) and the opening.
            let outer = CGRect(x: g.img(.zero).x - g.rimRX, y: g.img(.zero).y - g.rimRY, width: g.rimRX * 2, height: g.rimRY * 2)
            let inner = CGRect(x: g.img(.zero).x - g.openRX, y: g.img(.zero).y - g.openRY, width: g.openRX * 2, height: g.openRY * 2)
            ctx.setFillColor(e.rimDark.cgColor)
            ctx.fillEllipse(in: outer)
            ctx.saveGState()
            ctx.addEllipse(in: inner)
            ctx.clip()
            GameArt.linearGradient(ctx, in: inner, colors: [e.inTop, e.inBottom], start: CGPoint(x: 0, y: inner.minY),
                                   end: CGPoint(x: 0, y: inner.maxY))
            // Shadow band under the back rim.
            ctx.setFillColor(UIColor(white: 0, alpha: Theme.isDay ? 0.1 : 0.22).cgColor)
            ctx.fillEllipse(in: CGRect(x: inner.minX - inner.width * 0.1, y: inner.minY - inner.height * 0.86,
                                       width: inner.width * 1.2, height: inner.height))
            ctx.restoreGState()
        }
    }

    /// In front of the paint: the body, its ribs and label, the ears and the front half of the rim.
    static func bucketFront(_ g: Bucket) -> SKTexture {
        GameArt.texture("cmix-bucket-front-\(Int(g.w))", size: g.imageSize) { ctx, _ in
            let e = Enamel.current
            let body = CGMutablePath()
            add(g.img([CGPoint(x: -g.rimRX, y: 0), CGPoint(x: -g.bottomRX, y: -g.bodyH)]), to: body, move: true)
            add(g.img(arc(CGPoint(x: 0, y: -g.bodyH), g.bottomRX, g.bottomRY, from: .pi, to: 2 * .pi)), to: body)
            add(g.img([CGPoint(x: g.rimRX, y: 0)]), to: body)
            add(g.img(arc(.zero, g.rimRX, g.rimRY, from: 2 * .pi, to: .pi)), to: body)
            body.closeSubpath()
            let box = body.boundingBox
            ctx.saveGState()
            ctx.addPath(body)
            ctx.clip()
            GameArt.linearGradient(ctx, in: box, colors: [e.light, e.mid, e.mid, e.dark], locations: [0, 0.3, 0.6, 1],
                                   start: CGPoint(x: box.minX, y: 0), end: CGPoint(x: box.maxX, y: 0))
            // Ribs: two thin bands following the curve.
            for f in [0.12, 0.86] as [CGFloat] {
                let y = -g.bodyH * f
                let rx = g.rimRX + (g.bottomRX - g.rimRX) * f
                let ry = g.rimRY + (g.bottomRY - g.rimRY) * f
                let rib = CGMutablePath()
                add(g.img(arc(CGPoint(x: 0, y: y), rx, ry, from: .pi, to: 2 * .pi)), to: rib, move: true)
                ctx.addPath(rib)
                ctx.setStrokeColor(e.dark.withAlphaComponent(0.55).cgColor)
                ctx.setLineWidth(max(1.5, g.w * 0.012))
                ctx.strokePath()
                let rib2 = CGMutablePath()
                add(g.img(arc(CGPoint(x: 0, y: y - max(1.5, g.w * 0.012)), rx, ry, from: .pi, to: 2 * .pi)), to: rib2, move: true)
                ctx.addPath(rib2)
                ctx.setStrokeColor(e.light.withAlphaComponent(0.35).cgColor)
                ctx.setLineWidth(1)
                ctx.strokePath()
            }
            // Label: a cream band following the curve, three paint dots.
            let lw = g.w * 0.22, f0: CGFloat = 0.34, f1: CGFloat = 0.62
            func band(_ f: CGFloat, _ x: CGFloat) -> CGPoint {
                let rx = g.rimRX + (g.bottomRX - g.rimRX) * f, ry = g.rimRY + (g.bottomRY - g.rimRY) * f
                let t = max(-1, min(1, x / rx))
                return CGPoint(x: x, y: -g.bodyH * f - ry * (1 - t * t).squareRoot())
            }
            let label = CGMutablePath()
            let xs = (0...12).map { -lw + 2 * lw * CGFloat($0) / 12 }
            add(g.img(xs.map { band(f0, $0) }), to: label, move: true)
            add(g.img(xs.reversed().map { band(f1, $0) }), to: label)
            label.closeSubpath()
            ctx.addPath(label)
            ctx.setFillColor((Theme.isDay ? UIColor(hex: 0xFFFDF8) : UIColor(hex: 0xEDE6D8)).cgColor)
            ctx.fillPath()
            let dotR = max(2.5, g.w * 0.03)
            for (i, p) in [ColorMixerPigment.red, .yellow, .blue].enumerated() {
                let c = g.img(band((f0 + f1) / 2, CGFloat(i - 1) * dotR * 2.9))
                ctx.setFillColor(ui(p).cgColor)
                ctx.fillEllipse(in: CGRect(x: c.x - dotR, y: c.y - dotR + 1, width: dotR * 2, height: dotR * 2))
            }
            ctx.restoreGState()
            if Theme.isDay {
                ctx.addPath(body)
                ctx.setStrokeColor(e.edge.cgColor)
                ctx.setLineWidth(1)
                ctx.strokePath()
            }
            // Ears.
            for s in [-1, 1] as [CGFloat] {
                let c = g.img(CGPoint(x: s * (g.rimRX - g.w * 0.035), y: g.earY))
                let r = max(3, g.w * 0.03)
                ctx.setFillColor(e.rimDark.cgColor)
                ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                ctx.setFillColor(e.rim.cgColor)
                ctx.fillEllipse(in: CGRect(x: c.x - r * 0.4, y: c.y - r * 0.4, width: r * 0.8, height: r * 0.8))
            }
            // Front half of the rim.
            let rim = CGMutablePath()
            add(g.img(arc(.zero, g.rimRX, g.rimRY, from: .pi, to: 2 * .pi)), to: rim, move: true)
            add(g.img(arc(.zero, g.openRX, g.openRY, from: 2 * .pi, to: .pi)), to: rim)
            rim.closeSubpath()
            ctx.addPath(rim)
            ctx.setFillColor(e.rim.cgColor)
            ctx.fillPath()
            if Theme.isDay {
                ctx.addPath(rim)
                ctx.setStrokeColor(e.edge.cgColor)
                ctx.setLineWidth(0.8)
                ctx.strokePath()
            }
        }
    }

    // MARK: Paint pots (the five buttons)

    /// A squat paint pot filled with `p`: a pigment-colored body (one soft shade), cream lip, the wet paint inside.
    static func pot(_ p: ColorMixerPigment, width pw: CGFloat) -> SKTexture {
        let ph = (pw * 0.95).rounded()
        return GameArt.texture("cmix-pot-\(p.rawValue)-\(Int(pw))", size: CGSize(width: pw, height: ph)) { ctx, rect in
            let paint = ui(p)
            let cx = rect.midX
            let rx = pw * 0.44, ry = rx * 0.36
            let my = ry + 2
            let by = ph - 3 - ry * 0.8
            let brx = rx * 0.9
            let body = CGMutablePath()
            add([CGPoint(x: cx - rx, y: my), CGPoint(x: cx - brx, y: by)], to: body, move: true)
            add(arc(CGPoint(x: cx, y: by), brx, ry * 0.8, from: .pi, to: 0), to: body)
            add([CGPoint(x: cx + rx, y: my)], to: body)
            add(arc(CGPoint(x: cx, y: my), rx, ry, from: 0, to: .pi), to: body)
            body.closeSubpath()
            ctx.saveGState()
            ctx.addPath(body)
            ctx.clip()
            let bodyColor: UIColor = p == .white ? UIColor(hex: 0xF3F1EC) : paint
            GameArt.linearGradient(ctx, in: rect, colors: [bodyColor.shade(0.06), bodyColor, bodyColor.shade(-0.16)],
                                   locations: [0, 0.45, 1], start: CGPoint(x: cx - rx, y: 0), end: CGPoint(x: cx + rx, y: 0))
            // Label band.
            ctx.setFillColor(UIColor(white: p == .black ? 1 : 0, alpha: p == .black ? 0.1 : 0.08).cgColor)
            let lb = CGMutablePath()
            add(arc(CGPoint(x: cx, y: ph * 0.52), rx * 1.1, ry, from: .pi, to: 0), to: lb, move: true)
            add(arc(CGPoint(x: cx, y: ph * 0.68), rx * 1.1, ry, from: 0, to: .pi), to: lb)
            lb.closeSubpath()
            ctx.addPath(lb)
            ctx.fillPath()
            ctx.restoreGState()
            let edge: UIColor = p == .black ? UIColor(white: 1, alpha: Theme.isDay ? 0 : 0.16)
                : UIColor(white: 0, alpha: p == .white || p == .yellow ? 0.14 : (Theme.isDay ? 0.06 : 0))
            ctx.addPath(body)
            ctx.setStrokeColor(edge.cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
            // Lip + the paint inside.
            let lip = CGRect(x: cx - rx, y: my - ry, width: rx * 2, height: ry * 2)
            ctx.setFillColor(UIColor(hex: p == .black ? 0x55535E : 0xEFE8DA).cgColor)
            ctx.fillEllipse(in: lip)
            let wet = lip.insetBy(dx: max(2, pw * 0.05), dy: max(1.5, pw * 0.035))
            ctx.setFillColor((p == .white ? UIColor(hex: 0xFFFFFF) : paint.shade(p == .black ? 0.05 : 0.04)).cgColor)
            ctx.fillEllipse(in: wet)
            if p == .white {
                ctx.setStrokeColor(UIColor(white: 0, alpha: 0.08).cgColor)
                ctx.setLineWidth(1)
                ctx.strokeEllipse(in: wet)
            }
        }
    }

    /// The small can that tips over the bucket while pouring (metal, a band in the paint color, paint at the lip).
    static func can(_ p: ColorMixerPigment, width cw: CGFloat) -> SKTexture {
        let ch = (cw * 1.15).rounded()
        return GameArt.texture("cmix-can-\(p.rawValue)-\(Int(cw))", size: CGSize(width: cw, height: ch)) { ctx, rect in
            let day = Theme.isDay
            let metal = day ? UIColor(hex: 0xCDD2DB) : UIColor(hex: 0x9AA2B8)
            let rx = cw / 2 - 1, ry = rx * 0.32
            let top = ry + 1, bot = ch - ry - 1
            let body = CGMutablePath()
            add([CGPoint(x: 1, y: top), CGPoint(x: 1, y: bot)], to: body, move: true)
            add(arc(CGPoint(x: rect.midX, y: bot), rx, ry, from: .pi, to: 0), to: body)
            add([CGPoint(x: cw - 1, y: top)], to: body)
            body.closeSubpath()
            ctx.saveGState()
            ctx.addPath(body)
            ctx.clip()
            GameArt.linearGradient(ctx, in: rect, colors: [metal.shade(0.18), metal, metal.shade(-0.25)],
                                   locations: [0, 0.4, 1], start: .zero, end: CGPoint(x: cw, y: 0))
            let band = CGMutablePath()
            add(arc(CGPoint(x: rect.midX, y: ch * 0.36), rx + 1, ry, from: .pi, to: 0), to: band, move: true)
            add(arc(CGPoint(x: rect.midX, y: ch * 0.78), rx + 1, ry, from: 0, to: .pi), to: band)
            band.closeSubpath()
            ctx.addPath(band)
            ctx.setFillColor(ui(p).cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            let lip = CGRect(x: 1, y: top - ry, width: rx * 2, height: ry * 2)
            ctx.setFillColor(metal.shade(0.25).cgColor)
            ctx.fillEllipse(in: lip)
            ctx.setFillColor(ui(p).shade(0.03).cgColor)
            ctx.fillEllipse(in: lip.insetBy(dx: 2.5, dy: 1.5))
            if p == .white || day {
                ctx.addPath(body)
                ctx.setStrokeColor(UIColor(white: 0, alpha: 0.12).cgColor)
                ctx.setLineWidth(0.8)
                ctx.strokePath()
            }
        }
    }

    // MARK: Stick and brush

    /// A flat wooden stir stick (vertical, rounded ends, a hole near the top). Anchor it at the bottom tip.
    static func stick(length l: CGFloat) -> SKTexture {
        let sw = max(9, (l * 0.12).rounded())
        return GameArt.texture("cmix-stick-\(Int(l))", size: CGSize(width: sw, height: l)) { ctx, rect in
            let p = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: sw / 2)
            ctx.saveGState()
            ctx.addPath(p.cgPath)
            ctx.clip()
            ctx.setFillColor(wood.cgColor)
            ctx.fill(rect)
            ctx.setFillColor(woodDark.withAlphaComponent(0.7).cgColor)
            ctx.fill(CGRect(x: sw * 0.62, y: 0, width: sw * 0.38, height: l))
            ctx.setStrokeColor(woodDark.withAlphaComponent(0.35).cgColor)
            ctx.setLineWidth(0.7)
            for k in 0..<3 {
                let x = sw * (0.22 + 0.16 * CGFloat(k))
                ctx.move(to: CGPoint(x: x, y: l * 0.12))
                ctx.addLine(to: CGPoint(x: x + 0.6, y: l * 0.9))
                ctx.strokePath()
            }
            ctx.restoreGState()
            ctx.setFillColor(UIColor(hex: 0x6E4E2E, alpha: 0.85).cgColor)
            ctx.fillEllipse(in: CGRect(x: sw / 2 - sw * 0.18, y: sw * 0.9, width: sw * 0.36, height: sw * 0.36))
        }
    }

    /// The paint coat on the stick's lower end (white, tinted at runtime). Same width as `stick`, anchor bottom.
    static func stickCoat(length l: CGFloat) -> SKTexture {
        let sw = max(9, (l * 0.12).rounded())
        let h = (l * 0.4).rounded()
        return GameArt.texture("cmix-stickcoat-\(Int(l))", size: CGSize(width: sw, height: h)) { ctx, rect in
            let p = CGMutablePath()
            p.move(to: CGPoint(x: 0.5, y: h * 0.16))
            p.addCurve(to: CGPoint(x: sw - 0.5, y: h * 0.08), control1: CGPoint(x: sw * 0.35, y: -h * 0.02),
                       control2: CGPoint(x: sw * 0.6, y: h * 0.24))
            p.addLine(to: CGPoint(x: sw - 0.5, y: h - sw / 2))
            p.addArc(center: CGPoint(x: sw / 2, y: h - sw / 2), radius: sw / 2 - 0.5, startAngle: 0, endAngle: .pi, clockwise: false)
            p.closeSubpath()
            ctx.addPath(p)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillPath()
        }
    }

    /// An artist's brush pointing down: wooden handle, metal ferrule, bristles. Anchor (0.5, 0) = the bristle tip.
    static func brush(length l: CGFloat) -> SKTexture {
        let bw = max(8, (l * 0.13).rounded())
        return GameArt.texture("cmix-brush-\(Int(l))", size: CGSize(width: bw, height: l)) { ctx, rect in
            let day = Theme.isDay
            let handle = day ? UIColor(hex: 0xC2452F) : UIColor(hex: 0xD0573C)
            let hl = l * 0.58, fl = l * 0.15
            // Handle (tapers toward the top end).
            let h = CGMutablePath()
            h.move(to: CGPoint(x: bw * 0.36, y: 2))
            h.addLine(to: CGPoint(x: bw * 0.64, y: 2))
            h.addLine(to: CGPoint(x: bw * 0.86, y: hl))
            h.addLine(to: CGPoint(x: bw * 0.14, y: hl))
            h.closeSubpath()
            ctx.addPath(h)
            ctx.setFillColor(handle.cgColor)
            ctx.fillPath()
            ctx.setFillColor(handle.shade(-0.22).cgColor)
            ctx.fill(CGRect(x: bw * 0.55, y: hl * 0.15, width: bw * 0.2, height: hl * 0.85))
            ctx.fillEllipse(in: CGRect(x: bw * 0.36, y: 0, width: bw * 0.28, height: 5))
            // Ferrule.
            let fr = CGRect(x: bw * 0.12, y: hl, width: bw * 0.76, height: fl)
            GameArt.linearGradient(ctx, in: fr, colors: [UIColor(hex: 0xD9DCE4), UIColor(hex: 0x9EA3B1)],
                                   start: CGPoint(x: fr.minX, y: 0), end: CGPoint(x: fr.maxX, y: 0))
            ctx.setFillColor(UIColor(white: 0, alpha: 0.18).cgColor)
            ctx.fill(CGRect(x: fr.minX, y: fr.minY + fl * 0.3, width: fr.width, height: 1))
            ctx.fill(CGRect(x: fr.minX, y: fr.minY + fl * 0.55, width: fr.width, height: 1))
            // Bristles.
            let b = CGMutablePath()
            b.move(to: CGPoint(x: bw * 0.12, y: hl + fl))
            b.addCurve(to: CGPoint(x: bw * 0.5, y: l), control1: CGPoint(x: bw * 0.02, y: hl + fl + (l - hl - fl) * 0.6),
                       control2: CGPoint(x: bw * 0.3, y: l))
            b.addCurve(to: CGPoint(x: bw * 0.88, y: hl + fl), control1: CGPoint(x: bw * 0.7, y: l),
                       control2: CGPoint(x: bw * 0.98, y: hl + fl + (l - hl - fl) * 0.6))
            b.closeSubpath()
            ctx.addPath(b)
            ctx.setFillColor(UIColor(hex: 0xD8BC8E).cgColor)
            ctx.fillPath()
        }
    }

    /// The wet part of the bristles (white, tinted with the paint). Same size/anchor as `brush`.
    static func brushTip(length l: CGFloat) -> SKTexture {
        let bw = max(8, (l * 0.13).rounded())
        return GameArt.texture("cmix-brushtip-\(Int(l))", size: CGSize(width: bw, height: l)) { ctx, rect in
            let hl = l * 0.58, fl = l * 0.15
            let y0 = hl + fl + (l - hl - fl) * 0.35
            let b = CGMutablePath()
            b.move(to: CGPoint(x: bw * 0.08, y: y0))
            b.addCurve(to: CGPoint(x: bw * 0.5, y: l), control1: CGPoint(x: bw * 0.06, y: y0 + (l - y0) * 0.6),
                       control2: CGPoint(x: bw * 0.3, y: l))
            b.addCurve(to: CGPoint(x: bw * 0.92, y: y0), control1: CGPoint(x: bw * 0.7, y: l),
                       control2: CGPoint(x: bw * 0.94, y: y0 + (l - y0) * 0.6))
            b.addCurve(to: CGPoint(x: bw * 0.08, y: y0), control1: CGPoint(x: bw * 0.66, y: y0 + 2.5),
                       control2: CGPoint(x: bw * 0.34, y: y0 - 2.5))
            ctx.addPath(b)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillPath()
        }
    }

    // MARK: Paper card

    static let cardShadowMargin: CGFloat = 10

    /// Paper card with a soft short shadow and two strips of masking tape. Size includes `cardShadowMargin` all round.
    static func card(size s: CGSize) -> SKTexture {
        let m = cardShadowMargin
        let full = CGSize(width: s.width + 2 * m, height: s.height + 2 * m)
        return GameArt.texture("cmix-card-\(Int(s.width))x\(Int(s.height))", size: full) { ctx, rect in
            let r = CGRect(x: m, y: m, width: s.width, height: s.height)
            let path = UIBezierPath(roundedRect: r, cornerRadius: 14)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 9,
                          color: UIColor(white: 0, alpha: Theme.isDay ? 0.12 : 0.35).cgColor)
            ctx.addPath(path.cgPath)
            ctx.setFillColor(paper.cgColor)
            ctx.fillPath()
            ctx.restoreGState()
            // Tape strips at the top corners.
            for (x, a) in [(r.minX + 22, -0.6), (r.maxX - 22, 0.6)] as [(CGFloat, CGFloat)] {
                ctx.saveGState()
                ctx.translateBy(x: x, y: r.minY + 2)
                ctx.rotate(by: a)
                ctx.setFillColor(UIColor(hex: 0xE9DDBF, alpha: 0.85).cgColor)
                ctx.fill(CGRect(x: -17, y: -6, width: 34, height: 12))
                ctx.setFillColor(UIColor(white: 1, alpha: 0.25).cgColor)
                ctx.fill(CGRect(x: -17, y: -6, width: 34, height: 3))
                ctx.restoreGState()
            }
        }
    }

    /// Target chip: white, rounded on the LEFT corners only (tinted at runtime).
    static func chip(size s: CGSize) -> SKTexture {
        GameArt.texture("cmix-chip-\(Int(s.width))x\(Int(s.height))", size: s) { ctx, rect in
            let p = UIBezierPath(roundedRect: rect, byRoundingCorners: [.topLeft, .bottomLeft],
                                 cornerRadii: CGSize(width: 9, height: 9))
            ctx.addPath(p.cgPath)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fillPath()
        }
    }

    /// The brush stroke on the right half, white (tinted at runtime): a straight LEFT edge (it butts against the
    /// target), softly wavy top/bottom edges with a few dry-brush skips near them, and a dry-brush end that breaks into
    /// bristle streaks of different lengths plus a couple of flecks. The middle band is solid, so the comparison with
    /// the target is never disturbed.
    static func stroke(size s: CGSize) -> SKTexture {
        GameArt.texture("cmix-stroke4-\(Int(s.width))x\(Int(s.height))", size: s) { ctx, rect in
            let w = s.width, h = s.height
            var rng = SeededRandom(raw: UInt64(w * 131 + h * 7))
            let bodyEnd = w - 18
            func edge(_ x: CGFloat, _ phase: CGFloat) -> CGFloat {
                let ease = min(1, x / 10)                        // full height at the seam
                return ease * (1.4 + 1.1 * sin(x * 0.075 + phase) + 0.5 * sin(x * 0.21 + phase * 2))
            }
            let body = CGMutablePath()
            body.move(to: CGPoint(x: 0, y: 0))
            var x: CGFloat = 0
            while x < bodyEnd { x = min(bodyEnd, x + 3); body.addLine(to: CGPoint(x: x, y: edge(x, 0.6))) }
            while x > 0 { body.addLine(to: CGPoint(x: x, y: h - edge(x, 2.1))); x = max(0, x - 3) }
            body.addLine(to: CGPoint(x: 0, y: h))
            body.closeSubpath()
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.addPath(body)
            ctx.fillPath()
            // Bristle streaks: many thin lanes across the height; their lengths follow a rounded envelope (longest in the
            // middle) with jitter, each tapering to a point, paper showing between them: a dry-brush end.
            let lanes = max(12, Int(h / 3.4))
            let laneH = h / CGFloat(lanes)
            for i in 0..<lanes {
                let v = (CGFloat(i) + 0.5) / CGFloat(lanes)
                let envelope = 4 + 15 * sin(.pi * v)
                let len = envelope * CGFloat(rng.double(0.55, 1.05))
                let thick = laneH * CGFloat(rng.double(0.6, 0.95))
                let yc = CGFloat(i) * laneH + laneH / 2 + CGFloat(rng.double(-0.3, 0.3))
                let x0 = bodyEnd - 12, x1 = bodyEnd + len
                let lane = CGMutablePath()
                lane.move(to: CGPoint(x: x0, y: yc - thick / 2))
                lane.addLine(to: CGPoint(x: x1 - thick * 2.2, y: yc - thick / 2))
                lane.addQuadCurve(to: CGPoint(x: x1, y: yc + thick * 0.1), control: CGPoint(x: x1 - thick * 0.4, y: yc - thick / 2))
                lane.addQuadCurve(to: CGPoint(x: x1 - thick * 2.2, y: yc + thick / 2), control: CGPoint(x: x1 - thick * 0.6, y: yc + thick / 2))
                lane.addLine(to: CGPoint(x: x0, y: yc + thick / 2))
                lane.closeSubpath()
                ctx.addPath(lane)
                ctx.fillPath()
            }
            // The body ends raggedly where the bristles begin (paper notches between some lanes).
            ctx.setBlendMode(.clear)
            for i in 1..<lanes where rng.chance(0.5) {
                let y = CGFloat(i) * laneH
                let depth = CGFloat(rng.double(3, 9))
                ctx.move(to: CGPoint(x: bodyEnd + 1, y: y - 0.45))
                ctx.addLine(to: CGPoint(x: bodyEnd - depth, y: y))
                ctx.addLine(to: CGPoint(x: bodyEnd + 1, y: y + 0.45))
                ctx.closePath()
                ctx.fillPath()
            }
            ctx.setBlendMode(.normal)
            // Two flecks thrown off the end.
            for _ in 0..<2 {
                let r = CGFloat(rng.double(0.9, 1.7))
                let c = CGPoint(x: w - CGFloat(rng.double(1.5, 4)), y: h * CGFloat(rng.double(0.2, 0.8)))
                ctx.fillEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
            }
            // Dry-brush skips: hairline gaps near the top and bottom edges, starting past the first third.
            ctx.setBlendMode(.clear)
            ctx.setLineCap(.round)
            for i in 0..<4 {
                let top = i % 2 == 0
                let y = top ? CGFloat(rng.double(2.6, 5)) : h - CGFloat(rng.double(2.6, 5))
                let x0 = w * CGFloat(rng.double(0.45, 0.75)), x1 = min(bodyEnd, x0 + w * CGFloat(rng.double(0.12, 0.3)))
                ctx.setLineWidth(CGFloat(rng.double(0.5, 0.8)))
                ctx.move(to: CGPoint(x: x0, y: y))
                ctx.addLine(to: CGPoint(x: x1, y: y + CGFloat(rng.double(-0.6, 0.6))))
                ctx.strokePath()
            }
            ctx.setBlendMode(.normal)
        }
    }

    /// A soft round glow (white, tinted at runtime): the light under a pot while it pours.
    static func glow(size s: CGSize) -> SKTexture {
        GameArt.texture("cmix-glow-\(Int(s.width))x\(Int(s.height))", size: s) { ctx, rect in
            let space = CGColorSpaceCreateDeviceRGB()
            guard let gradient = CGGradient(colorsSpace: space, colors: [UIColor(white: 1, alpha: 1).cgColor,
                                                                         UIColor(white: 1, alpha: 0.45).cgColor,
                                                                         UIColor(white: 1, alpha: 0).cgColor] as CFArray,
                                            locations: [0, 0.45, 1]) else { return }
            ctx.saveGState()
            ctx.scaleBy(x: 1, y: s.height / s.width)
            let c = CGPoint(x: s.width / 2, y: s.width / 2)
            ctx.drawRadialGradient(gradient, startCenter: c, startRadius: 0, endCenter: c, endRadius: s.width / 2, options: [])
            ctx.restoreGState()
        }
    }

    /// Dashed placeholder for "your mix" (right half, before the stroke).
    static func placeholder(size s: CGSize) -> SKTexture {
        GameArt.texture("cmix-ph-\(Int(s.width))x\(Int(s.height))", size: s) { ctx, rect in
            let p = UIBezierPath(roundedRect: rect.insetBy(dx: 2, dy: 2), byRoundingCorners: [.topRight, .bottomRight],
                                 cornerRadii: CGSize(width: 8, height: 8))
            ctx.addPath(p.cgPath)
            ctx.setStrokeColor(paperInk.withAlphaComponent(0.2).cgColor)
            ctx.setLineWidth(1.5)
            ctx.setLineDash(phase: 0, lengths: [5, 4])
            ctx.strokePath()
        }
    }

    // MARK: Chrome

    /// Pill/capsule texture (white, tinted at runtime) with an optional hairline.
    static func pill(size s: CGSize, fill: UIColor, edge: UIColor?, key: String) -> SKTexture {
        GameArt.texture("cmix-pill-\(key)-\(Int(s.width))x\(Int(s.height))", size: s) { ctx, rect in
            let p = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: s.height / 2)
            ctx.addPath(p.cgPath)
            ctx.setFillColor(fill.cgColor)
            ctx.fillPath()
            if let edge {
                ctx.addPath(p.cgPath)
                ctx.setStrokeColor(edge.cgColor)
                ctx.setLineWidth(1)
                ctx.strokePath()
            }
        }
    }

    /// A rounded glass card for tables / summaries.
    static func glass(size s: CGSize, radius: CGFloat = 22) -> SKTexture {
        GameArt.texture("cmix-glass-\(Int(s.width))x\(Int(s.height))-\(Int(radius))", size: s) { ctx, rect in
            let p = UIBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), cornerRadius: radius)
            ctx.addPath(p.cgPath)
            ctx.setFillColor(Theme.pick(Theme.Dusk.ink.withAlphaComponent(0.74), UIColor(white: 1, alpha: 0.88)).cgColor)
            ctx.fillPath()
            ctx.addPath(p.cgPath)
            ctx.setStrokeColor(Theme.pick(UIColor(white: 1, alpha: 0.13), UIColor(white: 0, alpha: 0.07)).cgColor)
            ctx.setLineWidth(1)
            ctx.strokePath()
        }
    }

    /// A 4-point sparkle star path (radius r).
    static func starPath(_ r: CGFloat) -> CGPath {
        let p = CGMutablePath()
        let k = r * 0.28
        p.move(to: CGPoint(x: 0, y: r))
        p.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: k, y: k))
        p.addQuadCurve(to: CGPoint(x: 0, y: -r), control: CGPoint(x: k, y: -k))
        p.addQuadCurve(to: CGPoint(x: -r, y: 0), control: CGPoint(x: -k, y: -k))
        p.addQuadCurve(to: CGPoint(x: 0, y: r), control: CGPoint(x: -k, y: k))
        p.closeSubpath()
        return p
    }

    // MARK: Icon

    /// Paint bucket on a dusk tile: acrylic-pour rings of red / yellow / blue inside, three drips down the front.
    static func drawIcon(_ ctx: CGContext, _ rect: CGRect) {
        GameArt.duskTile(ctx, rect)
        let w = rect.width
        let g = Bucket(w: w * 0.68)
        // Map bucket node coords to the tile: rim center at (midX, 40% height).
        let o = CGPoint(x: rect.midX, y: rect.minY + w * 0.4)
        func P(_ p: CGPoint) -> CGPoint { CGPoint(x: o.x + p.x, y: o.y - p.y) }
        func Ps(_ pts: [CGPoint]) -> [CGPoint] { pts.map(P) }
        let metal = UIColor(hex: 0xA9B3CF), metalDark = UIColor(hex: 0x6C7695)
        // Handle.
        let hp = CGMutablePath()
        add(Ps(arc(CGPoint(x: 0, y: g.earY), g.rimRX + 1, g.handleTop - g.earY, from: 0, to: .pi)), to: hp, move: true)
        ctx.addPath(hp)
        ctx.setStrokeColor(UIColor(hex: 0xC5CCE0).cgColor)
        ctx.setLineWidth(max(1.5, w * 0.025))
        ctx.setLineCap(.round)
        ctx.strokePath()
        // Body.
        let body = CGMutablePath()
        add(Ps([CGPoint(x: -g.rimRX, y: 0), CGPoint(x: -g.bottomRX, y: -g.bodyH)]), to: body, move: true)
        add(Ps(arc(CGPoint(x: 0, y: -g.bodyH), g.bottomRX, g.bottomRY, from: .pi, to: 2 * .pi)), to: body)
        add(Ps([CGPoint(x: g.rimRX, y: 0)]), to: body)
        add(Ps(arc(.zero, g.rimRX, g.rimRY, from: 2 * .pi, to: .pi)), to: body)
        body.closeSubpath()
        let box = body.boundingBox
        ctx.saveGState()
        ctx.addPath(body)
        ctx.clip()
        GameArt.linearGradient(ctx, in: box, colors: [UIColor(hex: 0x9AA5C6), UIColor(hex: 0x7883A5), UIColor(hex: 0x4E5776)],
                               locations: [0, 0.5, 1], start: CGPoint(x: box.minX, y: 0), end: CGPoint(x: box.maxX, y: 0))
        // Drips over the front rim.
        for (i, p) in [ColorMixerPigment.red, .yellow, .blue].enumerated() {
            let x = o.x + CGFloat(i - 1) * g.rimRX * 0.55 + (i == 1 ? w * 0.02 : 0)
            let len = w * [0.2, 0.3, 0.16][i]
            let dw = w * 0.07
            let topY = o.y + g.rimRY * (1 - pow((x - o.x) / g.rimRX, 2)).squareRoot() - 2
            ctx.setFillColor(ui(p).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: CGRect(x: x - dw / 2, y: topY - dw, width: dw, height: len + dw),
                                     cornerRadius: dw / 2).cgPath)
            ctx.fillPath()
            ctx.fillEllipse(in: CGRect(x: x - dw * 0.62, y: topY + len - dw * 0.7, width: dw * 1.24, height: dw * 1.24))
        }
        ctx.restoreGState()
        // Rim + paint surface: rings of the three primaries (unmixed).
        let outer = CGRect(x: o.x - g.rimRX, y: o.y - g.rimRY, width: g.rimRX * 2, height: g.rimRY * 2)
        ctx.setFillColor(metal.cgColor)
        ctx.fillEllipse(in: outer)
        let inner = outer.insetBy(dx: g.rimT * 1.2, dy: g.rimT * 1.2 * g.tilt)
        ctx.saveGState()
        ctx.addEllipse(in: inner)
        ctx.clip()
        ctx.setFillColor(ui(.blue).cgColor)
        ctx.fill(inner)
        let c = CGPoint(x: inner.midX - inner.width * 0.08, y: inner.midY + inner.height * 0.06)
        for (k, p) in [(0.74, ColorMixerPigment.white), (0.58, .yellow), (0.34, .red)] as [(CGFloat, ColorMixerPigment)] {
            let rw = inner.width * k, rh = inner.height * k
            let dx = p == .red ? inner.width * 0.1 : (p == .yellow ? inner.width * 0.04 : 0)
            ctx.setFillColor(ui(p).cgColor)
            ctx.fillEllipse(in: CGRect(x: c.x - rw / 2 + dx, y: c.y - rh / 2, width: rw, height: rh))
        }
        ctx.restoreGState()
        let front = CGMutablePath()
        add(Ps(arc(.zero, g.rimRX, g.rimRY, from: .pi, to: 2 * .pi)), to: front, move: true)
        add(Ps(arc(.zero, g.rimRX - g.rimT * 1.2, g.rimRY - g.rimT * 1.2 * g.tilt, from: 2 * .pi, to: .pi)), to: front)
        front.closeSubpath()
        ctx.addPath(front)
        ctx.setFillColor(UIColor(hex: 0xC5CCE0).cgColor)
        ctx.fillPath()
        _ = metalDark
    }
}
