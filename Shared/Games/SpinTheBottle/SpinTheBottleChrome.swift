import UIKit

/// Text colours used across the Spin the Bottle screens (both looks).
enum SpinTheBottleStyle {
    static var text: UIColor { Theme.P.text }
    static var dim: UIColor { Theme.pick(UIColor(white: 1, alpha: 0.7), Theme.P.textDim) }
    static var faint: UIColor { Theme.pick(UIColor(white: 1, alpha: 0.48), Theme.P.textFaint) }
    static var eyebrow: UIColor { Theme.pick(Theme.Dusk.glow.withAlphaComponent(0.85), Theme.Day.ink.withAlphaComponent(0.45)) }
    static var warning: UIColor { Theme.pick(Theme.Dusk.rose, Theme.Day.rose.shade(-0.1)) }
    /// Hairline for rows and dividers.
    static var hairline: UIColor { Theme.pick(UIColor(white: 1, alpha: 0.1), UIColor(white: 0, alpha: 0.07)) }

    static func label(_ text: String? = nil, _ font: UIFont, _ color: UIColor, lines: Int = 1,
                      align: NSTextAlignment = .natural) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = font
        l.textColor = color
        l.numberOfLines = lines
        l.textAlignment = align
        return l
    }

    /// A soft spring "nope" shake (invalid name...).
    static func shake(_ v: UIView) {
        let a = CAKeyframeAnimation(keyPath: "transform.translation.x")
        a.values = [0, -8, 7, -5, 3, 0]
        a.duration = 0.4
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        v.layer.add(a, forKey: "shake")
    }
}

/// A small glass control: a circle with an SF Symbol (close) or a capsule with text ("Players · 5").
final class SpinTheBottleGlassButton: UIControl {
    private let glass = GlassView()
    private let icon = UIImageView()
    private let label = UILabel()
    private let isCircle: Bool

    init(symbol: String, accessibility: String) {
        isCircle = true
        super.init(frame: .zero)
        icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        accessibilityLabel = accessibility
        setUp()
    }

    init(title: String, symbol: String? = nil) {
        isCircle = false
        super.init(frame: .zero)
        label.text = title
        if let symbol {
            icon.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        }
        setUp()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setUp() {
        glass.isCapsule = true
        glass.tintAlpha = Theme.pick(0.2, 0.3)
        glass.hairline = Theme.pick(UIColor(white: 1, alpha: 0.14), UIColor(white: 0, alpha: 0.08))
        glass.isUserInteractionEnabled = false
        addSubview(glass)
        icon.tintColor = SpinTheBottleStyle.text
        icon.contentMode = .center
        icon.isUserInteractionEnabled = false
        addSubview(icon)
        label.font = Theme.pro(14, .semibold)
        label.textColor = SpinTheBottleStyle.text
        label.isUserInteractionEnabled = false
        addSubview(label)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    var title: String? {
        get { label.text }
        set { label.text = newValue; invalidateIntrinsicContentSize(); setNeedsLayout() }
    }

    override var intrinsicContentSize: CGSize {
        if isCircle { return CGSize(width: 36, height: 36) }
        let iconW: CGFloat = icon.image == nil ? 0 : 20
        return CGSize(width: ceil(label.intrinsicContentSize.width) + iconW + 28, height: 34)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        glass.frame = bounds
        if isCircle {
            icon.frame = bounds
        } else {
            let iconW: CGFloat = icon.image == nil ? 0 : 20
            let w = ceil(label.intrinsicContentSize.width)
            let x0 = (bounds.width - w - iconW) / 2
            icon.frame = CGRect(x: x0, y: 0, width: 16, height: bounds.height)
            label.frame = CGRect(x: x0 + iconW, y: 0, width: w, height: bounds.height)
        }
        if accessibilityLabel == nil || !isCircle { accessibilityLabel = label.text }
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: -6, dy: -6).contains(point)   // a 44 pt touch target
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            let down = isHighlighted
            UIMotion.spring(down ? 0.2 : 0.45, damping: down ? 1 : 0.6, {
                self.transform = down ? CGAffineTransform(scaleX: 0.94, y: 0.94) : .identity
                self.alpha = down ? 0.8 : 1
            })
        }
    }
}

