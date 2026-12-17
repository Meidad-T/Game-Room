import UIKit

/// The LOBBY screen of a live group game (docs/specs/LIVE_PLAY.md §2): game icon + name, one row per joined player
/// (avatar, name, green "Ready"), "Waiting…" spots for chat members who haven't joined (known faces from the
/// RecordBook), a host badge, and the one action that fits: Join / "Waiting for <host> to start…" / the host's green
/// Start capsule (enabled at `minSeats`). Close leaves (no un-join in v1); the host may cancel. Game-agnostic: the
/// container (`LiveHostViewController`) does the networking and calls `update(_:)` whenever the lobby changes.
@MainActor
final class LobbyViewController: UIViewController {
    var onJoin: (() -> Void)?
    var onStart: (() -> Void)?
    var onCancel: (() -> Void)?
    var onClose: (() -> Void)?

    private let descriptor: GameDescriptor
    private let transport: MatchTransport
    private let store: MatchStore
    private let icon: (CGContext, CGRect) -> Void
    private(set) var lobby: LiveLobby
    private var shownIDs: Set<String> = []
    private var themeObserver: NSObjectProtocol?

    private let background = RoomBackgroundView()
    private let closeButton = UIButton(type: .system)
    private let closeGlass = GlassView()
    private let iconView = UIImageView()
    private let eyebrow = UILabel()
    private let titleLabel = UILabel()
    private let metaLabel = UILabel()
    private let card = GlassView()
    private let scroll = UIScrollView()
    private let rows = UIStackView()
    private let status = UILabel()
    private var primary: PillButton?
    private let footer = UIStackView()
    private let cancelButton = UIButton(type: .system)
    private var cardHeight: NSLayoutConstraint!
    /// "Tap Send to share" — my lobby packet could only be staged in the compose field (same chip as the game).
    private let sendChip = LiveToastView()
    private var wantsSendHint = false

