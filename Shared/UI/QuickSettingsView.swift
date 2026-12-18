import UIKit

/// The in-game quick settings: tap your own avatar and a small glass row of three round toggles springs open under
/// it — Music, Sound effects, Haptics. Colored = on, grey with a strike-through = off. Toggles apply at once and
/// persist for every game (`GameSound.musicEnabled` / `GameSound.effectsEnabled` / `Haptics.isEnabled`).
/// Present with `QuickSettings.toggle(in:below:)`; a tap anywhere outside closes it.
final class QuickSettingsView: UIView {
    enum Item: Int, CaseIterable { case music, effects, haptics }

    static let button: CGFloat = 44
    static let gap: CGFloat = 10
    static let pad: CGFloat = 7
    static var size: CGSize {
        let n = CGFloat(Item.allCases.count)
        return CGSize(width: pad * 2 + button * n + gap * (n - 1), height: pad * 2 + button)
    }

    private let glass = GlassView()
    private(set) var toggles: [QuickToggleButton] = []
    private var observer: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: CGRect(origin: frame.origin, size: Self.size))
        glass.isCapsule = true
        glass.tintAlpha = 0.32
        glass.frame = bounds
        glass.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(glass)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = Theme.isDay ? 0.1 : 0.25
        layer.shadowRadius = 12
        layer.shadowOffset = CGSize(width: 0, height: 4)
        for item in Item.allCases {
            let b = QuickToggleButton(item: item)
            b.frame = CGRect(x: Self.pad + CGFloat(item.rawValue) * (Self.button + Self.gap), y: Self.pad,
                             width: Self.button, height: Self.button)
            b.addTarget(self, action: #selector(tapped(_:)), for: .touchUpInside)
            addSubview(b)
            toggles.append(b)
        }
        refresh(animated: false)
        observer = NotificationCenter.default.addObserver(forName: GameSound.settingsDidChange, object: nil, queue: .main) { [weak self] _ in
            self?.refresh(animated: true)
        }
    }

    convenience init() { self.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    static func isOn(_ item: Item) -> Bool {
        switch item {
        case .music: return GameSound.musicEnabled
        case .effects: return GameSound.effectsEnabled
        case .haptics: return Haptics.isEnabled
        }
    }

    func refresh(animated: Bool) {
        for b in toggles { b.setOn(Self.isOn(b.item), animated: animated) }
    }

    /// Flips one setting (what a tap does).
    func toggle(_ item: Item) {
        let on = !Self.isOn(item)
        switch item {
        case .music:
            GameSound.musicEnabled = on
            Haptics.selection()
        case .effects:
            GameSound.effectsEnabled = on
            if on { GameSound.play(.select) }
            Haptics.selection()
        case .haptics:
            Haptics.isEnabled = on
            if on { Haptics.impact(.medium) }
        }
        refresh(animated: true)
    }

    @objc private func tapped(_ b: QuickToggleButton) { toggle(b.item) }
}

/// One round toggle: tinted circle + SF Symbol in the item's color when on; grey circle, grey symbol and a
/// strike-through when off. A small spring bounce on change.
final class QuickToggleButton: UIControl {
    let item: QuickSettingsView.Item
    private let disc = UIView()
    private let icon = UIImageView()
    private let strike = CAShapeLayer()
    private(set) var isOnState = true
    private var configured = false

    init(item: QuickSettingsView.Item) {
        self.item = item
        super.init(frame: .zero)
        disc.isUserInteractionEnabled = false
        disc.layer.borderWidth = 1
        addSubview(disc)
        icon.contentMode = .center
        icon.isUserInteractionEnabled = false
        addSubview(icon)
        strike.lineWidth = 2
        strike.lineCap = .round
        strike.fillColor = nil
        layer.addSublayer(strike)
        isAccessibilityElement = true
        accessibilityTraits = [.button]
    }

    required init?(coder: NSCoder) { fatalError() }

    var color: UIColor {
        switch item {
        case .music: return Theme.P.gold
        case .effects: return Theme.P.mint
        case .haptics: return Theme.P.sky
        }
    }

