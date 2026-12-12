import UIKit

/// Top bar: one chip per seat with name + score, and a status line. Shared by every game.
final class ScoreHUDView: UIView {
    private var chips: [PlayerChip] = []
    private let status = UILabel()
    private let badge = UILabel()
    private let row = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        row.axis = .horizontal
        row.distribution = .fillEqually
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)

        status.font = Theme.font(13, .heavy)
        status.textColor = Theme.textDim
        status.textAlignment = .center
        status.translatesAutoresizingMaskIntoConstraints = false
        addSubview(status)

        badge.font = Theme.font(11, .heavy)
        badge.textColor = UIColor(hex: 0x2A1A00)
        badge.backgroundColor = Theme.warning
        badge.layer.cornerRadius = 9
        badge.layer.masksToBounds = true
        badge.textAlignment = .center
        badge.isHidden = true
        badge.translatesAutoresizingMaskIntoConstraints = false
        addSubview(badge)

        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            row.heightAnchor.constraint(equalToConstant: 58),
            status.topAnchor.constraint(equalTo: row.bottomAnchor, constant: 4),
            status.centerXAnchor.constraint(equalTo: centerXAnchor),
            badge.topAnchor.constraint(equalTo: status.bottomAnchor, constant: 4),
            badge.centerXAnchor.constraint(equalTo: centerXAnchor),
            badge.heightAnchor.constraint(equalToConstant: 18),
            badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 160),
            bottomAnchor.constraint(equalTo: status.bottomAnchor, constant: 6),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Height the HUD covers (for the stage's playArea).
    var coveredHeight: CGFloat { 6 + 58 + 4 + 18 + 6 }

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
        status.text = board.status?.uppercased()
    }

    func showWarning(_ text: String?) {
        badge.text = text.map { "  \($0)  " }
        badge.isHidden = text == nil
    }
}

private final class PlayerChip: UIView {
    private let avatar = UIView()
    private let initial = UILabel()
    private let name = UILabel()
    private let score = UILabel()
    private let detail = UILabel()
    private let color: UIColor

