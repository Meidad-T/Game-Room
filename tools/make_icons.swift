// Draws Game Room's app icons (iMessage app icon set + container/Lab AppIcon) with CoreGraphics.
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

func sphere(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat, _ base: UInt32, _ light: UInt32, _ dark: UInt32) {
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)); ctx.clip()
    // y-up coordinates: light from the top-left.
    radial(ctx, [color(light), color(base), color(dark)], c, r, focus: CGPoint(x: c.x - r * 0.35, y: c.y + r * 0.4), [0, 0.55, 1])
    radial(ctx, [color(0xFFFFFF, 0.55), color(0xFFFFFF, 0)], CGPoint(x: c.x - r * 0.35, y: c.y + r * 0.42), r * 0.42)
    ctx.restoreGState()
}

/// The icon artwork inside `rect` (y-up). `wide` = 4:3 iMessage layout.
func drawIcon(_ ctx: CGContext, _ rect: CGRect) {
    // Background: deep violet -> magenta glow.
    ctx.saveGState()
    ctx.addRect(rect); ctx.clip()
    gradient(ctx, [color(0x5B2BD9), color(0x2A0F6E)], CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.minY))
    radial(ctx, [color(0xFF4FA8, 0.55), color(0xFF4FA8, 0)], CGPoint(x: rect.maxX - rect.width * 0.1, y: rect.minY + rect.height * 0.1), rect.width * 0.75)
    ctx.restoreGState()

    let s = min(rect.width, rect.height)
    let c = CGPoint(x: rect.midX, y: rect.midY + s * 0.03)
    // Speech bubble.
    let bw = s * 0.78, bh = s * 0.62
    let bubble = CGRect(x: c.x - bw / 2, y: c.y - bh / 2 + s * 0.04, width: bw, height: bh)
    let path = CGMutablePath()
    path.addRoundedRect(in: bubble, cornerWidth: bh * 0.3, cornerHeight: bh * 0.3)
    path.move(to: CGPoint(x: bubble.minX + bw * 0.2, y: bubble.minY + 2))
    path.addQuadCurve(to: CGPoint(x: bubble.minX + bw * 0.06, y: bubble.minY - s * 0.12), control: CGPoint(x: bubble.minX + bw * 0.2, y: bubble.minY - s * 0.06))
    path.addQuadCurve(to: CGPoint(x: bubble.minX + bw * 0.4, y: bubble.minY + 2), control: CGPoint(x: bubble.minX + bw * 0.3, y: bubble.minY - s * 0.04))
    path.closeSubpath()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.025), blur: s * 0.05, color: color(0x12002E, 0.6))
    ctx.addPath(path); ctx.setFillColor(color(0xFFFFFF)); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(path); ctx.clip()
    gradient(ctx, [color(0xFFFFFF), color(0xE6E0FF)], CGPoint(x: 0, y: bubble.maxY), CGPoint(x: 0, y: bubble.minY))
    ctx.restoreGState()

    // Four game pieces in the bubble.
    let r = bh * 0.2
    let gx = bw * 0.22, gy = bh * 0.23
    let centers = [CGPoint(x: c.x - gx, y: bubble.midY + gy), CGPoint(x: c.x + gx, y: bubble.midY + gy),
                   CGPoint(x: c.x - gx, y: bubble.midY - gy), CGPoint(x: c.x + gx, y: bubble.midY - gy)]
    // Basketball.
    let b = centers[0]
    sphere(ctx, b, r, 0xFF7A1A, 0xFFB061, 0xB84300)
    ctx.saveGState()
    ctx.addEllipse(in: CGRect(x: b.x - r, y: b.y - r, width: 2 * r, height: 2 * r)); ctx.clip()
    ctx.setStrokeColor(color(0x5A2100)); ctx.setLineWidth(r * 0.09)
    ctx.move(to: CGPoint(x: b.x - r, y: b.y)); ctx.addLine(to: CGPoint(x: b.x + r, y: b.y))
    ctx.move(to: CGPoint(x: b.x, y: b.y - r)); ctx.addLine(to: CGPoint(x: b.x, y: b.y + r))
    ctx.strokePath()
    ctx.addArc(center: CGPoint(x: b.x - r * 1.15, y: b.y), radius: r * 0.85, startAngle: -1.1, endAngle: 1.1, clockwise: false)
    ctx.strokePath()
    ctx.addArc(center: CGPoint(x: b.x + r * 1.15, y: b.y), radius: r * 0.85, startAngle: .pi - 1.1, endAngle: .pi + 1.1, clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()
    // Dartboard.
    let d = centers[1]
    let rings: [(CGFloat, UInt32)] = [(1, 0x1D1D2B), (0.86, 0xE8344A), (0.74, 0xF4E9CF), (0.5, 0x14A65A), (0.36, 0xF4E9CF), (0.2, 0xE8344A)]
    for (k, col) in rings { ctx.setFillColor(color(col)); ctx.fillEllipse(in: CGRect(x: d.x - r * k, y: d.y - r * k, width: 2 * r * k, height: 2 * r * k)) }
    ctx.setStrokeColor(color(0x222222)); ctx.setLineWidth(r * 0.12)
    ctx.move(to: CGPoint(x: d.x + r * 0.05, y: d.y + r * 0.05)); ctx.addLine(to: CGPoint(x: d.x + r * 0.95, y: d.y + r * 0.95)); ctx.strokePath()
    ctx.setFillColor(color(0x38B6FF))
    let t = CGPoint(x: d.x + r * 0.95, y: d.y + r * 0.95)
    for (ax, ay) in [(CGFloat(0.42), CGFloat(0.08)), (CGFloat(0.08), CGFloat(0.42))] {
        ctx.move(to: CGPoint(x: t.x - r * 0.18, y: t.y - r * 0.18))
        ctx.addLine(to: CGPoint(x: t.x + r * ax, y: t.y + r * ay))
        ctx.addLine(to: CGPoint(x: t.x + r * 0.22, y: t.y + r * 0.22))
        ctx.closePath(); ctx.fillPath()
    }
    // 8 ball.
    let e = centers[2]
    sphere(ctx, e, r, 0x1C1C24, 0x5A5A6A, 0x000000)
    ctx.setFillColor(color(0xFFFFFF))
    ctx.fillEllipse(in: CGRect(x: e.x - r * 0.45, y: e.y - r * 0.35, width: r * 0.9, height: r * 0.9))
    let font = NSFont.systemFont(ofSize: r * 0.72, weight: .black)
    let str = NSAttributedString(string: "8", attributes: [.font: font, .foregroundColor: NSColor.black])
    let line = CTLineCreateWithAttributedString(str)
    let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
    ctx.textPosition = CGPoint(x: e.x - bounds.width / 2 - bounds.minX, y: e.y + r * 0.1 - bounds.height / 2 - bounds.minY)
    CTLineDraw(line, ctx)
    // Four-in-a-row disc.
    let f = centers[3]
    sphere(ctx, f, r, 0xFFC83D, 0xFFE59A, 0xC98A00)
    ctx.setStrokeColor(color(0xB37400, 0.8)); ctx.setLineWidth(r * 0.12)
    ctx.strokeEllipse(in: CGRect(x: f.x - r * 0.6, y: f.y - r * 0.6, width: r * 1.2, height: r * 1.2))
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
