import UIKit

/// Draws avatars exactly like bRUSH's `AvatarView` (square frame, background aspect-filled, every part layer
/// aspect-fit over the whole square), clipped to a circle. Results are cached per code + size + scale.
/// Thread-safe: option thumbnails are rendered off the main thread.
public enum AvatarRenderer {
    private final class BundleToken {}
    private static let bundle = Bundle(for: BundleToken.self)

    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = 24 * 1024 * 1024
        return c
    }()

    /// A layer image from `Avatars.xcassets` (nil if the asset is missing — never crashes).
    static func asset(_ name: String) -> UIImage? {
        UIImage(named: name, in: bundle, compatibleWith: nil)
    }

    /// Circular avatar for a code or wire profile, or nil when it has no avatar (draw the initial instead).
    public static func image(code: String, diameter: CGFloat, scale: CGFloat = 0) -> UIImage? {
        guard !code.isEmpty, let parts = PlayerProfile(wire: code).avatar else { return nil }
        return image(parts, diameter: diameter, scale: scale)
    }

    /// Circular avatar, background inside the circle.
    public static func image(_ parts: AvatarParts, diameter: CGFloat, scale: CGFloat = 0) -> UIImage {
        let d = max(1, diameter.rounded(.up))
        let s = scale > 0 ? scale : GameArt.screenScale
        let key = "\(parts.code)|\(Int(d))@\(s)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let img = render(size: CGSize(width: d, height: d), scale: s) { ctx, rect in
            ctx.addEllipse(in: rect)
            ctx.clip()
            draw(parts, in: rect)
        }
        cache.setObject(img, forKey: key, cost: Int(d * s * d * s * 4))
        return img
    }

    /// Draws the layers into `rect` (square). `crop` is the unit-square region of the 534 px art to show
    /// (zoomed thumbnails), `background: false` leaves the backdrop out (option tiles).
    static func draw(_ parts: AvatarParts, in rect: CGRect, crop: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1),
                     background: Bool = true) {
        let full = CGRect(x: rect.minX - crop.minX / crop.width * rect.width,
                          y: rect.minY - crop.minY / crop.height * rect.height,
                          width: rect.width / crop.width, height: rect.height / crop.height)
        for part in AvatarParts.Part.drawOrder {
            guard background || part != .background, let n = parts[part], let img = asset(part.assetName(n)) else { continue }
            img.draw(in: part == .background ? aspectFill(img.size, in: full) : aspectFit(img.size, in: full))
        }
    }

    static func render(size: CGSize, scale: CGFloat, opaque: Bool = false, _ body: (CGContext, CGRect) -> Void) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = scale
        f.opaque = opaque
        return UIGraphicsImageRenderer(size: size, format: f).image { body($0.cgContext, CGRect(origin: .zero, size: size)) }
    }

    static func aspectFill(_ s: CGSize, in r: CGRect) -> CGRect {
        guard s.width > 0, s.height > 0 else { return r }
        let k = max(r.width / s.width, r.height / s.height)
        let w = s.width * k, h = s.height * k
        return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
    }

    static func aspectFit(_ s: CGSize, in r: CGRect) -> CGRect {
        guard s.width > 0, s.height > 0 else { return r }
        let k = min(r.width / s.width, r.height / s.height)
        let w = s.width * k, h = s.height * k
        return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
    }

    // MARK: Builder thumbnails

    /// Region of the art each builder tab zooms on (unit square, top-left origin; measured from the parts).
    static func thumbnailCrop(for part: AvatarParts.Part) -> CGRect {
        switch part {
        case .eyes, .mouth, .facialHair: return CGRect(x: 0.22, y: 0.25, width: 0.56, height: 0.56)
        case .shirt: return CGRect(x: 0.14, y: 0.36, width: 0.72, height: 0.72)
        case .body, .hair, .background: return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
    }

    /// An option tile: the current avatar with `part` swapped for `variant` (nil = none), without its backdrop
    /// (the Background tab shows the backdrop alone). Square, transparent.
    static func optionTile(_ base: AvatarParts, part: AvatarParts.Part, variant: Int?, side: CGFloat, scale: CGFloat) -> UIImage {
        var p = base
        p[part] = variant
        let key = "tile|\(part.rawValue)|\(p.code)|\(Int(side))@\(scale)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let img = render(size: CGSize(width: side, height: side), scale: scale) { ctx, rect in
            if part == .background {
                if let n = variant, let bg = asset(part.assetName(n)) { bg.draw(in: aspectFill(bg.size, in: rect)) }
            } else {
                draw(p, in: rect, crop: thumbnailCrop(for: part), background: false)
            }
        }
        cache.setObject(img, forKey: key, cost: Int(side * scale * side * scale * 4))
        return img
    }
}

