import UIKit

/// The home-screen app's only screen: welcome + how to start a game in Messages (animated), my avatar, my record
/// + rivals, the games in the pack, Settings (gear, top right). Rebuilt in place when the look changes (inside the window cross-fade).
final class AppHomeViewController: UIViewController {
    private let background = RoomBackgroundView()
    private let scroll = UIScrollView()
    private var content: UIStackView?
    private var stepRows: [AppStepRow] = []
    private var observers: [NSObjectProtocol] = []
    private var didRunLaunchFlags = false

    override var preferredStatusBarStyle: UIStatusBarStyle { Theme.isDay ? .darkContent : .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.P.skyTop
        background.frame = view.bounds
        background.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(background)
        scroll.alwaysBounceVertical = true
        scroll.showsVerticalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(scroll)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        build()
        observers.append(NotificationCenter.default.addObserver(forName: Theme.didChange, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let y = self.scroll.contentOffset.y
            self.view.backgroundColor = Theme.P.skyTop
            self.view.window?.backgroundColor = Theme.P.skyTop
            self.build()
            self.view.layoutIfNeeded()
            self.scroll.contentOffset.y = min(y, max(-self.scroll.adjustedContentInset.top,
                                                     self.scroll.contentSize.height - self.scroll.bounds.height + self.scroll.adjustedContentInset.bottom))
            self.setNeedsStatusBarAppearanceUpdate()
        })
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !didRunLaunchFlags else { return }
        didRunLaunchFlags = true
        #if DEBUG
        let d = UserDefaults.standard
        if d.object(forKey: "appScroll") != nil {
            scroll.setContentOffset(CGPoint(x: 0, y: CGFloat(d.double(forKey: "appScroll")) - scroll.adjustedContentInset.top), animated: false)
        }
        switch d.string(forKey: "appSheet") {
        case "avatar"?: openBuilder()
        case "settings"?: openSettings()
        default: break
        }
        #endif
    }

    // MARK: Content

