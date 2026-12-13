import UIKit
import SpriteKit

/// Game Room's shared look. Games may use these so the whole room feels like one product.
public enum Theme {
    // Chrome base colors follow the current theme mode (Dusk / Daylight).
    public static var backgroundTop: UIColor { P.skyMid }
    public static var backgroundBottom: UIColor { P.skyTop }
    public static var panel: UIColor { P.card }
    public static var panelEdge: UIColor { P.cardEdge }
    public static var text: UIColor { P.text }
    public static var textDim: UIColor { P.textDim }
    public static let go = UIColor(hex: 0x2BD67B)
    public static let goDark = UIColor(hex: 0x14A65A)
    public static let gold = UIColor(hex: 0xFFC83D)
    public static let danger = UIColor(hex: 0xFF4D5E)
    public static let warning = UIColor(hex: 0xFFB020)

    /// Player colors by seat (seat 0 = coral, seat 1 = sky blue, ...).
    public static var seatColors: [UIColor] { isDay ? [Day.coral, Day.sky, UIColor(hex: 0x34C759), UIColor(hex: 0xFF4FA3)] : duskSeatColors }
    static let duskSeatColors: [UIColor] = [UIColor(hex: 0xFF8A6B), UIColor(hex: 0x7CC6FF),
                                               UIColor(hex: 0x8BE04E), UIColor(hex: 0xFF5FB4)]
    public static func seatColor(_ seat: Seat) -> UIColor { seatColors[((seat % seatColors.count) + seatColors.count) % seatColors.count] }

    /// SF Rounded.
    public static func font(_ size: CGFloat, _ weight: UIFont.Weight = .bold) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        if let d = base.fontDescriptor.withDesign(.rounded) { return UIFont(descriptor: d, size: size) }
        return base
    }

    /// Font name usable by SKLabelNode — SF Pro (system, default design), see docs/DESIGN.md §3.
    /// (`UIFont.systemFont(...).fontName` is ".SFUI-…", which SpriteKit can't resolve and renders as Times;
    /// the ".AppleSystemUIFont…" names resolve to the real system font.)
    public static func skFontName(_ weight: UIFont.Weight = .heavy) -> String {
        if let cached = skNames[weight.rawValue] { return cached }
        let candidates: [String]
        switch weight {
        case ..<UIFont.Weight.thin: candidates = [".AppleSystemUIFontUltraLight", ".AppleSystemUIFontLight"]
        case ..<UIFont.Weight.light: candidates = [".AppleSystemUIFontThin", ".AppleSystemUIFontLight"]
        case ..<UIFont.Weight.regular: candidates = [".AppleSystemUIFontLight", ".AppleSystemUIFont"]
        case ..<UIFont.Weight.medium: candidates = [".AppleSystemUIFont"]
        case ..<UIFont.Weight.semibold: candidates = [".AppleSystemUIFontMedium", ".AppleSystemUIFontDemi"]
        case ..<UIFont.Weight.bold: candidates = [".AppleSystemUIFontDemi", ".AppleSystemUIFontBold"]
        case ..<UIFont.Weight.heavy: candidates = [".AppleSystemUIFontBold"]
        case ..<UIFont.Weight.black: candidates = [".AppleSystemUIFontHeavy", ".AppleSystemUIFontBold"]
        default: candidates = [".AppleSystemUIFontBlack", ".AppleSystemUIFontHeavy"]
        }
        // Verify the name really resolves to the system family; otherwise fall back to SF Rounded (always resolves).
        let name = candidates.first { UIFont(name: $0, size: 12)?.familyName.hasPrefix(".AppleSystemUIFont") == true }
            ?? font(20, weight).fontName
        skNames[weight.rawValue] = name
        return name
    }
    private static var skNames: [CGFloat: String] = [:]
}

extension UIColor {
    public convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }

    /// Mix toward white (amount > 0) or black (amount < 0).
    public func shade(_ amount: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        let t: CGFloat = amount >= 0 ? 1 : 0, k = abs(amount)
        return UIColor(red: r + (t - r) * k, green: g + (t - g) * k, blue: b + (t - b) * k, alpha: a)
    }
}

/// CoreGraphics drawing helpers + texture cache. All Game Room art is drawn in code (no image files),
/// which keeps the extension tiny and lets every game share these helpers.
public enum GameArt {
    public static var screenScale: CGFloat {
        let s = UITraitCollection.current.displayScale
        return s > 0 ? s : 3
    }

