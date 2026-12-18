import UIKit

// Chrome shared by every game, in both looks: "Dusk & calm" (dark glass, DESIGN.md §4–5) and "Daylight"
// (light glass, ink text, §8). Frosted glass, hairlines, SF Pro, springy motion.

extension Theme {
    /// The tuned Dusk value in Dusk, the Daylight value in Daylight (keeps Dusk exactly as designed).
    static func pick<T>(_ dusk: T, _ day: T) -> T { isDay ? day : dusk }
}

/// Frosted-glass surface (theme material + hairline + continuous corners). Put content in `content`.
/// Dusk = ultra-thin dark material + ink tint; Daylight = thin light material + white tint.
public final class GlassView: UIView {
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: Theme.P.blur))
    private let tint = UIView()
    private var isLight = Theme.isDay
    /// Add subviews here.
    public var content: UIView { blur.contentView }

    public var cornerRadius: CGFloat = 22 { didSet { applyCorners() } }
    /// Capsule = radius follows half the height.
    public var isCapsule = false { didSet { setNeedsLayout() } }
    public var hairline: UIColor = Theme.P.cardEdge { didSet { layer.borderColor = hairline.cgColor } }
    /// Extra tint over the blur so text stays readable over busy art (ink in Dusk, white in Daylight).
    public var tintAlpha: CGFloat = 0.28 { didSet { applyTint() } }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        blur.frame = bounds
        blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        blur.clipsToBounds = true
        addSubview(blur)
        tint.frame = bounds
        tint.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tint.isUserInteractionEnabled = false
        blur.contentView.addSubview(tint)
        applyTint()
        layer.borderWidth = 0.75
        layer.borderColor = hairline.cgColor
        applyCorners()
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Re-read the current theme (material, tint, default hairline).
    public func restyle() {
        isLight = Theme.isDay
        blur.effect = UIBlurEffect(style: Theme.P.blur)
        hairline = Theme.P.cardEdge
        applyTint()
    }

    private func applyTint() {
        tint.backgroundColor = isLight ? UIColor(white: 1, alpha: min(0.85, tintAlpha + 0.25))
                                       : Theme.Dusk.ink.withAlphaComponent(tintAlpha)
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        if isCapsule, abs(cornerRadius - bounds.height / 2) > 0.1 { cornerRadius = bounds.height / 2 }
    }

    private func applyCorners() {
        layer.cornerRadius = cornerRadius
        layer.cornerCurve = .continuous
        blur.layer.cornerRadius = cornerRadius
        blur.layer.cornerCurve = .continuous
    }
}

/// Sun / moon switch (top right of the game picker). Glass capsule, sliding thumb with a spring.
/// Tapping sets `Theme.mode` (persisted) inside a quick window cross-fade; every picker screen observes
/// `Theme.didChange` and re-renders.
public final class ThemeToggle: UIControl {
    public static let size = CGSize(width: 68, height: 34)
    private let glass = GlassView()
    private let thumb = UIView()
    private let sun = UIImageView()
    private let moon = UIImageView()
    private var shownDay = Theme.isDay
    private var observer: NSObjectProtocol?