    private func build() {
        content?.removeFromSuperview()
        stepRows = []
        let stack = UIStackView()
        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        let margin: CGFloat = 20
        let fullWidth = stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor, constant: -margin * 2)
        fullWidth.priority = UILayoutPriority(999)   // phones: full width; iPad: a centered 560 pt column
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -28),
            stack.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
            fullWidth,
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
        ])
        content = stack

        // Top bar: my avatar (left), settings (right).
        let bar = UIView()
        let avatar = AvatarButton(side: 44)
        avatar.addTarget(self, action: #selector(openBuilder), for: .touchUpInside)
        let gear = AppUI.glassIconButton("gearshape.fill", side: 40, label: "Settings")
        gear.addTarget(self, action: #selector(openSettings), for: .touchUpInside)
        for v in [avatar, gear] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; bar.addSubview(v) }
        NSLayoutConstraint.activate([
            bar.heightAnchor.constraint(equalToConstant: 48),
            avatar.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: -2),
            avatar.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 44), avatar.heightAnchor.constraint(equalToConstant: 44),
            gear.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            gear.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            gear.widthAnchor.constraint(equalToConstant: 40), gear.heightAnchor.constraint(equalToConstant: 40),
        ])
        stack.addArrangedSubview(bar)
        stack.setCustomSpacing(18, after: bar)

        // Hero
        let eyebrow = UILabel()
        eyebrow.attributedText = Theme.label("Game Room", size: 12,
                                             color: Theme.pick(Theme.Dusk.glow.withAlphaComponent(0.85), Theme.Day.ink.withAlphaComponent(0.45)))
        let title = UILabel()
        title.text = "Play together\nin Messages"
        title.numberOfLines = 0
        title.font = Theme.pro(36, .bold)
        title.textColor = Theme.P.text
        let sub = UILabel()
        sub.text = "Quick games you send like a message. Take your turn, send it, and your friend plays back right in the chat."
        sub.numberOfLines = 0
        sub.font = Theme.pro(16, .regular)
        sub.textColor = Theme.P.textDim
        for (v, gap) in [(eyebrow, 6), (title, 10), (sub, 22)] as [(UIView, CGFloat)] {
            stack.addArrangedSubview(v)
            stack.setCustomSpacing(gap, after: v)
        }

        // How to play: the film + three steps.
        let how = GlassView()
        how.cornerRadius = 28
        how.tintAlpha = Theme.pick(0.22, 0.35)
        let film = AppHowToView()
        #if DEBUG
        if UserDefaults.standard.object(forKey: "appHowStep") != nil { film.frozenStep = UserDefaults.standard.integer(forKey: "appHowStep") }
        #endif
        let steps = UIStackView()
        steps.axis = .vertical
        steps.spacing = 4
        let texts: [(String, String?)] = [
            ("Open a chat in Messages", nil),
            ("Tap +, then Game Room", "First time? You'll find it under More."),
            ("Pick a game and play your turn", nil),
        ]
        for (i, t) in texts.enumerated() {
            let row = AppStepRow(number: i + 1, text: t.0, note: t.1)
            steps.addArrangedSubview(row)
            stepRows.append(row)
        }
        film.onStep = { [weak self] i in self?.highlightStep(i) }
        let howEyebrow = AppUI.eyebrow("How to play")
        let filmAspect = film.heightAnchor.constraint(equalTo: film.widthAnchor,
                                                      multiplier: AppHowToView.canvasSize.height / AppHowToView.canvasSize.width)
        filmAspect.priority = .defaultHigh
        for v in [howEyebrow, film, steps] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; how.content.addSubview(v) }
        NSLayoutConstraint.activate([
            howEyebrow.topAnchor.constraint(equalTo: how.content.topAnchor, constant: 18),
            howEyebrow.leadingAnchor.constraint(equalTo: how.content.leadingAnchor, constant: 20),
            film.topAnchor.constraint(equalTo: howEyebrow.bottomAnchor, constant: 14),
            film.centerXAnchor.constraint(equalTo: how.content.centerXAnchor),
            film.widthAnchor.constraint(equalTo: how.content.widthAnchor, constant: -40),
            filmAspect,
            film.heightAnchor.constraint(lessThanOrEqualToConstant: 345),
            steps.topAnchor.constraint(equalTo: film.bottomAnchor, constant: 18),
            steps.leadingAnchor.constraint(equalTo: how.content.leadingAnchor, constant: 16),
            steps.trailingAnchor.constraint(equalTo: how.content.trailingAnchor, constant: -16),
            steps.bottomAnchor.constraint(equalTo: how.content.bottomAnchor, constant: -14),
        ])
        stack.addArrangedSubview(how)
        stack.setCustomSpacing(16, after: how)

        let open = PillButton(title: "Open Messages")
        open.heightAnchor.constraint(equalToConstant: 54).isActive = true
        open.addTarget(self, action: #selector(openMessages), for: .touchUpInside)
        open.accessibilityHint = "Opens Messages so you can start a game in a chat."
        stack.addArrangedSubview(open)
        stack.setCustomSpacing(30, after: open)

        // My avatar
        let avatarHeader = AppUI.eyebrow("Your avatar")
        stack.addArrangedSubview(avatarHeader)
        stack.setCustomSpacing(10, after: avatarHeader)
        let card = AppAvatarCard()
        card.addTarget(self, action: #selector(openBuilder), for: .touchUpInside)
        stack.addArrangedSubview(card)
        stack.setCustomSpacing(30, after: card)

        // My record + rivals (RecordBook, written by Messages; refreshes itself)
        let records = AppRecordsSection()
        stack.addArrangedSubview(records)
        stack.setCustomSpacing(30, after: records)

        // Games in the pack
        let gamesHeader = AppUI.eyebrow("In the box")
        stack.addArrangedSubview(gamesHeader)
        stack.setCustomSpacing(10, after: gamesHeader)
        stack.addArrangedSubview(AppGamesGrid(games: GameCatalog.visible))
        stack.setCustomSpacing(22, after: stack.arrangedSubviews.last!)

        let foot = UILabel()
        foot.text = "No accounts, no servers. Your avatar and name travel only inside the games you send. Your record stays on this device."
        foot.numberOfLines = 0
        foot.textAlignment = .center
        foot.font = Theme.pro(12, .regular)
        foot.textColor = Theme.P.textFaint
        stack.addArrangedSubview(foot)

        highlightStep(0, animated: false)
        // Gentle entrance for the first build only.
        if !didEnter {
            didEnter = true
            for (i, v) in stack.arrangedSubviews.prefix(6).enumerated() { UIMotion.enter(v, rise: 12, delay: 0.04 * Double(i)) }
        }
    }

    private var didEnter = false

    private func highlightStep(_ i: Int, animated: Bool = true) {
        for (k, row) in stepRows.enumerated() { row.setActive(k == i, animated: animated) }
    }

    // MARK: Actions

    @objc private func openBuilder() {
        guard presentedViewController == nil else { return }
        var tab = AvatarParts.Part.body
        #if DEBUG
        if let t = UserDefaults.standard.string(forKey: "uiAvatarTab").flatMap(AvatarParts.Part.init(rawValue:)) { tab = t }
        #endif
        present(AvatarBuilderViewController.sheet(initialTab: tab), animated: true)
    }

    @objc private func openSettings() {
        guard presentedViewController == nil else { return }
        present(AppSettingsViewController.sheet(), animated: true)
    }

    @objc private func openMessages() {
        guard let url = URL(string: "sms:") else { return }
        UIApplication.shared.open(url)
    }
}

