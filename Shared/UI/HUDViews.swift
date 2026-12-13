import UIKit

// "Dusk & calm" chrome shared by every game: frosted glass, hairlines, SF Pro, springy motion.
// See docs/DESIGN.md §4–5.

/// Frosted-glass surface (ultra-thin dark material + hairline + continuous corners). Put content in `content`.
public final class GlassView: UIView {
    private let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
    private let tint = UIView()
    /// Add subviews here.
    public var content: UIView { blur.contentView }

    public var cornerRadius: CGFloat = 22 { didSet { applyCorners() } }
    /// Capsule = radius follows half the height.
    public var isCapsule = false { didSet { setNeedsLayout() } }
    public var hairline: UIColor = UIColor(white: 1, alpha: 0.12) { didSet { layer.borderColor = hairline.cgColor } }
    /// Extra dark tint over the blur so text stays readable over bright art.
    public var tintAlpha: CGFloat = 0.28 { didSet { tint.backgroundColor = Theme.Dusk.ink.withAlphaComponent(tintAlpha) } }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        blur.frame = bounds
        blur.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        blur.clipsToBounds = true
        addSubview(blur)
        tint.frame = bounds
        tint.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tint.isUserInteractionEnabled = false
        tint.backgroundColor = Theme.Dusk.ink.withAlphaComponent(tintAlpha)
        blur.contentView.addSubview(tint)
        layer.borderWidth = 0.75
        layer.borderColor = hairline.cgColor
        applyCorners()
    }

    required init?(coder: NSCoder) { fatalError() }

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

/// Top bar: one glass chip per seat (avatar ring, name, score), a tracked-caps status line and an
/// optional warning badge. Shared by every game.
final class ScoreHUDView: UIView {
    private var chips: [PlayerChip] = []
    private let status = UILabel()
    private let badge = WarningBadge()
    private let row = UIStackView()

    static let chipHeight: CGFloat = 52

