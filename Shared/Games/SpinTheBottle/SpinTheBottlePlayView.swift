import UIKit

/// The play screen: "ROUND 4 · Dana's spin", the table, a hint band, and the reveal card flow
/// (Truth or dare? -> the card -> Done; out-of-cards; Play Again).
final class SpinTheBottlePlayView: UIView {
    enum Phase: Equatable {
        case idle, spinning
        case choosing(Int)
        case showing(Int, SpinTheBottleKind)
        case outOfCards(Int, SpinTheBottleKind)
    }

    private unowned let game: SpinTheBottleViewController
    private let eyebrow = UILabel()
    private let status = UILabel()
    let table = SpinTheBottleTableView()
    private let hint = UILabel()
    let playersButton = SpinTheBottleGlassButton(title: "Players", symbol: "person.2.fill")
    private var card: SpinTheBottleRevealCard?
    private(set) var phase: Phase = .idle
    private var anotherUsed = false
    private var idleWork: DispatchWorkItem?
    private var tableFit: CGAffineTransform = .identity
    static let statusBand: CGFloat = 52
    static let hintBand: CGFloat = 52

    init(game: SpinTheBottleViewController) {
        self.game = game
        super.init(frame: .zero)
        eyebrow.textAlignment = .center
        status.font = Theme.pro(22, .bold)
        status.textColor = SpinTheBottleStyle.text
        status.textAlignment = .center
        status.adjustsFontSizeToFitWidth = true
        status.minimumScaleFactor = 0.7
        status.accessibilityTraits = .header
        hint.font = Theme.pro(13, .medium)
        hint.textColor = Theme.pick(UIColor(white: 1, alpha: 0.6), Theme.Day.ink.withAlphaComponent(0.55))
        hint.textAlignment = .center
        for v in [table, eyebrow, status, hint] as [UIView] { addSubview(v) }
        playersButton.addTarget(self, action: #selector(openPlayers), for: .touchUpInside)

        table.targetProvider = { [weak self] in
            guard let self else { return nil }
            return self.game.updateWithRandom { m, rng in
                let i = m.chooseTarget(using: &rng)
                return (i, m.landingAngle(for: i, using: &rng))
            }
        }
        table.onSpinStarted = { [weak self] in self?.spinStarted() }
        table.onLanded = { [weak self] i in self?.landed(i) }
        table.onWeakDrag = { [weak self] in self?.nudgeHint("Give it a flick") }
        reloadSeats()
        refreshStatus()
        setHint("Flick the bottle to spin", visible: true)
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit { idleWork?.cancel() }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width, bottom = safeAreaInsets.bottom
        eyebrow.frame = CGRect(x: 20, y: 2, width: w - 40, height: 16)
        status.frame = CGRect(x: 20, y: 19, width: w - 40, height: 28)
        let tableH = max(160, bounds.height - Self.statusBand - Self.hintBand - bottom)
        // bounds + center (not frame): the table may carry the "step back" transform while a card is up.
        let b = CGRect(x: 0, y: 0, width: w, height: tableH)
        if table.bounds != b { table.bounds = b }
        let c = CGPoint(x: w / 2, y: Self.statusBand + tableH / 2)
        if table.center != c { table.center = c }
        table.layoutIfNeeded()
        hint.frame = CGRect(x: 20, y: Self.statusBand + tableH + 4, width: w - 40, height: Self.hintBand - 12)
        let t = card == nil ? .identity : fitTransform()
        if table.transform != t { table.transform = t }
    }

    /// Steps the table back (scale + lift) so the disc stays visible above the reveal card.
    private func fitTransform() -> CGAffineTransform {
        guard let card else { return .identity }
        let top = Self.statusBand - 6
        let bottomY = card.frame.minY - 6
        let tableFrame = table.bounds.offsetBy(dx: table.center.x - table.bounds.width / 2, dy: table.center.y - table.bounds.height / 2)
        let disc = table.discFrame.offsetBy(dx: tableFrame.minX, dy: tableFrame.minY)
        let need = disc.height + 18   // + the name labels under the bottom seat
        let s = min(1, max(0.5, (bottomY - top) / need))
        let wantCenter = min(disc.midY, top + (bottomY - top) / 2)
        let c = table.center
        let ty = wantCenter - c.y - s * (disc.midY - c.y)
        return CGAffineTransform(translationX: 0, y: ty).scaledBy(x: s, y: s)
    }

    // MARK: State

    func reloadSeats() {
        let m = game.model
        let seats = m.players.enumerated().map { i, p in
            SpinTheBottleTableView.Seat(name: p.name, color: p.color, avatar: game.avatar(for: p))
        }
        table.configure(seats: seats, spinner: m.spinnerIndex, angle: m.bottleAngle)
        playersButton.title = "Players · \(m.players.count)"
        playersButton.accessibilityLabel = "Players, \(m.players.count)"
    }

    private func refreshStatus() {
        let m = game.model
        eyebrow.attributedText = Theme.label("Round \(m.spins + 1)", size: 11, color: SpinTheBottleStyle.eyebrow)
        guard m.players.indices.contains(m.spinnerIndex) else { status.text = nil; return }
        let p = m.players[m.spinnerIndex]
        let s = NSMutableAttributedString(string: p.name, attributes: [.foregroundColor: SpinTheBottleArt.seatText(p.color)])
        s.append(NSAttributedString(string: "\u{2019}s spin", attributes: [.foregroundColor: SpinTheBottleStyle.text]))
        status.attributedText = s
        status.accessibilityLabel = "Round \(m.spins + 1). \(p.name)'s spin"
    }

    private func setHint(_ text: String, visible: Bool) {
        hint.text = text
        UIView.animate(withDuration: 0.3) { self.hint.alpha = visible ? 1 : 0 }
    }

    private func nudgeHint(_ text: String) {
        setHint(text, visible: true)
        hint.transform = CGAffineTransform(scaleX: 1.08, y: 1.08)
        UIMotion.spring(0.5, damping: 0.55, { self.hint.transform = .identity })
        Haptics.impact(.light)
        scheduleIdle()
    }

    /// After 8 s without a spin, the hint comes back with a small wiggle of the bottle.
    private func scheduleIdle() {
        idleWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.phase == .idle, self.window != nil else { return }
            self.setHint("Flick the bottle to spin", visible: true)
            self.table.wiggle()
            self.scheduleIdle()
        }
        idleWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: work)
    }

    func didAppear() {
        table.popInSeats()
        if phase == .idle, let id = game.model.pendingReveal {
            if let i = game.model.index(of: id) { resumeReveal(i) } else { game.update { $0.pendingReveal = nil } }
        }
        scheduleIdle()
    }

    /// Reopened (Close, a collapse, a relaunch, a look change) while someone's truth or dare was still open:
    /// back to their "Truth or dare?" card, so nobody skips their turn.
    private func resumeReveal(_ i: Int) {
        phase = .choosing(i)
        table.chosenIndex = i
        table.isSpinEnabled = false
        playersButton.isEnabled = false
        playersButton.alpha = 0.45
        hint.alpha = 0
        showChoice(i)
    }

    private func spinStarted() {
        phase = .spinning
        idleWork?.cancel()
        setHint(hint.text ?? "", visible: false)
        playersButton.isEnabled = false
        UIView.animate(withDuration: 0.2) { self.playersButton.alpha = 0.45 }
    }

    private func landed(_ i: Int) {
        // The seat vanished mid-spin: back to a spinnable table instead of a reveal that never comes.
        guard player(i) != nil else { done(); return }
        game.update { $0.land(on: i, angle: table.angle) }
        phase = .choosing(i)
        table.isSpinEnabled = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, self.phase == .choosing(i) else { return }
            self.showChoice(i)
        }
    }

    // MARK: Reveal flow

    private func player(_ i: Int) -> SpinTheBottlePlayer? {
        game.model.players.indices.contains(i) ? game.model.players[i] : nil
    }

    func showChoice(_ i: Int) {
        guard let p = player(i) else { return }
        phase = .choosing(i)
        anotherUsed = false
        presentCard { card in
            card.configure(eyebrow: p.name, accent: SpinTheBottleArt.seatColor(p.color), title: "Truth or dare?",
                           actions: [.init(title: "Truth", style: .tinted(SpinTheBottleArt.truthColor)) { [weak self] in self?.pick(.truth, i) },
                                     .init(title: "Dare", style: .tinted(SpinTheBottleArt.dareColor)) { [weak self] in self?.pick(.dare, i) }],
                           link: ("Surprise me", { [weak self] in self?.pick(Bool.random() ? .truth : .dare, i) }))
        }
    }

    private func pick(_ kind: SpinTheBottleKind, _ i: Int) {
        guard let p = player(i) else { return }
        Haptics.selection()
        GameSound.play(.select)
        if game.model.needsOutOfCards(kind, for: p.id) {
            showOutOfCards(i, kind)
        } else {
            showCard(i, kind)
        }
    }

    func showCard(_ i: Int, _ kind: SpinTheBottleKind) {
        guard let p = player(i) else { return }
        let draw = game.updateWithRandom { m, rng in m.draw(kind, for: p.id, using: &rng) }
        phase = .showing(i, kind)
        if draw.reshuffled { SpinTheBottleToast.show("Shuffled the deck", symbol: "shuffle", in: self, top: 6) }
        var actions: [SpinTheBottleRevealCard.Action] = []
        if !anotherUsed {
            actions.append(.init(title: "Another One", style: .secondary) { [weak self] in
                self?.anotherUsed = true
                Haptics.selection()
                self?.showCard(i, kind)
            })
        }
        actions.append(.init(title: "Done", style: .primary) { [weak self] in self?.done() })
        presentCard { card in
            card.configure(eyebrow: "\(kind.title) for \(p.name)", accent: SpinTheBottleArt.color(kind), title: nil,
                           cardText: draw.card.text, source: draw.card.isStarter ? "Starter card" : "Written by someone here",
                           actions: actions)
        }
        Haptics.notify(.success)
        GameSound.play(.cardFlip)
    }

    func showOutOfCards(_ i: Int, _ kind: SpinTheBottleKind) {
        phase = .outOfCards(i, kind)
        presentCard { card in
            card.configure(eyebrow: "All cards played", accent: Theme.P.gold,
                           title: kind == .truth ? "That\u{2019}s every truth!" : "That\u{2019}s every dare!",
                           bodyText: "Write a fresh round, or keep going with starter cards.",
                           actions: [.init(title: "Play Again", style: .secondary) { [weak self] in self?.game.playAgain() },
                                     .init(title: "Keep Going", style: .primary) { [weak self] in
                                         self?.game.update { $0.keepGoing = true }
                                         self?.showCard(i, kind)
                                     }])
        }
        Haptics.notify(.warning)
    }

    private func done() {
        Haptics.impact(.light)
        GameSound.play(.tap)
        game.update { $0.pendingReveal = nil }
        dismissCard()
        phase = .idle
        table.chosenIndex = nil
        table.spinnerIndex = game.model.spinnerIndex
        table.isSpinEnabled = true
        playersButton.isEnabled = true
        UIView.animate(withDuration: 0.25) { self.playersButton.alpha = 1 }
        refreshStatus()
        status.alpha = 0
        UIMotion.spring(0.5, { self.status.alpha = 1 })
        scheduleIdle()
    }

    /// Shows the card (rising from +40 pt) or cross-fades its content, then refits the table above it.
    private func presentCard(_ configure: (SpinTheBottleRevealCard) -> Void) {
        if let card {
            UIView.transition(with: card, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction],
                              animations: { configure(card) })
            UIMotion.spring(0.5, damping: 0.86, { self.layoutIfNeeded(); self.table.transform = self.fitTransform() })
            return
        }
        let c = SpinTheBottleRevealCard()
        configure(c)
        c.translatesAutoresizingMaskIntoConstraints = false
        addSubview(c)
        let side = c.widthAnchor.constraint(equalTo: widthAnchor, constant: -28)
        side.priority = .defaultHigh
        NSLayoutConstraint.activate([
            c.centerXAnchor.constraint(equalTo: centerXAnchor),
            side,
            c.widthAnchor.constraint(lessThanOrEqualToConstant: 420),
            c.bottomAnchor.constraint(lessThanOrEqualTo: safeAreaLayoutGuide.bottomAnchor, constant: -6),
            c.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -14),
            { let b = c.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14); b.priority = .defaultLow; return b }(),
        ])
        card = c
        layoutIfNeeded()
        c.alpha = 0
        c.transform = CGAffineTransform(translationX: 0, y: 40)
        UIView.animate(withDuration: 0.55, delay: 0, usingSpringWithDamping: 0.85, initialSpringVelocity: 0.3,
                       options: [.allowUserInteraction, .beginFromCurrentState], animations: {
            c.alpha = 1
            c.transform = .identity
            self.table.transform = self.fitTransform()
        })
    }

    private func dismissCard() {
        guard let c = card else { return }
        card = nil
        UIView.animate(withDuration: 0.25, delay: 0, options: [.curveEaseIn, .beginFromCurrentState], animations: {
            c.alpha = 0
            c.transform = CGAffineTransform(translationX: 0, y: 30)
        }, completion: { _ in c.removeFromSuperview() })
        UIMotion.spring(0.6, damping: 0.85, { self.table.transform = .identity })
    }

    @objc private func openPlayers() {
        // Not while the bottle is held or winding up either (the spin would start under the sheet).
        guard phase == .idle, !table.isSpinning, !table.isTracking else { return }
        game.presentPlayers()
    }

    /// The Players sheet changed the table.
    func playersChanged() {
        reloadSeats()
        refreshStatus()
    }

    // MARK: Demo hooks (DEBUG Lab flags)

    /// Spin to a chosen seat, frozen at `fraction` of the spin (nil = animate).
    func demoSpin(freeze fraction: Double?) {
        table.freezeFraction = fraction
        table.startSpin(speed: 16)
    }

    func demoLand() {
        let i = game.updateWithRandom { m, rng in m.chooseTarget(using: &rng) }
        let a = game.updateWithRandom { m, rng in m.landingAngle(for: i, using: &rng) }
        spinStarted()
        table.land(on: i, angle: a)
    }

    /// `-spinDemo auto`: spin, pick, Done, forever.
    func demoAutoStep() {
        guard window != nil else { return }
        switch phase {
        case .idle: table.tapSpin()
        case .choosing(let i): pick(Bool.random() ? .truth : .dare, i)
        case .showing: done()
        case .outOfCards(let i, let k): game.update { $0.keepGoing = true }; showCard(i, k)
        case .spinning: break
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (phase == .spinning ? 1 : 1.6)) { [weak self] in self?.demoAutoStep() }
    }
}
