// Draws Game Room's app icons (iMessage app icon set + container/Lab AppIcon) with CoreGraphics.
// Style: "Dusk & calm" (docs/DESIGN.md §7) — flat dusk gradient, one warm glyph, no gloss.
// Usage: swiftc -O tools/make_icons.swift -o build/make_icons && build/make_icons <projectDir> [preview.png]
import AppKit
import CoreGraphics

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

func gradient(_ ctx: CGContext, _ colors: [CGColor], _ start: CGPoint, _ end: CGPoint, _ locs: [CGFloat]? = nil) {
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: locs)!
    ctx.drawLinearGradient(g, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func radial(_ ctx: CGContext, _ colors: [CGColor], _ c: CGPoint, _ r: CGFloat, focus: CGPoint? = nil, _ locs: [CGFloat]? = nil) {
    let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: locs)!
    ctx.drawRadialGradient(g, startCenter: focus ?? c, startRadius: 0, endCenter: c, endRadius: r, options: [.drawsAfterEndLocation])
}

/// Rolling hill silhouette across `rect` (y-up), top edge around `base` with `amp` height variation.
func hills(_ ctx: CGContext, _ rect: CGRect, base: CGFloat, amp: CGFloat, phase: CGFloat, _ c: CGColor) {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: rect.minX, y: rect.minY))
    let n = 48
    for i in 0...n {
        let t = CGFloat(i) / CGFloat(n)
        let x = rect.minX + rect.width * t
        let y = base + amp * (0.55 * sin(t * 5.1 + phase) + 0.45 * sin(t * 2.3 + phase * 1.7))
        p.addLine(to: CGPoint(x: x, y: y))
    }
    p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
    p.closeSubpath()
    ctx.addPath(p); ctx.setFillColor(c); ctx.fillPath()
}

/// "Dusk & calm" app icon (y-up): a dusk sky over soft hills, and one glyph — a speech bubble shaped like an
/// arched doorway, filled with warm light, with a small ball resting on its threshold. Flat, no gloss.
func drawIcon(_ ctx: CGContext, _ rect: CGRect) {
    ctx.saveGState()
    ctx.addRect(rect); ctx.clip()
    // Sky.
    gradient(ctx, [color(0x6B4C7E), color(0x3A2F63), color(0x1B1838)], CGPoint(x: 0, y: rect.minY), CGPoint(x: 0, y: rect.maxY),
             [0, 0.45, 1])
    radial(ctx, [color(0xE8957A, 0.55), color(0xE8957A, 0.18), color(0xE8957A, 0)],
           CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.1), max(rect.width, rect.height) * 0.75, [0, 0.45, 1])
    let s = min(rect.width, rect.height)
    // A few stars (fixed positions, upper part).
    let stars: [(CGFloat, CGFloat, CGFloat)] = [(0.12, 0.88, 1.0), (0.24, 0.74, 0.7), (0.83, 0.86, 1.2), (0.71, 0.93, 0.6),
                                                (0.9, 0.7, 0.8), (0.36, 0.92, 0.6), (0.6, 0.8, 0.5), (0.08, 0.62, 0.6)]
    for (fx, fy, k) in stars {
        let r = s * 0.0085 * k
        let p = CGPoint(x: rect.minX + rect.width * fx, y: rect.minY + rect.height * fy)
        ctx.setFillColor(color(0xFFFFFF, 0.35 + 0.4 * k / 1.2))
        ctx.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
    }
    // Hills: far (lighter, bluer) and near (darker).
    hills(ctx, rect, base: rect.minY + rect.height * 0.2, amp: s * 0.03, phase: 0.6, color(0x3A3463))
    hills(ctx, rect, base: rect.minY + rect.height * 0.1, amp: s * 0.025, phase: 2.2, color(0x1C1A38))

    // The doorway bubble.
    let aw = s * 0.44, ah = s * 0.55
    let cx = rect.midX, y0 = rect.minY + rect.height * 0.5 - ah * 0.5 + s * 0.02
    let x0 = cx - aw / 2, x1 = cx + aw / 2
    let r = aw / 2, foot = s * 0.05
    let door = CGMutablePath()
    door.move(to: CGPoint(x: x0, y: y0 + foot))
    door.addLine(to: CGPoint(x: x0, y: y0 + ah - r))
    door.addArc(center: CGPoint(x: cx, y: y0 + ah - r), radius: r, startAngle: .pi, endAngle: 0, clockwise: true)
    door.addLine(to: CGPoint(x: x1, y: y0 + foot))
    door.addQuadCurve(to: CGPoint(x: x1 - foot, y: y0), control: CGPoint(x: x1, y: y0))
    door.addLine(to: CGPoint(x: x0 + aw * 0.36, y: y0))
    // Speech-bubble tail out of the lower left.
    door.addQuadCurve(to: CGPoint(x: x0 - s * 0.045, y: y0 - s * 0.06), control: CGPoint(x: x0 + aw * 0.14, y: y0 - s * 0.01))
    door.addQuadCurve(to: CGPoint(x: x0, y: y0 + foot * 1.3), control: CGPoint(x: x0 + s * 0.005, y: y0 - s * 0.01))
    door.closeSubpath()

    // Warm halo behind it.
    radial(ctx, [color(0xFFC9A1, 0.38), color(0xFFC9A1, 0.1), color(0xFFC9A1, 0)],
           CGPoint(x: cx, y: y0 + ah * 0.42), s * 0.52, [0, 0.5, 1])
    // Light inside: brighter at the floor, deeper warm at the top of the arch.
    ctx.saveGState()
    ctx.addPath(door); ctx.clip()
    gradient(ctx, [color(0xFFE2C2), color(0xFFC9A1), color(0xEE9C80)], CGPoint(x: 0, y: y0), CGPoint(x: 0, y: y0 + ah), [0, 0.45, 1])
    radial(ctx, [color(0xFFF3E2, 0.7), color(0xFFF3E2, 0)], CGPoint(x: cx, y: y0 + s * 0.02), aw * 0.6)
    // Floor line + a small ball resting on the threshold (ink silhouette against the light).
    let ballR = s * 0.058
    let ball = CGPoint(x: cx + aw * 0.1, y: y0 + s * 0.075 + ballR)
    ctx.setFillColor(color(0x1C1A38, 0.22))
    ctx.fillEllipse(in: CGRect(x: ball.x - ballR * 1.25, y: y0 + s * 0.075 - ballR * 0.18, width: ballR * 2.5, height: ballR * 0.36))
    ctx.setFillColor(color(0x1C1A38))
    ctx.fillEllipse(in: CGRect(x: ball.x - ballR, y: ball.y - ballR, width: 2 * ballR, height: 2 * ballR))
    ctx.restoreGState()
    ctx.restoreGState()
}