    override init(frame: CGRect) {
        super.init(frame: frame)
        row.axis = .horizontal
        row.distribution = .fillEqually
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        status.textAlignment = .center
        status.translatesAutoresizingMaskIntoConstraints = false
        addSubview(status)

        badge.isHidden = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(badge)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.heightAnchor.constraint(equalToConstant: Self.chipHeight),
            status.topAnchor.constraint(equalTo: row.bottomAnchor, constant: 9),
            status.centerXAnchor.constraint(equalTo: centerXAnchor),
            status.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 16),
            status.heightAnchor.constraint(equalToConstant: 15),
            badge.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 8),
            badge.centerXAnchor.constraint(equalTo: centerXAnchor),
            badge.heightAnchor.constraint(equalToConstant: 26),
            bottomAnchor.constraint(equalTo: status.bottomAnchor, constant: 6),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Height the HUD covers (for the stage's playArea).
    /// Free middle of the bar (HUD coordinates) between the two avatar circles, for a game's own hero element
    /// (`GameStage.hudCenterSlot`). The compact circle layout provides it; empty means "no free middle".
    var centerSlot: CGRect { .zero }

    var coveredHeight: CGFloat { 6 + Self.chipHeight + 9 + 15 + 10 + (badge.isHidden ? 0 : 34) }

    func configure(names: [String], localSeat: Seat?) {
        chips.forEach { $0.removeFromSuperview() }
        chips = names.enumerated().map { seat, name in
            let chip = PlayerChip(color: Theme.seatColor(seat), name: name, alignRight: seat % 2 == 1)
            row.addArrangedSubview(chip)
            return chip
        }
    }

    func update(_ board: Scoreboard, active: Seat?) {
        for (seat, chip) in chips.enumerated() {
            let line = seat < board.lines.count ? board.lines[seat] : Scoreboard.Line(score: "")
            chip.set(score: line.score, detail: line.detail, active: seat == active)
        }
        let text = board.status ?? ""
        if status.attributedText?.string != text.uppercased() {
            status.attributedText = Theme.label(text, size: 11, color: UIColor(white: 1, alpha: 0.62))
        }
    }

    func showWarning(_ text: String?) {
        badge.text = text
        badge.isHidden = text == nil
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
        glass.hairline = Theme.Dusk.rose.withAlphaComponent(0.45)
        glass.tintAlpha = 0.35
        icon.image = UIImage(systemName: "exclamationmark.triangle.fill",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
        icon.tintColor = Theme.Dusk.rose
        label.font = Theme.pro(12, .semibold)
        label.textColor = UIColor(white: 1, alpha: 0.9)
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

/// One player: glass chip, seat-colored avatar ring with an initial, name (70%), bold monospaced score.
/// The active player gets a thin glowing seat-colored ring — no big scaling.
private final class PlayerChip: UIView {
    private let glow = CALayer()
    private let glass = GlassView()
    private let avatar = UIView()
    private let initial = UILabel()
    private let name = UILabel()
    private let score = UILabel()
    private let detail = UILabel()
    private let color: UIColor
    private var isActive: Bool?

    init(color: UIColor, name text: String, alignRight: Bool) {
        self.color = color
        super.init(frame: .zero)
        glow.shadowColor = color.cgColor
        glow.shadowOpacity = 0
        glow.shadowRadius = 9
        glow.shadowOffset = .zero
        layer.addSublayer(glow)
        glass.cornerRadius = 20
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)

        avatar.backgroundColor = color.withAlphaComponent(0.16)
        avatar.layer.cornerRadius = 17
        avatar.layer.borderWidth = 1.5
        avatar.layer.borderColor = color.withAlphaComponent(0.85).cgColor
        initial.text = Self.initial(of: text)
        initial.font = Theme.pro(15, .semibold)
        initial.textColor = color.shade(0.35)
        initial.textAlignment = .center

        name.text = text
        name.font = Theme.pro(12, .semibold)
        name.textColor = UIColor(white: 1, alpha: 0.7)
        score.font = Theme.digits(21, .bold)
        score.textColor = .white
        score.adjustsFontSizeToFitWidth = true
        score.minimumScaleFactor = 0.5
        detail.font = Theme.digits(11, .medium)
        detail.textColor = UIColor(white: 1, alpha: 0.5)

        let texts = UIStackView(arrangedSubviews: [name, score])
        texts.axis = .vertical
        texts.spacing = -1
        texts.alignment = alignRight ? .trailing : .leading
        let main = UIStackView(arrangedSubviews: alignRight ? [detail, texts, avatar] : [avatar, texts, detail])
        main.axis = .horizontal
        main.alignment = .center
        main.spacing = 9
        main.translatesAutoresizingMaskIntoConstraints = false
        glass.content.addSubview(main)
        avatar.addSubview(initial)
        initial.translatesAutoresizingMaskIntoConstraints = false
        // Long details ("T20 T20 20") shrink before the player name gets truncated.
        detail.setContentHuggingPriority(.required, for: .horizontal)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.adjustsFontSizeToFitWidth = true
        detail.minimumScaleFactor = 0.6
        detail.textAlignment = alignRight ? .left : .right
        name.setContentCompressionResistancePriority(.required, for: .horizontal)
        name.adjustsFontSizeToFitWidth = true
        name.minimumScaleFactor = 0.75
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 34), avatar.heightAnchor.constraint(equalToConstant: 34),
            initial.centerXAnchor.constraint(equalTo: avatar.centerXAnchor),
            initial.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
            main.leadingAnchor.constraint(equalTo: glass.content.leadingAnchor, constant: alignRight ? 12 : 9),
            main.trailingAnchor.constraint(equalTo: glass.content.trailingAnchor, constant: alignRight ? -9 : -12),
            main.centerYAnchor.constraint(equalTo: glass.content.centerYAnchor),
        ])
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
        glow.frame = bounds
        // Glow only around the outline (not under the glass), so the frosted fill stays neutral.
        let ring = UIBezierPath(roundedRect: bounds, cornerRadius: 20).cgPath
        glow.shadowPath = ring.copy(strokingWithWidth: 1.5, lineCap: .round, lineJoin: .round, miterLimit: 1)
    }

    func set(score text: String, detail d: String?, active: Bool) {
        if score.text != text {
            let changed = !(score.text ?? "").isEmpty
            score.text = text
            if changed {
                // Gentle pop on a score change.
                score.transform = CGAffineTransform(scaleX: 1.12, y: 1.12)
                UIMotion.spring(0.5, damping: 0.6, { self.score.transform = .identity })
            }
        }
        detail.text = d
        detail.isHidden = (d ?? "").isEmpty
        accessibilityLabel = "\(name.text ?? ""), \(text)\(active ? ", playing" : "")"
        guard active != isActive else { return }
        isActive = active
        UIView.animate(withDuration: 0.3) {
            self.glass.hairline = active ? self.color.withAlphaComponent(0.9) : UIColor(white: 1, alpha: 0.12)
            self.avatar.layer.borderWidth = active ? 2 : 1.5
            self.avatar.backgroundColor = self.color.withAlphaComponent(active ? 0.24 : 0.14)
            self.name.textColor = UIColor(white: 1, alpha: active ? 0.78 : 0.62)
        }
        let anim = CABasicAnimation(keyPath: "shadowOpacity")
        anim.fromValue = glow.presentation()?.shadowOpacity ?? glow.shadowOpacity
        anim.toValue = active ? 0.85 : 0
        anim.duration = 0.35
        glow.shadowOpacity = active ? 0.85 : 0
        glow.add(anim, forKey: "glow")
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
        layer.shadowOpacity = 0.28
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
        title.textColor = .white
        title.textAlignment = .center
        title.numberOfLines = 2
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.7
        subtitle.font = Theme.pro(15, .regular)
        subtitle.textColor = UIColor(white: 1, alpha: 0.7)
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
            subtitle.textColor = UIColor(white: 1, alpha: 0.7)
            subtitle.text = s
            subtitle.isHidden = (s ?? "").isEmpty
        }
        let spoken = scores.map { $0.map { "\($0.name) \($0.score)" }.joined(separator: ", ") } ?? s
        let accentColor: UIColor? = {
            switch style {
            case .win: return Theme.Dusk.gold
            case .warning: return Theme.Dusk.rose
            case .normal, .lose: return nil
            }
        }()
        let eyebrowColor = accentColor ?? UIColor(white: 1, alpha: style == .lose ? 0.45 : 0.55)
        eyebrow.attributedText = e.map { Theme.label($0, size: 11, color: eyebrowColor) }
        eyebrow.isHidden = e == nil
        glass.hairline = accentColor?.withAlphaComponent(0.38) ?? UIColor(white: 1, alpha: 0.13)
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
                .font: Theme.pro(15, .regular), .foregroundColor: UIColor(white: 1, alpha: 0.7),
            ]))
            out.append(NSAttributedString(string: it.score, attributes: [
                .font: Theme.digits(15, .semibold), .foregroundColor: UIColor.white,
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
        UIMotion.burst(in: self, at: p, colors: [Theme.Dusk.gold, Theme.Dusk.glow, Theme.Dusk.coral, Theme.Dusk.mint],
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
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        actions[sender.tag]()
    }
}

/// Game Room's button. Primary (`filled`) = solid white pill with ink text; secondary = glass pill.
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
            let fill = color ?? .white
            backgroundColor = fill
            setTitleColor(Self.isLight(fill) ? Theme.Dusk.ink : .white, for: .normal)
        } else {
            let g = GlassView()
            g.isCapsule = true
            g.tintAlpha = 0.1
            g.hairline = UIColor(white: 1, alpha: 0.16)
            g.isUserInteractionEnabled = false
            g.frame = bounds
            g.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            g.content.backgroundColor = UIColor(white: 1, alpha: 0.08)
            insertSubview(g, at: 0)
            glass = g
            setTitleColor(.white, for: .normal)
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
        dot.backgroundColor = Theme.Dusk.glow
        dot.layer.cornerRadius = 3.5
        label.font = Theme.pro(14, .semibold)
        label.textColor = .white
        divider.backgroundColor = UIColor(white: 1, alpha: 0.16)
        var cfg = UIButton.Configuration.plain()
        cfg.attributedTitle = AttributedString("Skip", attributes: AttributeContainer([.font: Theme.pro(14, .semibold)]))
        cfg.image = UIImage(systemName: "forward.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 10, weight: .bold))
        cfg.imagePlacement = .trailing
        cfg.imagePadding = 5
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 4, bottom: 4, trailing: 2)
        cfg.baseForegroundColor = UIColor(white: 1, alpha: 0.75)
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