    init(descriptor: GameDescriptor, lobby: LiveLobby, transport: MatchTransport, store: MatchStore,
         icon: @escaping (CGContext, CGRect) -> Void) {
        self.descriptor = descriptor; self.lobby = lobby; self.transport = transport; self.store = store; self.icon = icon
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var me: String { transport.localPlayerID }
    private var isHost: Bool { lobby.host == me }
    private var joined: Bool { lobby.contains(me) }
    private var minSeats: Int { descriptor.live?.minSeats ?? 2 }
    private var hostName: String {
        lobby.hostMember.flatMap { PlayerProfile(wire: $0.profile).name } ?? "the host"
    }

    // MARK: View

    override func viewDidLoad() {
        super.viewDidLoad()
        background.frame = view.bounds
        background.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(background)

        iconView.layer.cornerRadius = 18
        iconView.layer.cornerCurve = .continuous
        iconView.layer.masksToBounds = true
        eyebrow.textAlignment = .center
        titleLabel.font = Theme.pro(28, .bold)
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontSizeToFitWidth = true
        titleLabel.minimumScaleFactor = 0.7
        metaLabel.font = UIFont.monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        metaLabel.textAlignment = .center
        let header = UIStackView(arrangedSubviews: [iconView, eyebrow, titleLabel, metaLabel])
        header.axis = .vertical
        header.alignment = .center
        header.spacing = 4
        header.setCustomSpacing(14, after: iconView)

        card.cornerRadius = 24
        card.tintAlpha = 0.22
        rows.axis = .vertical
        rows.spacing = 0
        scroll.alwaysBounceVertical = false
        scroll.showsVerticalScrollIndicator = false
        card.content.addSubview(scroll)
        scroll.addSubview(rows)

        status.font = Theme.pro(15, .regular)
        status.textAlignment = .center
        status.numberOfLines = 2
        cancelButton.titleLabel?.font = Theme.pro(15, .semibold)
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        footer.axis = .vertical
        footer.alignment = .fill
        footer.spacing = 12

        closeGlass.isCapsule = true
        closeGlass.tintAlpha = 0.12
        closeGlass.isUserInteractionEnabled = false
        closeButton.setImage(UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .bold)), for: .normal)
        closeButton.accessibilityLabel = "Close"
        closeButton.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)

        for v in [header, card, footer, closeButton, closeGlass, scroll, rows] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        for v in [header, card, footer, closeGlass, closeButton] as [UIView] { view.addSubview(v) }

        let safe = view.safeAreaLayoutGuide
        cardHeight = card.heightAnchor.constraint(equalToConstant: 100)
        cardHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            closeButton.topAnchor.constraint(equalTo: safe.topAnchor, constant: 12),
            closeButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            closeButton.widthAnchor.constraint(equalToConstant: 36), closeButton.heightAnchor.constraint(equalToConstant: 36),
            closeGlass.topAnchor.constraint(equalTo: closeButton.topAnchor), closeGlass.bottomAnchor.constraint(equalTo: closeButton.bottomAnchor),
            closeGlass.leadingAnchor.constraint(equalTo: closeButton.leadingAnchor), closeGlass.trailingAnchor.constraint(equalTo: closeButton.trailingAnchor),

            header.topAnchor.constraint(equalTo: safe.topAnchor, constant: 22),
            header.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 56),
            header.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -56),
            iconView.widthAnchor.constraint(equalToConstant: 68), iconView.heightAnchor.constraint(equalToConstant: 68),

            card.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 20),
            card.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 16),
            card.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -16),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 520),
            card.bottomAnchor.constraint(lessThanOrEqualTo: footer.topAnchor, constant: -18),
            cardHeight,

            scroll.topAnchor.constraint(equalTo: card.content.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: card.content.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: card.content.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: card.content.trailingAnchor),
            rows.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 6),
            rows.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor, constant: -6),
            rows.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor),

            footer.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 24),
            footer.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -24),
            footer.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -14),
        ])
        sendChip.translatesAutoresizingMaskIntoConstraints = false
        sendChip.setText("Tap Send to share", symbol: "arrow.up.circle.fill")
        sendChip.alpha = wantsSendHint ? 1 : 0
        view.addSubview(sendChip)
        NSLayoutConstraint.activate([
            sendChip.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -12),
            sendChip.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            sendChip.leadingAnchor.constraint(greaterThanOrEqualTo: safe.leadingAnchor, constant: 16),
        ])
        themeObserver = NotificationCenter.default.addObserver(forName: Theme.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.render(animated: false) }
        }
        render(animated: false)
        for (i, v) in [header, card, footer].enumerated() { UIMotion.enter(v, rise: 12, delay: 0.05 * Double(i)) }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let h = rows.systemLayoutSizeFitting(CGSize(width: card.bounds.width, height: 0),
                                             withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height + 12
        if abs(cardHeight.constant - h) > 0.5 { cardHeight.constant = h }
    }

    // MARK: Content

    /// The lobby changed (a join arrived, or mine went out). Idempotent: the same lobby again (polling, a packet seen
    /// twice) changes nothing on screen. Returns whether anything changed.
    @discardableResult
    func update(_ lobby: LiveLobby) -> Bool {
        guard lobby != self.lobby else { return false }
        let grew = lobby.members.count > self.lobby.members.count
        self.lobby = lobby
        guard isViewLoaded else { return true }
        render(animated: true)
        if grew { Haptics.impact(.light) }
        return true
    }

    /// My last lobby packet (join / start / cancel) could only be staged: show "Tap Send to share" until a send works.
    func setSendHint(_ visible: Bool) {
        wantsSendHint = visible
        guard isViewLoaded, (sendChip.alpha > 0.5) != visible else { return }
        if visible {
            sendChip.transform = CGAffineTransform(translationX: 0, y: 8).scaledBy(x: 0.96, y: 0.96)
            UIMotion.spring(0.5, damping: 0.8, { self.sendChip.alpha = 1; self.sendChip.transform = .identity })
        } else {
            UIMotion.spring(0.25, damping: 1, { self.sendChip.alpha = 0 })
        }
    }

    var isSendHintVisible: Bool { wantsSendHint }

    private func render(animated: Bool) {
        let p = Theme.P
        closeGlass.restyle()
        card.restyle()
        closeButton.tintColor = p.text
        iconView.image = GameArt.image(size: CGSize(width: 68, height: 68)) { [icon] ctx, rect in icon(ctx, rect) }
        eyebrow.attributedText = Theme.label("Group game", size: 11,
                                             color: Theme.pick(Theme.Dusk.glow.withAlphaComponent(0.85), Theme.Day.ink.withAlphaComponent(0.45)))
        titleLabel.text = descriptor.name
        titleLabel.textColor = p.text
        let r = descriptor.seatRange
        let seconds = descriptor.live?.turnSeconds ?? 25
        metaLabel.text = "\(r.lowerBound)–\(r.upperBound) players · \(seconds) s a move"
        metaLabel.textColor = p.textDim
        status.textColor = p.textDim
        cancelButton.setTitleColor(p.textDim, for: .normal)

        rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let seated = Array(lobby.members.prefix(descriptor.seats))
        for (i, m) in seated.enumerated() {
            let isNew = animated && !shownIDs.contains(m.id)
            let row = LobbyRow(member: m, seat: i, isHost: m.id == lobby.host, isMe: m.id == me)
            if i > 0 { rows.addArrangedSubview(LobbyRow.separator()) }
            rows.addArrangedSubview(row)
            if isNew { row.popIn() }
        }
        for (k, w) in waitingSpots().enumerated() {
            rows.addArrangedSubview(LobbyRow.separator())
            rows.addArrangedSubview(LobbyRow(waiting: w, index: k))
        }
        shownIDs = Set(lobby.members.map(\.id))
        renderFooter()
        view.setNeedsLayout()
        if animated {
            UIMotion.spring(0.45, damping: 0.86, { self.view.layoutIfNeeded() })
        }
    }

    /// Chat members who haven't joined: count = chat size − joined (never past `seats`), known faces first.
    private func waitingSpots() -> [(name: String?, profile: String)] {
        let chatSize = transport.remotePlayerIDs.count + 1
        let free = max(0, min(descriptor.seats, chatSize) - min(lobby.members.count, descriptor.seats))
        guard free > 0, !lobby.cancelled else { return [] }
        var known: [(name: String?, profile: String)] = []
        for remote in transport.remotePlayerIDs {
            guard let p = store.records.knownPerson(remote: remote), !lobby.contains(p.id) else { continue }
            known.append((PlayerProfile(wire: p.profile).name, p.profile))
        }
        let shown = Array(known.prefix(free))
        return shown + Array(repeating: (name: nil, profile: ""), count: free - shown.count)
    }

    private func renderFooter() {
        footer.arrangedSubviews.forEach { $0.removeFromSuperview() }
        primary = nil
        let count = min(lobby.members.count, descriptor.seats)
        let full = lobby.members.count >= descriptor.seats
        var button: PillButton?
        if lobby.cancelled {
            status.text = isHost ? "You cancelled this game." : "\(hostName) cancelled this game."
            button = PillButton(title: "Close", filled: false)
            button?.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        } else if isHost {
            let need = max(0, minSeats - count)
            status.text = need > 0 ? "Waiting for \(need) more \(need == 1 ? "player" : "players") to join…"
                                   : "\(count) of \(descriptor.seats) ready · start when everyone's in"
            let start = PillButton(title: "Start", filled: true, color: Theme.P.mint)
            start.isEnabled = need == 0
            start.alpha = need == 0 ? 1 : 0.42
            start.accessibilityLabel = need == 0 ? "Start the game" : "Start (needs \(minSeats) players)"
            start.addTarget(self, action: #selector(startTapped), for: .touchUpInside)
            button = start
        } else if joined {
            status.text = "You're in. Waiting for \(hostName) to start…"
        } else if full {
            status.text = "This game is full."
            button = PillButton(title: "Close", filled: false)
            button?.addTarget(self, action: #selector(closeTapped), for: .touchUpInside)
        } else {
            status.text = "\(hostName) invited the chat to play."
            let join = PillButton(title: "Join", filled: true)
            join.addTarget(self, action: #selector(joinTapped), for: .touchUpInside)
            button = join
        }
        footer.addArrangedSubview(status)
        if let b = button {
            b.heightAnchor.constraint(equalToConstant: 54).isActive = true
            footer.addArrangedSubview(b)
            primary = b
        }
        if isHost, !lobby.cancelled {
            cancelButton.setTitle("Cancel game", for: .normal)
            footer.addArrangedSubview(cancelButton)
            footer.setCustomSpacing(2, after: button ?? status)
        }
    }

    // MARK: Actions

    @objc private func joinTapped() { Haptics.impact(.light); onJoin?() }
    @objc private func startTapped() { Haptics.notify(.success); onStart?() }
    @objc private func cancelTapped() { onCancel?() }
    @objc private func closeTapped() { onClose?() }

    /// Lab automation: tap Start / Join as the local player would.
    func autoTapStart() { if primary?.isEnabled == true, isHost { startTapped() } }
}

/// One lobby row: a joined player (avatar, name, host badge, green "Ready") or a "Waiting…" spot.
private final class LobbyRow: UIView {
    private let avatar = UIImageView()
    private let ring = CAShapeLayer()

    static func separator() -> UIView {
        let v = UIView()
        v.backgroundColor = Theme.pick(UIColor(white: 1, alpha: 0.08), UIColor(white: 0, alpha: 0.06))
        v.translatesAutoresizingMaskIntoConstraints = false
        v.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
        let wrap = UIView()
        wrap.addSubview(v)
        NSLayoutConstraint.activate([
            v.leadingAnchor.constraint(equalTo: wrap.leadingAnchor, constant: 70),
            v.trailingAnchor.constraint(equalTo: wrap.trailingAnchor, constant: -16),
            v.topAnchor.constraint(equalTo: wrap.topAnchor), v.bottomAnchor.constraint(equalTo: wrap.bottomAnchor),
        ])
        return wrap
    }

    init(member m: LiveLobby.Member, seat: Int, isHost: Bool, isMe: Bool) {
        super.init(frame: .zero)
        let p = Theme.P
        let profile = PlayerProfile(wire: m.profile)
        let name = isMe ? "You" : (profile.name ?? "Player \(seat + 1)")
        let color = Theme.seatColor(seat)
        avatar.image = AvatarRenderer.image(code: m.profile, diameter: 40) ?? Self.initialImage(name, color: color)
        let title = UILabel()
        title.text = name
        title.font = Theme.pro(17, .semibold)
        title.textColor = p.text
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let nameRow = UIStackView(arrangedSubviews: [title])
        nameRow.spacing = 8
        nameRow.alignment = .center
        if isHost { nameRow.addArrangedSubview(Self.badge("Host")) }
        let ready = UIImageView(image: UIImage(systemName: "checkmark.circle.fill",
                                               withConfiguration: UIImage.SymbolConfiguration(pointSize: 20, weight: .semibold)))
        ready.tintColor = p.mint
        let readyLabel = UILabel()
        readyLabel.text = "Ready"
        readyLabel.font = Theme.pro(14, .semibold)
        readyLabel.textColor = p.mint
        let right = UIStackView(arrangedSubviews: [readyLabel, ready])
        right.spacing = 6
        right.alignment = .center
        build(left: nameRow, right: right, ringColor: color, dashed: false)
        accessibilityLabel = "\(name)\(isHost ? ", host" : ""), ready"
        isAccessibilityElement = true
    }

    init(waiting w: (name: String?, profile: String), index: Int) {
        super.init(frame: .zero)
        let p = Theme.P
        if !w.profile.isEmpty, let img = AvatarRenderer.image(code: w.profile, diameter: 40) {
            avatar.image = img
            avatar.alpha = 0.45
        }
        let title = UILabel()
        title.text = w.name.map { "\($0) · Waiting…" } ?? "Waiting…"
        title.font = Theme.pro(17, .regular)
        title.textColor = p.textFaint
        let dots = WaitingDots(color: p.textFaint, delay: 0.18 * Double(index % 4))
        build(left: title, right: dots, ringColor: p.textFaint, dashed: true)
        accessibilityLabel = title.text
        isAccessibilityElement = true
    }

    required init?(coder: NSCoder) { fatalError() }

    private func build(left: UIView, right: UIView, ringColor: UIColor, dashed: Bool) {
        avatar.layer.cornerRadius = 20
        avatar.layer.masksToBounds = true
        avatar.contentMode = .scaleAspectFill
        let holder = UIView()
        ring.fillColor = UIColor.clear.cgColor
        ring.strokeColor = ringColor.withAlphaComponent(dashed ? 0.55 : 0.9).cgColor
        ring.lineWidth = dashed ? 1.5 : 2
        if dashed { ring.lineDashPattern = [4, 4] }
        ring.path = UIBezierPath(ovalIn: CGRect(x: 1, y: 1, width: 46, height: 46)).cgPath
        holder.layer.addSublayer(ring)
        for v in [holder, avatar, left, right] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false }
        holder.addSubview(avatar)
        addSubview(holder)
        addSubview(left)
        addSubview(right)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 62),
            holder.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            holder.centerYAnchor.constraint(equalTo: centerYAnchor),
            holder.widthAnchor.constraint(equalToConstant: 48), holder.heightAnchor.constraint(equalToConstant: 48),
            avatar.centerXAnchor.constraint(equalTo: holder.centerXAnchor), avatar.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
            avatar.widthAnchor.constraint(equalToConstant: 40), avatar.heightAnchor.constraint(equalToConstant: 40),
            left.leadingAnchor.constraint(equalTo: holder.trailingAnchor, constant: 12),
            left.centerYAnchor.constraint(equalTo: centerYAnchor),
            left.trailingAnchor.constraint(lessThanOrEqualTo: right.leadingAnchor, constant: -10),
            right.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            right.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    func popIn() {
        UIMotion.enter(self, rise: 8, scale: 0.97)
        avatar.transform = CGAffineTransform(scaleX: 0.6, y: 0.6)
        UIMotion.spring(0.55, delay: 0.05, damping: 0.62, { self.avatar.transform = .identity })
    }

    private static func badge(_ text: String) -> UIView {
        let l = UILabel()
        l.attributedText = Theme.label(text, size: 10, color: Theme.P.gold)
        let b = UIView()
        b.backgroundColor = Theme.P.gold.withAlphaComponent(Theme.isDay ? 0.16 : 0.18)
        b.layer.cornerRadius = 9
        b.layer.cornerCurve = .continuous
        l.translatesAutoresizingMaskIntoConstraints = false
        b.addSubview(l)
        NSLayoutConstraint.activate([
            l.topAnchor.constraint(equalTo: b.topAnchor, constant: 3), l.bottomAnchor.constraint(equalTo: b.bottomAnchor, constant: -3),
            l.leadingAnchor.constraint(equalTo: b.leadingAnchor, constant: 8), l.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -8),
        ])
        b.setContentCompressionResistancePriority(.required, for: .horizontal)
        return b
    }

    /// No avatar: the name's initial on a soft seat-colored disc (flat, one tone).
    private static func initialImage(_ name: String, color: UIColor) -> UIImage {
        GameArt.image(size: CGSize(width: 40, height: 40)) { ctx, rect in
            ctx.setFillColor(color.withAlphaComponent(0.85).cgColor)
            ctx.fillEllipse(in: rect)
            let s = String(name.prefix(1)).uppercased() as NSString
            let attrs: [NSAttributedString.Key: Any] = [.font: Theme.pro(18, .bold), .foregroundColor: Theme.Dusk.ink]
            let size = s.size(withAttributes: attrs)
            s.draw(at: CGPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attrs)
        }
    }
}

/// Three small dots breathing in turn ("waiting").
private final class WaitingDots: UIView {
    init(color: UIColor, delay: Double) {
        super.init(frame: .zero)
        let stack = UIStackView()
        stack.spacing = 4
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        for i in 0..<3 {
            let d = UIView()
            d.backgroundColor = color
            d.layer.cornerRadius = 2.5
            d.translatesAutoresizingMaskIntoConstraints = false
            d.widthAnchor.constraint(equalToConstant: 5).isActive = true
            d.heightAnchor.constraint(equalToConstant: 5).isActive = true
            stack.addArrangedSubview(d)
            guard !UIAccessibility.isReduceMotionEnabled else { continue }
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = 1
            a.toValue = 0.25
            a.duration = 0.7
            a.autoreverses = true
            a.repeatCount = .infinity
            a.beginTime = CACurrentMediaTime() + delay + Double(i) * 0.22
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            d.layer.add(a, forKey: "breathe")
        }
    }

    required init?(coder: NSCoder) { fatalError() }
}
