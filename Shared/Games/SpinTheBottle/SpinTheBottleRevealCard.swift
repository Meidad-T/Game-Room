import UIKit

/// The glass card that rises over the lower table: "Truth or dare?" (step A), the card itself (step B) and the
/// out-of-cards card. Same metrics as the shared `ActionPanel` (radius 28, 52 pt buttons, insets 14/18).
final class SpinTheBottleRevealCard: UIView {
    struct Action {
        enum Style { case primary, secondary, tinted(UIColor) }
        var title: String
        var style: Style
        var run: () -> Void
    }

    private let glass = GlassView()
    private let accentGlow = CAGradientLayer()
    private let eyebrow = UILabel()
    private let title = UILabel()
    private let body = UILabel()
    private let source = UILabel()
    private let buttons = UIStackView()
    private let link = UIButton(type: .system)
    private let stack = UIStackView()
    private var actions: [() -> Void] = []
    private var linkAction: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = Theme.pick(0.3, 0.1)
        layer.shadowRadius = 24
        layer.shadowOffset = CGSize(width: 0, height: 10)
        glass.cornerRadius = 28
        glass.tintAlpha = Theme.pick(0.5, 0.42)
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        accentGlow.type = .radial
        accentGlow.startPoint = CGPoint(x: 0.5, y: 0)
        accentGlow.endPoint = CGPoint(x: 1.05, y: 1.1)
        accentGlow.opacity = 0
        glass.content.layer.addSublayer(accentGlow)

        eyebrow.textAlignment = .center
        eyebrow.adjustsFontSizeToFitWidth = true
        eyebrow.minimumScaleFactor = 0.8
        title.font = Theme.pro(24, .bold)
        title.textColor = SpinTheBottleStyle.text
        title.textAlignment = .center
        title.numberOfLines = 2
        title.adjustsFontSizeToFitWidth = true
        title.minimumScaleFactor = 0.75
        body.textAlignment = .center
        body.numberOfLines = 5
        body.adjustsFontSizeToFitWidth = true
        body.minimumScaleFactor = 0.7
        body.lineBreakMode = .byTruncatingTail
        source.font = Theme.pro(13, .regular)
        source.textColor = SpinTheBottleStyle.faint
        source.textAlignment = .center
        buttons.axis = .horizontal
        buttons.spacing = 10
        buttons.distribution = .fillEqually
        var cfg = UIButton.Configuration.plain()
        cfg.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 2, trailing: 12)
        link.configuration = cfg
        link.addTarget(self, action: #selector(linkTapped), for: .touchUpInside)

        for v in [eyebrow, title, body, source, buttons, link] as [UIView] { stack.addArrangedSubview(v) }
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 4
        stack.setCustomSpacing(8, after: eyebrow)
        stack.setCustomSpacing(10, after: body)
        stack.setCustomSpacing(18, after: title)
        stack.setCustomSpacing(18, after: source)
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.content.addSubview(stack)
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: glass.content.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: glass.content.leadingAnchor, constant: 14),
            stack.trailingAnchor.constraint(equalTo: glass.content.trailingAnchor, constant: -14),
            stack.bottomAnchor.constraint(equalTo: glass.content.bottomAnchor, constant: -14),
            buttons.heightAnchor.constraint(equalToConstant: 52),
        ])
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        accentGlow.frame = CGRect(x: 0, y: 0, width: bounds.width, height: min(bounds.height, 170))
        CATransaction.commit()
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 28).cgPath
    }

    /// - Parameters:
    ///   - accent: tints the eyebrow, the hairline and a soft glow at the top (seat or truth/dare colour).
    ///   - cardText: big centred card text (24 pt semibold, up to 5 lines); `bodyText` is a calm 15 pt line.
    func configure(eyebrow e: String?, accent: UIColor?, title t: String?, cardText: String? = nil, bodyText: String? = nil,
                   source s: String? = nil, actions list: [Action], link l: (String, () -> Void)? = nil) {
        let day = Theme.isDay
        eyebrow.attributedText = e.map { Theme.label($0, size: 12, color: accent.map { day ? $0.shade(-0.2) : $0 } ?? SpinTheBottleStyle.eyebrow) }
        eyebrow.isHidden = e == nil
        title.text = t
        title.isHidden = t == nil
        if let c = cardText {
            body.font = Theme.pro(c.count > 90 ? 21 : 24, .semibold)
            body.textColor = SpinTheBottleStyle.text
            body.text = c
            body.isHidden = false
        } else if let b = bodyText {
            body.font = Theme.pro(15, .regular)
            body.textColor = SpinTheBottleStyle.dim
            body.text = b
            body.isHidden = false
        } else {
            body.isHidden = true
        }
        stack.setCustomSpacing(cardText != nil ? 12 : 4, after: eyebrow)
        stack.setCustomSpacing(bodyText != nil ? 6 : 18, after: title)
        stack.setCustomSpacing(s == nil ? 18 : 10, after: body)
        source.text = s
        source.isHidden = s == nil
        glass.hairline = accent?.withAlphaComponent(day ? 0.4 : 0.36) ?? Theme.pick(UIColor(white: 1, alpha: 0.13), Theme.P.cardEdge)
        if let c = accent {
            accentGlow.colors = [c.withAlphaComponent(day ? 0.2 : 0.24).cgColor, c.withAlphaComponent(0.06).cgColor, c.withAlphaComponent(0).cgColor]
            accentGlow.locations = [0, 0.45, 1]
            accentGlow.opacity = 1
        } else {
            accentGlow.opacity = 0
        }
        buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        actions = []
        for a in list {
            let b: PillButton
            switch a.style {
            case .primary: b = PillButton(title: a.title, filled: true)
            case .secondary: b = PillButton(title: a.title, filled: false)
            case .tinted(let c): b = PillButton(title: a.title, filled: true, color: c)
            }
            b.tag = actions.count
            actions.append(a.run)
            b.addTarget(self, action: #selector(tapped(_:)), for: .touchUpInside)
            buttons.addArrangedSubview(b)
        }
        buttons.isHidden = list.isEmpty
        if let l {
            link.configuration?.attributedTitle = AttributedString(l.0, attributes: AttributeContainer([
                .font: Theme.pro(15, .semibold), .foregroundColor: SpinTheBottleStyle.dim]))
            linkAction = l.1
            link.isHidden = false
        } else {
            linkAction = nil
            link.isHidden = true
        }
        stack.setCustomSpacing(l == nil ? 0 : 4, after: buttons)
        accessibilityElements = [eyebrow, title, body, source, buttons, link].filter { !$0.isHidden }
        UIAccessibility.post(notification: .layoutChanged, argument: title.isHidden ? body : title)
    }

    @objc private func tapped(_ sender: UIButton) {
        guard actions.indices.contains(sender.tag) else { return }
        actions[sender.tag]()
    }

    @objc private func linkTapped() { linkAction?() }
}