/// "1  Open a chat in Messages": number disc + text; the playing step is bright, the others calm.
final class AppStepRow: UIView {
    private let disc = UIView()
    private let number = UILabel()
    private let label = UILabel()
    private let note = UILabel()

    init(number n: Int, text: String, note noteText: String?) {
        super.init(frame: .zero)
        disc.layer.cornerRadius = 13
        disc.layer.borderWidth = 1
        number.text = "\(n)"
        number.font = Theme.digits(13, .bold)
        number.textAlignment = .center
        label.text = text
        label.font = Theme.pro(16, .semibold)
        label.numberOfLines = 0
        note.text = noteText
        note.font = Theme.pro(13, .regular)
        note.numberOfLines = 0
        note.isHidden = noteText == nil
        let texts = UIStackView(arrangedSubviews: [label, note])
        texts.axis = .vertical
        texts.spacing = 1
        for v in [disc, number, texts] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; addSubview(v) }
        NSLayoutConstraint.activate([
            disc.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            disc.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            disc.widthAnchor.constraint(equalToConstant: 26), disc.heightAnchor.constraint(equalToConstant: 26),
            number.centerXAnchor.constraint(equalTo: disc.centerXAnchor),
            number.centerYAnchor.constraint(equalTo: disc.centerYAnchor),
            texts.leadingAnchor.constraint(equalTo: disc.trailingAnchor, constant: 12),
            texts.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            texts.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            texts.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -7),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
        ])
        isAccessibilityElement = true
        accessibilityLabel = "Step \(n): \(text)" + (noteText.map { ". \($0)" } ?? "")
        setActive(false, animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setActive(_ on: Bool, animated: Bool) {
        let apply = {
            self.disc.backgroundColor = on ? Theme.P.primary : .clear
            self.disc.layer.borderColor = (on ? Theme.P.primary : Theme.P.textFaint).cgColor
            self.number.textColor = on ? Theme.P.onPrimary : Theme.P.textDim
            self.label.textColor = on ? Theme.P.text : Theme.P.textDim
            self.note.textColor = on ? Theme.P.textDim : Theme.P.textFaint
        }
        guard animated else { apply(); return }
        UIView.transition(with: self, duration: 0.3, options: [.transitionCrossDissolve, .allowUserInteraction], animations: apply)
        if on {
            disc.transform = CGAffineTransform(scaleX: 0.8, y: 0.8)
            UIMotion.spring(0.5, damping: 0.55, { self.disc.transform = .identity })
        }
    }
}

/// My avatar + name on a glass card with an Edit / Create pill. Updates itself when the profile changes.
final class AppAvatarCard: UIControl {
    private let glass = GlassView()
    private let face = UIImageView()
    private let glyph = UIImageView()
    private let title = UILabel()
    private let sub = UILabel()
    private let pill = UILabel()
    private var observer: NSObjectProtocol?