    public override init(frame: CGRect) {
        super.init(frame: CGRect(origin: frame.origin, size: Self.size))
        glass.isCapsule = true
        glass.tintAlpha = 0.18
        glass.isUserInteractionEnabled = false
        glass.frame = bounds
        glass.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(glass)
        thumb.isUserInteractionEnabled = false
        thumb.layer.shadowColor = UIColor.black.cgColor
        thumb.layer.shadowOffset = CGSize(width: 0, height: 1)
        thumb.layer.shadowRadius = 3
        addSubview(thumb)
        for (iv, symbol) in [(sun, "sun.max.fill"), (moon, "moon.fill")] {
            iv.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
            iv.contentMode = .center
            iv.isUserInteractionEnabled = false
            addSubview(iv)
        }
        addTarget(self, action: #selector(tapped), for: .touchUpInside)
        observer = NotificationCenter.default.addObserver(forName: Theme.didChange, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            self.shownDay = Theme.isDay
            self.glass.restyle()
            self.applyColors()
            self.setNeedsLayout()
        }
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityLabel = "Look"
        glass.restyle()
        applyColors()
    }

    public convenience init() { self.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    public override var intrinsicContentSize: CGSize { Self.size }

    private var slots: (CGRect, CGRect) {
        let inset: CGFloat = 3, d = bounds.height - inset * 2
        return (CGRect(x: inset, y: inset, width: d, height: d), CGRect(x: bounds.width - inset - d, y: inset, width: d, height: d))
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        let (l, r) = slots
        sun.frame = l
        moon.frame = r
        thumb.bounds = CGRect(origin: .zero, size: l.size)
        thumb.center = shownDay ? CGPoint(x: l.midX, y: l.midY) : CGPoint(x: r.midX, y: r.midY)
        thumb.layer.cornerRadius = l.height / 2
    }

    private func applyColors() {
        let day = shownDay
        thumb.backgroundColor = day ? .white : UIColor(white: 1, alpha: 0.2)
        thumb.layer.shadowOpacity = day ? 0.12 : 0
        sun.tintColor = day ? Theme.Day.gold.shade(-0.08) : UIColor(white: 1, alpha: 0.45)
        moon.tintColor = day ? Theme.Day.ink.withAlphaComponent(0.35) : .white
        glass.hairline = day ? UIColor(white: 0, alpha: 0.08) : UIColor(white: 1, alpha: 0.14)
        accessibilityValue = day ? "Daylight" : "Dusk"
    }

    @objc private func tapped() {
        let day = !shownDay
        shownDay = day
        Haptics.impact(.light)
        let (l, r) = slots
        UIMotion.spring(0.5, damping: 0.7, velocity: 0.4, {
            self.thumb.center = day ? CGPoint(x: l.midX, y: l.midY) : CGPoint(x: r.midX, y: r.midY)
        })
        UIView.animate(withDuration: 0.2) { self.applyColors() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            let mode: ThemeMode = day ? .daylight : .dusk
            guard let window = self?.window else { Theme.mode = mode; return }
            UIView.transition(with: window, duration: 0.35, options: [.transitionCrossDissolve, .allowUserInteraction],
                              animations: { Theme.mode = mode; window.layoutIfNeeded() })
        }
    }
}

/// UIKit spring helpers matching `Motion` (DESIGN.md §5).
enum UIMotion {
    static func spring(_ duration: TimeInterval = 0.5, delay: TimeInterval = 0, damping: CGFloat = 0.85,
                       velocity: CGFloat = 0.3, _ animations: @escaping () -> Void, completion: ((Bool) -> Void)? = nil) {
        UIView.animate(withDuration: duration, delay: delay, usingSpringWithDamping: damping, initialSpringVelocity: velocity,
                       options: [.allowUserInteraction, .beginFromCurrentState], animations: animations, completion: completion)
    }

    /// Entrance: fade + scale 0.96 -> 1 + a small rise.
    static func enter(_ v: UIView, rise: CGFloat = 10, scale: CGFloat = 0.96, delay: TimeInterval = 0) {
        v.alpha = 0
        v.transform = CGAffineTransform(translationX: 0, y: rise).scaledBy(x: scale, y: scale)
        spring(0.55, delay: delay, { v.alpha = 1; v.transform = .identity })
    }

    /// Exit: fade + scale to 0.98 (0.2 s).
    static func exit(_ v: UIView, completion: (() -> Void)? = nil) {
        UIView.animate(withDuration: 0.2, delay: 0, options: [.beginFromCurrentState, .curveEaseIn], animations: {
            v.alpha = 0
            v.transform = CGAffineTransform(scaleX: 0.98, y: 0.98)
        }, completion: { _ in completion?() })
    }

    /// Small burst of palette dots flying out of `point` (in `view`'s coordinates) — wins and big moments.
    static func burst(in view: UIView, at point: CGPoint, colors: [UIColor], count: Int = 22, radius: CGFloat = 90) {
        for i in 0..<count {
            let s = CGFloat.random(in: 3...5.5)
            let dot = UIView(frame: CGRect(x: point.x - s / 2, y: point.y - s / 2, width: s, height: s))
            dot.backgroundColor = colors[i % colors.count]
            dot.layer.cornerRadius = s / 2
            dot.isUserInteractionEnabled = false
            view.addSubview(dot)
            let a = CGFloat(i) / CGFloat(count) * 2 * .pi + CGFloat.random(in: -0.25...0.25)
            let d = radius * CGFloat.random(in: 0.5...1)
            UIView.animate(withDuration: 0.85, delay: 0, options: [.curveEaseOut], animations: {
                dot.center = CGPoint(x: point.x + cos(a) * d, y: point.y + sin(a) * d * 0.7)
                dot.transform = CGAffineTransform(scaleX: 0.4, y: 0.4)
            })
            UIView.animate(withDuration: 0.5, delay: 0.35, options: [.curveEaseIn], animations: { dot.alpha = 0 },
                           completion: { _ in dot.removeFromSuperview() })
        }
    }
}

/// Compact score bar shared by every game: an avatar circle per player at the left / right edges (the player's
/// avatar inside a seat-colored ring, or seat-tinted glass + initial when they have none) with the score in bold monospaced digits under it, a tracked-caps status
/// line centered in the free middle, and an optional warning badge under the bar.
final class ScoreHUDView: UIView {
    private var circles: [PlayerCircle] = []
    private let status = UILabel()
    private let badge = WarningBadge()
    private var badgeTop: NSLayoutConstraint!

    static let circleSize: CGFloat = 50
    /// Width of a player's column (circle + score/detail underneath, wider than the circle so "Solids" fits).
    static let column: CGFloat = 76
    static let edge: CGFloat = 8
    static let top: CGFloat = 2
    /// Circle + score + detail line.
    static let barHeight: CGFloat = top + circleSize + 32

    /// Hides the circles + status (`GameStage.hidesHUD`); the warning badge then moves up to the top.
    var barHidden = false {
        didSet {
            guard barHidden != oldValue else { return }
            circles.forEach { $0.isHidden = barHidden }
            status.isHidden = barHidden
            relayoutBadge()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        status.textAlignment = .center
        status.numberOfLines = 2
        status.adjustsFontSizeToFitWidth = true
        status.minimumScaleFactor = 0.75
        addSubview(status)

        badge.isHidden = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(badge)
        badgeTop = badge.topAnchor.constraint(equalTo: topAnchor, constant: Self.barHeight + 4)
        NSLayoutConstraint.activate([
            badgeTop,
            badge.centerXAnchor.constraint(equalTo: centerXAnchor),
            badge.heightAnchor.constraint(equalToConstant: 26),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Height the HUD covers (for the stage's playArea).
    var coveredHeight: CGFloat { (barHidden ? 0 : Self.barHeight) + (badge.isHidden ? 0 : (barHidden ? 38 : 34)) }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: coveredHeight) }

    /// Free middle of the bar (HUD coordinates) between the avatar columns, for a game's own hero element
    /// (`GameStage.hudCenterSlot`). Empty when the bar is hidden.
    var centerSlot: CGRect {
        guard !barHidden, bounds.width > 0 else { return .zero }
        let cols = CGFloat(max(1, (circles.count + 1) / 2))
        let side = Self.edge + cols * Self.column + (cols - 1) * 4 + 6
        let r = CGRect(x: side, y: Self.top, width: bounds.width - side * 2, height: Self.barHeight - Self.top * 2)
        return r.width > 24 ? r : .zero
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        for (seat, c) in circles.enumerated() {
            let col = CGFloat(seat / 2) * (Self.column + 4)
            let x = seat % 2 == 0 ? Self.edge + col : w - Self.edge - Self.column - col
            c.frame = CGRect(x: x, y: Self.top, width: Self.column, height: Self.barHeight - Self.top)
        }
        let slot = centerSlot
        status.frame = CGRect(x: slot.minX, y: Self.top + Self.circleSize / 2 - 16, width: max(0, slot.width), height: 32)
    }

    /// Diameter of the avatar image inside a circle (a small gap separates it from the seat ring).
    static var avatarDiameter: CGFloat { circleSize - PlayerCircle.avatarInset * 2 }

    /// Tapping MY circle (the local seat) calls this: the host opens the sound / haptics quick settings under it.
    var onLocalAvatarTap: (() -> Void)?
    private var localSeat: Seat?

    /// `avatars[seat]`: the player's circular avatar (`avatarDiameter` wide), nil = show the initial.
    func configure(names: [String], localSeat: Seat?, avatars: [UIImage?] = []) {
        circles.forEach { $0.removeFromSuperview() }
        self.localSeat = localSeat
        circles = names.enumerated().map { seat, name in
            let c = PlayerCircle(color: Theme.seatColor(seat), name: name, avatar: seat < avatars.count ? avatars[seat] : nil)
            c.isHidden = barHidden
            if seat == localSeat {
                c.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(localTapped)))
                c.isAccessibilityElement = true
                c.accessibilityTraits = .button
                c.accessibilityLabel = name
                c.accessibilityHint = "Opens music, sound effects and haptics"
            }
            addSubview(c)
            return c
        }
        setNeedsLayout()
    }

    /// My circle's frame (HUD coordinates), nil when spectating or the bar is hidden.
    var localCircleFrame: CGRect? {
        guard !barHidden, let s = localSeat, s >= 0, s < circles.count else { return nil }
        return circles[s].frame
    }

    @objc private func localTapped() {
        // A quick dim-and-back (not a scale: the HUD lays its circles out by frame).
        localCircleView?.alpha = 0.6
        UIView.animate(withDuration: 0.3, delay: 0, options: [.allowUserInteraction], animations: { self.localCircleView?.alpha = 1 })
        onLocalAvatarTap?()
    }

    private var localCircleView: UIView? {
        guard let s = localSeat, s >= 0, s < circles.count else { return nil }
        return circles[s]
    }

    func update(_ board: Scoreboard, active: Seat?) {
        for (seat, c) in circles.enumerated() {
            let line = seat < board.lines.count ? board.lines[seat] : Scoreboard.Line(score: "")
            c.set(score: line.score, detail: line.detail, active: seat == active)
        }
        let text = board.status ?? ""
        if status.attributedText?.string != text.uppercased() {
            status.attributedText = Theme.label(text, size: 11, color: Theme.pick(UIColor(white: 1, alpha: 0.62), Theme.P.textDim))
            status.textAlignment = .center
        }
    }

    func showWarning(_ text: String?) {
        badge.text = text
        badge.isHidden = text == nil
        relayoutBadge()
    }

    private func relayoutBadge() {
        badgeTop.constant = barHidden ? 6 : Self.barHeight + 4
        invalidateIntrinsicContentSize()
        setNeedsLayout()
        superview?.setNeedsLayout()
    }
}

/// Rose-accented glass pill ("Friend's device looks modified").
private final class WarningBadge: UIView {
    private let glass = GlassView()
    private let icon = UIImageView()
    private let label = UILabel()

    var text: String? {
        get { label.text }
        set { label.text = newValue }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        glass.isCapsule = true
        glass.hairline = Theme.P.rose.withAlphaComponent(0.45)
        glass.tintAlpha = 0.35
        icon.image = UIImage(systemName: "exclamationmark.triangle.fill",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        icon.tintColor = Theme.P.rose
        label.font = Theme.pro(12, .semibold)
        label.textColor = Theme.pick(UIColor(white: 1, alpha: 0.9), Theme.Day.ink.withAlphaComponent(0.85))
        let stack = UIStackView(arrangedSubviews: [icon, label])
        stack.spacing = 6
        stack.alignment = .center
        for v in [glass, stack] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(glass)
        glass.content.addSubview(stack)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.leadingAnchor.constraint(equalTo: glass.content.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: glass.content.trailingAnchor, constant: -14),
            stack.centerYAnchor.constraint(equalTo: glass.content.centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// One player: a ~50 pt avatar circle with the score in bold monospaced digits under it (auto-shrinks: "301",
/// "Solids", "6 cups") and a small detail line. The circle shows the player's avatar inset inside a seat-colored ring
/// (Game Room profile), or seat-tinted glass + a bold initial when they have none.
/// The active player's ring glows gently — no big scaling.
final class PlayerCircle: UIView {
    /// Gap between the ring and the avatar image.
    static let avatarInset: CGFloat = 3.5
    private let disc = GlassView()
    private let fill = UIView()
    private let ring = CAShapeLayer()
    private let initial = UILabel()
    private let avatarView = UIImageView()
    private let score = UILabel()
    private let detail = UILabel()
    private let color: UIColor
    private let name: String
    private var isActive: Bool?

    private var hasAvatar: Bool { avatarView.image != nil }

    init(color: UIColor, name: String, avatar: UIImage? = nil) {
        self.color = color
        self.name = name
        super.init(frame: .zero)
        let day = Theme.isDay
        disc.hairline = .clear
        disc.tintAlpha = 0.22
        disc.isUserInteractionEnabled = false
        addSubview(disc)
        fill.isUserInteractionEnabled = false
        fill.frame = disc.bounds
        fill.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        disc.content.addSubview(fill)
        ring.fillColor = nil
        ring.strokeColor = color.withAlphaComponent(0.6).cgColor
        ring.lineWidth = 1.5
        ring.shadowColor = color.cgColor
        ring.shadowOffset = .zero
        ring.shadowRadius = 7
        ring.shadowOpacity = 0
        layer.addSublayer(ring)

        initial.text = Self.initial(of: name)
        initial.font = Theme.pro(20, .bold)
        initial.textColor = day ? color.shade(-0.12) : color.shade(0.35)
        initial.textAlignment = .center
        initial.adjustsFontSizeToFitWidth = true
        initial.minimumScaleFactor = 0.7
        addSubview(initial)

        avatarView.image = avatar
        avatarView.contentMode = .scaleAspectFill
        avatarView.clipsToBounds = true
        avatarView.isUserInteractionEnabled = false
        avatarView.isHidden = avatar == nil
        initial.isHidden = avatar != nil
        addSubview(avatarView)

        score.font = Theme.digits(19, .bold)
        score.textColor = Theme.P.text
        score.textAlignment = .center
        score.adjustsFontSizeToFitWidth = true
        score.minimumScaleFactor = 0.45
        detail.font = Theme.digits(10, .medium)
        detail.textColor = Theme.pick(UIColor(white: 1, alpha: 0.5), Theme.P.textFaint)
        detail.textAlignment = .center
        detail.adjustsFontSizeToFitWidth = true
        detail.minimumScaleFactor = 0.6
        for l in [score, detail] {
            if !day {
                l.layer.shadowColor = UIColor.black.cgColor
                l.layer.shadowOpacity = 0.3
                l.layer.shadowRadius = 2
                l.layer.shadowOffset = CGSize(width: 0, height: 1)
            }
            addSubview(l)
        }
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError() }

    /// "Player 2" -> "2", "You" -> "Y".
    static func initial(of name: String) -> String {
        let words = name.split(separator: " ")
        if words.count > 1, let last = words.last, last.allSatisfy(\.isNumber) { return String(last.prefix(2)) }
        return String(name.prefix(1)).uppercased()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let d = ScoreHUDView.circleSize
        let c = CGRect(x: (bounds.width - d) / 2, y: 0, width: d, height: d)
        disc.frame = c
        disc.cornerRadius = d / 2
        initial.frame = c.insetBy(dx: 6, dy: 6)
        avatarView.frame = c.insetBy(dx: Self.avatarInset, dy: Self.avatarInset)
        avatarView.layer.cornerRadius = avatarView.bounds.width / 2
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = bounds
        ring.path = UIBezierPath(ovalIn: c.insetBy(dx: 0.75, dy: 0.75)).cgPath
        CATransaction.commit()
        score.frame = CGRect(x: 0, y: c.maxY + 1, width: bounds.width, height: 21)
        detail.frame = CGRect(x: 2, y: score.frame.maxY - 1, width: bounds.width - 4, height: 12)
    }

    func set(score text: String, detail d: String?, active: Bool) {
        if score.text != text {
            let changed = !(score.text ?? "").isEmpty
            score.text = text
            if changed {
                // Gentle pop on a score change.
                score.transform = CGAffineTransform(scaleX: 1.14, y: 1.14)
                UIMotion.spring(0.5, damping: 0.6, { self.score.transform = .identity })
            }
        }
        detail.text = d
        detail.isHidden = (d ?? "").isEmpty
        accessibilityLabel = "\(name), \(text)\(d.map { ", \($0)" } ?? "")\(active ? ", playing" : "")"
        guard active != isActive else { return }
        isActive = active
        let day = Theme.isDay
        UIView.animate(withDuration: 0.3) {
            self.fill.backgroundColor = self.color.withAlphaComponent(active ? (day ? 0.24 : 0.28) : (day ? 0.12 : 0.14))
            self.initial.alpha = active ? 1 : 0.78
            self.avatarView.alpha = active ? 1 : (day ? 0.9 : 0.84)
        }
        ring.strokeColor = color.withAlphaComponent(active ? 1 : (day ? 0.5 : 0.55)).cgColor
        ring.lineWidth = active ? 2.25 : 1.5
        let glow = CABasicAnimation(keyPath: "shadowOpacity")
        glow.fromValue = ring.presentation()?.shadowOpacity ?? ring.shadowOpacity
        glow.toValue = active ? (day ? 0.6 : 0.9) : 0
        glow.duration = 0.35
        ring.shadowOpacity = active ? (day ? 0.6 : 0.9) : 0
        ring.add(glow, forKey: "glow")
        if active {
            // Slow, gentle breathing of the glow.
            let pulse = CABasicAnimation(keyPath: "shadowRadius")
            pulse.fromValue = 5
            pulse.toValue = 10
            pulse.duration = 1.4
            pulse.autoreverses = true
            pulse.repeatCount = .infinity
            pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            ring.add(pulse, forKey: "pulse")
        } else {
            ring.removeAnimation(forKey: "pulse")
        }
    }
}

/// Bottom glass card with a tracked-caps eyebrow, title, subtitle and up to two buttons
/// ("Send", "Rematch", "Close"...). Result styles: win = gold accent, lose = calm, warning = rose accent.
final class ActionPanel: UIView {
    enum Style { case normal, win, lose, warning }

    private let glass = GlassView()
    private let accent = CAGradientLayer()
    private let eyebrow = UILabel()
    private let title = UILabel()
    private let subtitle = UILabel()
    private let buttons = UIStackView()
    private var actions: [() -> Void] = []
    private(set) var style: Style = .normal

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = Theme.pick(0.28, 0.1)
        layer.shadowRadius = 24
        layer.shadowOffset = CGSize(width: 0, height: 10)

        glass.cornerRadius = 28
        glass.tintAlpha = 0.42
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        accent.type = .radial
        accent.startPoint = CGPoint(x: 0.5, y: 0)
        accent.endPoint = CGPoint(x: 1.05, y: 1.1)
        accent.opacity = 0
        glass.content.layer.addSublayer(accent)

        eyebrow.textAlignment = .center
        title.font = Theme.pro(22, .bold)
        title.textColor = Theme.P.text
        title.textAlignment = .center
        title.numberOfLines = 2
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.7
        subtitle.font = Theme.pro(15, .regular)
        subtitle.textColor = Theme.pick(UIColor(white: 1, alpha: 0.7), Theme.P.textDim)
        subtitle.textAlignment = .center
        subtitle.numberOfLines = 2
        buttons.axis = .horizontal
        buttons.spacing = 10
        buttons.distribution = .fillEqually

        let texts = UIStackView(arrangedSubviews: [eyebrow, title, subtitle])
        texts.axis = .vertical
        texts.spacing = 4
        texts.setCustomSpacing(6, after: eyebrow)
        for v in [texts, buttons] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; glass.content.addSubview(v) }
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            texts.topAnchor.constraint(equalTo: glass.content.topAnchor, constant: 18),
            texts.leadingAnchor.constraint(equalTo: glass.content.leadingAnchor, constant: 22),
            texts.trailingAnchor.constraint(equalTo: glass.content.trailingAnchor, constant: -22),
            buttons.topAnchor.constraint(equalTo: texts.bottomAnchor, constant: 16),
            buttons.leadingAnchor.constraint(equalTo: glass.content.leadingAnchor, constant: 14),
            buttons.trailingAnchor.constraint(equalTo: glass.content.trailingAnchor, constant: -14),
            buttons.heightAnchor.constraint(equalToConstant: 52),
            buttons.bottomAnchor.constraint(equalTo: glass.content.bottomAnchor, constant: -14),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        accent.frame = CGRect(x: 0, y: 0, width: bounds.width, height: min(bounds.height, 150))
        CATransaction.commit()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 28).cgPath
    }

    /// `scores` (optional) replaces the subtitle with a seat-colored score line: "● Player 1  9   ● Player 2  7".
    func configure(title t: String, subtitle s: String?, style: Style, eyebrow e: String? = nil,
                   scores: [ScoreItem]? = nil,
                   primary: (String, () -> Void)?, secondary: (String, () -> Void)? = nil) {
        self.style = style
        title.text = t
        if let scores, !scores.isEmpty {
            subtitle.attributedText = Self.scoreLine(scores)
            subtitle.isHidden = false
        } else {
            subtitle.attributedText = nil
            subtitle.font = Theme.pro(15, .regular)
            subtitle.textColor = Theme.pick(UIColor(white: 1, alpha: 0.7), Theme.P.textDim)
            subtitle.text = s
            subtitle.isHidden = (s ?? "").isEmpty
        }
        let spoken = scores.map { $0.map { "\($0.name) \($0.score)" }.joined(separator: ", ") } ?? s
        let accentColor: UIColor? = {
            switch style {
            case .win: return Theme.P.gold
            case .warning: return Theme.P.rose
            case .normal, .lose: return nil
            }
        }()
        let eyebrowColor = Theme.isDay
            ? (accentColor?.shade(-0.18) ?? Theme.Day.ink.withAlphaComponent(style == .lose ? 0.4 : 0.5))
            : (accentColor ?? UIColor(white: 1, alpha: style == .lose ? 0.45 : 0.55))
        eyebrow.attributedText = e.map { Theme.label($0, size: 11, color: eyebrowColor) }
        eyebrow.isHidden = e == nil
        glass.hairline = accentColor?.withAlphaComponent(Theme.pick(0.38, 0.45)) ?? Theme.pick(UIColor(white: 1, alpha: 0.13), Theme.P.cardEdge)
        if let c = accentColor {
            accent.colors = [c.withAlphaComponent(0.26).cgColor, c.withAlphaComponent(0.08).cgColor, c.withAlphaComponent(0).cgColor]
            accent.locations = [0, 0.45, 1]
            accent.opacity = 1
        } else {
            accent.opacity = 0
        }
        buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        actions = []
        if let secondary { addButton(secondary.0, filled: false, action: secondary.1) }
        if let primary { addButton(primary.0, filled: true, action: primary.1) }
        buttons.isHidden = actions.isEmpty
        accessibilityLabel = [e, t, spoken].compactMap { $0 }.joined(separator: ", ")
    }

    struct ScoreItem { let name: String; let score: String; let color: UIColor }

    /// Seat dot + name (70%) + bold monospaced score per player, evenly spaced.
    static func scoreLine(_ items: [ScoreItem]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (i, it) in items.enumerated() {
            if i > 0 { out.append(NSAttributedString(string: "      ", attributes: [.font: Theme.pro(15, .regular)])) }
            out.append(NSAttributedString(string: "\u{25CF} ", attributes: [
                .font: Theme.pro(9, .regular), .foregroundColor: it.color, .baselineOffset: 2.5,
            ]))
            out.append(NSAttributedString(string: it.name + "  ", attributes: [
                .font: Theme.pro(15, .regular), .foregroundColor: Theme.pick(UIColor(white: 1, alpha: 0.7), Theme.P.textDim),
            ]))
            out.append(NSAttributedString(string: it.score, attributes: [
                .font: Theme.digits(15, .semibold), .foregroundColor: Theme.P.text,
            ]))
        }
        let p = NSMutableParagraphStyle()
        p.alignment = .center
        p.lineBreakMode = .byTruncatingTail
        out.addAttribute(.paragraphStyle, value: p, range: NSRange(location: 0, length: out.length))
        return out
    }

    /// A small gold burst above the title (wins).
    func celebrate() {
        let p = CGPoint(x: bounds.midX, y: 34)
        UIMotion.burst(in: self, at: p, colors: [Theme.P.gold, Theme.pick(Theme.Dusk.glow, Theme.Day.sky), Theme.P.coral, Theme.P.mint],
                       count: 26, radius: 110)
    }

    private func addButton(_ text: String, filled: Bool, action: @escaping () -> Void) {
        let b = PillButton(title: text, filled: filled)
        b.tag = actions.count
        actions.append(action)
        b.addTarget(self, action: #selector(tapped(_:)), for: .touchUpInside)
        buttons.addArrangedSubview(b)
    }

    @objc private func tapped(_ sender: UIButton) {
        Haptics.impact(.medium)
        actions[sender.tag]()
    }
}

/// Game Room's button. Primary (`filled`) = solid pill (white + ink text in Dusk, ink + white text in Daylight);
/// secondary = glass pill (dark glass in Dusk, light glass in Daylight).
/// Pass `color` for a tinted filled pill (text picks ink or white for contrast).
public final class PillButton: UIButton {
    private let filled: Bool
    private var glass: GlassView?

    public init(title: String, filled: Bool = true, color: UIColor? = nil) {
        self.filled = filled
        super.init(frame: .zero)
        setTitle(title, for: .normal)
        titleLabel?.font = Theme.pro(17, .semibold)
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = 0.6
        titleLabel?.lineBreakMode = .byTruncatingTail
        layer.cornerCurve = .continuous
        if filled {
            let fill = color ?? Theme.P.primary
            backgroundColor = fill
            setTitleColor(Self.isLight(fill) ? Theme.Dusk.ink : .white, for: .normal)
        } else {
            let g = GlassView()
            g.isCapsule = true
            g.tintAlpha = 0.1
            g.hairline = Theme.pick(UIColor(white: 1, alpha: 0.16), UIColor(white: 0, alpha: 0.08))
            g.isUserInteractionEnabled = false
            g.frame = bounds
            g.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            g.content.backgroundColor = Theme.pick(UIColor(white: 1, alpha: 0.08), UIColor(white: 1, alpha: 0.3))
            insertSubview(g, at: 0)
            glass = g
            setTitleColor(Theme.P.text, for: .normal)
        }
        contentEdgeInsets = UIEdgeInsets(top: 0, left: 18, bottom: 0, right: 18)
    }

    required init?(coder: NSCoder) { fatalError() }

    public override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        if let g = glass { sendSubviewToBack(g) }
    }

    static func isLight(_ c: UIColor) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.6
    }

    public override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            let down = isHighlighted
            UIMotion.spring(down ? 0.25 : 0.45, damping: down ? 1 : 0.6, {
                self.transform = down ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
                self.alpha = down ? 0.88 : 1
            })
        }
    }
}

/// "Player 2's turn" glass pill with a Skip button, shown while a replay runs.
final class ReplayBanner: UIView {
    private let glass = GlassView()
    private let dot = UIView()
    private let label = UILabel()
    private let divider = UIView()
    let skip = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        glass.isCapsule = true
        glass.tintAlpha = 0.35
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        dot.backgroundColor = Theme.pick(Theme.Dusk.glow, Theme.Day.gold)
        dot.layer.cornerRadius = 3.5
        label.font = Theme.pro(14, .semibold)
        label.textColor = Theme.P.text
        divider.backgroundColor = Theme.pick(UIColor(white: 1, alpha: 0.16), UIColor(white: 0, alpha: 0.1))
        var cfg = UIButton.Configuration.plain()
        cfg.attributedTitle = AttributedString("Skip", attributes: AttributeContainer([.font: Theme.pro(14, .semibold)]))
        cfg.image = UIImage(systemName: "forward.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold))
        cfg.imagePlacement = .trailing
        cfg.imagePadding = 5
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 2)
        cfg.baseForegroundColor = Theme.pick(UIColor(white: 1, alpha: 0.75), Theme.P.textDim)
        skip.configuration = cfg
        let stack = UIStackView(arrangedSubviews: [dot, label, divider, skip])
        stack.spacing = 10
        stack.alignment = .center
        stack.setCustomSpacing(8, after: dot)
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.content.addSubview(stack)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            dot.widthAnchor.constraint(equalToConstant: 7), dot.heightAnchor.constraint(equalToConstant: 7),
            divider.widthAnchor.constraint(equalToConstant: 0.75), divider.heightAnchor.constraint(equalToConstant: 18),
            stack.leadingAnchor.constraint(equalTo: glass.content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: glass.content.trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: glass.content.centerYAnchor),
            heightAnchor.constraint(equalToConstant: 38),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func setText(_ text: String) { label.text = text }

    /// Seat color of the player whose turn is replaying.
    func setAccent(_ color: UIColor) { dot.backgroundColor = color }

    /// Gentle "live" pulse on the dot while visible.
    func startPulse() {
        dot.layer.removeAnimation(forKey: "pulse")
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = 1
        a.toValue = 0.35
        a.duration = 0.9
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        dot.layer.add(a, forKey: "pulse")
    }
}
