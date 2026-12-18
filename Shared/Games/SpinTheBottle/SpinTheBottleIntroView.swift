import UIKit

/// The intro screen shown each time the game opens: a slowly turning bottle, how it works in four rows with small
/// drawn glyphs, and Start (or Continue + New Game when a game from earlier is saved).
final class SpinTheBottleIntroView: UIView {
    private unowned let game: SpinTheBottleViewController
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let hero = SpinTheBottleIntroHero()
    private var heroHeight: NSLayoutConstraint!
    private let buttons = UIStackView()

    private static let rows: [(SpinTheBottleArt.Glyph, String, String)] = [
        (.phone, "One phone, in the middle.", "Sit in a circle and put this phone between you."),
        (.cards, "Write a truth and a dare.", "Add your name, a truth and a dare. Keep them secret."),
        (.pass, "Pass it to your left.", "Hand the phone on until everyone\u{2019}s in, then tap Begin."),
        (.spin, "Flick the bottle.", "Whoever it points to picks truth or dare."),
    ]

    init(game: SpinTheBottleViewController) {
        self.game = game
        super.init(frame: .zero)
        let eyebrow = UILabel()
        eyebrow.attributedText = Theme.label("Game Room \u{00B7} One phone", size: 11, color: SpinTheBottleStyle.eyebrow)
        eyebrow.textAlignment = .center
        let title = SpinTheBottleStyle.label("Spin the Bottle", Theme.pro(30, .bold), SpinTheBottleStyle.text, align: .center)
        title.accessibilityTraits = .header
        let subtitle = SpinTheBottleStyle.label("Truth or dare for 2\u{2013}\(SpinTheBottleModel.maxPlayers) friends.",
                                                Theme.pro(15, .regular), SpinTheBottleStyle.dim, align: .center)
        let card = makeCard()
        let foot = SpinTheBottleStyle.label("Nothing is sent to the chat. It all stays on this phone.",
                                            Theme.pro(12, .regular), SpinTheBottleStyle.faint, lines: 0, align: .center)
        for v in [hero, eyebrow, title, subtitle, card, foot] as [UIView] { stack.addArrangedSubview(v) }
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 4
        stack.setCustomSpacing(10, after: hero)
        stack.setCustomSpacing(18, after: subtitle)
        stack.setCustomSpacing(12, after: card)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.showsVerticalScrollIndicator = false
        scroll.alwaysBounceVertical = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        addSubview(scroll)

        buttons.axis = .vertical
        buttons.spacing = 6
        buttons.alignment = .fill
        buttons.translatesAutoresizingMaskIntoConstraints = false
        addSubview(buttons)
        if game.hasSavedGame {
            let go = PillButton(title: "Continue \u{00B7} \(game.savedPlayersSummary)")
            go.addTarget(self, action: #selector(continueTapped), for: .touchUpInside)
            go.accessibilityLabel = "Continue the game with \(game.model.players.map(\.name).joined(separator: ", "))"
            let fresh = UIButton(type: .system)
            fresh.setTitle("New Game", for: .normal)
            fresh.titleLabel?.font = Theme.pro(16, .semibold)
            fresh.setTitleColor(SpinTheBottleStyle.dim, for: .normal)
            fresh.addTarget(self, action: #selector(newGameTapped), for: .touchUpInside)
            buttons.addArrangedSubview(go)
            buttons.addArrangedSubview(fresh)
            go.heightAnchor.constraint(equalToConstant: 54).isActive = true
            fresh.heightAnchor.constraint(equalToConstant: 38).isActive = true
        } else {
            let start = PillButton(title: "Start")
            start.addTarget(self, action: #selector(startTapped), for: .touchUpInside)
            buttons.addArrangedSubview(start)
            start.heightAnchor.constraint(equalToConstant: 54).isActive = true
        }

        heroHeight = hero.heightAnchor.constraint(equalToConstant: 132)
        let buttonsWidth = buttons.widthAnchor.constraint(equalTo: widthAnchor, constant: -48)
        buttonsWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 4),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -8),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            { let w = stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -32); w.priority = .init(999); return w }(),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 460),
            // Centred vertically when there is room.
            { let c = stack.centerYAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerYAnchor); c.priority = .defaultLow; return c }(),
            stack.topAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.topAnchor, constant: 4),
            heroHeight,
            buttons.centerXAnchor.constraint(equalTo: centerXAnchor),
            buttonsWidth,
            buttons.widthAnchor.constraint(lessThanOrEqualToConstant: 340),
            buttons.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: game.hasSavedGame ? -4 : -12),
            buttons.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -14),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    private func makeCard() -> UIView {
        let glass = GlassView()
        glass.cornerRadius = 24
        glass.tintAlpha = Theme.pick(0.3, 0.5)
        let rows = UIStackView()
        rows.axis = .vertical
        rows.spacing = 14
        rows.translatesAutoresizingMaskIntoConstraints = false
        for (glyph, title, detail) in Self.rows {
            rows.addArrangedSubview(SpinTheBottleIntroRow(glyph: glyph, title: title, detail: detail))
        }
        glass.content.addSubview(rows)
        NSLayoutConstraint.activate([
            rows.topAnchor.constraint(equalTo: glass.content.topAnchor, constant: 16),
            rows.bottomAnchor.constraint(equalTo: glass.content.bottomAnchor, constant: -16),
            rows.leadingAnchor.constraint(equalTo: glass.content.leadingAnchor, constant: 16),
            rows.trailingAnchor.constraint(equalTo: glass.content.trailingAnchor, constant: -16),
        ])
        return glass
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The hero takes the room the text leaves (up to 140 pt) and hides below 88 pt (iPhone SE in Messages).
        scroll.layoutIfNeeded()
        let heroPart = hero.isHidden ? 0 : heroHeight.constant + stack.customSpacing(after: hero)
        let room = scroll.bounds.height - (stack.bounds.height - heroPart) - 12 - stack.customSpacing(after: hero)
        let side = min(140, max(0, room))
        let h: CGFloat = side < 88 ? 0 : floor(side)
        guard abs(heroHeight.constant - h) > 0.5 || hero.isHidden != (h == 0) else { return }
        heroHeight.constant = h
        hero.isHidden = h == 0
        setNeedsLayout()
    }

    @objc private func startTapped() {
        Haptics.impact(.medium)
        GameSound.play(.tap)
        game.startNewGame()
    }

    @objc private func continueTapped() {
        Haptics.impact(.medium)
        GameSound.play(.tap)
        game.continueSavedGame()
    }

    @objc private func newGameTapped() {
        let names = game.model.players.count
        let a = UIAlertController(title: "Start a new game?",
                                  message: "The \(names) players and their truths and dares will be cleared.", preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        a.addAction(UIAlertAction(title: "New Game", style: .destructive) { [weak self] _ in self?.game.startNewGame() })
        game.presentThemed(a)
    }
}