    init(color: UIColor, name text: String, alignRight: Bool) {
        self.color = color
        super.init(frame: .zero)
        backgroundColor = Theme.panel.withAlphaComponent(0.85)
        layer.cornerRadius = 18
        layer.borderWidth = 2
        layer.borderColor = Theme.panelEdge.cgColor

        avatar.backgroundColor = color
        avatar.layer.cornerRadius = 19
        avatar.layer.borderWidth = 2.5
        avatar.layer.borderColor = UIColor.white.withAlphaComponent(0.9).cgColor
        initial.text = String(text.prefix(1)).uppercased()
        initial.font = Theme.font(18, .black)
        initial.textColor = .white
        initial.textAlignment = .center

        name.text = text
        name.font = Theme.font(12, .heavy)
        name.textColor = Theme.textDim
        score.font = Theme.font(24, .black)
        score.textColor = .white
        score.adjustsFontSizeToFitWidth = true
        score.minimumScaleFactor = 0.5
        detail.font = Theme.font(11, .bold)
        detail.textColor = Theme.textDim

        let texts = UIStackView(arrangedSubviews: [name, score])
        texts.axis = .vertical
        texts.spacing = -3
        texts.alignment = alignRight ? .trailing : .leading
        let main = UIStackView(arrangedSubviews: alignRight ? [detail, texts, avatar] : [avatar, texts, detail])
        main.axis = .horizontal
        main.alignment = .center
        main.spacing = 8
        main.translatesAutoresizingMaskIntoConstraints = false
        addSubview(main)
        avatar.addSubview(initial)
        initial.translatesAutoresizingMaskIntoConstraints = false
        // Long details ("T20 T20 20") shrink before the player name gets truncated.
        detail.setContentHuggingPriority(.required, for: .horizontal)
        detail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        detail.adjustsFontSizeToFitWidth = true
        detail.minimumScaleFactor = 0.6
        name.setContentCompressionResistancePriority(.required, for: .horizontal)
        name.adjustsFontSizeToFitWidth = true
        name.minimumScaleFactor = 0.75
        NSLayoutConstraint.activate([
            avatar.widthAnchor.constraint(equalToConstant: 38), avatar.heightAnchor.constraint(equalToConstant: 38),
            initial.centerXAnchor.constraint(equalTo: avatar.centerXAnchor),
            initial.centerYAnchor.constraint(equalTo: avatar.centerYAnchor),
            main.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            main.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            main.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(score text: String, detail d: String?, active: Bool) {
        score.text = text
        detail.text = d
        detail.isHidden = (d ?? "").isEmpty
        UIView.animate(withDuration: 0.25) {
            self.layer.borderColor = (active ? self.color : Theme.panelEdge).cgColor
            self.backgroundColor = active ? self.color.withAlphaComponent(0.28) : Theme.panel.withAlphaComponent(0.85)
            self.transform = active ? CGAffineTransform(scaleX: 1.03, y: 1.03) : .identity
        }
    }
}

/// Bottom card with a title, subtitle and up to two buttons ("Send", "Rematch", "Close"...).
final class ActionPanel: UIView {
    enum Style { case normal, win, lose, warning }

    private let title = UILabel()
    private let subtitle = UILabel()
    private let buttons = UIStackView()
    private var actions: [() -> Void] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Theme.panel.withAlphaComponent(0.97)
        layer.cornerRadius = 26
        layer.borderWidth = 2
        layer.borderColor = Theme.panelEdge.cgColor
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.4
        layer.shadowRadius = 18
        layer.shadowOffset = CGSize(width: 0, height: 8)

        title.font = Theme.font(23, .black)
        title.textColor = .white
        title.textAlignment = .center
        title.numberOfLines = 2
        title.adjustsFontSizeToFitWidth = true
        subtitle.font = Theme.font(14, .semibold)
        subtitle.textColor = Theme.textDim
        subtitle.textAlignment = .center
        subtitle.numberOfLines = 2
        buttons.axis = .horizontal
        buttons.spacing = 12
        buttons.distribution = .fillEqually

        let texts = UIStackView(arrangedSubviews: [title, subtitle])
        texts.axis = .vertical
        texts.spacing = 2
        for v in [texts, buttons] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            texts.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            texts.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
            texts.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -20),
            buttons.topAnchor.constraint(equalTo: texts.bottomAnchor, constant: 14),
            buttons.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
            buttons.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -18),
            buttons.heightAnchor.constraint(equalToConstant: 52),
            buttons.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -20),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title t: String, subtitle s: String?, style: Style,
                   primary: (String, () -> Void)?, secondary: (String, () -> Void)? = nil) {
        title.text = t
        title.textColor = style == .win ? Theme.gold : (style == .warning ? Theme.warning : .white)
        subtitle.text = s
        subtitle.isHidden = (s ?? "").isEmpty
        buttons.arrangedSubviews.forEach { $0.removeFromSuperview() }
        actions = []
        if let secondary { addButton(secondary.0, filled: false, action: secondary.1) }
        if let primary { addButton(primary.0, filled: true, action: primary.1) }
        buttons.isHidden = actions.isEmpty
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

/// Chunky rounded button used across Game Room.
public final class PillButton: UIButton {
    private let filled: Bool

    public init(title: String, filled: Bool = true, color: UIColor = Theme.go) {
        self.filled = filled
        super.init(frame: .zero)
        setTitle(title, for: .normal)
        titleLabel?.font = Theme.font(20, .black)
        titleLabel?.adjustsFontSizeToFitWidth = true
        titleLabel?.minimumScaleFactor = 0.6
        setTitleColor(.white, for: .normal)
        backgroundColor = filled ? color : UIColor.white.withAlphaComponent(0.1)
        layer.cornerRadius = 28
        layer.borderWidth = filled ? 0 : 2
        layer.borderColor = UIColor.white.withAlphaComponent(0.25).cgColor
        if filled {
            layer.shadowColor = color.shade(-0.5).cgColor
            layer.shadowOpacity = 1
            layer.shadowRadius = 0
            layer.shadowOffset = CGSize(width: 0, height: 5)
        }
        contentEdgeInsets = UIEdgeInsets(top: 0, left: 16, bottom: 0, right: 16)
    }

    required init?(coder: NSCoder) { fatalError() }

    public override var isHighlighted: Bool {
        didSet {
            UIView.animate(withDuration: 0.08) {
                self.transform = self.isHighlighted ? CGAffineTransform(translationX: 0, y: 3).scaledBy(x: 0.98, y: 0.98) : .identity
                self.layer.shadowOffset = CGSize(width: 0, height: self.isHighlighted ? 2 : 5)
            }
        }
    }
}

/// "Friend's turn" pill with a Skip button, shown while a replay runs.
final class ReplayBanner: UIView {
    private let label = UILabel()
    let skip = UIButton(type: .system)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.black.withAlphaComponent(0.55)
        layer.cornerRadius = 20
        label.font = Theme.font(15, .heavy)
        label.textColor = .white
        skip.setTitle("Skip ›", for: .normal)
        skip.titleLabel?.font = Theme.font(15, .black)
        skip.setTitleColor(Theme.gold, for: .normal)
        let stack = UIStackView(arrangedSubviews: [label, skip])
        stack.spacing = 14
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -6),
            heightAnchor.constraint(equalToConstant: 40),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func setText(_ text: String) { label.text = text }
}
