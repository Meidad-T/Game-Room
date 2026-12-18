import UIKit

/// Settings sheet: Look (Dusk / Daylight, picked from two little previews), Music / Sound effects / Haptics, Live
/// bubbles, About. The look and the sound / haptics switches live in `SharedDefaults`, so Game Room in Messages follows them.
/// Rebuilds itself when the look changes (it's the one place you change it from here).
final class AppSettingsViewController: UIViewController {
    private let scroll = UIScrollView()
    private var stack: UIStackView?
    private let titleLabel = UILabel()
    private let done = UIButton(type: .custom)
    private let backdrop = CAGradientLayer()
    private var observer: NSObjectProtocol?

    static func sheet() -> AppSettingsViewController {
        let vc = AppSettingsViewController()
        vc.modalPresentationStyle = .pageSheet
        vc.overrideUserInterfaceStyle = Theme.isDay ? .light : .dark
        if let s = vc.sheetPresentationController {
            s.detents = [.large()]
            s.prefersGrabberVisible = true
            s.preferredCornerRadius = 28
        }
        return vc
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.layer.addSublayer(backdrop)
        titleLabel.text = "Settings"
        titleLabel.font = Theme.pro(17, .semibold)
        done.setTitle("Done", for: .normal)
        done.titleLabel?.font = Theme.pro(15, .semibold)
        done.layer.cornerRadius = 17
        done.layer.cornerCurve = .continuous
        done.contentEdgeInsets = UIEdgeInsets(top: 0, left: 18, bottom: 0, right: 18)
        done.addTarget(self, action: #selector(doneTapped), for: .touchUpInside)
        scroll.alwaysBounceVertical = true
        scroll.showsVerticalScrollIndicator = false
        for v in [titleLabel, done, scroll] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            titleLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            titleLabel.topAnchor.constraint(equalTo: g.topAnchor, constant: 22),
            done.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
            done.centerYAnchor.constraint(equalTo: titleLabel.centerYAnchor),
            done.heightAnchor.constraint(equalToConstant: 34),
            scroll.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 14),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        build()
        observer = NotificationCenter.default.addObserver(forName: Theme.didChange, object: nil, queue: .main) { [weak self] _ in
            self?.build()
        }
    }

    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backdrop.frame = view.bounds
        CATransaction.commit()
    }

    private func build() {
        let day = Theme.isDay
        overrideUserInterfaceStyle = day ? .light : .dark
        view.backgroundColor = Theme.P.skyTop
        backdrop.colors = day ? [UIColor(hex: 0xF8FBFE).cgColor, UIColor(hex: 0xEDF2F7).cgColor]
                              : [UIColor(hex: 0x221E45).cgColor, Theme.Dusk.skyTop.cgColor]
        titleLabel.textColor = Theme.P.text
        done.backgroundColor = Theme.P.primary
        done.setTitleColor(Theme.P.onPrimary, for: .normal)

        stack?.removeFromSuperview()
        let s = UIStackView()
        s.axis = .vertical
        s.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(s)
        NSLayoutConstraint.activate([
            s.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 8),
            s.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -32),
            s.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 20),
            s.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -20),
        ])
        stack = s

        // Look
        add(AppUI.eyebrow("Look"), gap: 10, to: s)
        let looks = UIStackView(arrangedSubviews: [AppLookCard(mode: .dusk), AppLookCard(mode: .daylight)])
        looks.axis = .horizontal
        looks.spacing = 14
        looks.distribution = .fillEqually
        for case let card as AppLookCard in looks.arrangedSubviews {
            card.addTarget(self, action: #selector(lookTapped(_:)), for: .touchUpInside)
        }
        add(looks, gap: 10, to: s)
        add(note("Also changes the look of Game Room in Messages."), gap: 28, to: s)

        // Feel
        add(AppUI.eyebrow("Feel"), gap: 10, to: s)
        let hapticsSwitch = UISwitch()
        hapticsSwitch.isOn = Haptics.isEnabled
        hapticsSwitch.onTintColor = Theme.pick(Theme.Dusk.mint.shade(-0.1), UIColor(hex: 0x34C759))
        hapticsSwitch.addTarget(self, action: #selector(hapticsChanged(_:)), for: .valueChanged)
        hapticsSwitch.accessibilityLabel = "Haptics"
        let musicSwitch = UISwitch()
        musicSwitch.isOn = GameSound.musicEnabled
        musicSwitch.onTintColor = hapticsSwitch.onTintColor
        musicSwitch.addTarget(self, action: #selector(musicChanged(_:)), for: .valueChanged)
        musicSwitch.accessibilityLabel = "Music"
        let effectsSwitch = UISwitch()
        effectsSwitch.isOn = GameSound.effectsEnabled
        effectsSwitch.onTintColor = hapticsSwitch.onTintColor
        effectsSwitch.addTarget(self, action: #selector(effectsChanged(_:)), for: .valueChanged)
        effectsSwitch.accessibilityLabel = "Sound effects"
        let feel = card(rows: [
            row(symbol: "music.note", tint: Theme.pick(Theme.Dusk.gold, Theme.Day.gold),
                title: "Music", detail: "Background music while you play", accessory: musicSwitch),
            row(symbol: "speaker.wave.2.fill", tint: Theme.pick(Theme.Dusk.mint, Theme.Day.mint),
                title: "Sound effects", detail: "Pops, ticks, swishes and fanfares", accessory: effectsSwitch),
            row(symbol: "hand.tap.fill", tint: Theme.pick(Theme.Dusk.coral, Theme.Day.coral),
                title: "Haptics", detail: "Taps, throws and wins you can feel", accessory: hapticsSwitch),
        ])
        add(feel, gap: 10, to: s)
        add(note("In a game, tap your own picture to switch these quickly."), gap: 28, to: s)

        // Messages
        add(AppUI.eyebrow("Messages"), gap: 10, to: s)
        let liveSwitch = UISwitch()
        liveSwitch.isOn = LiveBubbleSettings.isEnabled
        liveSwitch.onTintColor = hapticsSwitch.onTintColor
        liveSwitch.addTarget(self, action: #selector(liveBubblesChanged(_:)), for: .valueChanged)
        liveSwitch.accessibilityLabel = "Live bubbles"
        let messages = card(rows: [row(symbol: "bubble.left.fill", tint: Theme.pick(UIColor(hex: 0x8E8CF0), UIColor(hex: 0x7C7FE8)),
                                       title: "Live bubbles", detail: "Each phone shows its own result — You win / You lost",
                                       accessory: liveSwitch)])
        add(messages, gap: 28, to: s)

        // About
        add(AppUI.eyebrow("About"), gap: 10, to: s)
        let version = UILabel()
        version.text = AppUI.version
        version.font = Theme.digits(15, .medium)
        version.textColor = Theme.P.textDim
        let about = card(rows: [
            row(symbol: "gamecontroller.fill", tint: Theme.pick(Theme.Dusk.sky, Theme.Day.sky), title: "Game Room",
                detail: "Games for two, played in Messages", accessory: version),
            row(symbol: "lock.fill", tint: Theme.pick(Theme.Dusk.mint, Theme.Day.mint), title: "Private by design",
                detail: "No accounts, no servers, no tracking. Turns travel as messages between you and your friends; your avatar and name ride along so they can see who's playing.",
                accessory: nil),
        ])
        add(about, gap: 0, to: s)
    }

    private func add(_ v: UIView, gap: CGFloat, to s: UIStackView) {
        s.addArrangedSubview(v)
        s.setCustomSpacing(gap, after: v)
    }

    private func note(_ text: String) -> UILabel {
        let l = UILabel()
        l.text = text
        l.font = Theme.pro(13, .regular)
        l.textColor = Theme.P.textFaint
        l.numberOfLines = 0
        return l
    }

    /// Grouped glass card with hairline separators.
    private func card(rows: [UIView]) -> UIView {
        let glass = GlassView()
        glass.cornerRadius = 22
        glass.tintAlpha = Theme.pick(0.22, 0.4)
        let list = UIStackView()
        list.axis = .vertical
        list.translatesAutoresizingMaskIntoConstraints = false
        for (i, r) in rows.enumerated() {
            if i > 0 {
                let sep = UIView()
                sep.backgroundColor = Theme.pick(UIColor(white: 1, alpha: 0.08), UIColor(white: 0, alpha: 0.07))
                sep.heightAnchor.constraint(equalToConstant: 0.5).isActive = true
                let holder = UIView()
                sep.translatesAutoresizingMaskIntoConstraints = false
                holder.addSubview(sep)
                NSLayoutConstraint.activate([
                    sep.leadingAnchor.constraint(equalTo: holder.leadingAnchor, constant: 58),
                    sep.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
                    sep.topAnchor.constraint(equalTo: holder.topAnchor), sep.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
                ])
                list.addArrangedSubview(holder)
            }
            list.addArrangedSubview(r)
        }
        glass.content.addSubview(list)
        NSLayoutConstraint.activate([
            list.topAnchor.constraint(equalTo: glass.content.topAnchor),
            list.bottomAnchor.constraint(equalTo: glass.content.bottomAnchor),
            list.leadingAnchor.constraint(equalTo: glass.content.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: glass.content.trailingAnchor),
        ])
        return glass
    }

    /// Icon tile + title + detail + optional accessory (switch / value).
    private func row(symbol: String, tint: UIColor, title: String, detail: String, accessory: UIView?) -> UIView {
        let r = UIView()
        let tile = UIImageView(image: UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold)))
        tile.contentMode = .center
        tile.tintColor = .white
        tile.backgroundColor = tint
        tile.layer.cornerRadius = 9
        tile.layer.cornerCurve = .continuous
        let t = UILabel()
        t.text = title
        t.font = Theme.pro(16, .semibold)
        t.textColor = Theme.P.text
        let d = UILabel()
        d.text = detail
        d.font = Theme.pro(13, .regular)
        d.textColor = Theme.P.textDim
        d.numberOfLines = 0
        let texts = UIStackView(arrangedSubviews: [t, d])
        texts.axis = .vertical
        texts.spacing = 2
        var views: [UIView] = [tile, texts]
        if let accessory { views.append(accessory) }
        for v in views { v.translatesAutoresizingMaskIntoConstraints = false; r.addSubview(v) }
        var cs = [
            tile.leadingAnchor.constraint(equalTo: r.leadingAnchor, constant: 16),
            tile.topAnchor.constraint(equalTo: r.topAnchor, constant: 14),
            tile.widthAnchor.constraint(equalToConstant: 30), tile.heightAnchor.constraint(equalToConstant: 30),
            texts.leadingAnchor.constraint(equalTo: tile.trailingAnchor, constant: 12),
            texts.topAnchor.constraint(equalTo: r.topAnchor, constant: 12),
            texts.bottomAnchor.constraint(equalTo: r.bottomAnchor, constant: -12),
        ]
        if let accessory {
            accessory.setContentCompressionResistancePriority(.required, for: .horizontal)
            accessory.setContentHuggingPriority(.required, for: .horizontal)
            cs += [accessory.trailingAnchor.constraint(equalTo: r.trailingAnchor, constant: -16),
                   accessory.centerYAnchor.constraint(equalTo: tile.centerYAnchor),
                   texts.trailingAnchor.constraint(lessThanOrEqualTo: accessory.leadingAnchor, constant: -10)]
        } else {
            cs.append(texts.trailingAnchor.constraint(equalTo: r.trailingAnchor, constant: -16))
        }
        NSLayoutConstraint.activate(cs)
        r.isAccessibilityElement = accessory == nil || accessory is UILabel
        if r.isAccessibilityElement { r.accessibilityLabel = "\(title). \(detail)" + ((accessory as? UILabel)?.text.map { ". \($0)" } ?? "") }
        return r
    }

    // MARK: Actions

    @objc private func lookTapped(_ card: AppLookCard) {
        guard card.mode != Theme.mode else { return }
        Haptics.impact(.light)
        let mode = card.mode
        guard let window = view.window else { Theme.mode = mode; return }
        UIView.transition(with: window, duration: 0.35, options: [.transitionCrossDissolve, .allowUserInteraction],
                          animations: { Theme.mode = mode; window.layoutIfNeeded() })
    }

    @objc private func hapticsChanged(_ s: UISwitch) {
        Haptics.isEnabled = s.isOn
        Haptics.impact(.light)
    }

    @objc private func musicChanged(_ s: UISwitch) {
        GameSound.musicEnabled = s.isOn
        Haptics.impact(.light)
    }

    @objc private func effectsChanged(_ s: UISwitch) {
        GameSound.effectsEnabled = s.isOn
        Haptics.impact(.light)
        if s.isOn { GameSound.play(.select) }
    }

    @objc private func liveBubblesChanged(_ s: UISwitch) {
        LiveBubbleSettings.isEnabled = s.isOn
        Haptics.impact(.light)
    }

    @objc private func doneTapped() { dismiss(animated: true) }
}

/// One look choice: a tiny preview of the room in that look, its name and a check circle (like iOS Appearance).
final class AppLookCard: UIControl {
    let mode: ThemeMode
    private let preview = UIImageView()
    private let ring = UIView()

    init(mode: ThemeMode) {
        self.mode = mode
        super.init(frame: .zero)
        let selected = Theme.mode == mode
        preview.image = Self.previewImage(day: mode == .daylight, size: CGSize(width: 150, height: 180))
        preview.contentMode = .scaleAspectFill
        preview.clipsToBounds = true
        preview.layer.cornerRadius = 18
        preview.layer.cornerCurve = .continuous
        preview.layer.borderWidth = 0.75
        preview.layer.borderColor = Theme.pick(UIColor(white: 1, alpha: 0.12), UIColor(white: 0, alpha: 0.08)).cgColor
        ring.layer.cornerRadius = 22
        ring.layer.cornerCurve = .continuous
        ring.layer.borderWidth = 2.5
        ring.layer.borderColor = Theme.P.primary.cgColor
        ring.alpha = selected ? 1 : 0
        let name = UILabel()
        name.text = mode == .dusk ? "Dusk" : "Daylight"
        name.font = Theme.pro(15, .semibold)
        name.textColor = Theme.P.text
        name.textAlignment = .center
        let check = UIImageView(image: UIImage(systemName: selected ? "checkmark.circle.fill" : "circle",
                                               withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .regular)))
        check.tintColor = selected ? Theme.P.primary : Theme.P.textFaint
        check.contentMode = .center
        for v in [ring, preview, name, check] as [UIView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            v.isUserInteractionEnabled = false
            addSubview(v)
        }
        NSLayoutConstraint.activate([
            ring.topAnchor.constraint(equalTo: topAnchor),
            ring.leadingAnchor.constraint(equalTo: leadingAnchor),
            ring.trailingAnchor.constraint(equalTo: trailingAnchor),
            ring.heightAnchor.constraint(equalTo: ring.widthAnchor, multiplier: 1.2),
            preview.topAnchor.constraint(equalTo: ring.topAnchor, constant: 4),
            preview.leadingAnchor.constraint(equalTo: ring.leadingAnchor, constant: 4),
            preview.trailingAnchor.constraint(equalTo: ring.trailingAnchor, constant: -4),
            preview.bottomAnchor.constraint(equalTo: ring.bottomAnchor, constant: -4),
            name.topAnchor.constraint(equalTo: ring.bottomAnchor, constant: 10),
            name.centerXAnchor.constraint(equalTo: centerXAnchor),
            check.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 6),
            check.centerXAnchor.constraint(equalTo: centerXAnchor),
            check.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = true
        accessibilityTraits = selected ? [.button, .selected] : .button
        accessibilityLabel = name.text
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet {
            guard isHighlighted != oldValue else { return }
            let down = isHighlighted
            UIMotion.spring(down ? 0.25 : 0.5, damping: down ? 1 : 0.62, {
                self.preview.transform = down ? CGAffineTransform(scaleX: 0.96, y: 0.96) : .identity
            })
        }
    }

    /// The room in a look, independent of the current one: sky, glow, stars or clouds, hills, three game tiles.
    static func previewImage(day: Bool, size: CGSize) -> UIImage {
        GameArt.image(size: size, scale: 0, opaque: true) { ctx, rect in
            if day {
                FlatArt.sky(ctx, rect, top: Theme.Day.skyTop, mid: Theme.Day.skyMid, low: Theme.Day.skyLow)
                FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: rect.maxY), radius: rect.width, color: Theme.Day.horizon, strength: 0.4)
                GameArt.cloud(ctx, CGRect(x: rect.width * 0.08, y: rect.height * 0.1, width: rect.width * 0.42, height: rect.width * 0.14))
                GameArt.cloud(ctx, CGRect(x: rect.width * 0.6, y: rect.height * 0.22, width: rect.width * 0.3, height: rect.width * 0.1), alpha: 0.75)
                FlatArt.hills(ctx, rect, baseline: rect.height * 0.8, amplitude: rect.height * 0.1, color: Theme.Day.farHill, seed: 5, bumps: 2)
                FlatArt.hills(ctx, rect, baseline: rect.height * 0.9, amplitude: rect.height * 0.08, color: Theme.Day.nearHill, seed: 9, bumps: 2)
            } else {
                FlatArt.sky(ctx, rect, top: Theme.Dusk.skyTop, mid: UIColor(hex: 0x1F1C41), low: UIColor(hex: 0x3A2D5C))
                FlatArt.glow(ctx, center: CGPoint(x: rect.midX, y: rect.maxY), radius: rect.width, color: Theme.Dusk.horizon, strength: 0.35)
                FlatArt.stars(ctx, rect, count: 22, seed: 7, maxY: rect.height * 0.45)
                FlatArt.hills(ctx, rect, baseline: rect.height * 0.8, amplitude: rect.height * 0.1, color: Theme.Dusk.farHill, seed: 5, bumps: 2)
                FlatArt.hills(ctx, rect, baseline: rect.height * 0.9, amplitude: rect.height * 0.08, color: Theme.Dusk.nearHill, seed: 9, bumps: 2)
            }
            // Three tiles like the game picker.
            let side = rect.width * 0.22, gap = rect.width * 0.06
            let total = side * 3 + gap * 2
            for i in 0..<3 {
                let r = CGRect(x: (rect.width - total) / 2 + CGFloat(i) * (side + gap), y: rect.height * 0.42, width: side, height: side)
                let path = UIBezierPath(roundedRect: r, cornerRadius: side * 0.26)
                ctx.addPath(path.cgPath)
                ctx.setFillColor((day ? UIColor(white: 1, alpha: 0.75) : UIColor(white: 1, alpha: 0.1)).cgColor)
                ctx.fillPath()
                let accents = day ? [Theme.Day.coral, Theme.Day.sky, Theme.Day.mint] : [Theme.Dusk.coral, Theme.Dusk.sky, Theme.Dusk.mint]
                let dot = r.insetBy(dx: side * 0.3, dy: side * 0.3)
                ctx.setFillColor(accents[i].cgColor)
                ctx.fillEllipse(in: dot)
            }
        }
    }
}
