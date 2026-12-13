import UIKit
import SpriteKit

/// Game Room's shared look. Games may use these so the whole room feels like one product.
public enum Theme {
    public static let backgroundTop = UIColor(hex: 0x2A2452)
    public static let backgroundBottom = UIColor(hex: 0x12122A)
    public static let panel = UIColor(hex: 0x1B1938)
    public static let panelEdge = UIColor(white: 1, alpha: 0.12)
    public static let text = UIColor.white
    public static let textDim = UIColor(white: 1, alpha: 0.65)
    public static let go = UIColor(hex: 0x2BD67B)
    public static let goDark = UIColor(hex: 0x14A65A)
    public static let gold = UIColor(hex: 0xFFC83D)
    public static let danger = UIColor(hex: 0xFF4D5E)
    public static let warning = UIColor(hex: 0xFFB020)

    /// Player colors by seat (seat 0 = coral, seat 1 = sky blue, ...).
    public static let seatColors: [UIColor] = [UIColor(hex: 0xFF8A6B), UIColor(hex: 0x7CC6FF),
                                               UIColor(hex: 0x8BE04E), UIColor(hex: 0xFF5FB4)]
    public static func seatColor(_ seat: Seat) -> UIColor { seatColors[((seat % seatColors.count) + seatColors.count) % seatColors.count] }

    /// SF Rounded.
    public static func font(_ size: CGFloat, _ weight: UIFont.Weight = .bold) -> UIFont {
        let base = UIFont.systemFont(ofSize: size, weight: weight)
        if let d = base.fontDescriptor.withDesign(.rounded) { return UIFont(descriptor: d, size: size) }
        return base
    }

    /// Font name usable by SKLabelNode (rounded heavy).
    public static func skFontName(_ weight: UIFont.Weight = .heavy) -> String { font(20, weight).fontName }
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
        let k = "\(key)|\(Int(size.width))x\(Int(size.height))@\(scale)" as NSString
        if let t = textureCache.object(forKey: k) { return t }
        let t = SKTexture(image: image(size: size, scale: scale, draw))
        textureCache.setObject(t, forKey: k)
        return t
    }

    private static let iconCache = NSCache<NSString, UIImage>()

    /// The rounded game icon used by the picker and bubbles.
    @MainActor public static func icon(for game: AnyGame, side: CGFloat) -> UIImage {
        let k = "\(game.id)|\(side)" as NSString
        if let i = iconCache.object(forKey: k) { return i }
        let img = image(size: CGSize(width: side, height: side)) { ctx, rect in
            let path = UIBezierPath(roundedRect: rect, cornerRadius: side * 0.23)
            ctx.saveGState()
            ctx.addPath(path.cgPath)
            ctx.clip()
            game.drawIcon(in: ctx, rect: rect)
            // Soft top gloss shared by all icons.
            linearGradient(ctx, in: CGRect(x: 0, y: 0, width: side, height: side * 0.5),
                           colors: [UIColor(white: 1, alpha: 0.18), UIColor(white: 1, alpha: 0)],
                           start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: side * 0.5))
            ctx.restoreGState()
        }
        iconCache.setObject(img, forKey: k)
        return img
    }

    /// Fallback icon: accent gradient + the game's initial.
    public static func defaultIcon(in ctx: CGContext, rect: CGRect, descriptor: GameDescriptor) {
        let c = UIColor(hex: descriptor.accent)
        linearGradient(ctx, in: rect, colors: [c.shade(0.25), c.shade(-0.3)],
                       start: CGPoint(x: rect.minX, y: rect.minY), end: CGPoint(x: rect.maxX, y: rect.maxY))
        let letter = String(descriptor.name.prefix(1))
        drawText(letter, font: Theme.font(rect.height * 0.55, .heavy), color: .white,
                 center: CGPoint(x: rect.midX, y: rect.midY), in: ctx)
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

    /// Background used behind every game unless the game draws its own.
    public static func roomBackground(size: CGSize) -> SKTexture {
        texture("room-bg", size: size, scale: 1) { ctx, rect in
            linearGradient(ctx, in: rect, colors: [Theme.backgroundTop, Theme.backgroundBottom],
                           start: CGPoint(x: 0, y: 0), end: CGPoint(x: 0, y: rect.height))
        }
    }
}