/// My Game Room profile: optional short display name + avatar code. Saved in the App Group defaults
/// (`group.com.meidadtroper.gameroom`) when the group container exists — then the home-screen app and the
/// Messages extension share it — otherwise in this process's standard defaults (migrated once the group exists).
public final class ProfileStore {
    public static let appGroup = SharedDefaults.appGroup
    /// Posted on the main thread after the profile changes.
    public static let didChange = Notification.Name("GameRoomProfileDidChange")

    public static let shared = ProfileStore()

    private let defaults: UserDefaults
    private static let avatarKey = "gr.profile.avatar"
    private static let nameKey = "gr.profile.name"

    public init(defaults: UserDefaults) { self.defaults = defaults }

    private convenience init() {
        if SharedDefaults.isShared {
            let group = SharedDefaults.store
            // First run with the shared group: bring over a profile saved before App Groups were enabled.
            let local = UserDefaults.standard
            if group.string(forKey: Self.avatarKey) == nil, let code = local.string(forKey: Self.avatarKey) {
                group.set(code, forKey: Self.avatarKey)
                if group.string(forKey: Self.nameKey) == nil, let n = local.string(forKey: Self.nameKey) { group.set(n, forKey: Self.nameKey) }
            }
            self.init(defaults: group)
        } else {
            self.init(defaults: .standard)
        }
        #if DEBUG
        // Lab / screenshots: `-avatarCode v1.bg5…` and `-avatarName Dana` set the profile for this launch.
        let d = UserDefaults.standard
        // (Written straight to the store: no change notification while `shared` is still initializing.)
        if let forced = d.string(forKey: "avatarCode") {
            defaults.set(AvatarParts(code: forced)?.code, forKey: Self.avatarKey)
            if let n = d.string(forKey: "avatarName") { defaults.set(PlayerProfile.sanitizedName(n), forKey: Self.nameKey) }
        }
        #endif
    }

    /// My avatar (nil = never made one).
    public var avatar: AvatarParts? {
        get { defaults.string(forKey: Self.avatarKey).flatMap(AvatarParts.init(code:)) }
        set {
            defaults.set(newValue?.code, forKey: Self.avatarKey)
            notify()
        }
    }

    /// My short display name (nil = none; sanitized, at most `PlayerProfile.maxNameLength` characters).
    public var displayName: String? {
        get { PlayerProfile.sanitizedName(defaults.string(forKey: Self.nameKey)) }
        set {
            defaults.set(PlayerProfile.sanitizedName(newValue), forKey: Self.nameKey)
            notify()
        }
    }

    public var profile: PlayerProfile { PlayerProfile(avatar: avatar, name: displayName) }

    /// What we write into our seat of every match we send ("" = nothing to share).
    public var wireProfile: String { profile.wire }

    /// Saves both at once (one notification).
    public func save(avatar: AvatarParts?, name: String?) {
        defaults.set(avatar?.code, forKey: Self.avatarKey)
        defaults.set(PlayerProfile.sanitizedName(name), forKey: Self.nameKey)
        notify()
    }

    /// The other process (home-screen app / Messages) may have saved a new profile: tell observers to re-read it.
    /// Call when the app or extension becomes active.
    public func reloadFromStore() { notify() }

    private func notify() {
        if Thread.isMainThread {
            NotificationCenter.default.post(name: Self.didChange, object: self)
        } else {
            DispatchQueue.main.async { NotificationCenter.default.post(name: Self.didChange, object: self) }
        }
    }
}
