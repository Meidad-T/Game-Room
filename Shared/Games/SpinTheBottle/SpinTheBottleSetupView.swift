import UIKit

/// A player in the setup strip: seat-coloured initial + name in a glass capsule. Tap to rename or remove.
final class SpinTheBottleNameChip: UIControl {
    private let glass = GlassView()
    private let dot = UILabel()
    private let label = UILabel()
    let playerID: Int

    init(player: SpinTheBottlePlayer, current: Bool) {
        playerID = player.id
        super.init(frame: .zero)
        let color = SpinTheBottleArt.seatColor(player.color)
        glass.isCapsule = true
        glass.tintAlpha = Theme.pick(0.25, 0.4)
        glass.hairline = current ? color : Theme.pick(UIColor(white: 1, alpha: 0.12), UIColor(white: 0, alpha: 0.07))
        glass.isUserInteractionEnabled = false
        dot.text = PlayerCircle.initial(of: player.name)
        dot.font = Theme.pro(11, .bold)
        dot.textAlignment = .center
        dot.textColor = Theme.isDay ? .white : Theme.Dusk.ink
        dot.backgroundColor = color
        dot.layer.cornerRadius = 11
        dot.layer.masksToBounds = true
        label.text = player.name
        label.font = Theme.pro(13, .semibold)
        label.textColor = SpinTheBottleStyle.text
        for v in [glass, dot, label] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; v.isUserInteractionEnabled = false; addSubview(v) }
        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: topAnchor), glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            glass.leadingAnchor.constraint(equalTo: leadingAnchor), glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            heightAnchor.constraint(equalToConstant: 32),
            dot.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 5),
            dot.centerYAnchor.constraint(equalTo: centerYAnchor),
            dot.widthAnchor.constraint(equalToConstant: 22), dot.heightAnchor.constraint(equalToConstant: 22),
            label.leadingAnchor.constraint(equalTo: dot.trailingAnchor, constant: 7),
            label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        isAccessibilityElement = true
        accessibilityLabel = player.name
        accessibilityHint = "Rename or remove"
        accessibilityTraits = .button
    }

    required init?(coder: NSCoder) { fatalError() }

    override var isHighlighted: Bool {
        didSet { UIMotion.spring(0.3, damping: 0.8, { self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.95, y: 0.95) : .identity }) }
    }
}

/// Setup: one card per person (name + one truth + one dare), "Next Person" passes the phone on, "Begin" starts
/// once two or more are in. The buttons ride above the keyboard (`keyboardLayoutGuide`); the content scrolls so the
/// focused field stays visible even on an iPhone SE in the iMessage expanded view.
final class SpinTheBottleSetupView: UIView {
    private unowned let game: SpinTheBottleViewController
    private let scroll = UIScrollView()
    private let stack = UIStackView()
    private let heading = UILabel()
    private let count = UILabel()
    private let strip = UIScrollView()
    private let stripStack = UIStackView()
    let entry = SpinTheBottleEntryCard()
    private let mixSwitch = UISwitch()
    private let buttonRow = UIStackView()
    private var primaryIsBegin: Bool?
    private var beginButton: PillButton?
    private var nextButton: PillButton?
    private var lastScrollHeight: CGFloat = 0
    private weak var focusedField: UIView?
    /// The name the card was prefilled with (Play Again walks through the same players).
    private var prefilled: String?