    var title: String {
        switch item {
        case .music: return "Music"
        case .effects: return "Sound effects"
        case .haptics: return "Haptics"
        }
    }

    /// Symbol name for a state ("music.note" has no slashed twin: it gets the drawn strike instead).
    func symbol(on: Bool) -> String {
        switch item {
        case .music: return "music.note"
        case .effects: return on ? "speaker.wave.2.fill" : "speaker.slash.fill"
        case .haptics: return on ? "iphone.radiowaves.left.and.right" : "iphone.slash"
        }
    }

    /// The drawn strike-through is visible (off, and the symbol has no slash of its own).
    var showsStrike: Bool { !isOnState && item == .music }

    override func layoutSubviews() {
        super.layoutSubviews()
        disc.frame = bounds
        disc.layer.cornerRadius = bounds.height / 2
        icon.frame = bounds
        let inset = bounds.width * 0.27
        let p = UIBezierPath()
        p.move(to: CGPoint(x: inset, y: inset))
        p.addLine(to: CGPoint(x: bounds.width - inset, y: bounds.height - inset))
        strike.path = p.cgPath
        strike.frame = bounds
    }

    func setOn(_ on: Bool, animated: Bool) {
        let changed = on != isOnState || !configured
        isOnState = on
        configured = true
        let day = Theme.isDay
        let c = color
        let iconColor = on ? (day ? c.shade(-0.18) : c) : Theme.P.textFaint
        let apply = {
            self.disc.backgroundColor = on ? c.withAlphaComponent(day ? 0.18 : 0.22)
                                           : (day ? UIColor(white: 0, alpha: 0.05) : UIColor(white: 1, alpha: 0.07))
            self.disc.layer.borderColor = (on ? c.withAlphaComponent(0.55) : Theme.P.textFaint.withAlphaComponent(0.35)).cgColor
            self.icon.tintColor = iconColor
        }
        let image = UIImage(systemName: symbol(on: on), withConfiguration: UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold))
        strike.strokeColor = Theme.P.textFaint.cgColor
        accessibilityLabel = title
        accessibilityValue = on ? "On" : "Off"
        guard animated, changed else {
            apply()
            icon.image = image
            strike.opacity = showsStrike ? 1 : 0
            return
        }
        UIView.transition(with: icon, duration: 0.18, options: [.transitionCrossDissolve, .allowUserInteraction],
                          animations: { self.icon.image = image })
        UIView.animate(withDuration: 0.2, animations: apply)
        strike.opacity = showsStrike ? 1 : 0
        transform = CGAffineTransform(scaleX: 0.86, y: 0.86)
        UIMotion.spring(0.45, damping: 0.55, velocity: 0.6, { self.transform = .identity })
    }

    override var isHighlighted: Bool {
        didSet { alpha = isHighlighted ? 0.75 : 1 }
    }
}

/// Full-container layer behind the row: a tap outside the row closes it.
final class QuickSettingsOverlay: UIView {
    let row = QuickSettingsView()
    var onClose: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        addSubview(row)
        let tap = UITapGestureRecognizer(target: self, action: #selector(outside(_:)))
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
        accessibilityViewIsModal = true
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func outside(_ g: UITapGestureRecognizer) {
        if !row.frame.contains(g.location(in: self)) { close() }
    }

    override func accessibilityPerformEscape() -> Bool { close(); return true }

    func close() {
        guard superview != nil, isUserInteractionEnabled else { return }
        isUserInteractionEnabled = false
        onClose?()
        UIMotion.exit(row) { [weak self] in self?.removeFromSuperview() }
    }
}

/// Presents the quick settings row in any container view (game hosts, party screens).
enum QuickSettings {
    /// The open overlay in `container`, if any.
    static func overlay(in container: UIView) -> QuickSettingsOverlay? {
        container.subviews.compactMap { $0 as? QuickSettingsOverlay }.first { $0.isUserInteractionEnabled }
    }