func render(_ w: Int, _ h: Int, to path: String) {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    drawIcon(ctx, CGRect(x: 0, y: 0, width: w, height: h))
    let img = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: img)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let root = CommandLine.arguments[1]
// iMessage app icon set.
let set = root + "/MessagesExtension/Assets.xcassets/iMessage App Icon.stickersiconset"
struct Entry { let idiom: String; let platform: Bool; let scale: Int; let w: Double; let h: Double }
let entries: [Entry] = [
    .init(idiom: "universal", platform: true, scale: 2, w: 32, h: 24),
    .init(idiom: "universal", platform: true, scale: 3, w: 32, h: 24), .init(idiom: "ios-marketing", platform: true, scale: 1, w: 1024, h: 768),
    .init(idiom: "iphone", platform: false, scale: 2, w: 29, h: 29), .init(idiom: "iphone", platform: false, scale: 3, w: 29, h: 29),
    .init(idiom: "iphone", platform: false, scale: 2, w: 60, h: 45), .init(idiom: "iphone", platform: false, scale: 3, w: 60, h: 45),
    .init(idiom: "ipad", platform: false, scale: 2, w: 29, h: 29),
    .init(idiom: "ipad", platform: false, scale: 2, w: 67, h: 50),
    .init(idiom: "ipad", platform: false, scale: 2, w: 74, h: 55),
]
var images: [String] = []
for e in entries {
    let size = "\(e.w.clean)x\(e.h.clean)"
    let file = "icon-\(e.idiom)-\(size)@\(e.scale)x.png"
    render(Int(e.w * Double(e.scale)), Int(e.h * Double(e.scale)), to: set + "/" + file)
    images.append("{\"filename\":\"\(file)\",\"idiom\":\"\(e.idiom)\",\(e.platform ? "\"platform\":\"ios\"," : "")\"scale\":\"\(e.scale)x\",\"size\":\"\(size)\"}")
}
try! "{\"images\":[\(images.joined(separator: ","))],\"info\":{\"author\":\"xcode\",\"version\":1}}".write(toFile: set + "/Contents.json", atomically: true, encoding: .utf8)
// Square app icons for the container app and the Lab.
for target in ["App", "Lab"] {
    let dir = root + "/\(target)/Assets.xcassets/AppIcon.appiconset"
    render(1024, 1024, to: dir + "/icon-1024.png")
    try! "{\"images\":[{\"filename\":\"icon-1024.png\",\"idiom\":\"universal\",\"platform\":\"ios\",\"size\":\"1024x1024\"}],\"info\":{\"author\":\"xcode\",\"version\":1}}"
        .write(toFile: dir + "/Contents.json", atomically: true, encoding: .utf8)
}
if CommandLine.arguments.count > 2 { render(1024, 768, to: CommandLine.arguments[2]) }
print("icons written")

extension Double { var clean: String { self == rounded() ? String(Int(self)) : String(self) } }