/// Top bar shared by the screens: glass close circle (leading), centred title, an optional trailing control.
final class SpinTheBottleTopBar: UIView {
    static let height: CGFloat = 44
    let close = SpinTheBottleGlassButton(symbol: "xmark", accessibility: "Close")
    /// My avatar: opens the Music / Sound effects / Haptics quick settings (core `QuickSettingsAvatarButton`).
    let sound = QuickSettingsAvatarButton.mine()
    private let title = UILabel()
    private var accessory: UIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        title.font = Theme.pro(15, .semibold)
        title.textColor = SpinTheBottleStyle.text
        title.textAlignment = .center
        title.accessibilityTraits = .header
        for v in [close, sound, title] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            close.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            close.centerYAnchor.constraint(equalTo: centerYAnchor),
            close.widthAnchor.constraint(equalToConstant: 36), close.heightAnchor.constraint(equalToConstant: 36),
            sound.leadingAnchor.constraint(equalTo: close.trailingAnchor, constant: 10),
            sound.centerYAnchor.constraint(equalTo: centerYAnchor),
            sound.widthAnchor.constraint(equalToConstant: QuickSettingsAvatarButton.size),
            sound.heightAnchor.constraint(equalToConstant: QuickSettingsAvatarButton.size),
            title.centerXAnchor.constraint(equalTo: centerXAnchor),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
            title.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -170),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title text: String?, accessory: UIView?) {
        title.text = text
        title.isHidden = (text ?? "").isEmpty
        self.accessory?.removeFromSuperview()
        self.accessory = accessory
        guard let accessory else { return }
        accessory.translatesAutoresizingMaskIntoConstraints = false
        addSubview(accessory)
        NSLayoutConstraint.activate([
            accessory.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            accessory.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
}

/// A glass capsule that drops in under the top bar for ~1.6 s ("Pass the phone to your left").
final class SpinTheBottleToast: UIView {
    private let glass = GlassView()
    private let icon = UIImageView()
    private let label = UILabel()

    init(text: String, symbol: String?) {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        glass.isCapsule = true
        glass.tintAlpha = Theme.pick(0.4, 0.45)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = Theme.pick(0.25, 0.1)
        layer.shadowRadius = 14
        layer.shadowOffset = CGSize(width: 0, height: 6)
        label.text = text
        label.font = Theme.pro(14, .semibold)
        label.textColor = SpinTheBottleStyle.text
        icon.image = symbol.flatMap { UIImage(systemName: $0, withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold)) }
        icon.tintColor = Theme.P.mint
        let row = UIStackView(arrangedSubviews: icon.image == nil ? [label] : [icon, label])
        row.spacing = 8
        row.alignment = .center
        for v in [glass, row] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(glass)
        glass.content.addSubview(row)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.leadingAnchor.constraint(equalTo: glass.content.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: glass.content.trailingAnchor, constant: -16),
            row.centerYAnchor.constraint(equalTo: glass.content.centerYAnchor),
            heightAnchor.constraint(equalToConstant: 38),
        ])
        isAccessibilityElement = true
        accessibilityLabel = text
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Shows a toast centred under `top` in `view` and removes it after `duration`.
    static func show(_ text: String, symbol: String? = nil, in view: UIView, top: CGFloat, duration: TimeInterval = 1.6) {
        view.subviews.compactMap { $0 as? SpinTheBottleToast }.forEach { $0.removeFromSuperview() }
        let t = SpinTheBottleToast(text: text, symbol: symbol)
        t.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(t)
        NSLayoutConstraint.activate([
            t.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            t.topAnchor.constraint(equalTo: view.topAnchor, constant: top),
            t.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -32),
        ])
        t.alpha = 0
        t.transform = CGAffineTransform(translationX: 0, y: -10).scaledBy(x: 0.96, y: 0.96)
        UIMotion.spring(0.5, damping: 0.8, { t.alpha = 1; t.transform = .identity })
        UIAccessibility.post(notification: .announcement, argument: text)
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak t] in
            guard let t else { return }
            UIMotion.exit(t) { t.removeFromSuperview() }
        }
    }
}