    /// Opens the row under `anchor` (a rect in `container` coordinates, e.g. your avatar) — or closes it if it's open.
    /// Left-aligned with the anchor when it's on the left half, right-aligned when on the right.
    @discardableResult
    static func toggle(in container: UIView, below anchor: CGRect) -> QuickSettingsOverlay? {
        if let open = overlay(in: container) { open.close(); return nil }
        let o = QuickSettingsOverlay(frame: container.bounds)
        o.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        let size = QuickSettingsView.size
        let leading = anchor.midX <= container.bounds.midX
        var x = leading ? anchor.minX - 2 : anchor.maxX - size.width + 2
        x = max(10, min(container.bounds.width - size.width - 10, x))
        var y = anchor.maxY + 6
        if y + size.height > container.bounds.height - 10 { y = max(10, anchor.minY - 6 - size.height) }   // no room below
        o.row.frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        container.addSubview(o)
        // Spring out of the avatar: fade + grow from its corner.
        let ax = leading ? 0 : size.width
        o.row.layer.anchorPoint = CGPoint(x: ax / size.width, y: 0)
        o.row.frame = CGRect(origin: CGPoint(x: x, y: y), size: size)
        o.row.alpha = 0
        o.row.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        UIMotion.spring(0.5, damping: 0.72, velocity: 0.5, { o.row.alpha = 1; o.row.transform = .identity })
        Haptics.selection()
        UIAccessibility.post(notification: .screenChanged, argument: o.row.toggles.first)
        return o
    }

    static func dismiss(in container: UIView) { overlay(in: container)?.close() }
}

/// A small avatar button (my face, or my initial) for screens without the shared score bar: opens the quick settings.
final class QuickSettingsAvatarButton: UIControl {
    static let size: CGFloat = 36
    private let disc = GlassView()
    private let ring = CAShapeLayer()
    private let imageView = UIImageView()
    private let initial = UILabel()

    init(avatar: UIImage?, name: String, color: UIColor) {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.size, height: Self.size))
        disc.frame = bounds
        disc.cornerRadius = Self.size / 2
        disc.hairline = .clear
        disc.tintAlpha = 0.25
        disc.isUserInteractionEnabled = false
        addSubview(disc)
        imageView.image = avatar
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.frame = bounds.insetBy(dx: 3, dy: 3)
        imageView.layer.cornerRadius = imageView.bounds.width / 2
        imageView.isHidden = avatar == nil
        imageView.isUserInteractionEnabled = false
        addSubview(imageView)
        initial.text = name.first.map { String($0).uppercased() } ?? "•"
        initial.font = Theme.pro(15, .bold)
        initial.textColor = Theme.isDay ? color.shade(-0.12) : color.shade(0.35)
        initial.textAlignment = .center
        initial.frame = bounds
        initial.isHidden = avatar != nil
        addSubview(initial)
        ring.path = UIBezierPath(ovalIn: bounds.insetBy(dx: 0.75, dy: 0.75)).cgPath
        ring.fillColor = nil
        ring.strokeColor = color.withAlphaComponent(0.6).cgColor
        ring.lineWidth = 1.5
        layer.addSublayer(ring)
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "Sound and haptics"
        accessibilityHint = "Turn music, sound effects or haptics on or off"
    }

    required init?(coder: NSCoder) { fatalError() }

    /// MY avatar (this phone's Game Room profile) that opens the quick settings by itself when tapped — drop it into
    /// any UIKit screen (party games' headers): `bar.addSubview(QuickSettingsAvatarButton.mine())`.
    static func mine(color: UIColor = Theme.P.coral) -> QuickSettingsAvatarButton {
        let wire = ProfileStore.shared.wireProfile
        let b = QuickSettingsAvatarButton(avatar: AvatarRenderer.image(code: wire, diameter: size - 6),
                                          name: PlayerProfile(wire: wire).name ?? "Me", color: color)
        b.addTarget(b, action: #selector(openFromSelf), for: .touchUpInside)
        return b
    }

    @objc private func openFromSelf() {
        var r: UIResponder? = self
        while let next = r?.next {
            if let vc = next as? UIViewController, let container = vc.view {
                QuickSettings.toggle(in: container, below: convert(bounds, to: container))
                return
            }
            r = next
        }
    }

    override var isHighlighted: Bool {
        didSet { UIMotion.spring(0.3, damping: 0.8, { self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity }) }
    }
}