/// One "how it works" row: a 40 pt glass tile with a drawn glyph, a title and a detail line.
private final class SpinTheBottleIntroRow: UIView {
    init(glyph: SpinTheBottleArt.Glyph, title: String, detail: String) {
        super.init(frame: .zero)
        let tile = GlassView()
        tile.cornerRadius = 12
        tile.tintAlpha = Theme.pick(0.32, 0.55)
        let icon = UIImageView(image: SpinTheBottleArt.glyph(glyph, side: 40))
        icon.translatesAutoresizingMaskIntoConstraints = false
        tile.content.addSubview(icon)
        let t = SpinTheBottleStyle.label(title, Theme.pro(15, .semibold), SpinTheBottleStyle.text, lines: 0)
        let d = SpinTheBottleStyle.label(detail, Theme.pro(13, .regular), SpinTheBottleStyle.dim, lines: 0)
        let text = UIStackView(arrangedSubviews: [t, d])
        text.axis = .vertical
        text.spacing = 2
        for v in [tile, text] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            tile.leadingAnchor.constraint(equalTo: leadingAnchor),
            tile.topAnchor.constraint(equalTo: topAnchor),
            tile.widthAnchor.constraint(equalToConstant: 40), tile.heightAnchor.constraint(equalToConstant: 40),
            tile.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            icon.centerXAnchor.constraint(equalTo: tile.content.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: tile.content.centerYAnchor),
            text.leadingAnchor.constraint(equalTo: tile.trailingAnchor, constant: 12),
            text.trailingAnchor.constraint(equalTo: trailingAnchor),
            text.topAnchor.constraint(equalTo: topAnchor, constant: 1),
            text.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor),
            // As short as the taller of the tile and the text (no stretched rows).
            { let h = heightAnchor.constraint(equalToConstant: 40); h.priority = .defaultLow; return h }(),
        ])
        isAccessibilityElement = true
        accessibilityLabel = "\(title) \(detail)"
    }

    required init?(coder: NSCoder) { fatalError() }
}

/// The intro's hero: the table disc with the bottle turning very slowly (one turn per 40 s; still with Reduce Motion).
private final class SpinTheBottleIntroHero: UIView {
    private let disc = UIImageView()
    private let bottle = CALayer()
    private var renderedSide: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        disc.layer.shadowColor = UIColor.black.cgColor
        disc.layer.shadowOpacity = Theme.pick(0.3, 0.1)
        disc.layer.shadowRadius = 18
        disc.layer.shadowOffset = CGSize(width: 0, height: 8)
        addSubview(disc)
        bottle.contentsScale = GameArt.screenScale
        bottle.shadowColor = UIColor.black.cgColor
        bottle.shadowOpacity = Float(Theme.pick(0.35, 0.14))
        bottle.shadowRadius = 4
        bottle.shadowOffset = .zero
        layer.addSublayer(bottle)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = min(bounds.width, bounds.height)
        guard side > 10 else { return }
        let c = CGPoint(x: bounds.midX, y: bounds.midY)
        disc.frame = CGRect(x: c.x - side / 2, y: c.y - side / 2, width: side, height: side)
        guard abs(side - renderedSide) > 0.5 else { return }
        renderedSide = side
        disc.image = SpinTheBottleArt.tableImage(diameter: side, ringRadius: side * 0.36)
        let L = side * 0.62
        let art = SpinTheBottleArt.bottleImage(length: L, width: L * 0.27)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        bottle.contents = art.image.cgImage
        bottle.bounds = CGRect(origin: .zero, size: art.image.size)
        bottle.anchorPoint = art.pivot
        bottle.position = c
        bottle.removeAnimation(forKey: "turn")
        let start = -Double.pi / 5
        bottle.transform = CATransform3DMakeRotation(start, 0, 0, 1)
        if !UIAccessibility.isReduceMotionEnabled {
            let turn = CABasicAnimation(keyPath: "transform.rotation.z")
            turn.fromValue = start
            turn.toValue = start + 2 * Double.pi
            turn.duration = 40
            turn.repeatCount = .infinity
            turn.isRemovedOnCompletion = false
            bottle.add(turn, forKey: "turn")
        }
        CATransaction.commit()
    }
}