    init(game: SpinTheBottleViewController) {
        self.game = game
        super.init(frame: .zero)
        heading.text = "Who\u{2019}s playing?"
        heading.font = Theme.pro(24, .bold)
        heading.textColor = SpinTheBottleStyle.text
        heading.accessibilityTraits = .header
        count.font = Theme.digits(15, .semibold)
        count.textColor = SpinTheBottleStyle.dim
        count.setContentHuggingPriority(.required, for: .horizontal)
        let head = UIStackView(arrangedSubviews: [heading, count])
        head.alignment = .lastBaseline
        head.spacing = 8

        strip.showsHorizontalScrollIndicator = false
        strip.alwaysBounceHorizontal = true
        strip.clipsToBounds = false
        stripStack.spacing = 8
        stripStack.translatesAutoresizingMaskIntoConstraints = false
        strip.addSubview(stripStack)

        entry.onChange = { [weak self] in self?.refreshButtons() }
        entry.onSubmit = { [weak self] in self?.nextPerson() }
        entry.onBeginEditing = { [weak self] v in self?.focusedField = v; self?.revealFocused(animated: true) }
        entry.suggestion = { [weak self] kind, current in self?.suggestion(kind, current) }

        let mix = makeMixRow()
        for v in [head, strip, entry, mix] as [UIView] { stack.addArrangedSubview(v) }
        stack.axis = .vertical
        stack.spacing = 14
        stack.setCustomSpacing(12, after: head)
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.keyboardDismissMode = .interactive
        scroll.alwaysBounceVertical = true
        scroll.showsVerticalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        addSubview(scroll)

        buttonRow.axis = .horizontal
        buttonRow.spacing = 10
        buttonRow.distribution = .fillEqually
        buttonRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(buttonRow)

        let keyboardTop = keyboardLayoutGuide.topAnchor
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: buttonRow.topAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 6),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -8),
            stack.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor, constant: -16),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 560),
            strip.heightAnchor.constraint(equalToConstant: 32),
            stripStack.topAnchor.constraint(equalTo: strip.contentLayoutGuide.topAnchor),
            stripStack.bottomAnchor.constraint(equalTo: strip.contentLayoutGuide.bottomAnchor),
            stripStack.leadingAnchor.constraint(equalTo: strip.contentLayoutGuide.leadingAnchor),
            stripStack.trailingAnchor.constraint(equalTo: strip.contentLayoutGuide.trailingAnchor),
            stripStack.heightAnchor.constraint(equalTo: strip.frameLayoutGuide.heightAnchor),
            buttonRow.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            buttonRow.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            buttonRow.heightAnchor.constraint(equalToConstant: 54),
            // Above the keyboard when it's up, 12 pt above the safe area otherwise.
            buttonRow.bottomAnchor.constraint(equalTo: keyboardTop, constant: -12),
            buttonRow.bottomAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.bottomAnchor, constant: -12),
        ])
        let tap = UITapGestureRecognizer(target: self, action: #selector(backgroundTap))
        tap.cancelsTouchesInView = false
        scroll.addGestureRecognizer(tap)
        reload(animated: false)
    }

    required init?(coder: NSCoder) { fatalError() }

    private func makeMixRow() -> UIView {
        let g = GlassView()
        g.cornerRadius = 20
        g.tintAlpha = Theme.pick(0.25, 0.35)
        let title = SpinTheBottleStyle.label("Mix in starter cards", Theme.pro(15, .semibold), SpinTheBottleStyle.text)
        let caption = SpinTheBottleStyle.label("Starter cards always fill in when yours run out.", Theme.pro(12, .regular),
                                               SpinTheBottleStyle.faint, lines: 2)
        let texts = UIStackView(arrangedSubviews: [title, caption])
        texts.axis = .vertical
        texts.spacing = 2
        mixSwitch.isOn = game.model.mixStarters
        mixSwitch.onTintColor = UIColor(hex: SpinTheBottleArt.accent)
        mixSwitch.addTarget(self, action: #selector(mixChanged), for: .valueChanged)
        mixSwitch.accessibilityLabel = "Mix in starter cards"
        let row = UIStackView(arrangedSubviews: [texts, mixSwitch])
        row.alignment = .center
        row.spacing = 12
        row.translatesAutoresizingMaskIntoConstraints = false
        g.content.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: g.content.topAnchor, constant: 12),
            row.bottomAnchor.constraint(equalTo: g.content.bottomAnchor, constant: -12),
            row.leadingAnchor.constraint(equalTo: g.content.leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(equalTo: g.content.trailingAnchor, constant: -14),
        ])
        return g
    }

    // MARK: State

    private var cursorIsNew: Bool { game.model.setupCursor >= game.model.players.count }

    /// Rebuilds the strip, the count and the card for the player under the cursor.
    func reload(animated: Bool) {
        let m = game.model
        count.text = "\(m.players.count) / \(SpinTheBottleModel.maxPlayers)"
        count.accessibilityLabel = "\(m.players.count) of \(SpinTheBottleModel.maxPlayers) players"
        stripStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for (i, p) in m.players.enumerated() {
            let chip = SpinTheBottleNameChip(player: p, current: i == m.setupCursor)
            chip.addTarget(self, action: #selector(chipTapped(_:)), for: .touchUpInside)
            stripStack.addArrangedSubview(chip)
        }
        strip.isHidden = m.players.isEmpty
        if cursorIsNew {
            prefilled = m.players.isEmpty ? game.ownerName : nil
            entry.configure(number: m.players.count + 1, colorIndex: m.freeColor(), name: prefilled)
        } else {
            let p = m.players[m.setupCursor]
            prefilled = p.name
            entry.configure(number: m.setupCursor + 1, colorIndex: p.color, name: p.name)
        }
        refreshButtons()
        layoutIfNeeded()
        if let chip = stripStack.arrangedSubviews.indices.contains(m.setupCursor) ? stripStack.arrangedSubviews[m.setupCursor] : stripStack.arrangedSubviews.last {
            strip.scrollRectToVisible(chip.frame.insetBy(dx: -16, dy: 0), animated: animated)
        }
    }

    private func refreshButtons() {
        let m = game.model
        let full = cursorIsNew && m.players.count >= SpinTheBottleModel.maxPlayers
        let empty = entry.isEmpty(prefilled: prefilled)
        let beginPrimary = empty || full
        if primaryIsBegin != beginPrimary {
            primaryIsBegin = beginPrimary
            buttonRow.arrangedSubviews.forEach { $0.removeFromSuperview() }
            let begin = PillButton(title: m.started ? "Back to Game" : "Begin", filled: beginPrimary)
            begin.addTarget(self, action: #selector(beginTapped), for: .touchUpInside)
            let next = PillButton(title: "Next Person", filled: !beginPrimary)
            next.addTarget(self, action: #selector(nextTapped), for: .touchUpInside)
            // The primary button sits on the trailing side.
            for b in beginPrimary ? [next, begin] : [begin, next] { buttonRow.addArrangedSubview(b) }
            beginButton = begin
            nextButton = next
        }
        let named = !SpinTheBottleModel.clean(entry.name, max: SpinTheBottleModel.maxNameLength).isEmpty
        let wouldHave = m.players.count + (cursorIsNew && named && !full ? 1 : 0)
        beginButton?.isEnabled = wouldHave >= SpinTheBottleModel.minPlayers || m.started
        beginButton?.alpha = beginButton?.isEnabled == true ? 1 : 0.45
        nextButton?.isEnabled = !full
        nextButton?.alpha = full ? 0.45 : 1
    }

    private func suggestion(_ kind: SpinTheBottleKind, _ current: String) -> String? {
        let taken = Set(game.model.cards.map { $0.text.lowercased() } + [current.lowercased()])
        let pool = SpinTheBottleDeck.cards(kind).filter { !taken.contains($0.text.lowercased()) }
        guard !pool.isEmpty else { return nil }
        return game.updateWithRandom { _, rng in rng.pick(pool).text }
    }

    // MARK: Actions

    @objc private func mixChanged() {
        Haptics.selection()
        game.update { $0.mixStarters = mixSwitch.isOn }
    }

    @objc private func nextTapped() { nextPerson() }

    private func message(for problem: SpinTheBottleModel.AddProblem) -> String {
        switch problem {
        case .emptyName: return "Add a name first."
        case .duplicateName: return "Already playing. Add an initial?"
        case .tableFull: return "The table is full (12 players)."
        }
    }

    /// Commits the card and slides in a fresh one for the next person ("Pass the phone to your left").
    func nextPerson() {
        let result = game.update { $0.commitEntry(name: entry.name, truth: entry.truth.value, dare: entry.dare.value) }
        switch result {
        case .failure(let problem):
            entry.showProblem(message(for: problem))
            Haptics.notify(.warning)
        case .success:
            Haptics.impact(.light)
            GameSound.play(.pop)
            UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseIn], animations: {
                self.entry.alpha = 0
                self.entry.transform = CGAffineTransform(translationX: -24, y: 0)
            }, completion: { _ in
                self.reload(animated: true)
                self.entry.transform = CGAffineTransform(translationX: 40, y: 0)
                UIMotion.spring(0.55, damping: 0.82, { self.entry.alpha = 1; self.entry.transform = .identity })
                if self.entry.nameField.text?.isEmpty ?? true { self.entry.nameField.becomeFirstResponder() } else { self.endEditing(true) }
                self.scroll.setContentOffset(.zero, animated: true)
            })
            if game.model.players.count < SpinTheBottleModel.maxPlayers || !cursorIsNew {
                SpinTheBottleToast.show("Pass the phone to your left", symbol: "arrow.uturn.left", in: self, top: 2)
            }
        }
    }

    @objc private func beginTapped() {
        // A filled-in card joins first; an untouched one is ignored.
        if !entry.isEmpty(prefilled: prefilled), !(cursorIsNew && game.model.players.count >= SpinTheBottleModel.maxPlayers) {
            let result = game.update { $0.commitEntry(name: entry.name, truth: entry.truth.value, dare: entry.dare.value) }
            if case .failure(let problem) = result {
                entry.showProblem(message(for: problem))
                Haptics.notify(.warning)
                return
            }
        }
        guard game.model.canPlay else {
            entry.showProblem("Add at least two players.")
            return
        }
        Haptics.impact(.medium)
        GameSound.play(.go)
        endEditing(true)
        game.beginPlay()
    }

    @objc private func chipTapped(_ chip: SpinTheBottleNameChip) {
        guard let p = game.model.player(chip.playerID) else { return }
        let c = game.model.counts(for: p.id)
        let sheet = UIAlertController(title: p.name, message: SpinTheBottlePlayersViewController.countText(c), preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Rename", style: .default) { [weak self] _ in self?.rename(p) })
        sheet.addAction(UIAlertAction(title: "Remove", style: .destructive) { [weak self] _ in
            self?.game.update { $0.remove(p.id) }
            self?.reload(animated: true)
        })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        sheet.popoverPresentationController?.sourceView = chip
        sheet.popoverPresentationController?.sourceRect = chip.bounds
        game.presentThemed(sheet)
    }

    private func rename(_ p: SpinTheBottlePlayer) {
        game.askName(title: "Rename", current: p.name) { [weak self] name in
            guard let self else { return nil }
            if let problem = self.game.update({ $0.rename(p.id, to: name) }) { return self.message(for: problem) }
            self.reload(animated: false)
            return nil
        }
    }

    @objc private func backgroundTap(_ g: UITapGestureRecognizer) {
        let p = g.location(in: entry)
        if !entry.bounds.contains(p) { endEditing(true) }
    }

    // MARK: Keyboard

    func focusName() { entry.nameField.becomeFirstResponder() }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The keyboard guide moved the buttons: keep the focused field in view.
        if abs(scroll.bounds.height - lastScrollHeight) > 1 {
            lastScrollHeight = scroll.bounds.height
            revealFocused(animated: false)
        }
    }

    private func revealFocused(animated: Bool) {
        guard let f = focusedField, f.isDescendant(of: scroll), f.window != nil else { return }
        let r = f.convert(f.bounds, to: scroll).insetBy(dx: 0, dy: -12)
        scroll.scrollRectToVisible(r, animated: animated)
    }
}