    /// Renders an image with CoreGraphics. The context is UIKit-oriented (origin top-left).
    public static func image(size: CGSize, scale: CGFloat = 0, opaque: Bool = false,
                             _ draw: (CGContext, CGRect) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale > 0 ? scale : screenScale
        format.opaque = opaque
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            draw(ctx.cgContext, CGRect(origin: .zero, size: size))
        }
    }

    private static let textureCache = NSCache<NSString, SKTexture>()

    /// A cached SpriteKit texture drawn with CoreGraphics. `key` must uniquely describe the drawing.
    public static func texture(_ key: String, size: CGSize, scale: CGFloat = 0,
                               _ draw: (CGContext, CGRect) -> Void) -> SKTexture {
        // The theme mode is part of every key: switching Dusk <-> Daylight never reuses the other theme's art.
        let k = "\(Theme.mode.rawValue)|\(key)|\(Int(size.width))x\(Int(size.height))@\(scale)" as NSString
        if let t = textureCache.object(forKey: k) { return t }
        let t = SKTexture(image: image(size: size, scale: scale, draw))
        textureCache.setObject(t, forKey: k)
        return t
    }

    private static let iconCache = NSCache<NSString, UIImage>()

    /// The rounded game icon used by the picker and bubbles.
    @MainActor public static func icon(for game: AnyGame, side: CGFloat) -> UIImage {
        let k = "\(Theme.mode.rawValue)|\(game.id)|\(side)" as NSString
        if let i = iconCache.object(forKey: k) { return i }
        let img = image(size: CGSize(width: side, height: side)) { ctx, rect in
            let path = UIBezierPath(roundedRect: rect, cornerRadius: side * 0.23)
            ctx.saveGState()
            ctx.addPath(path.cgPath)
            ctx.clip()
            game.drawIcon(in: ctx, rect: rect)
            ctx.restoreGState()
            // Flat look: no gloss, just a faint hairline so dark icons don't melt into dark backgrounds.
            let inset = max(0.5, side * 0.006)
            ctx.addPath(UIBezierPath(roundedRect: rect.insetBy(dx: inset, dy: inset), cornerRadius: side * 0.23 - inset).cgPath)
            ctx.setStrokeColor((Theme.isDay ? UIColor(white: 0, alpha: 0.06) : UIColor(white: 1, alpha: 0.12)).cgColor)
            ctx.setLineWidth(inset * 2)
            ctx.strokePath()
        }
        iconCache.setObject(img, forKey: k)
        return img
    }

    /// Fallback icon: dusk tile with a soft accent glow + the game's initial (SF Pro).
    public static func defaultIcon(in ctx: CGContext, rect: CGRect, descriptor: GameDescriptor) {
        let c = UIColor(hex: descriptor.accent)
        duskTile(ctx, rect)
        FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width * 0.55, color: c, strength: 0.45)
        let letter = String(descriptor.name.prefix(1))
        drawText(letter, font: Theme.pro(rect.height * 0.5, .bold), color: .white,
                 center: CGPoint(x: rect.midX, y: rect.midY), in: ctx, shadow: false)
    }

    /// The standard icon backdrop: a calm dusk gradient with a low warm glow (DESIGN.md §7).
    public static func duskTile(_ ctx: CGContext, _ rect: CGRect, glow: CGFloat = 0.38) {
        linearGradient(ctx, in: rect, colors: [UIColor(hex: 0x1E1C40), UIColor(hex: 0x3A2F63), UIColor(hex: 0x6A4C7E)],
                       locations: [0, 0.6, 1], start: CGPoint(x: rect.midX, y: rect.minY), end: CGPoint(x: rect.midX, y: rect.maxY))
        ctx.saveGState()
        ctx.clip(to: rect)
        FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: rect.maxY), radius: rect.width * 0.85,
                     color: Theme.Dusk.horizon, strength: glow)
        ctx.restoreGState()
    }

    // MARK: Primitives

    public static func linearGradient(_ ctx: CGContext, in rect: CGRect, colors: [UIColor],
                                      locations: [CGFloat]? = nil, start: CGPoint, end: CGPoint) {
        guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray,
                                 locations: locations) else { return }
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.drawLinearGradient(g, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.restoreGState()
    }

    /// Fills the current path (or clip) area with a radial gradient centered at `center`.
    public static func radialGradient(_ ctx: CGContext, center: CGPoint, radius: CGFloat, colors: [UIColor],
                                      locations: [CGFloat]? = nil, focus: CGPoint? = nil) {
        guard let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray,
                                 locations: locations) else { return }
        ctx.drawRadialGradient(g, startCenter: focus ?? center, startRadius: 0, endCenter: center, endRadius: radius,
                               options: [.drawsAfterEndLocation])
    }

    /// A shaded sphere (balls, discs seen from above...). Light comes from the top-left.
    public static func sphere(_ ctx: CGContext, center: CGPoint, radius: CGFloat, color: UIColor, gloss: CGFloat = 0.8) {
        ctx.saveGState()
        ctx.addEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        ctx.clip()
        radialGradient(ctx, center: center, radius: radius,
                       colors: [color.shade(0.35), color, color.shade(-0.45)], locations: [0, 0.55, 1],
                       focus: CGPoint(x: center.x - radius * 0.35, y: center.y - radius * 0.4))
        radialGradient(ctx, center: CGPoint(x: center.x - radius * 0.38, y: center.y - radius * 0.42), radius: radius * 0.42,
                       colors: [UIColor(white: 1, alpha: gloss), UIColor(white: 1, alpha: 0)])
        ctx.restoreGState()
    }

    public static func drawText(_ text: String, font: UIFont, color: UIColor, center: CGPoint, in ctx: CGContext,
                                shadow: Bool = true) {
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let s = NSAttributedString(string: text, attributes: attrs)
        let size = s.size()
        UIGraphicsPushContext(ctx)
        if shadow {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: font.pointSize * 0.06), blur: font.pointSize * 0.08,
                          color: UIColor(white: 0, alpha: 0.35).cgColor)
        }
        s.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2))
        if shadow { ctx.restoreGState() }
        UIGraphicsPopContext()
    }

    /// Background used behind every game unless the game draws its own: dusk sky, faint low glow, a few stars.
    public static func roomBackground(size: CGSize) -> SKTexture {
        texture("room-bg-dusk", size: size, scale: 1) { ctx, rect in roomBackdrop(ctx, rect) }
    }

    /// Draws the shared room backdrop (used by `RoomBackgroundView` and `roomBackground`).
    /// Dusk: sky, faint low glow, stars. Daylight: pastel sky, soft warm haze low, a few flat clouds (`clouds`).
    public static func roomBackdrop(_ ctx: CGContext, _ rect: CGRect, stars: Int = 38, clouds: Bool = true) {
        if Theme.isDay {
            FlatArt.sky(ctx, rect, top: Theme.Day.skyTop, mid: Theme.Day.skyMid, low: Theme.Day.skyLow)
            ctx.saveGState()
            ctx.clip(to: rect)
            FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: rect.maxY + rect.height * 0.1),
                         radius: max(rect.width, rect.height) * 0.7, color: Theme.Day.horizon, strength: 0.32)
            if clouds {
                for c in cloudLayout(rect) { cloud(ctx, c) }
            }
            ctx.restoreGState()
            return
        }
        FlatArt.sky(ctx, rect, top: Theme.Dusk.skyTop, mid: UIColor(hex: 0x1F1C41), low: UIColor(hex: 0x3A2D5C))
        ctx.saveGState()
        ctx.clip(to: rect)
        FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: rect.maxY + rect.height * 0.08), radius: max(rect.width, rect.height) * 0.75,
                     color: Theme.Dusk.horizon, strength: 0.22)
        ctx.restoreGState()
        FlatArt.stars(ctx, rect, count: stars, seed: 7, maxY: rect.minY + rect.height * 0.5)
    }

    /// Where the backdrop's few soft clouds sit (shared by the static art and `RoomBackgroundView`'s drifting ones).
    static func cloudLayout(_ rect: CGRect) -> [CGRect] {
        let w = rect.width, h = min(rect.height, 900)
        return [CGRect(x: rect.minX - w * 0.06, y: rect.minY + h * 0.09, width: w * 0.42, height: w * 0.13),
                CGRect(x: rect.minX + w * 0.62, y: rect.minY + h * 0.2, width: w * 0.32, height: w * 0.1),
                CGRect(x: rect.minX + w * 0.28, y: rect.minY + h * 0.5, width: w * 0.24, height: w * 0.075)]
    }

    /// One soft flat cloud filling `rect`: a rounded base + three overlapping puffs, white ~85%. No outline, no shading.
    public static func cloud(_ ctx: CGContext, _ rect: CGRect, alpha: CGFloat = 0.85) {
        let w = rect.width, h = rect.height
        let path = CGMutablePath()
        let base = CGRect(x: rect.minX, y: rect.maxY - h * 0.5, width: w, height: h * 0.5)
        path.addPath(UIBezierPath(roundedRect: base, cornerRadius: h * 0.25).cgPath)
        path.addEllipse(in: CGRect(x: rect.minX + w * 0.14, y: rect.minY + h * 0.28, width: h * 0.62, height: h * 0.62))
        path.addEllipse(in: CGRect(x: rect.minX + w * 0.32, y: rect.minY, width: h * 0.95, height: h * 0.95))
        path.addEllipse(in: CGRect(x: rect.minX + w * 0.56, y: rect.minY + h * 0.18, width: h * 0.72, height: h * 0.72))
        ctx.saveGState()
        ctx.addPath(path)
        ctx.setFillColor(UIColor(white: 1, alpha: alpha).cgColor)
        ctx.fillPath(using: .winding)
        ctx.restoreGState()
    }
}