    override init(frame: CGRect) {
        super.init(frame: frame)
        glass.cornerRadius = 24
        glass.tintAlpha = Theme.pick(0.22, 0.35)
        glass.isUserInteractionEnabled = false
        face.contentMode = .scaleAspectFill
        face.clipsToBounds = true
        face.layer.cornerRadius = 32
        face.layer.borderWidth = 0.75
        face.layer.borderColor = Theme.pick(UIColor(white: 1, alpha: 0.18), UIColor(white: 0, alpha: 0.08)).cgColor
        face.backgroundColor = Theme.pick(UIColor(white: 1, alpha: 0.08), UIColor(white: 0, alpha: 0.05))
        glyph.image = UIImage(systemName: "person.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 26, weight: .medium))
        glyph.tintColor = Theme.P.textFaint
        glyph.contentMode = .center
        title.font = Theme.pro(17, .semibold)
        title.textColor = Theme.P.text
        sub.font = Theme.pro(13, .regular)
        sub.textColor = Theme.P.textDim
        sub.numberOfLines = 2
        pill.font = Theme.pro(14, .semibold)
        pill.textAlignment = .center
        pill.layer.cornerRadius = 16
        pill.layer.cornerCurve = .continuous
        pill.clipsToBounds = true
        let texts = UIStackView(arrangedSubviews: [title, sub])
        texts.axis = .vertical
        texts.spacing = 2
        for v in [glass, face, glyph, texts, pill] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.isUserInteractionEnabled = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: 92),
            face.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            face.centerYAnchor.constraint(equalTo: centerYAnchor),
            face.widthAnchor.constraint(equalToConstant: 64), face.heightAnchor.constraint(equalToConstant: 64),
            glyph.centerXAnchor.constraint(equalTo: face.centerXAnchor), glyph.centerYAnchor.constraint(equalTo: face.centerYAnchor),
            texts.leadingAnchor.constraint(equalTo: face.trailingAnchor, constant: 14),
            texts.centerYAnchor.constraint(equalTo: centerYAnchor),
            texts.trailingAnchor.constraint(lessThanOrEqualTo: pill.leadingAnchor, constant: -10),
            pill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            pill.centerYAnchor.constraint(equalTo: centerYAnchor),
            pill.heightAnchor.constraint(equalToConstant: 32),
            pill.widthAnchor.constraint(equalToConstant: 72),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        observer = NotificationCenter.default.addObserver(forName: ProfileStore.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.refresh()
        }
        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    private func refresh() {
        let store = ProfileStore.shared
        if let a = store.avatar {
            face.image = AvatarRenderer.image(a, diameter: 64)
            glyph.isHidden = true
            title.text = store.displayName ?? "Your avatar"
            sub.text = "Friends see it in every game you send."
            pill.text = "Edit"
            pill.backgroundColor = Theme.pick(UIColor(white: 1, alpha: 0.12), Theme.Day.ink.withAlphaComponent(0.07))
            pill.textColor = Theme.P.text
            accessibilityLabel = "Your avatar\(store.displayName.map { ", \($0)" } ?? ""). Edit"
        } else {
            face.image = nil
            glyph.isHidden = false
            title.text = "Make your avatar"
            sub.text = "Friends see it in every game you send."
            pill.text = "Create"
            pill.backgroundColor = Theme.P.primary
            pill.textColor = Theme.P.onPrimary
            accessibilityLabel = "Make your avatar"
        }
    }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            let down = isHighlighted
            UIMotion.spring(down ? 0.25 : 0.5, damping: down ? 1 : 0.62, {
                self.transform = down ? CGAffineTransform(scaleX: 0.97, y: 0.97) : .identity
            })
        }
    }
}

/// The games in the pack: icon + name, 3–4 per row (not interactive: you play them in Messages).
final class AppGamesGrid: UIView {
    init(games: [AnyGame]) {
        super.init(frame: .zero)
        let glass = GlassView()
        glass.cornerRadius = 24
        glass.tintAlpha = Theme.pick(0.22, 0.35)
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)
        let rows = UIStackView()
        rows.axis = .vertical
        rows.spacing = 14
        rows.translatesAutoresizingMaskIntoConstraints = false
        addSubview(rows)
        let cols = 3
        for start in stride(from: 0, to: games.count, by: cols) {
            let row = UIStackView()
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.alignment = .top
            for i in start..<(start + cols) {
                row.addArrangedSubview(i < games.count ? Self.tile(games[i]) : UIView())
            }
            rows.addArrangedSubview(row)
        }
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            rows.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            rows.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16),
            rows.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            rows.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func tile(_ g: AnyGame) -> UIView {
        let v = UIView()
        let icon = UIImageView(image: GameArt.icon(for: g, side: 62))
        let name = UILabel()
        name.text = g.descriptor.name
        name.font = Theme.pro(12, .semibold)
        name.textColor = Theme.pick(UIColor(white: 1, alpha: 0.85), Theme.Day.ink.withAlphaComponent(0.8))
        name.textAlignment = .center
        name.adjustsFontSizeToFitWidth = true
        name.minimumScaleFactor = 0.8
        for s in [icon, name] as [UIView] { s.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(s) }
        NSLayoutConstraint.activate([
            icon.topAnchor.constraint(equalTo: v.topAnchor),
            icon.centerXAnchor.constraint(equalTo: v.centerXAnchor),
            icon.widthAnchor.constraint(equalToConstant: 62), icon.heightAnchor.constraint(equalToConstant: 62),
            name.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 7),
            name.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 2),
            name.trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -2),
            name.bottomAnchor.constraint(equalTo: v.bottomAnchor),
        ])
        v.isAccessibilityElement = true
        v.accessibilityLabel = "\(g.descriptor.name). \(g.descriptor.tagline)"
        return v
    }
}
